"""Nafar Talents (increment 6): competitions, candidates, guardian consent, resumable uploads,
committee tools (rubric, jury, conflicts of interest, results, decisions, publication).

The jurors' side lives in app/api/jury.py. Identity (candidates) never travels on that side.
"""

import secrets
import uuid
from datetime import date

from fastapi import APIRouter, Depends, Header, Request, Response
from fastapi.concurrency import run_in_threadpool
from sqlalchemy import func, select
from sqlalchemy.orm import Session, selectinload

from app.api.deps import Principal, current_principal, current_principal_optional
from app.audit import audit
from app.db import get_db
from app.errors import DomainError, conflict, forbidden, not_found
from app.models import (
    Candidate,
    Competition,
    CompetitionStatus,
    ConflictDeclaration,
    Evaluation,
    GuardianConsent,
    JuryAssignment,
    MediaAsset,
    Role,
    RoleAssignment,
    RubricCriterion,
    ScopeType,
    Submission,
    SubmissionStatus,
    User,
    utcnow,
)
from app.phone import normalize_phone
from app.rbac import P, Target, has_permission
from app.schemas import (
    CandidateIdentityOut,
    CandidateIn,
    CandidateOut,
    CompetitionAdminOut,
    CompetitionIn,
    CompetitionOut,
    ConflictAdminOut,
    ConflictReviewIn,
    ConsentIn,
    CriterionIn,
    DecisionIn,
    DuplicateReviewIn,
    JurorIn,
    JurorOut,
    MySubmissionOut,
    ResultRowOut,
    SubmissionIn,
)
from app.services import jury as jury_service
from app.services import media

router = APIRouter(tags=["talents"])

# Version of the consent text the app shows to parents and guardians. Bump it with the text:
# consents given on an older version stay valid for what they covered, new ones use the new text.
CONSENT_TEXT_VERSION = "2026-12"
ADULT_AGE = 18
MAX_CHILDREN = 12
TUS_VERSION = "1.0.0"
ANON_ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"  # no 0/O, 1/I/L: read aloud in deliberation
ACTIVE = (SubmissionStatus.UPLOADING, SubmissionStatus.PROCESSING, SubmissionStatus.READY,
          SubmissionStatus.DUPLICATE)


def age_on(birth: date, day: date) -> int:
    return day.year - birth.year - ((day.month, day.day) < (birth.month, birth.day))


def _comp_target(comp_id: uuid.UUID) -> Target:
    return Target(competition_id=str(comp_id))


def _load_comp(db: Session, comp_id: uuid.UUID, lock: bool = False) -> Competition:
    q = select(Competition).where(Competition.id == comp_id)
    q = q.with_for_update() if lock else q.options(selectinload(Competition.criteria))
    comp = db.scalars(q).first()
    if comp is None:
        raise not_found("competition")
    return comp


def _committee(p: Principal, comp_id: uuid.UUID | None = None) -> None:
    p.require(P.RUBRIC_CONFIGURE, _comp_target(comp_id) if comp_id else Target())


def _comp_out(comp: Competition) -> CompetitionOut:
    return CompetitionOut.model_validate(comp)


# ------------------------------------------------------------------ competitions (public read)
@router.get("/competitions", response_model=list[CompetitionOut])
def list_competitions(p: Principal | None = Depends(current_principal_optional), db: Session = Depends(get_db)):
    q = select(Competition).options(selectinload(Competition.criteria)).order_by(Competition.closes_at.desc())
    if p is None or not p.can(P.RUBRIC_CONFIGURE):
        q = q.where(Competition.status != CompetitionStatus.DRAFT)
    return [_comp_out(c) for c in db.scalars(q.limit(100)).all()]


@router.get("/competitions/{comp_id}", response_model=CompetitionOut)
def get_competition(comp_id: uuid.UUID, p: Principal | None = Depends(current_principal_optional),
                    db: Session = Depends(get_db)):
    comp = _load_comp(db, comp_id)
    if comp.status == CompetitionStatus.DRAFT and (p is None or not p.can(P.RUBRIC_CONFIGURE)):
        raise not_found("competition")
    return _comp_out(comp)


