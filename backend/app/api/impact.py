"""Nafar Impact: support for daaras and their learners.

Rules
- A daara is proposed by an adult who represents it (declared, Impact charter accepted). Nobody
  sees it before the committee or an admin approves it (people check it, ideally by a visit).
- Each need is validated as well before it appears. Suspending a daara hides it and its needs.
- Children are protected: no learner profile, no child's name, no photo. A need says how many
  learners it helps, never who.
- No ranking: daaras by name, needs by date. Never sorted or filtered by money raised.
- Payments are SIMULATED: a pledge is a promise, no money moves. The daara sees totals only,
  never who promised what.
- When the need is met, the daara writes what was done (the report). Donors see it.
"""

import uuid

from fastapi import APIRouter, Depends
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.api.deps import Principal, current_principal, current_principal_optional, idempotency_key
from app.audit import audit
from app.config import get_settings
from app.db import get_db
from app.errors import DomainError, conflict, forbidden, not_found
from app.idempotency import run_idempotent
from app.models import (
    Daara,
    DaaraNeed,
    DaaraStatus,
    NeedCategory,
    NeedStatus,
    Pledge,
    PledgeStatus,
    Role,
    RoleAssignment,
    ScopeType,
    utcnow,
)
from app.rbac import P, Target
from app.schemas import (
    DaaraDetailOut,
    DaaraIn,
    DaaraOut,
    DaaraReviewIn,
    ImpactSummaryOut,
    NeedCloseIn,
    NeedIn,
    NeedOut,
    NeedReviewIn,
    PledgeIn,
    PledgeOut,
)

router = APIRouter(prefix="/impact", tags=["impact"])

# Version of the Impact charter a representative accepts (no child photos or names, honest needs,
# a report after each need). Bump it with the text.
CHARTER_VERSION = "2026-12-impact"
MAX_DAARAS_PER_REP = 3
MAX_ACTIVE_NEEDS = 10
ACTIVE_NEEDS = (NeedStatus.PENDING, NeedStatus.OPEN, NeedStatus.FUNDED)
PUBLIC_NEEDS = (NeedStatus.OPEN, NeedStatus.FUNDED, NeedStatus.CLOSED)


# ------------------------------------------------------------------ helpers
def _is_reviewer(p: Principal | None) -> bool:
    return p is not None and p.can(P.IMPACT_VERIFY)


def _daaras_out(db: Session, daaras: list[Daara], p: Principal | None) -> list[DaaraOut]:
    ids = [d.id for d in daaras]
    counts = dict(db.execute(select(DaaraNeed.daara_id, func.count()).where(
        DaaraNeed.daara_id.in_(ids), DaaraNeed.status == NeedStatus.OPEN).group_by(DaaraNeed.daara_id)).all()) \
        if ids else {}
    out = []
    for d in daaras:
        mine = p is not None and d.rep_user_id == p.id
        out.append(DaaraOut(
            id=d.id, name=d.name, region=d.region, city=d.city, description=d.description, riwayat=d.riwayat,
            languages=d.languages, learners_count=d.learners_count, teachers_count=d.teachers_count,
            status=d.status, review_note=d.review_note if (mine or _is_reviewer(p)) else "",
            open_needs=counts.get(d.id, 0), is_mine=mine, created_at=d.created_at, reviewed_at=d.reviewed_at))
    return out


def _needs_out(db: Session, rows: list[tuple[DaaraNeed, Daara]], p: Principal | None) -> list[NeedOut]:
    out = []
    for n, d in rows:
        mine = p is not None and d.rep_user_id == p.id
        out.append(NeedOut(
            id=n.id, daara_id=d.id, daara_name=d.name, region=d.region, city=d.city, title=n.title,
            description=n.description, category=n.category, target_xof=n.target_xof, pledged_xof=n.pledged_xof,
            learners_helped=n.learners_helped, status=n.status,
            review_note=n.review_note if (mine or _is_reviewer(p)) else "", report=n.report, is_mine=mine,
            created_at=n.created_at, opened_at=n.opened_at, closed_at=n.closed_at))
    return out


def _need_out(db: Session, need_id: uuid.UUID, p: Principal | None) -> NeedOut:
    db.expire_all()
    row = db.execute(select(DaaraNeed, Daara).join(Daara, Daara.id == DaaraNeed.daara_id)
                     .where(DaaraNeed.id == need_id)).one()
    return _needs_out(db, [tuple(row)], p)[0]


