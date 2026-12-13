"""Reference offline gate: what a staff device does with the signed list, without the network.

Used by the tests to simulate several gates working offline, then syncing. The mobile app
implements the same rules (mobile/lib/features/scan/domain/offline_gate.dart).
"""

import base64
import hashlib
import json
import uuid
from dataclasses import dataclass, field
from datetime import datetime, timezone

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey


def _unb64u(text: str) -> bytes:
    return base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))


CODE_ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"


def normalize_code(text: str) -> str | None:
    cleaned = "".join(ch for ch in text.upper() if ch in "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
    cleaned = cleaned.translate(str.maketrans({"O": "0", "I": "1", "L": "1"}))
    return cleaned if len(cleaned) == 10 and all(c in CODE_ALPHABET for c in cleaned) else None


@dataclass
class OfflineGate:
    device_id: str
    public_key: bytes
    manifest: dict
    inside: set[str] = field(default_factory=set)
    queue: list[dict] = field(default_factory=list)

    def __post_init__(self):
        # Refuse a list that is not signed by NAFAR's key.
        Ed25519PublicKey.from_public_bytes(self.public_key).verify(
            _unb64u(self.manifest["signature"]), self.manifest["payload"].encode())
        body = json.loads(self.manifest["payload"])
        self.event_venue_id = body["event_venue_id"]
        self.valid = set(body["valid_tickets"])
        self.iterations = body["code_iterations"]
        self.codes = {c["hash"]: c["tickets"] for c in body["codes"]}

    def _ticket_from_qr(self, qr: str) -> str | None:
        parts = qr.strip().split(".")
        if len(parts) != 4 or parts[0] != "NAFAR2":
            return None
        try:
            tid, ev = uuid.UUID(bytes=_unb64u(parts[1])), uuid.UUID(bytes=_unb64u(parts[2]))
            Ed25519PublicKey.from_public_bytes(self.public_key).verify(
                _unb64u(parts[3]), f"NAFAR2:{tid}:{ev}".encode())
        except (ValueError, InvalidSignature):
            return None
        return str(tid) if str(ev) == self.event_venue_id else None

    def scan(self, *, qr: str | None = None, code: str | None = None, direction: str = "in") -> str:
        ticket = None
        if qr is not None:
            ticket = self._ticket_from_qr(qr)
            result = "rejected_invalid" if ticket is None else None
            if ticket is not None and direction == "in" and ticket not in self.valid:
                result = "rejected_revoked"  # exits are always allowed for someone inside
        else:
            norm = normalize_code(code or "")
            h = hashlib.pbkdf2_hmac("sha256", norm.encode(), f"nafar-code:{self.event_venue_id}".encode(),
                                    self.iterations).hex() if norm else None
            party = self.codes.get(h, [])
            result = "rejected_invalid" if not party else None
            if party and direction == "in":
                valid = [t for t in party if t in self.valid]
                free = [t for t in valid if t not in self.inside]
                ticket = (free or valid or party)[0]
                if not valid:
                    result = "rejected_revoked"
            elif party:
                within = [t for t in party if t in self.inside]
                ticket = (within or party)[0]
        if result is None:
            if direction == "in":
                result = "rejected_already_inside" if ticket in self.inside else "accepted"
                if result == "accepted":
                    self.inside.add(ticket)
            else:
                # A gate never holds anyone in: the person may have entered at another gate.
                result = "accepted"
                self.inside.discard(ticket)
        self.queue.append({"scan_id": str(uuid.uuid4()), "direction": direction, "device_id": self.device_id,
                           "scanned_at": datetime.now(timezone.utc).isoformat(), "local_result": result,
                           **({"qr_payload": qr} if qr is not None else {"code": code})})
        return result
