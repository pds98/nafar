import hmac
import secrets
import uuid
from datetime import timedelta

from fastapi import APIRouter, Depends, Response
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app import ratelimit
from app.api.deps import Principal, current_principal, idempotency_key
from app.api.events import ev_target
from app.audit import audit
from app.config import get_settings
from app.db import get_db
from app.errors import DomainError, conflict, forbidden, not_found
from app.idempotency import idempotency_hash, run_idempotent
from app.models import (
    Application,
    ApplicationMode,
    AssistedOtp,
    Event,
    EventVenue,
    IdempotencyRecord,
    TicketStatus,
    User,
    utcnow,
)
from app.rbac import P, Target
from app.schemas import (
    ApplicationIn,
    ApplicationOut,
    AssistedApplicationIn,
    AssistedOtpIn,
    AssistedOtpOut,
    TicketOut,
)
from app.security import sha256_hex
from app.services import phone_identity, reservations, ticket_pdf
from app.services.notifications import notify_phone

router = APIRouter(tags=["applications"])


def _apply_target(db: Session, event_id: uuid.UUID, ev_id: uuid.UUID | None) -> Target:
    if ev_id:
        ev = db.get(EventVenue, ev_id)
        if ev is not None and ev.event_id == event_id:
            return ev_target(ev)
    return Target(event_id=str(event_id))


@router.post("/events/{event_id}/applications", response_model=ApplicationOut, status_code=201)
def apply(event_id: uuid.UUID, data: ApplicationIn, p: Principal = Depends(current_principal),
          key: str | None = Depends(idempotency_key), db: Session = Depends(get_db)):
    p.require(P.APPLICATION_CREATE, _apply_target(db, event_id, data.event_venue_id))

    def work():
        app = reservations.create_application(db, event_id, p.id, data)
        return reservations.to_out(db, app)

    return run_idempotent(db, user_id=p.id, key=key, route=f"apply:{event_id}",
                          body=data.model_dump(mode="json"), fn=work)