def _visible_need(n: DaaraNeed, d: Daara, p: Principal | None) -> bool:
    if d.status == DaaraStatus.APPROVED and n.status in PUBLIC_NEEDS:
        return True
    return p is not None and (d.rep_user_id == p.id or _is_reviewer(p))


def _own_daara(db: Session, daara_id: uuid.UUID, p: Principal, lock: bool = False) -> Daara:
    q = select(Daara).where(Daara.id == daara_id)
    d = db.scalars(q.with_for_update() if lock else q).first()
    if d is None or d.rep_user_id != p.id:
        raise not_found("daara")
    return d


def _own_need(db: Session, need_id: uuid.UUID, p: Principal) -> tuple[DaaraNeed, Daara]:
    n = db.scalars(select(DaaraNeed).where(DaaraNeed.id == need_id).with_for_update()).first()
    if n is None:
        raise not_found("need")
    d = db.get(Daara, n.daara_id)
    if d.rep_user_id != p.id:
        raise not_found("need")
    return n, d


def _grant_rep(db: Session, d: Daara, by: uuid.UUID) -> None:
    exists = db.scalar(select(RoleAssignment.id).where(
        RoleAssignment.user_id == d.rep_user_id, RoleAssignment.role == Role.SCHOOL_REP,
        RoleAssignment.scope_type == ScopeType.SCHOOL, RoleAssignment.scope_id == str(d.id)))
    if exists is None:
        db.add(RoleAssignment(user_id=d.rep_user_id, role=Role.SCHOOL_REP, scope_type=ScopeType.SCHOOL,
                              scope_id=str(d.id), granted_by=by))


def _drop_rep(db: Session, d: Daara) -> None:
    for a in db.scalars(select(RoleAssignment).where(
            RoleAssignment.user_id == d.rep_user_id, RoleAssignment.role == Role.SCHOOL_REP,
            RoleAssignment.scope_type == ScopeType.SCHOOL, RoleAssignment.scope_id == str(d.id))).all():
        db.delete(a)


def _cancel_pledges(db: Session, need: DaaraNeed) -> None:
    now = utcnow()
    for pl in db.scalars(select(Pledge).where(Pledge.need_id == need.id,
                                              Pledge.status == PledgeStatus.PROMISED)).all():
        pl.status, pl.cancelled_at = PledgeStatus.CANCELLED, now
    need.pledged_xof = 0


# ------------------------------------------------------------------ public
@router.get("/summary", response_model=ImpactSummaryOut)
def summary(db: Session = Depends(get_db)):
    """Platform-wide totals of approved daaras (simulated promises)."""
    approved = select(Daara.id).where(Daara.status == DaaraStatus.APPROVED)
    by_status = dict(db.execute(select(DaaraNeed.status, func.count()).where(
        DaaraNeed.daara_id.in_(approved)).group_by(DaaraNeed.status)).all())
    pledged = db.scalar(select(func.coalesce(func.sum(Pledge.amount_xof), 0)).join(
        DaaraNeed, DaaraNeed.id == Pledge.need_id).where(
        Pledge.status == PledgeStatus.PROMISED, DaaraNeed.daara_id.in_(approved)))
    return ImpactSummaryOut(
        daaras=db.scalar(select(func.count()).select_from(approved.subquery())),
        open_needs=by_status.get(NeedStatus.OPEN, 0), closed_needs=by_status.get(NeedStatus.CLOSED, 0),
        pledged_xof=pledged, simulated=get_settings().payments_simulated)


@router.get("/daaras", response_model=list[DaaraOut])
def list_daaras(region: str | None = None, p: Principal | None = Depends(current_principal_optional),
                db: Session = Depends(get_db)):
    """Approved daaras, in alphabetical order (never sorted by support received)."""
    q = select(Daara).where(Daara.status == DaaraStatus.APPROVED).order_by(func.lower(Daara.name))
    if region:
        q = q.where(func.lower(Daara.region) == region.strip().lower())
    return _daaras_out(db, list(db.scalars(q.limit(500)).all()), p)


