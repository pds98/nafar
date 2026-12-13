"""Ticket validation and entry/exit accounting (online, and offline batch sync).

- Every scan carries a device-generated UUID, so re-sending a batch after a network
  failure never double-counts.
- The ticket row is locked while a scan is applied: two gates scanning the same QR at the
  same moment cannot both admit it (anti-passback).
- Tickets v2 carry an Ed25519 signature: an offline device checks them with the public key
  alone. Staff can also type the 10-character SMS backup code of a reservation; each entry with
  the code admits one more person of the party.
- Offline devices work from a signed staff list (manifest) and sync later; the server
  re-validates everything and is the source of truth. A scan the device accepted but the server
  cannot (e.g. two offline gates admitted the same ticket) is flagged for a supervisor.
"""

import hmac
import json
import uuid
from datetime import UTC, datetime

from sqlalchemy import func, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app.errors import DomainError
from app.models import (
    Application,
    Scan,
    ScanDirection,
    ScanResult,
    Ticket,
    TicketStatus,
    utcnow,
)
from app.schemas import ManifestOut, ScanIn, ScanOut
from app.security import (
    OFFLINE_CODE_ITERATIONS,
    code_lookup_hash,
    normalize_code,
    parse_qr_payload,
    parse_qr_v2,
    sign_bytes,
    ticket_key_id,
    ticket_mac,
)

MANIFEST_FORMAT = "nafar-manifest-v2"


def _replay(existing: Scan, event_venue_id: uuid.UUID) -> ScanOut:
    if existing.event_venue_id != event_venue_id:
        raise DomainError(409, "scan_id_conflict", "This scan id belongs to another venue; generate a new UUID")
    return ScanOut(scan_id=existing.id, result=existing.result, ticket_id=existing.ticket_id, replayed=True,
                   method=existing.method, flagged=existing.flagged)


def _ticket_from_qr(db: Session, payload: str) -> Ticket | None:
    parsed = parse_qr_v2(payload)
    if parsed is not None:
        ticket_id, signed_ev = parsed
        ticket = db.scalars(select(Ticket).where(Ticket.id == ticket_id).with_for_update()).first()
        return ticket if ticket is not None and ticket.event_venue_id == signed_ev else None
    legacy = parse_qr_payload(payload)  # NAFAR1 (HMAC) tickets issued before v2
    if legacy is not None:
        ticket_id, mac = legacy
        ticket = db.scalars(select(Ticket).where(Ticket.id == ticket_id).with_for_update()).first()
        if ticket is not None and hmac.compare_digest(mac, ticket_mac(ticket.id, ticket.event_venue_id)):
            return ticket
    return None


def _decide(ticket: Ticket, direction: ScanDirection, at: datetime, offline: bool) -> ScanResult:
    """Apply one scan to a locked ticket. `at` is the device time of the scan.

    Offline gates sync late and in any order, so a scan older than the one that last set the
    ticket's state never overrides it (latest device time wins):
    - an older entry when the newer state is "out" happened before that exit: accepted, no change;
    - an older entry when the newer state is "in" is a second entry: refused (and flagged);
    - an older exit is accepted without changing the newer state.
    Offline exits are always accepted: an offline gate cannot know where the person came in, and
    letting someone leave is never a risk.
    """
    stale = ticket.state_at is not None and at < ticket.state_at
    if direction == ScanDirection.IN:
        if ticket.status == TicketStatus.REVOKED:
            return ScanResult.REJECTED_REVOKED
        if stale:
            return ScanResult.REJECTED_ALREADY_INSIDE if ticket.is_inside else ScanResult.ACCEPTED
        if ticket.is_inside:
            return ScanResult.REJECTED_ALREADY_INSIDE
        ticket.is_inside, ticket.state_at = True, at
        return ScanResult.ACCEPTED
    # exits are always recorded, even for a ticket revoked while its holder was inside
    if stale:
        return ScanResult.ACCEPTED
    if not ticket.is_inside and not offline:
        return ScanResult.REJECTED_NOT_INSIDE
    ticket.is_inside, ticket.state_at = False, at
    return ScanResult.ACCEPTED


def _code_tickets(db: Session, event_venue_id: uuid.UUID, code: str) -> list[Ticket]:
    """Lock and return the party's tickets for a backup code, or [] when the code is unknown here."""
    normalized = normalize_code(code)
    if normalized is None:
        return []
    app_id = db.scalar(select(Application.id).where(
        Application.event_venue_id == event_venue_id,
        Application.backup_code_lookup == code_lookup_hash(normalized)))
    if app_id is None:
        return []
    return list(db.scalars(select(Ticket).where(Ticket.application_id == app_id)
                           .order_by(Ticket.seat_index).with_for_update()).all())


def _decide_party(tickets: list[Ticket], direction: ScanDirection, at: datetime,
                  offline: bool) -> tuple[Ticket, ScanResult]:
    """One person of the party goes in (or out) per scan of the code.

    The server picks the seat from its own state, so two offline gates admitting two people of
    the same party with the code end up on two different tickets.
    """
    if direction == ScanDirection.IN:
        valid = [t for t in tickets if t.status == TicketStatus.VALID]
        free = [t for t in valid if not t.is_inside]
        if free:
            return free[0], _decide(free[0], direction, at, offline)
        if valid:
            return valid[0], ScanResult.REJECTED_ALREADY_INSIDE  # the whole party is already in
        return tickets[0], ScanResult.REJECTED_REVOKED
    inside = [t for t in tickets if t.is_inside]
    target = inside[0] if inside else tickets[0]
    return target, _decide(target, direction, at, offline)


