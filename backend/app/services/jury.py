"""Anonymous jury: who evaluates which audition (increment 6).

Each ready audition goes to `jurors_per_submission` jurors of its competition. A juror is never
given an audition when they manage that candidate (self or child), when the committee matched one
of their conflict declarations to that candidate, or after they recused themselves from it.
Load is balanced: the juror with the fewest active assignments goes first (ties broken at random,
so the order of uploads says nothing about who judges what).
"""

import secrets
import uuid

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.models import (
    Candidate,
    Competition,
    ConflictDeclaration,
    GuardianConsent,
    JuryAssignment,
    Role,
    RoleAssignment,
    ScopeType,
    Submission,
    SubmissionStatus,
)


def competition_jurors(db: Session, competition_id: uuid.UUID) -> list[uuid.UUID]:
    return list(db.scalars(select(RoleAssignment.user_id).where(
        RoleAssignment.role == Role.JUROR, RoleAssignment.scope_type == ScopeType.COMPETITION,
        RoleAssignment.scope_id == str(competition_id)).order_by(RoleAssignment.user_id)).all())


def conflicted(db: Session, sub: Submission) -> set[uuid.UUID]:
    """People too close to this candidate to judge or decide: manager, guardian, matched conflicts."""
    cand: Candidate = sub.candidate
    out = {cand.manager_user_id, sub.submitted_by}
    out |= set(db.scalars(select(GuardianConsent.guardian_user_id).where(
        GuardianConsent.candidate_id == cand.id)).all())
    out |= set(db.scalars(select(ConflictDeclaration.juror_user_id).where(
        ConflictDeclaration.competition_id == sub.competition_id,
        ConflictDeclaration.matched_candidate_id == cand.id)).all())
    return out


def excluded_jurors(db: Session, sub: Submission) -> set[uuid.UUID]:
    """Jurors who must not be given this audition."""
    out = conflicted(db, sub)
    # whoever already had it (including after a recusal) is not given it again
    out |= set(db.scalars(select(JuryAssignment.juror_user_id).where(
        JuryAssignment.submission_id == sub.id)).all())
    return out


def _load(db: Session, competition_id: uuid.UUID) -> dict[uuid.UUID, int]:
    rows = db.execute(select(JuryAssignment.juror_user_id, func.count()).join(Submission).where(
        Submission.competition_id == competition_id, JuryAssignment.recused_at.is_(None))
        .group_by(JuryAssignment.juror_user_id)).all()
    return {r[0]: r[1] for r in rows}


def fill(db: Session, comp: Competition, sub: Submission, jurors: list[uuid.UUID] | None = None,
         load: dict[uuid.UUID, int] | None = None) -> int:
    """Top up the active assignments of one audition; return how many are still missing."""
    jurors = jurors if jurors is not None else competition_jurors(db, comp.id)
    load = load if load is not None else _load(db, comp.id)
    active = db.scalar(select(func.count()).select_from(JuryAssignment).where(
        JuryAssignment.submission_id == sub.id, JuryAssignment.recused_at.is_(None))) or 0
    need = comp.jurors_per_submission - active
    if need <= 0:
        return 0
    excluded = excluded_jurors(db, sub)
    pool = [j for j in jurors if j not in excluded]
    pool.sort(key=lambda j: (load.get(j, 0), secrets.randbelow(1 << 30)))
    for juror in pool[:need]:
        db.add(JuryAssignment(submission_id=sub.id, juror_user_id=juror))
        load[juror] = load.get(juror, 0) + 1
    db.flush()
    return max(0, need - len(pool))


def assign_all(db: Session, comp: Competition) -> int:
    """Assign every ready audition; return the number of missing juror slots (0 when complete)."""
    jurors = competition_jurors(db, comp.id)
    load = _load(db, comp.id)
    subs = db.scalars(select(Submission).where(Submission.competition_id == comp.id,
                                               Submission.status == SubmissionStatus.READY)
                      .order_by(Submission.anon_code)).all()
    return sum(fill(db, comp, s, jurors, load) for s in subs)
