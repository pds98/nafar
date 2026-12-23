"""E-mail delivery through any SMTP server (Gmail with an app password, Brevo, OVH...).

Off while NAFAR_SMTP_HOST is empty: nothing is sent and the apps say so.
`send` raises `PermanentEmailError` when retrying cannot help (address refused) and
`TransientEmailError` for network errors, outages and account problems an operator can fix.
"""

import logging
import smtplib
import ssl
from email.message import EmailMessage
from email.utils import formataddr, make_msgid, parseaddr

from app.config import get_settings

log = logging.getLogger("nafar.email")


class PermanentEmailError(Exception):
    pass


class TransientEmailError(Exception):
    pass


def enabled() -> bool:
    return bool(get_settings().smtp_host)


def _sender() -> str:
    s = get_settings()
    name, address = parseaddr(s.smtp_from or s.smtp_user)
    return formataddr((name or "NAFAR", address))


def send(to: str, subject: str, text: str) -> str:
    """Send one plain-text e-mail; return its Message-ID."""
    s = get_settings()
    if not s.smtp_host:  # switched off after the message was queued
        raise TransientEmailError("smtp not configured")
    msg = EmailMessage()
    msg["From"], msg["To"], msg["Subject"] = _sender(), to, subject
    msg["Message-ID"] = make_msgid(domain=parseaddr(_sender())[1].rpartition("@")[2] or None)
    msg.set_content(text)
    tls = ssl.create_default_context()
    try:
        if s.smtp_port == 465:
            client = smtplib.SMTP_SSL(s.smtp_host, s.smtp_port, timeout=s.smtp_timeout_s, context=tls)
        else:
            client = smtplib.SMTP(s.smtp_host, s.smtp_port, timeout=s.smtp_timeout_s)
        with client:
            if s.smtp_port != 465:
                client.starttls(context=tls)  # never the password or a code in clear
            if s.smtp_user:
                client.login(s.smtp_user, s.smtp_password)
            client.send_message(msg)
    except smtplib.SMTPRecipientsRefused as e:
        codes = [code for code, _ in e.recipients.values()]
        error = PermanentEmailError if codes and all(c >= 500 for c in codes) else TransientEmailError
        raise error(f"smtp recipient refused {codes}") from None  # the reply may quote the address
    except smtplib.SMTPResponseException as e:
        raise TransientEmailError(f"smtp {type(e).__name__} {e.smtp_code}") from None
    except (smtplib.SMTPException, OSError) as e:
        raise TransientEmailError(f"smtp {type(e).__name__}") from None
    return msg["Message-ID"]