@router.get("/daaras/{daara_id}", response_model=DaaraDetailOut)
def get_daara(daara_id: uuid.UUID, p: Principal | None = Depends(current_principal_optional),
              db: Session = Depends(get_db)):
    d = db.get(Daara, daara_id)
    if d is None:
        raise not_found("daara")
    insider = p is not None and (d.rep_user_id == p.id or _is_reviewer(p))
    if d.status != DaaraStatus.APPROVED and not insider:
        raise not_found("daara")
    q = select(DaaraNeed).where(DaaraNeed.daara_id == d.id).order_by(DaaraNeed.created_at.desc())
    if not insider:
        q = q.where(DaaraNeed.status.in_(PUBLIC_NEEDS))
    needs = db.scalars(q).all()
    return DaaraDetailOut(daara=_daaras_out(db, [d], p)[0], needs=_needs_out(db, [(n, d) for n in needs], p))


@router.get("/needs", response_model=list[NeedOut])
def list_needs(category: NeedCategory | None = None, region: str | None = None,
               p: Principal | None = Depends(current_principal_optional), db: Session = Depends(get_db)):
    """Open needs of approved daaras, newest first."""
    q = (select(DaaraNeed, Daara).join(Daara, Daara.id == DaaraNeed.daara_id)
         .where(Daara.status == DaaraStatus.APPROVED, DaaraNeed.status == NeedStatus.OPEN)
         .order_by(DaaraNeed.opened_at.desc(), DaaraNeed.created_at.desc()))
    if category is not None:
        q = q.where(DaaraNeed.category == category)
    if region:
        q = q.where(func.lower(Daara.region) == region.strip().lower())
    return _needs_out(db, [tuple(r) for r in db.execute(q.limit(200)).all()], p)


@router.get("/needs/{need_id}", response_model=NeedOut)
def get_need(need_id: uuid.UUID, p: Principal | None = Depends(current_principal_optional),
             db: Session = Depends(get_db)):
    row = db.execute(select(DaaraNeed, Daara).join(Daara, Daara.id == DaaraNeed.daara_id)
                     .where(DaaraNeed.id == need_id)).first()
    if row is None or not _visible_need(row[0], row[1], p):
        raise not_found("need")
    return _needs_out(db, [tuple(row)], p)[0]