def _aware(at: datetime) -> datetime:
    return at if at.tzinfo is not None else at.replace(tzinfo=UTC)


def apply_scan(db: Session, event_venue_id: uuid.UUID, data: ScanIn, staff_id: uuid.UUID, offline: bool) -> ScanOut:
    existing = db.get(Scan, data.scan_id)
    if existing is not None:
        return _replay(existing, event_venue_id)

    method = "code" if data.code is not None else "qr"
    # Device time orders offline scans; a device clock ahead of the server is capped at "now" so it
    # cannot freeze a ticket's state. Online scans use server time.
    now = utcnow()
    at = min(_aware(data.scanned_at), now) if offline and data.scanned_at is not None else now
    ticket: Ticket | None = None
    result = ScanResult.REJECTED_INVALID
    party = _code_tickets(db, event_venue_id, data.code) if data.code is not None else []
    if data.code is None:
        ticket = _ticket_from_qr(db, data.qr_payload or "")
    device_refused = offline and data.local_result not in (None, ScanResult.ACCEPTED)
    if ticket is not None or party:
        # re-check after acquiring the ticket locks (a concurrent duplicate may have just landed)
        existing = db.get(Scan, data.scan_id)
        if existing is not None:
            return _replay(existing, event_venue_id)
        if device_refused:
            # The gate turned this person away: record what happened there, change nothing.
            ticket = ticket or party[0]
            result = data.local_result
        elif party:
            ticket, result = _decide_party(party, data.direction, at, offline)
        elif ticket.event_venue_id != event_venue_id:
            result = ScanResult.REJECTED_WRONG_VENUE
        else:
            result = _decide(ticket, data.direction, at, offline)

    if device_refused and ticket is None:
        result = data.local_result
    # Let in at the gate but refused here: the person is probably inside, a supervisor must look.
    flagged = (offline and not device_refused and data.direction == ScanDirection.IN
               and result != ScanResult.ACCEPTED)
    inserted = db.execute(
        insert(Scan)
        .values(
            id=data.scan_id,
            ticket_id=ticket.id if ticket else None,
            event_venue_id=event_venue_id,
            direction=data.direction,
            result=result,
            device_id=data.device_id,
            staff_user_id=staff_id,
            scanned_at=at,
            received_at=utcnow(),
            offline=offline,
            method=method,
            flagged=flagged,
        )
        .on_conflict_do_nothing()
        .returning(Scan.id)
    ).first()
    if inserted is None:  # lost a race on an invalid credential (no ticket lock to serialise on)
        db.rollback()
        return _replay(db.get(Scan, data.scan_id), event_venue_id)
    return ScanOut(scan_id=data.scan_id, result=result, ticket_id=ticket.id if ticket else None,
                   method=method, flagged=flagged)


def counts(db: Session, event_venue_id: uuid.UUID) -> tuple[int, int, int]:
    inside = db.scalar(
        select(func.count()).select_from(Ticket).where(Ticket.event_venue_id == event_venue_id, Ticket.is_inside)
    )
    rows = dict(
        db.execute(
            select(Scan.direction, func.count())
            .where(Scan.event_venue_id == event_venue_id, Scan.result == ScanResult.ACCEPTED)
            .group_by(Scan.direction)
        ).all()
    )
    return int(inside or 0), int(rows.get(ScanDirection.IN, 0)), int(rows.get(ScanDirection.OUT, 0))


def manifest(db: Session, event_venue_id: uuid.UUID) -> ManifestOut:
    # One statement, so tickets and code entries come from the same snapshot. Codes of cancelled
    # reservations stay listed: their tickets are revoked (no entry), but someone already inside
    # can still leave with the code.
    rows = db.execute(
        select(Ticket.id, Ticket.status, Ticket.application_id, Application.backup_code_offline)
        .join(Application, Application.id == Ticket.application_id)
        .where(Ticket.event_venue_id == event_venue_id)
        .order_by(Ticket.application_id, Ticket.seat_index)).all()
    codes: dict[str, list[str]] = {}
    for tid, _status, _app, code_hash in rows:
        if code_hash is not None:
            codes.setdefault(code_hash, []).append(str(tid))
    body = {
        "format": MANIFEST_FORMAT,
        "event_venue_id": str(event_venue_id),
        "generated_at": utcnow().isoformat(),
        "valid_tickets": [str(r[0]) for r in rows if r[1] == TicketStatus.VALID],
        "revoked_tickets": [str(r[0]) for r in rows if r[1] == TicketStatus.REVOKED],
        "codes": [{"hash": h, "tickets": t} for h, t in codes.items()],
        "code_iterations": OFFLINE_CODE_ITERATIONS,
    }
    payload = json.dumps(body, separators=(",", ":"), sort_keys=True)
    return ManifestOut(format=MANIFEST_FORMAT, key_id=ticket_key_id(), payload=payload,
                       signature=sign_bytes(payload.encode()))