@router.get("/me/applications", response_model=list[ApplicationOut])
def my_applications(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    apps = db.scalars(select(Application).where(Application.user_id == p.id)
                      .order_by(Application.created_at.desc())).all()
    return [reservations.to_out(db, a) for a in apps]


def _can_act_for(db: Session, p: Principal, app: Application) -> bool:
    if app.user_id == p.id:
        return p.can(P.RESERVATION_CONFIRM) or p.can(P.APPLICATION_CREATE)
    # staff who registered a phone-only person may confirm / print on their behalf
    if app.assisted_by is not None and app.event_venue_id is not None:
        return p.can(P.APPLICATION_ASSISTED, ev_target(db.get(EventVenue, app.event_venue_id)))
    return False


@router.post("/applications/{application_id}/confirm", response_model=ApplicationOut)
def confirm(application_id: uuid.UUID, p: Principal = Depends(current_principal),
            key: str | None = Depends(idempotency_key), db: Session = Depends(get_db)):
    def work():
        app = reservations.lock_application(db, application_id)
        if not _can_act_for(db, p, app):
            raise forbidden("You cannot confirm this application")
        reservations.confirm(db, app, p.id)
        return reservations.to_out(db, app)

    return run_idempotent(db, user_id=p.id, key=key, route=f"confirm:{application_id}", body={}, fn=work)


@router.post("/applications/{application_id}/decline", response_model=ApplicationOut)
def decline(application_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    app = reservations.lock_application(db, application_id)
    if not _can_act_for(db, p, app):
        raise forbidden("You cannot decline this application")
    reservations.decline(db, app, p.id)
    out = reservations.to_out(db, app)
    db.commit()
    return out


@router.get("/applications/{application_id}/tickets", response_model=list[TicketOut])
def application_tickets(application_id: uuid.UUID, p: Principal = Depends(current_principal),
                        db: Session = Depends(get_db)):
    app = db.get(Application, application_id)
    if app is None:
        raise not_found("application")
    if not _can_act_for(db, p, app):
        raise forbidden()
    return reservations.tickets_out(db, app)


@router.get("/applications/{application_id}/tickets.pdf", response_class=Response,
            responses={200: {"content": {"application/pdf": {}}}})
def application_tickets_pdf(application_id: uuid.UUID, p: Principal = Depends(current_principal),
                            db: Session = Depends(get_db)):
    """Printable tickets (one page per seat), for people who prefer paper or have no smartphone."""
    app = db.get(Application, application_id)
    if app is None:
        raise not_found("application")
    if not _can_act_for(db, p, app):
        raise forbidden()
    tickets = reservations.tickets_out(db, app)
    if not tickets:
        raise conflict("no_tickets", "Tickets are issued once the reservation is confirmed")
    event = db.get(Event, app.event_id)
    ev = db.get(EventVenue, app.event_venue_id)
    starts = reservations.venue_starts_at(db, ev, event) or event.starts_at
    owner = db.get(User, app.user_id)
    pages = [{"event_title": event.title, "venue": f"{ev.venue.name}, {ev.venue.city}",
              "starts_at": ticket_pdf.format_start(starts), "seat_index": t.seat_index,
              "party_size": app.party_size, "qr_payload": t.qr_payload, "backup_code": t.backup_code}
             for t in tickets if t.status == TicketStatus.VALID]
    if not pages:
        raise conflict("no_tickets", "These tickets are no longer valid")
    pdf = ticket_pdf.render(pages, owner.preferred_language if owner else "fr")
    return Response(pdf, media_type="application/pdf", headers={
        "Content-Disposition": f'inline; filename="nafar-billets-{str(app.id)[:8]}.pdf"',
        "Cache-Control": "no-store"})


@router.get("/me/tickets", response_model=list[TicketOut])
def my_tickets(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    apps = db.scalars(select(Application).where(Application.user_id == p.id,
                                                Application.mode == ApplicationMode.PHYSICAL)).all()
    return [t for a in apps for t in reservations.tickets_out(db, a)]


# ------------------------------------------------------------------ assisted registration
OTP_TTL = timedelta(minutes=10)
OTP_MAX_PER_HOUR = 5


def _otp_hash(phone: str, code: str) -> str:
    return sha256_hex(f"{get_settings().otp_secret}:{phone}:{code}")


@router.post("/assisted/otp", response_model=AssistedOtpOut, status_code=201)
def assisted_otp(data: AssistedOtpIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Send a one-time code by SMS to the person being registered, proving their consent.

    The code is only echoed back to staff in the dev environment; elsewhere it goes to the phone only.
    """
    ev = db.get(EventVenue, data.event_venue_id)
    if ev is None:
        raise not_found("event_venue")
    p.require(P.APPLICATION_ASSISTED, ev_target(ev))
    # Staff are signed in and scoped to their venue; this caps what one account can spend on SMS
    # (a busy desk registers far fewer people per hour).
    ratelimit.hit("assisted_otp_staff", str(p.id), limit=60, window_s=3600)
    recent = db.scalar(select(func.count()).select_from(AssistedOtp).where(
        AssistedOtp.phone == data.phone,
        AssistedOtp.expires_at > utcnow() - timedelta(hours=1) + OTP_TTL))  # i.e. created within the last hour
    if (recent or 0) >= OTP_MAX_PER_HOUR:
        raise DomainError(429, "otp_rate_limited", "Too many codes requested for this phone; try later")
    code = f"{secrets.randbelow(10**6):06d}"
    otp = AssistedOtp(phone=data.phone, code_hash=_otp_hash(data.phone, code), requested_by=p.id,
                      expires_at=utcnow() + OTP_TTL)
    db.add(otp)
    owner = phone_identity.find_by_phone(db, data.phone)
    notify_phone(db, data.phone, "assisted_registration_code",
                 lang=owner.preferred_language if owner and owner.phone_verified_at else data.language, code=code)
    audit(db, p.id, "assisted.otp_sent", "phone", sha256_hex(data.phone), event_venue_id=ev.id)
    db.commit()
    s = get_settings()
    echo = s.sms_simulated and s.env == "dev"
    return AssistedOtpOut(expires_at=otp.expires_at, simulated=s.sms_simulated, simulated_code=code if echo else None)


@router.post("/events/{event_id}/assisted-applications", response_model=ApplicationOut, status_code=201)
def assisted_apply(event_id: uuid.UUID, data: AssistedApplicationIn, p: Principal = Depends(current_principal),
                   key: str | None = Depends(idempotency_key), db: Session = Depends(get_db)):
    if db.get(Event, event_id) is None:
        raise not_found("event")
    p.require(P.APPLICATION_ASSISTED, _apply_target(db, event_id, data.event_venue_id))
    route = f"assisted:{event_id}:{data.phone}"
    body = data.model_dump(mode="json", exclude={"otp_code"})
    if key:  # a retry of a request that already succeeded must replay, not re-check the (now used) code
        prior = db.get(IdempotencyRecord, (p.id, key))
        if prior is not None:
            if prior.route != route or prior.request_hash != idempotency_hash(route, body):
                raise DomainError(422, "idempotency_key_reused", "This Idempotency-Key was used for a different request")
            if prior.response is not None:
                return prior.response
        db.rollback()
    app_in = ApplicationIn(**data.model_dump(include=set(ApplicationIn.model_fields)))

    def work():
        otp = db.scalars(
            select(AssistedOtp)
            .where(AssistedOtp.phone == data.phone, AssistedOtp.requested_by == p.id, AssistedOtp.used_at.is_(None),
                   AssistedOtp.expires_at > utcnow())
            .order_by(AssistedOtp.expires_at.desc())
            .with_for_update()
        ).first()
        if otp is None or otp.attempts >= 5:
            raise DomainError(422, "otp_invalid", "No valid code for this phone; request a new one")
        if not hmac.compare_digest(otp.code_hash, _otp_hash(data.phone, data.otp_code)):
            raise DomainError(422, "otp_invalid", "Wrong code")
        otp.used_at = utcnow()

        # The OTP proved the person holds this phone: create their account, or take it back from
        # an unverified account that squatted the number (password removed, sessions revoked).
        user, _ = phone_identity.resolve_owner(db, data.phone, data.full_name, p.id, assisted=True)
        app = reservations.create_application(db, event_id, user.id, app_in, assisted_by=p.id)
        return reservations.to_out(db, app)

    try:
        return run_idempotent(db, user_id=p.id, key=key, route=route, body=body, fn=work)
    except DomainError as e:
        if e.detail.get("code") == "otp_invalid" and "Wrong code" in e.detail.get("message", ""):
            _count_failed_attempt(data.phone, p.id)
        raise


def _count_failed_attempt(phone: str, staff_id: uuid.UUID) -> None:
    from app.db import SessionLocal

    with SessionLocal() as db2:
        otp = db2.scalars(select(AssistedOtp).where(
            AssistedOtp.phone == phone, AssistedOtp.requested_by == staff_id, AssistedOtp.used_at.is_(None),
            AssistedOtp.expires_at > utcnow()).order_by(AssistedOtp.expires_at.desc()).with_for_update()).first()
        if otp is not None:
            otp.attempts += 1
            db2.commit()