# ------------------------------------------------------------------ representative
@router.post("/daaras", response_model=DaaraOut, status_code=201)
def propose_daara(data: DaaraIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """An adult proposes the daara they represent. Hidden until the committee approves it."""
    _check_declarations(data)
    mine = db.scalar(select(func.count()).select_from(Daara).where(Daara.rep_user_id == p.id))
    if mine >= MAX_DAARAS_PER_REP:
        raise conflict("too_many_daaras", f"At most {MAX_DAARAS_PER_REP} daaras per representative")
    d = Daara(rep_user_id=p.id, **_daara_fields(data), charter_version=data.charter_version)
    db.add(d)
    db.flush()
    audit(db, p.id, "daara.proposed", "daara", d.id, region=d.region)
    db.commit()
    return _daaras_out(db, [d], p)[0]


def _check_declarations(data: DaaraIn) -> None:
    if not data.adult_confirmed:
        raise conflict("adult_required", "Only an adult can represent a daara")
    if data.charter_version != CHARTER_VERSION:
        raise conflict("charter_outdated", f"Please read and accept charter version {CHARTER_VERSION}")


def _daara_fields(data: DaaraIn) -> dict:
    return dict(name=data.name.strip(), region=data.region.strip(), city=data.city.strip(),
                description=data.description.strip(), riwayat=sorted({r.value for r in data.riwayat}),
                languages=sorted(set(data.languages)), learners_count=data.learners_count,
                teachers_count=data.teachers_count)


@router.put("/daaras/{daara_id}", response_model=DaaraOut)
def update_daara(daara_id: uuid.UUID, data: DaaraIn, p: Principal = Depends(current_principal),
                 db: Session = Depends(get_db)):
    """Changing the name or the place sends the daara back to the committee (hidden meanwhile)."""
    d = _own_daara(db, daara_id, p, lock=True)
    if d.status == DaaraStatus.SUSPENDED:
        raise conflict("daara_suspended", "A suspended daara can only be reopened by the committee")
    _check_declarations(data)
    fields = _daara_fields(data)
    identity_changed = (d.name, d.region.lower(), d.city.lower()) != (
        fields["name"], fields["region"].lower(), fields["city"].lower())
    for k, v in fields.items():
        setattr(d, k, v)
    d.charter_version = data.charter_version
    if d.status == DaaraStatus.REJECTED or (d.status == DaaraStatus.APPROVED and identity_changed):
        if d.status == DaaraStatus.APPROVED:
            _drop_rep(db, d)
        d.status, d.reviewed_at, d.reviewed_by = DaaraStatus.PENDING, None, None
        audit(db, p.id, "daara.resubmitted", "daara", d.id)
    else:
        audit(db, p.id, "daara.updated", "daara", d.id)
    db.commit()
    return _daaras_out(db, [d], p)[0]


@router.get("/my/daaras", response_model=list[DaaraDetailOut])
def my_daaras(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """The daaras this account represents, with every need (pending and rejected included)."""
    out = []
    for d in db.scalars(select(Daara).where(Daara.rep_user_id == p.id).order_by(Daara.created_at)).all():
        needs = db.scalars(select(DaaraNeed).where(DaaraNeed.daara_id == d.id)
                           .order_by(DaaraNeed.created_at.desc())).all()
        out.append(DaaraDetailOut(daara=_daaras_out(db, [d], p)[0], needs=_needs_out(db, [(n, d) for n in needs], p)))
    return out


@router.post("/daaras/{daara_id}/needs", response_model=NeedOut, status_code=201)
def create_need(daara_id: uuid.UUID, data: NeedIn, p: Principal = Depends(current_principal),
                db: Session = Depends(get_db)):
    """A need of an approved daara. It appears once the committee validates it."""
    d = _own_daara(db, daara_id, p, lock=True)
    if d.status != DaaraStatus.APPROVED:
        raise forbidden("The daara must be approved by the committee first")
    p.require(P.IMPACT_CREATE, Target(school_id=str(d.id)))
    active = db.scalar(select(func.count()).select_from(DaaraNeed).where(
        DaaraNeed.daara_id == d.id, DaaraNeed.status.in_(ACTIVE_NEEDS)))
    if active >= MAX_ACTIVE_NEEDS:
        raise conflict("too_many_needs", f"At most {MAX_ACTIVE_NEEDS} needs in progress per daara")
    n = DaaraNeed(daara_id=d.id, title=data.title.strip(), description=data.description.strip(),
                  category=data.category, target_xof=data.target_xof, learners_helped=data.learners_helped)
    db.add(n)
    db.flush()
    audit(db, p.id, "need.created", "daara_need", n.id, daara_id=d.id, target_xof=n.target_xof)
    db.commit()
    return _need_out(db, n.id, p)


@router.put("/needs/{need_id}", response_model=NeedOut)
def update_need(need_id: uuid.UUID, data: NeedIn, p: Principal = Depends(current_principal),
                db: Session = Depends(get_db)):
    """Only before validation (or after a rejection, which sends it back to the committee)."""
    n, d = _own_need(db, need_id, p)
    if n.status not in (NeedStatus.PENDING, NeedStatus.REJECTED):
        raise conflict("need_locked", "A validated need cannot change; close it and create another")
    n.title, n.description, n.category = data.title.strip(), data.description.strip(), data.category
    n.target_xof, n.learners_helped = data.target_xof, data.learners_helped
    n.status, n.reviewed_by, n.reviewed_at = NeedStatus.PENDING, None, None
    audit(db, p.id, "need.updated", "daara_need", n.id)
    db.commit()
    return _need_out(db, n.id, p)


@router.post("/needs/{need_id}/withdraw", response_model=NeedOut)
def withdraw_need(need_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    n, d = _own_need(db, need_id, p)
    if n.status not in (NeedStatus.PENDING, NeedStatus.REJECTED, NeedStatus.OPEN):
        raise conflict("bad_status", f"Cannot withdraw a {n.status.value} need")
    if n.pledged_xof > 0:
        raise conflict("has_pledges", "People already promised support: close the need with a report")
    n.status, n.closed_at = NeedStatus.WITHDRAWN, utcnow()
    audit(db, p.id, "need.withdrawn", "daara_need", n.id)
    db.commit()
    return _need_out(db, n.id, p)


@router.post("/needs/{need_id}/close", response_model=NeedOut)
def close_need(need_id: uuid.UUID, data: NeedCloseIn, p: Principal = Depends(current_principal),
               db: Session = Depends(get_db)):
    """The daara says what was done with the support. Donors read it."""
    n, d = _own_need(db, need_id, p)
    if n.status not in (NeedStatus.OPEN, NeedStatus.FUNDED):
        raise conflict("bad_status", f"Cannot close a {n.status.value} need")
    if d.status != DaaraStatus.APPROVED:
        raise forbidden("The daara is not approved")
    n.status, n.report, n.closed_at = NeedStatus.CLOSED, data.report.strip(), utcnow()
    audit(db, p.id, "need.closed", "daara_need", n.id, pledged_xof=n.pledged_xof)
    db.commit()
    return _need_out(db, n.id, p)


# ------------------------------------------------------------------ committee
@router.get("/review/daaras", response_model=list[DaaraOut])
def review_list_daaras(status: DaaraStatus | None = None, p: Principal = Depends(current_principal),
                       db: Session = Depends(get_db)):
    p.require(P.IMPACT_VERIFY)
    q = select(Daara).order_by(Daara.created_at)
    if status is not None:
        q = q.where(Daara.status == status)
    return _daaras_out(db, list(db.scalars(q.limit(500)).all()), p)


@router.put("/review/daaras/{daara_id}", response_model=DaaraOut)
def review_daara(daara_id: uuid.UUID, data: DaaraReviewIn, p: Principal = Depends(current_principal),
                 db: Session = Depends(get_db)):
    """Approve after checking with people (ideally a visit), reject, or suspend (hidden at once)."""
    p.require(P.IMPACT_VERIFY)
    d = db.scalars(select(Daara).where(Daara.id == daara_id).with_for_update()).first()
    if d is None:
        raise not_found("daara")
    if d.rep_user_id == p.id:
        raise forbidden("Another member of the committee reviews a daara you represent")
    new = DaaraStatus(data.status)
    allowed = {
        DaaraStatus.APPROVED: {DaaraStatus.PENDING, DaaraStatus.SUSPENDED},
        DaaraStatus.REJECTED: {DaaraStatus.PENDING},
        DaaraStatus.SUSPENDED: {DaaraStatus.APPROVED},
    }[new]
    if d.status not in allowed:
        raise conflict("bad_status", f"Cannot move a {d.status.value} daara to {new.value}")
    if new != DaaraStatus.APPROVED and not data.note.strip():
        raise DomainError(422, "note_required", "Explain the decision to the representative")
    d.status, d.review_note, d.reviewed_by, d.reviewed_at = new, data.note.strip(), p.id, utcnow()
    if new == DaaraStatus.APPROVED:
        _grant_rep(db, d, p.id)
    else:
        _drop_rep(db, d)
    audit(db, p.id, f"daara.{new.value}", "daara", d.id)
    db.commit()
    return _daaras_out(db, [d], p)[0]


@router.get("/review/needs", response_model=list[NeedOut])
def review_list_needs(status: NeedStatus | None = None, p: Principal = Depends(current_principal),
                      db: Session = Depends(get_db)):
    p.require(P.IMPACT_VERIFY)
    q = select(DaaraNeed, Daara).join(Daara, Daara.id == DaaraNeed.daara_id).order_by(DaaraNeed.created_at)
    if status is not None:
        q = q.where(DaaraNeed.status == status)
    return _needs_out(db, [tuple(r) for r in db.execute(q.limit(500)).all()], p)


@router.put("/review/needs/{need_id}", response_model=NeedOut)
def review_need(need_id: uuid.UUID, data: NeedReviewIn, p: Principal = Depends(current_principal),
                db: Session = Depends(get_db)):
    """Open (validate), reject, or close a need that went wrong (its promises are cancelled)."""
    p.require(P.IMPACT_VERIFY)
    n = db.scalars(select(DaaraNeed).where(DaaraNeed.id == need_id).with_for_update()).first()
    if n is None:
        raise not_found("need")
    d = db.get(Daara, n.daara_id)
    if d.rep_user_id == p.id:
        raise forbidden("Another member of the committee reviews the needs of your daara")
    new = NeedStatus(data.status)
    note = data.note.strip()
    if new == NeedStatus.OPEN:
        if n.status != NeedStatus.PENDING:
            raise conflict("bad_status", f"Cannot open a {n.status.value} need")
        if d.status != DaaraStatus.APPROVED:
            raise conflict("daara_not_approved", "Approve the daara first")
        n.status, n.opened_at = NeedStatus.OPEN, utcnow()
    elif new == NeedStatus.REJECTED:
        if n.status != NeedStatus.PENDING:
            raise conflict("bad_status", f"Cannot reject a {n.status.value} need")
        if not note:
            raise DomainError(422, "note_required", "Explain the decision to the representative")
        n.status = NeedStatus.REJECTED
    else:
        if n.status not in (NeedStatus.OPEN, NeedStatus.FUNDED):
            raise conflict("bad_status", f"Cannot close a {n.status.value} need")
        if not note:
            raise DomainError(422, "note_required", "Explain why the need is closed")
        _cancel_pledges(db, n)
        n.status, n.closed_at = NeedStatus.CLOSED, utcnow()
    n.review_note, n.reviewed_by, n.reviewed_at = note, p.id, utcnow()
    audit(db, p.id, f"need.review_{new.value}", "daara_need", n.id)
    db.commit()
    return _need_out(db, n.id, p)


# ------------------------------------------------------------------ pledges (simulated)
def _pledge_out(db: Session, pl: Pledge, p: Principal) -> PledgeOut:
    return PledgeOut(id=pl.id, amount_xof=pl.amount_xof, status=pl.status, simulated=pl.simulated,
                     need=_need_out(db, pl.need_id, p), created_at=pl.created_at, cancelled_at=pl.cancelled_at)


@router.post("/needs/{need_id}/pledges", response_model=PledgeOut, status_code=201)
def pledge(need_id: uuid.UUID, data: PledgeIn, p: Principal = Depends(current_principal),
           key: str | None = Depends(idempotency_key), db: Session = Depends(get_db)):
    """Promise support (SIMULATED: no money moves). Never above what the need still lacks."""
    if not get_settings().payments_simulated:
        raise DomainError(503, "payments_unavailable", "Real payments are not available yet")

    def work():
        n = db.scalars(select(DaaraNeed).where(DaaraNeed.id == need_id).with_for_update()).first()
        d = db.get(Daara, n.daara_id) if n is not None else None
        if n is None or not _visible_need(n, d, None):
            raise not_found("need")
        if d.rep_user_id == p.id:
            raise conflict("own_daara", "A representative does not pledge to their own daara")
        if n.status != NeedStatus.OPEN:
            raise conflict("need_not_open", "This need does not accept promises")
        remaining = n.target_xof - n.pledged_xof
        if data.amount_xof > remaining:
            raise conflict("above_remaining", f"This need lacks only {remaining} FCFA")
        pl = Pledge(need_id=n.id, donor_user_id=p.id, amount_xof=data.amount_xof, simulated=True)
        db.add(pl)
        n.pledged_xof += data.amount_xof
        if n.pledged_xof >= n.target_xof:
            n.status = NeedStatus.FUNDED
        db.flush()
        audit(db, p.id, "pledge.promised", "pledge", pl.id, need_id=n.id, amount_xof=pl.amount_xof, simulated=True)
        return _pledge_out(db, pl, p)

    return run_idempotent(db, user_id=p.id, key=key, route=f"pledge:{need_id}",
                          body=data.model_dump(mode="json"), fn=work)


@router.get("/my/pledges", response_model=list[PledgeOut])
def my_pledges(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    rows = db.scalars(select(Pledge).where(Pledge.donor_user_id == p.id).order_by(Pledge.created_at.desc())
                      .limit(200)).all()
    return [_pledge_out(db, pl, p) for pl in rows]


def withdraw_pledge(db: Session, pledge_id: uuid.UUID, p: Principal) -> Pledge:
    pl = db.scalars(select(Pledge).where(Pledge.id == pledge_id)).first()
    if pl is None or pl.donor_user_id != p.id:
        raise not_found("pledge")
    n = db.scalars(select(DaaraNeed).where(DaaraNeed.id == pl.need_id).with_for_update()).one()
    db.refresh(pl, with_for_update=True)
    if pl.status != PledgeStatus.PROMISED:
        raise conflict("already_cancelled", "This promise is already cancelled")
    if n.status not in (NeedStatus.OPEN, NeedStatus.FUNDED):
        raise conflict("need_closed", "The need is closed")
    pl.status, pl.cancelled_at = PledgeStatus.CANCELLED, utcnow()
    n.pledged_xof -= pl.amount_xof
    if n.status == NeedStatus.FUNDED and n.pledged_xof < n.target_xof:
        n.status = NeedStatus.OPEN
    audit(db, p.id, "pledge.cancelled", "pledge", pl.id, need_id=n.id)
    return pl


@router.post("/pledges/{pledge_id}/cancel", response_model=PledgeOut)
def cancel_pledge(pledge_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Withdraw a promise while the need is not closed. A funded need opens again."""
    pl = withdraw_pledge(db, pledge_id, p)
    db.commit()
    db.refresh(pl)
    return _pledge_out(db, pl, p)
