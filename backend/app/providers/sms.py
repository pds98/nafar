"""SMS delivery: Twilio (every country) and Orange Senegal (+221 only), chosen per number prefix.

`send` raises `PermanentSmsError` when retrying cannot help (invalid number, blocked country)
and `TransientSmsError` for network errors, throttling and provider outages.
"""

import base64
import logging
import threading
import time
from dataclasses import dataclass
from typing import Protocol
from urllib.parse import quote

import httpx

from app.config import get_settings, sms_routes

log = logging.getLogger("nafar.sms")


class SmsError(Exception):
    pass


class PermanentSmsError(SmsError):
    pass


class TransientSmsError(SmsError):
    pass


class SmsProvider(Protocol):
    name: str

    def send(self, to: str, text: str) -> str:
        """Send one SMS to an E.164 number; return the provider's message id."""


def _masked(to: str) -> str:
    return f"{to[:4]}…{to[-2:]}"


@dataclass
class SimulatedSms:
    name: str = "simulated"

    def send(self, to: str, text: str) -> str:
        log.info("[SIMULATED SMS] to=%s chars=%d", _masked(to), len(text))
        return "simulated"


def _error_code(resp: httpx.Response) -> str:
    """The provider's own error code only: error texts may quote the phone number."""
    try:
        body = resp.json()
    except ValueError:
        return "-"
    if isinstance(body, dict):
        if "code" in body:  # Twilio
            return str(body["code"])[:20]
        req_err = body.get("requestError")  # Orange
        if isinstance(req_err, dict):
            for v in req_err.values():
                if isinstance(v, dict) and "messageId" in v:
                    return str(v["messageId"])[:20]
    return "-"


def _classify(resp: httpx.Response, provider: str) -> None:
    if resp.status_code < 300:
        return
    detail = f"{provider} {resp.status_code} code={_error_code(resp)}"
    # Throttling, outages and account/credential problems (fixed by an operator) are retried;
    # anything else is about this number or message and will not get better.
    if resp.status_code in (401, 403, 429) or resp.status_code >= 500:
        raise TransientSmsError(detail)
    raise PermanentSmsError(detail)


class TwilioSms:
    """Programmable Messaging. Geo permissions and SMS pumping protection are set in the Twilio console."""

    name = "twilio"
    BASE = "https://api.twilio.com/2010-04-01"

    def __init__(self, client: httpx.Client | None = None):
        s = get_settings()
        self.sid, self.token = s.twilio_account_sid, s.twilio_auth_token
        self.service, self.sender = s.twilio_messaging_service_sid, s.twilio_from
        self.client = client or httpx.Client(timeout=s.sms_timeout_s)

    def send(self, to: str, text: str) -> str:
        form = {"To": to, "Body": text}
        if self.service:
            form["MessagingServiceSid"] = self.service
        else:
            form["From"] = self.sender
        try:
            resp = self.client.post(f"{self.BASE}/Accounts/{self.sid}/Messages.json", data=form,
                                    auth=(self.sid, self.token))
        except httpx.HTTPError as e:
            raise TransientSmsError(f"twilio network error: {type(e).__name__}") from e
        _classify(resp, "twilio")
        try:
            return str(resp.json().get("sid", ""))
        except (ValueError, AttributeError):
            return ""  # accepted (2xx) without a readable id: it was sent, do not send again


class OrangeSms:
    """Orange SMS API (Senegal contract): OAuth2 client credentials, then one request per SMS.
    Orange only delivers to Senegalese numbers, so route "+221" here and the rest elsewhere."""

    name = "orange"
    TOKEN_URL = "https://api.orange.com/oauth/v3/token"
    SEND_URL = "https://api.orange.com/smsmessaging/v1/outbound/{sender}/requests"

    def __init__(self, client: httpx.Client | None = None):
        s = get_settings()
        self.cid, self.secret = s.orange_client_id, s.orange_client_secret
        self.sender, self.sender_name = s.orange_sender_address, s.orange_sender_name
        self.client = client or httpx.Client(timeout=s.sms_timeout_s)
        self._token: tuple[str, float] | None = None
        self._lock = threading.Lock()

    def _access_token(self) -> str:
        with self._lock:
            if self._token and self._token[1] > time.monotonic() + 60:
                return self._token[0]
            basic = base64.b64encode(f"{self.cid}:{self.secret}".encode()).decode()
            try:
                resp = self.client.post(self.TOKEN_URL, data={"grant_type": "client_credentials"},
                                        headers={"Authorization": f"Basic {basic}", "Accept": "application/json"})
            except httpx.HTTPError as e:
                raise TransientSmsError(f"orange token network error: {type(e).__name__}") from e
            if resp.status_code in (400, 401, 403):  # bad credentials: messages stay queued (few retries)
                raise TransientSmsError(f"orange token refused ({resp.status_code}); check credentials")
            _classify(resp, "orange-token")
            try:
                body = resp.json()
                self._token = (str(body["access_token"]), time.monotonic() + int(body.get("expires_in", 3600)))
            except (ValueError, KeyError, TypeError, AttributeError):
                raise TransientSmsError("orange token reply unreadable") from None
            return self._token[0]

    def send(self, to: str, text: str) -> str:
        if not to.startswith("+221"):
            raise PermanentSmsError("orange only delivers to +221 numbers; fix NAFAR_SMS_ROUTES")
        req = {"address": f"tel:{to}", "senderAddress": self.sender, "outboundSMSTextMessage": {"message": text}}
        if self.sender_name:
            req["senderName"] = self.sender_name
        try:
            resp = self.client.post(self.SEND_URL.format(sender=quote(self.sender, safe="")),
                                    json={"outboundSMSMessageRequest": req},
                                    headers={"Authorization": f"Bearer {self._access_token()}"})
        except httpx.HTTPError as e:
            raise TransientSmsError(f"orange network error: {type(e).__name__}") from e
        if resp.status_code == 401:
            self._token = None  # expired early: next attempt fetches a new one
            raise TransientSmsError("orange token expired")
        _classify(resp, "orange")
        try:
            ref = resp.json().get("outboundSMSMessageRequest", {}).get("resourceURL", "")
        except (ValueError, AttributeError):
            return ""  # accepted without a readable id
        return str(ref).rsplit("/", 1)[-1][:80]


class SmsRouter:
    def __init__(self, providers: dict[str, SmsProvider] | None = None):
        s = get_settings()
        self.simulated = s.sms_simulated
        self.routes = sms_routes(s)
        self._providers = providers or {}

    def _provider(self, name: str) -> SmsProvider:
        if name not in self._providers:
            self._providers[name] = TwilioSms() if name == "twilio" else OrangeSms()
        return self._providers[name]

    def provider_for(self, to: str) -> SmsProvider:
        if self.simulated:
            return SimulatedSms()
        for prefix, name in self.routes:
            if prefix == "*" or to.startswith(prefix):
                return self._provider(name)
        raise PermanentSmsError("no SMS route for this number")


_router: SmsRouter | None = None


def router() -> SmsRouter:
    global _router
    if _router is None:
        _router = SmsRouter()
    return _router


def set_router(r: SmsRouter | None) -> None:
    """Tests swap in fake providers; None goes back to the configured ones."""
    global _router
    _router = r
