"""Ticket validation and entry/exit accounting (online, and offline batch sync).

- Every scan carries a device-generated UUID, so re-sending a batch after a network
  failure never double-counts.
- The ticket row is locked while a scan is applied: two gates scanning the same QR at the
  same moment cannot both admit it (anti-passback).
- Offline devices validate with the manifest (sha256 of each ticket MAC) and sync later;
  the server re-validates everything on sync and is the source of truth.
"""

import hmac
import uuid

from sqlalchemy import func, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app.errors import DomainError
from app.models import (
    Scan,
    ScanDirection,
    ScanResult,
    Ticket,
    TicketStatus,
    utcnow,
)
from app.schemas import ManifestEntry, ManifestOut, ScanIn, ScanOut
from app.security import parse_qr_payload, sha256_hex, ticket_mac


def _replay(existing: Scan, event_venue_id: uuid.UUID) -> ScanOut:
    if existing.event_venue_id != event_venue_id:
        raise DomainError(409, "scan_id_conflict", "This scan id belongs to another venue; generate a new UUID")
    return ScanOut(scan_id=existing.id, result=existing.result, ticket_id=existing.ticket_id, replayed=True)


def apply_scan(db: Session, event_venue_id: uuid.UUID, data: ScanIn, staff_id: uuid.UUID, offline: bool) -> ScanOut:
    existing = db.get(Scan, data.scan_id)
    if existing is not None:
        return _replay(existing, event_venue_id)

    ticket: Ticket | None = None
    result = ScanResult.REJECTED_INVALID
    parsed = parse_qr_payload(data.qr_payload)
    if parsed is not None:
        ticket_id, mac = parsed
        ticket = db.scalars(select(Ticket).where(Ticket.id == ticket_id).with_for_update()).first()
        if ticket is not None and not hmac.compare_digest(mac, ticket_mac(ticket.id, ticket.event_venue_id)):
            ticket = None

    if ticket is not None:
        # re-check after acquiring the ticket lock (a concurrent duplicate may have just landed)
        existing = db.get(Scan, data.scan_id)
        if existing is not None:
            return _replay(existing, event_venue_id)
        if ticket.event_venue_id != event_venue_id:
            result = ScanResult.REJECTED_WRONG_VENUE
        elif data.direction == ScanDirection.IN:
            if ticket.status == TicketStatus.REVOKED:
                result = ScanResult.REJECTED_REVOKED
            elif ticket.is_inside:
                result = ScanResult.REJECTED_ALREADY_INSIDE
            else:
                ticket.is_inside = True
                result = ScanResult.ACCEPTED
        else:  # exits are always recorded, even for a ticket revoked while its holder was inside
            if not ticket.is_inside:
                result = ScanResult.REJECTED_NOT_INSIDE
            else:
                ticket.is_inside = False
                result = ScanResult.ACCEPTED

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
            scanned_at=data.scanned_at or utcnow(),
            received_at=utcnow(),
            offline=offline,
        )
        .on_conflict_do_nothing()
        .returning(Scan.id)
    ).first()
    if inserted is None:  # lost a race on an invalid QR (no ticket lock to serialise on)
        db.rollback()
        return _replay(db.get(Scan, data.scan_id), event_venue_id)
    return ScanOut(scan_id=data.scan_id, result=result, ticket_id=ticket.id if ticket else None)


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
    tickets = db.scalars(
        select(Ticket).where(Ticket.event_venue_id == event_venue_id, Ticket.status == TicketStatus.VALID)
    ).all()
    return ManifestOut(
        event_venue_id=event_venue_id,
        generated_at=utcnow(),
        tickets=[ManifestEntry(ticket_id=t.id, mac_sha256=sha256_hex(ticket_mac(t.id, t.event_venue_id))) for t in tickets],
    )