# ------------------------------------------------------------------ committee: set-up
@router.post("/competitions", response_model=CompetitionOut, status_code=201)
def create_competition(data: CompetitionIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    _committee(p)
    comp = Competition(**data.model_dump(), created_by=p.id)
    db.add(comp)
    db.flush()
    audit(db, p.id, "competition.created", "competition", comp.id, riwaya=data.riwaya.value)
    db.commit()
    return _comp_out(_load_comp(db, comp.id))


@router.put("/competitions/{comp_id}/rubric", response_model=CompetitionOut)
def set_rubric(comp_id: uuid.UUID, data: list[CriterionIn], p: Principal = Depends(current_principal),
               db: Session = Depends(get_db)):
    """The committee's grid. Frozen once judging starts, so every audition is marked on the same grid."""
    _committee(p, comp_id)
    comp = _load_comp(db, comp_id, lock=True)
    if comp.status not in (CompetitionStatus.DRAFT, CompetitionStatus.OPEN):
        raise conflict("rubric_frozen", "The rubric cannot change once judging has started")
    codes = [c.code for c in data]
    if not 1 <= len(data) <= 12 or len(set(codes)) != len(codes):
        raise DomainError(422, "invalid_rubric", "1 to 12 criteria with distinct codes")
    for old in db.scalars(select(RubricCriterion).where(RubricCriterion.competition_id == comp.id)).all():
        db.delete(old)
    db.flush()
    for i, c in enumerate(data):
        db.add(RubricCriterion(competition_id=comp.id, position=i, **c.model_dump()))
    audit(db, p.id, "competition.rubric_set", "competition", comp.id, criteria=codes)
    db.commit()
    db.expire_all()
    return _comp_out(_load_comp(db, comp.id))


@router.post("/competitions/{comp_id}/open", response_model=CompetitionOut)
def open_competition(comp_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    _committee(p, comp_id)
    comp = _load_comp(db, comp_id, lock=True)
    if comp.status != CompetitionStatus.DRAFT:
        raise conflict("bad_status", f"Cannot open a {comp.status.value} competition")
    if not db.scalar(select(func.count()).select_from(RubricCriterion).where(RubricCriterion.competition_id == comp.id)):
        raise conflict("rubric_missing", "Set the rubric before opening applications")
    comp.status = CompetitionStatus.OPEN
    audit(db, p.id, "competition.opened", "competition", comp.id)
    db.commit()
    db.expire_all()
    return _comp_out(_load_comp(db, comp.id))


def _admin_out(db: Session, comp: Competition) -> CompetitionAdminOut:
    by_status = dict(db.execute(select(Submission.status, func.count()).where(
        Submission.competition_id == comp.id).group_by(Submission.status)).all())
    juror_ids = jury_service.competition_jurors(db, comp.id)
    names = dict(db.execute(select(User.id, User.full_name).where(User.id.in_(juror_ids))).all())
    counts = dict(db.execute(select(JuryAssignment.juror_user_id, func.count()).join(Submission).where(
        Submission.competition_id == comp.id, JuryAssignment.recused_at.is_(None))
        .group_by(JuryAssignment.juror_user_id)).all())
    done = dict(db.execute(select(JuryAssignment.juror_user_id, func.count()).join(Submission).join(Evaluation).where(
        Submission.competition_id == comp.id, JuryAssignment.recused_at.is_(None))
        .group_by(JuryAssignment.juror_user_id)).all())
    missing = 0
    if comp.status == CompetitionStatus.JUDGING:
        active = dict(db.execute(select(JuryAssignment.submission_id, func.count()).join(Submission).where(
            Submission.competition_id == comp.id, Submission.status == SubmissionStatus.READY,
            JuryAssignment.recused_at.is_(None)).group_by(JuryAssignment.submission_id)).all())
        ready = db.scalars(select(Submission.id).where(Submission.competition_id == comp.id,
                                                       Submission.status == SubmissionStatus.READY)).all()
        missing = sum(max(0, comp.jurors_per_submission - active.get(s, 0)) for s in ready)
    return CompetitionAdminOut(
        **_comp_out(comp).model_dump(),
        submissions_by_status={k.value: v for k, v in by_status.items()},
        jurors=[JurorOut(user_id=j, full_name=names.get(j, "?"), assigned=counts.get(j, 0), evaluated=done.get(j, 0))
                for j in juror_ids],
        missing_juror_slots=missing)


@router.get("/competitions/{comp_id}/admin", response_model=CompetitionAdminOut)
def competition_admin(comp_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    _committee(p, comp_id)
    return _admin_out(db, _load_comp(db, comp_id))


@router.post("/competitions/{comp_id}/jurors", response_model=CompetitionAdminOut, status_code=201)
def add_juror(comp_id: uuid.UUID, data: JurorIn, p: Principal = Depends(current_principal),
              db: Session = Depends(get_db)):
    """The committee names the jurors of a competition (role juror, scoped to this competition)."""
    _committee(p, comp_id)
    comp = _load_comp(db, comp_id, lock=True)
    if comp.status == CompetitionStatus.PUBLISHED:
        raise conflict("bad_status", "Results are published")
    if data.user_id is not None:
        user = db.get(User, data.user_id)
    else:
        contact = data.contact.strip()
        if "@" in contact:
            user = db.scalar(select(User).where(User.email == contact.lower()))
        else:
            try:
                user = db.scalar(select(User).where(User.phone == normalize_phone(contact)))
            except ValueError:
                user = None
    if user is None:
        raise not_found("user")
    target = _comp_target(comp.id)
    if any(has_permission(list(user.roles), perm, target) for perm in (P.RUBRIC_CONFIGURE, P.PROFILE_PUBLIC_APPROVE)):
        # Committee members see identities (conflict matching): they cannot also judge anonymously.
        raise conflict("committee_cannot_judge", "A committee member cannot be a juror of the same competition")
    exists = db.scalar(select(RoleAssignment.id).where(
        RoleAssignment.user_id == user.id, RoleAssignment.role == Role.JUROR,
        RoleAssignment.scope_type == ScopeType.COMPETITION, RoleAssignment.scope_id == str(comp.id)))
    if exists is None:
        db.add(RoleAssignment(user_id=user.id, role=Role.JUROR, scope_type=ScopeType.COMPETITION,
                              scope_id=str(comp.id), granted_by=p.id))
        db.flush()
        audit(db, p.id, "competition.juror_added", "competition", comp.id, juror=user.id)
        if comp.status == CompetitionStatus.JUDGING:
            jury_service.assign_all(db, comp)  # a new juror takes the slots still missing
    db.commit()
    db.expire_all()
    return _admin_out(db, _load_comp(db, comp.id))


@router.post("/competitions/{comp_id}/start-judging", response_model=CompetitionAdminOut)
def start_judging(comp_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Closes applications and hands every ready audition to its jurors."""
    _committee(p, comp_id)
    comp = _load_comp(db, comp_id, lock=True)
    if comp.status != CompetitionStatus.OPEN:
        raise conflict("bad_status", f"Cannot start judging a {comp.status.value} competition")
    if len(jury_service.competition_jurors(db, comp.id)) < comp.jurors_per_submission:
        raise conflict("not_enough_jurors", f"At least {comp.jurors_per_submission} jurors are needed")
    pending = db.scalar(select(func.count()).select_from(ConflictDeclaration).where(
        ConflictDeclaration.competition_id == comp.id, ConflictDeclaration.reviewed_at.is_(None)))
    if pending:
        # Matching during judging would let a juror see which code disappeared: all before.
        raise conflict("conflicts_pending", f"{pending} conflict declarations are not reviewed yet")
    subs = db.scalars(select(Submission).where(
        Submission.competition_id == comp.id,
        Submission.status.in_((SubmissionStatus.UPLOADING, SubmissionStatus.PROCESSING)))
        .order_by(Submission.id).with_for_update()).all()
    if any(s.status == SubmissionStatus.PROCESSING for s in subs):
        raise conflict("processing_pending", "Some complete uploads are still being prepared: try again shortly")
    for sub in subs:  # never finished uploading
        sub.status, sub.status_reason = SubmissionStatus.REJECTED, "incomplete_at_close"
        if sub.media is not None:
            media.delete_files(sub.media)
    comp.status, comp.judging_started_at = CompetitionStatus.JUDGING, utcnow()
    db.flush()
    missing = jury_service.assign_all(db, comp)
    audit(db, p.id, "competition.judging_started", "competition", comp.id, missing_slots=missing)
    db.commit()
    db.expire_all()
    return _admin_out(db, _load_comp(db, comp.id))


# ------------------------------------------------------------------ committee: conflicts of interest
@router.get("/competitions/{comp_id}/candidates", response_model=list[CandidateIdentityOut])
def competition_candidates(comp_id: uuid.UUID, p: Principal = Depends(current_principal),
                           db: Session = Depends(get_db)):
    """Identities, for the committee only: to match what jurors declared."""
    _committee(p, comp_id)
    rows = db.scalars(select(Candidate).join(Submission).where(
        Submission.competition_id == comp_id, Submission.status != SubmissionStatus.WITHDRAWN)
        .order_by(Candidate.full_name)).unique().all()
    return [CandidateIdentityOut(candidate_id=c.id, full_name=c.full_name, region=c.region,
                                 birth_year=c.birth_date.year) for c in rows]


@router.get("/competitions/{comp_id}/conflicts", response_model=list[ConflictAdminOut])
def list_conflicts(comp_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    _committee(p, comp_id)
    rows = db.execute(select(ConflictDeclaration, User.full_name).join(User, User.id == ConflictDeclaration.juror_user_id)
                      .where(ConflictDeclaration.competition_id == comp_id)
                      .order_by(ConflictDeclaration.created_at)).all()
    return [ConflictAdminOut(id=c.id, person_name=c.person_name, relation=c.relation, created_at=c.created_at,
                             reviewed=c.reviewed_at is not None, juror_user_id=c.juror_user_id, juror_name=name,
                             matched_candidate_id=c.matched_candidate_id, reviewed_at=c.reviewed_at)
            for c, name in rows]


@router.put("/conflicts/{conflict_id}/review", response_model=ConflictAdminOut)
def review_conflict(conflict_id: uuid.UUID, data: ConflictReviewIn, p: Principal = Depends(current_principal),
                    db: Session = Depends(get_db)):
    """Match a declaration to a candidate (or to nobody), before judging: that candidate's auditions
    will never be given to the juror."""
    decl = db.scalars(select(ConflictDeclaration).where(ConflictDeclaration.id == conflict_id).with_for_update()).first()
    if decl is None:
        raise not_found("conflict")
    _committee(p, decl.competition_id)
    if decl.juror_user_id == p.id:
        raise forbidden("Someone else reviews your own declaration")
    comp = _load_comp(db, decl.competition_id, lock=True)
    if comp.status not in (CompetitionStatus.DRAFT, CompetitionStatus.OPEN):
        raise conflict("bad_status", "Conflicts are reviewed before judging starts")
    if data.matched_candidate_id is not None and db.scalar(select(Submission.id).where(
            Submission.competition_id == comp.id, Submission.candidate_id == data.matched_candidate_id).limit(1)) is None:
        raise not_found("candidate")
    decl.matched_candidate_id, decl.reviewed_by, decl.reviewed_at = data.matched_candidate_id, p.id, utcnow()
    audit(db, p.id, "conflict.reviewed", "conflict_declaration", decl.id, matched=data.matched_candidate_id)
    db.commit()
    return next(c for c in list_conflicts(comp.id, p, db) if c.id == decl.id)


# ------------------------------------------------------------------ committee: results and decisions
def _results(db: Session, comp: Competition) -> list[ResultRowOut]:
    subs = db.scalars(select(Submission).where(
        Submission.competition_id == comp.id,
        Submission.status.in_((SubmissionStatus.READY, SubmissionStatus.DUPLICATE)))
        .order_by(Submission.anon_code)).all()
    evals = db.execute(select(JuryAssignment.submission_id, Evaluation).join(Evaluation).join(Submission).where(
        Submission.competition_id == comp.id, JuryAssignment.recused_at.is_(None))).all()
    by_sub: dict[uuid.UUID, list[Evaluation]] = {}
    for sid, ev in evals:
        by_sub.setdefault(sid, []).append(ev)
    out = []
    for s in subs:
        evs = by_sub.get(s.id, [])
        totals = [e.total for e in evs]
        means = {c.code: round(sum(e.scores.get(c.code, 0) for e in evs) / len(evs), 2) for c in comp.criteria} \
            if evs else {}
        out.append(ResultRowOut(
            submission_id=s.id, anon_code=s.anon_code, status=s.status, evaluations=len(evs),
            expected=comp.jurors_per_submission if s.status == SubmissionStatus.READY else 0,
            mean_total=round(sum(totals) / len(totals), 2) if totals else None,
            spread=round(max(totals) - min(totals), 2) if totals else None,
            criteria_means=means, decision=s.decision, decision_note=s.decision_note))
    return out  # ordered by anonymous code: never a ranking


@router.get("/competitions/{comp_id}/results", response_model=list[ResultRowOut])
def results(comp_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Anonymous codes and marks for deliberation; still no identity here."""
    _committee(p, comp_id)
    return _results(db, _load_comp(db, comp_id))


@router.put("/submissions/{submission_id}/decision", response_model=ResultRowOut)
def decide(submission_id: uuid.UUID, data: DecisionIn, p: Principal = Depends(current_principal),
           db: Session = Depends(get_db)):
    """Final qualification by people, once every juror has marked the audition; audited."""
    sub = db.scalars(select(Submission).where(Submission.id == submission_id).with_for_update()).first()
    if sub is None:
        raise not_found("submission")
    p.require(P.QUALIFICATION_DECIDE, _comp_target(sub.competition_id))
    _committee(p, sub.competition_id)
    comp = _load_comp(db, sub.competition_id, lock=True)  # serialised with publication
    if comp.status != CompetitionStatus.JUDGING:
        raise conflict("bad_status", "Decisions are taken while judging, before publication")
    if sub.status != SubmissionStatus.READY:
        raise conflict("not_ready", "Only evaluated auditions can be decided")
    if p.id in jury_service.conflicted(db, sub):
        raise forbidden("Conflict of interest with this candidate")
    row = next(r for r in _results(db, comp) if r.submission_id == sub.id)
    if row.evaluations < comp.jurors_per_submission:
        raise conflict("evaluations_pending", f"{row.evaluations} of {comp.jurors_per_submission} evaluations so far")
    sub.decision, sub.decision_note, sub.decided_by, sub.decided_at = data.decision, data.note, p.id, utcnow()
    audit(db, p.id, "submission.decided", "submission", sub.id, decision=data.decision.value,
          mean_total=row.mean_total)
    db.commit()
    return next(r for r in _results(db, comp) if r.submission_id == sub.id)


@router.post("/competitions/{comp_id}/publish", response_model=CompetitionOut)
def publish(comp_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    _committee(p, comp_id)
    comp = _load_comp(db, comp_id, lock=True)
    if comp.status != CompetitionStatus.JUDGING:
        raise conflict("bad_status", f"Cannot publish a {comp.status.value} competition")
    undecided = db.scalar(select(func.count()).select_from(Submission).where(
        Submission.competition_id == comp.id, Submission.status == SubmissionStatus.READY,
        Submission.decision.is_(None)))
    if undecided:
        raise conflict("decisions_pending", f"{undecided} auditions are not decided yet")
    comp.status, comp.published_at = CompetitionStatus.PUBLISHED, utcnow()
    audit(db, p.id, "competition.published", "competition", comp.id)
    db.commit()
    db.expire_all()
    return _comp_out(_load_comp(db, comp.id))


@router.put("/submissions/{submission_id}/duplicate-review", response_model=ResultRowOut | None)
def review_duplicate(submission_id: uuid.UUID, data: DuplicateReviewIn, p: Principal = Depends(current_principal),
                     db: Session = Depends(get_db)):
    """The committee listens to both and decides: a genuine new audition goes on, a copy is refused."""
    sub = db.scalars(select(Submission).where(Submission.id == submission_id).with_for_update()).first()
    if sub is None:
        raise not_found("submission")
    _committee(p, sub.competition_id)
    comp = _load_comp(db, sub.competition_id, lock=True)
    if sub.status != SubmissionStatus.DUPLICATE or comp.status == CompetitionStatus.PUBLISHED:
        raise conflict("bad_status", "Only a held duplicate of an unpublished competition can be reviewed")
    if data.accept:
        sub.status, sub.status_reason = SubmissionStatus.READY, "duplicate_cleared"
        db.flush()
        if comp.status == CompetitionStatus.JUDGING:
            jury_service.fill(db, comp, sub)
    else:
        sub.status, sub.status_reason = SubmissionStatus.REJECTED, "duplicate_confirmed"
        _erase_media(sub)
    audit(db, p.id, "submission.duplicate_reviewed", "submission", sub.id, accepted=data.accept)
    db.commit()
    return next((r for r in _results(db, _load_comp(db, comp.id)) if r.submission_id == sub.id), None)


# ------------------------------------------------------------------ candidates and consent
def _candidate_out(db: Session, c: Candidate) -> CandidateOut:
    consent = db.scalars(select(GuardianConsent).where(GuardianConsent.candidate_id == c.id,
                                                       GuardianConsent.revoked_at.is_(None))).first()
    return CandidateOut(id=c.id, is_self=c.is_self, full_name=c.full_name, birth_date=c.birth_date, region=c.region,
                        is_minor=age_on(c.birth_date, date.today()) < ADULT_AGE,
                        consent_active=consent is not None, consent_granted_at=consent.granted_at if consent else None)


def _ensure_role(db: Session, p: Principal, role: Role) -> None:
    if not any(a.role == role for a in p.assignments):
        db.add(RoleAssignment(user_id=p.id, role=role, scope_type=ScopeType.PLATFORM))


def _check_consent_version(consent: ConsentIn) -> None:
    if consent.text_version != CONSENT_TEXT_VERSION:
        raise conflict("consent_outdated", f"Please read and accept consent text version {CONSENT_TEXT_VERSION}")


@router.post("/talent/candidates", response_model=CandidateOut, status_code=201)
def create_candidate(data: CandidateIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """An adult applies for themself; a parent or guardian applies for a minor, with consent."""
    age = age_on(data.birth_date, date.today())
    if not 3 <= age <= 120:
        raise DomainError(422, "invalid_birth_date", "Check the date of birth")
    if data.is_self and age < ADULT_AGE:
        raise conflict("guardian_required", "A parent or guardian applies for a minor")
    if not data.is_self and age >= ADULT_AGE:
        raise conflict("adult_applies_alone", "An adult applies with their own account")
    if not data.is_self:
        if data.consent is None:
            raise conflict("consent_required", "Parental consent is required for a minor")
        _check_consent_version(data.consent)
    mine = db.execute(select(Candidate.is_self, func.count()).where(Candidate.manager_user_id == p.id)
                      .group_by(Candidate.is_self)).all()
    counts = {bool(k): n for k, n in mine}
    if data.is_self and counts.get(True):
        raise conflict("already_registered", "You are already registered as a candidate")
    if not data.is_self and counts.get(False, 0) >= MAX_CHILDREN:
        raise conflict("too_many_children", f"At most {MAX_CHILDREN} children per parent account")
    c = Candidate(manager_user_id=p.id, is_self=data.is_self, full_name=data.full_name,
                  birth_date=data.birth_date, region=data.region)
    db.add(c)
    db.flush()
    _ensure_role(db, p, Role.RECITER if data.is_self else Role.GUARDIAN)
    if not data.is_self:
        db.add(GuardianConsent(candidate_id=c.id, guardian_user_id=p.id, text_version=data.consent.text_version))
        audit(db, p.id, "consent.granted", "candidate", c.id, text_version=data.consent.text_version)
    audit(db, p.id, "candidate.created", "candidate", c.id, minor=not data.is_self)
    db.commit()
    return _candidate_out(db, c)


@router.get("/talent/candidates", response_model=list[CandidateOut])
def my_candidates(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    rows = db.scalars(select(Candidate).where(Candidate.manager_user_id == p.id).order_by(Candidate.created_at)).all()
    return [_candidate_out(db, c) for c in rows]


def _own_candidate(db: Session, candidate_id: uuid.UUID, p: Principal) -> Candidate:
    c = db.scalars(select(Candidate).where(Candidate.id == candidate_id).with_for_update()).first()
    if c is None or c.manager_user_id != p.id:
        raise not_found("candidate")
    return c


def _erase_media(sub: Submission) -> None:
    """Files and everything derived from the voice (waveform, fingerprint, duration)."""
    if sub.media is not None:
        media.delete_files(sub.media)
        sub.media.peaks = sub.media.pcm_sha256 = sub.media.duration_s = None


def _withdraw(db: Session, sub: Submission, actor: uuid.UUID, reason: str) -> None:
    """Take an audition out everywhere: files deleted, jury marks and assignments erased."""
    sub.status, sub.status_reason = SubmissionStatus.WITHDRAWN, reason
    _erase_media(sub)
    for a in db.scalars(select(JuryAssignment).where(JuryAssignment.submission_id == sub.id)).all():
        db.delete(a)  # cascades to its evaluation
    audit(db, actor, "submission.withdrawn", "submission", sub.id, reason=reason)


@router.post("/talent/candidates/{candidate_id}/consent", response_model=CandidateOut)
def grant_consent(candidate_id: uuid.UUID, data: ConsentIn, p: Principal = Depends(current_principal),
                  db: Session = Depends(get_db)):
    c = _own_candidate(db, candidate_id, p)
    if c.is_self:
        raise conflict("not_a_minor", "Consent is given by a parent or guardian for a minor")
    _check_consent_version(data)
    if db.scalar(select(GuardianConsent.id).where(GuardianConsent.candidate_id == c.id,
                                                  GuardianConsent.revoked_at.is_(None))) is None:
        db.add(GuardianConsent(candidate_id=c.id, guardian_user_id=p.id, text_version=data.text_version))
        audit(db, p.id, "consent.granted", "candidate", c.id, text_version=data.text_version)
    db.commit()
    return _candidate_out(db, c)


@router.post("/talent/candidates/{candidate_id}/consent/revoke", response_model=CandidateOut)
def revoke_consent(candidate_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Revocable at any time: every audition not yet published is withdrawn and its files deleted."""
    c = _own_candidate(db, candidate_id, p)
    now = utcnow()
    for consent in db.scalars(select(GuardianConsent).where(GuardianConsent.candidate_id == c.id,
                                                            GuardianConsent.revoked_at.is_(None))).all():
        consent.revoked_at = now
    for sub in db.scalars(select(Submission).join(Competition).where(
            Submission.candidate_id == c.id, Submission.status.in_(ACTIVE),
            Competition.status != CompetitionStatus.PUBLISHED).with_for_update(of=Submission)).all():
        _withdraw(db, sub, p.id, "consent_revoked")
    # Published competitions keep their decision, but the child's recordings go too.
    for sub in db.scalars(select(Submission).where(Submission.candidate_id == c.id).with_for_update()).all():
        _erase_media(sub)
    audit(db, p.id, "consent.revoked", "candidate", c.id)
    db.commit()
    return _candidate_out(db, c)


# ------------------------------------------------------------------ submissions
def _new_anon_code(db: Session) -> str:
    for _ in range(20):
        code = "".join(secrets.choice(ANON_ALPHABET) for _ in range(6))
        code = f"{code[:3]}-{code[3:]}"
        if db.scalar(select(Submission.id).where(Submission.anon_code == code)) is None:
            return code
    raise RuntimeError("could not draw an anonymous code")


def _my_submission_out(db: Session, sub: Submission, request: Request) -> MySubmissionOut:
    comp, asset = sub.competition, sub.media
    uploading = sub.status == SubmissionStatus.UPLOADING
    out = MySubmissionOut(
        id=sub.id, competition_id=comp.id, competition_title=comp.title, competition_status=comp.status,
        candidate_id=sub.candidate_id, candidate_name=sub.candidate.full_name, riwaya=sub.riwaya, status=sub.status,
        status_reason=sub.status_reason,
        upload_url=str(request.url_for("tus_head", asset_id=asset.id)) if uploading and asset else None,
        upload_offset=asset.upload_offset if asset else None, upload_length=asset.upload_length if asset else None,
        created_at=sub.created_at)
    if comp.status == CompetitionStatus.PUBLISHED and sub.status == SubmissionStatus.READY:
        evs = db.scalars(select(Evaluation).join(JuryAssignment).where(
            JuryAssignment.submission_id == sub.id, JuryAssignment.recused_at.is_(None))
            .order_by(Evaluation.submitted_at)).all()
        out.decision = sub.decision
        out.mean_total = round(sum(e.total for e in evs) / len(evs), 2) if evs else None
        out.feedback = [e.feedback for e in evs]  # jurors stay anonymous to candidates too
    return out


def _load_my_submission(db: Session, submission_id: uuid.UUID, p: Principal, lock: bool = False) -> Submission:
    q = select(Submission).where(Submission.id == submission_id)
    if lock:
        q = q.with_for_update()
    sub = db.scalars(q).first()
    if sub is None or (sub.submitted_by != p.id and sub.candidate.manager_user_id != p.id):
        raise not_found("submission")
    return sub


@router.post("/competitions/{comp_id}/submissions", response_model=MySubmissionOut, status_code=201)
def create_submission(comp_id: uuid.UUID, data: SubmissionIn, request: Request,
                      p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    comp = _load_comp(db, comp_id)
    if comp.status != CompetitionStatus.OPEN or comp.closes_at <= utcnow():
        raise conflict("applications_closed", "Applications are closed for this competition")
    c = _own_candidate(db, data.candidate_id, p)
    p.require(P.SUBMISSION_CREATE)
    if data.riwaya != comp.riwaya:
        raise conflict("riwaya_mismatch", f"This competition is recited in {comp.riwaya.value} only")
    age = age_on(c.birth_date, comp.closes_at.date())
    if (comp.min_age is not None and age < comp.min_age) or (comp.max_age is not None and age > comp.max_age):
        raise conflict("age_out_of_range", "The candidate's age is outside this competition's range")
    if not c.is_self and db.scalar(select(GuardianConsent.id).where(
            GuardianConsent.candidate_id == c.id, GuardianConsent.revoked_at.is_(None))) is None:
        raise conflict("consent_required", "Parental consent is required for a minor")
    if db.scalar(select(Submission.id).where(
            Submission.competition_id == comp.id, Submission.candidate_id == c.id,
            Submission.status.not_in((SubmissionStatus.WITHDRAWN, SubmissionStatus.REJECTED)))) is not None:
        raise conflict("already_applied", "This candidate already has an audition in this competition")
    sub = Submission(competition_id=comp.id, candidate_id=c.id, submitted_by=p.id, riwaya=data.riwaya,
                     anon_code=_new_anon_code(db))
    db.add(sub)
    db.flush()
    audit(db, p.id, "submission.created", "submission", sub.id, competition=comp.id)
    db.commit()
    return _my_submission_out(db, db.get(Submission, sub.id), request)


@router.get("/talent/submissions", response_model=list[MySubmissionOut])
def my_submissions(request: Request, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    rows = db.scalars(select(Submission).join(Candidate).where(
        (Candidate.manager_user_id == p.id) | (Submission.submitted_by == p.id))
        .order_by(Submission.created_at.desc())).all()
    return [_my_submission_out(db, s, request) for s in rows]


@router.post("/talent/submissions/{submission_id}/withdraw", response_model=MySubmissionOut)
def withdraw(submission_id: uuid.UUID, request: Request, p: Principal = Depends(current_principal),
             db: Session = Depends(get_db)):
    sub = _load_my_submission(db, submission_id, p, lock=True)
    if sub.competition.status == CompetitionStatus.PUBLISHED:
        raise conflict("already_published", "Results are already published")
    if sub.status not in ACTIVE:
        raise conflict("bad_status", f"Cannot withdraw a {sub.status.value} audition")
    _withdraw(db, sub, p.id, "by_candidate")
    db.commit()
    return _my_submission_out(db, sub, request)


# ------------------------------------------------------------------ resumable upload (tus 1.0.0 core + creation)
def _tus_headers(**extra: str) -> dict[str, str]:
    return {"Tus-Resumable": TUS_VERSION, "Cache-Control": "no-store", **extra}


def _require_tus(version: str | None) -> None:
    if version != TUS_VERSION:
        raise DomainError(412, "tus_version", f"Tus-Resumable: {TUS_VERSION} required")


@router.options("/uploads", include_in_schema=False)
def tus_options() -> Response:
    return Response(status_code=204, headers={"Tus-Resumable": TUS_VERSION, "Tus-Version": TUS_VERSION,
                                              "Tus-Extension": "creation", "Tus-Max-Size": str(media.MAX_UPLOAD_BYTES)})


@router.post("/talent/submissions/{submission_id}/upload", status_code=201)
def tus_create(submission_id: uuid.UUID, request: Request, upload_length: int = Header(alias="Upload-Length"),
               tus_resumable: str | None = Header(default=None, alias="Tus-Resumable"),
               p: Principal = Depends(current_principal), db: Session = Depends(get_db)) -> Response:
    """Create (or find again) the upload of an audition. Location is where the pieces go."""
    _require_tus(tus_resumable)
    sub = _load_my_submission(db, submission_id, p, lock=True)
    if sub.status != SubmissionStatus.UPLOADING or sub.competition.status != CompetitionStatus.OPEN:
        raise conflict("not_uploading", "This audition is not waiting for a file")
    if not 1 <= upload_length <= media.MAX_UPLOAD_BYTES:
        raise DomainError(413, "too_large", f"At most {media.MAX_UPLOAD_BYTES} bytes")
    asset = sub.media
    if asset is not None and asset.upload_length != upload_length:  # another file: start again
        media.delete_files(asset)
        db.delete(asset)
        db.flush()
        asset = None
    if asset is None:
        asset = MediaAsset(submission_id=sub.id, upload_length=upload_length)
        db.add(asset)
        db.flush()
        asset.raw_path = media.raw_relpath(asset.id)
    db.commit()
    return Response(status_code=201, headers=_tus_headers(
        Location=str(request.url_for("tus_head", asset_id=asset.id)), **{"Upload-Offset": str(asset.upload_offset)}))


def _load_upload(db: Session, asset_id: uuid.UUID, p: Principal, lock: bool = False) -> MediaAsset:
    q = select(MediaAsset).where(MediaAsset.id == asset_id)
    if lock:
        q = q.with_for_update()
    asset = db.scalars(q).first()
    if asset is None:
        raise not_found("upload")
    sub = asset.submission
    if sub.submitted_by != p.id and sub.candidate.manager_user_id != p.id:
        raise not_found("upload")
    return asset


@router.head("/uploads/{asset_id}", name="tus_head", include_in_schema=False)
def tus_head(asset_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)) -> Response:
    asset = _load_upload(db, asset_id, p)
    return Response(status_code=200, headers=_tus_headers(**{"Upload-Offset": str(asset.upload_offset),
                                                             "Upload-Length": str(asset.upload_length)}))


@router.patch("/uploads/{asset_id}", include_in_schema=False)
async def tus_patch(asset_id: uuid.UUID, request: Request,
                    upload_offset: int = Header(alias="Upload-Offset"),
                    tus_resumable: str | None = Header(default=None, alias="Tus-Resumable"),
                    content_type: str | None = Header(default=None, alias="Content-Type"),
                    p: Principal = Depends(current_principal), db: Session = Depends(get_db)) -> Response:
    """Append one piece at the current offset. A wrong offset gets 409 and the client asks HEAD again."""
    _require_tus(tus_resumable)
    if content_type != "application/offset+octet-stream":
        raise DomainError(415, "bad_content_type", "Content-Type: application/offset+octet-stream")
    await run_in_threadpool(_load_upload, db, asset_id, p)  # strangers get 404 before sending megabytes
    db.rollback()
    body = bytearray()
    async for chunk in request.stream():
        body += chunk
        if len(body) > media.MAX_CHUNK_BYTES:
            raise DomainError(413, "chunk_too_large", f"At most {media.MAX_CHUNK_BYTES} bytes per request")
    # Database and disk work off the event loop.
    return await run_in_threadpool(_tus_append, db, asset_id, p, upload_offset, bytes(body))


def _tus_append(db: Session, asset_id: uuid.UUID, p: Principal, upload_offset: int, body: bytes) -> Response:
    asset = _load_upload(db, asset_id, p, lock=True)
    sub = asset.submission
    if sub.status != SubmissionStatus.UPLOADING or sub.competition.status != CompetitionStatus.OPEN:
        raise conflict("not_uploading", "This audition is not waiting for a file")
    if upload_offset != asset.upload_offset:
        raise DomainError(409, "offset_mismatch", f"Expected offset {asset.upload_offset}")
    if asset.upload_offset + len(body) > asset.upload_length:
        raise DomainError(413, "beyond_length", "More bytes than announced")
    media.append_chunk(asset, body)
    asset.upload_offset += len(body)
    if asset.upload_offset == asset.upload_length:
        asset.completed_at = utcnow()
        sub.status = SubmissionStatus.PROCESSING
        audit(db, p.id, "submission.uploaded", "submission", sub.id, bytes=asset.upload_length)
    db.commit()
    return Response(status_code=204, headers=_tus_headers(**{"Upload-Offset": str(asset.upload_offset)}))
