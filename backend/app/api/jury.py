"""The jurors' side of Nafar Talents (increment 6). Anonymous by construction.

Everything a juror can reach is listed here: their assignments (random code, rubric, waveform),
the anonymised audio, their own marks, recusal and conflict declarations. No route here reads a
candidate, a guardian, a user name or a region, and no response model has a field for one.
Exit criterion of the increment: a juror marks 20 auditions without ever receiving an identity.
"""

import uuid

from fastapi import APIRouter, Depends, Request, Response
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.deps import Principal, current_principal
from app.audit import audit
from app.db import get_db
from app.errors import DomainError, conflict, not_found
from app.models import (
    Competition,
    CompetitionStatus,
    ConflictDeclaration,
    Evaluation,
    JuryAssignment,
    Role,
    ScopeType,
    Submission,
    SubmissionStatus,
    utcnow,
)
from app.rbac import P, Target
from app.schemas import (
    ConflictIn,
    ConflictOut,
    CriterionOut,
    EvaluationIn,
    EvaluationOut,
    JuryAssignmentOut,
    RecuseIn,
)
from app.services import jury as jury_service
from app.services import media

router = APIRouter(tags=["jury"])


def _eval_out(e: Evaluation | None) -> EvaluationOut | None:
    return None if e is None else EvaluationOut(scores=e.scores, total=e.total, feedback=e.feedback,
                                                submitted_at=e.submitted_at)


def _out(a: JuryAssignment, comp: Competition, request: Request) -> JuryAssignmentOut:
    sub, asset = a.submission, a.submission.media
    return JuryAssignmentOut(
        id=a.id, anon_code=sub.anon_code, competition_id=comp.id, competition_title=comp.title, riwaya=comp.riwaya,
        criteria=[CriterionOut.model_validate(c) for c in comp.criteria],
        duration_s=round(asset.duration_s, 1) if asset and asset.duration_s else None,
        peaks=list(asset.peaks or []) if asset else [],
        audio_url=str(request.url_for("jury_audio", assignment_id=a.id)), evaluation=_eval_out(a.evaluation))


def _my_assignment(db: Session, assignment_id: uuid.UUID, p: Principal, lock: bool = False) -> JuryAssignment:
    q = select(JuryAssignment).where(JuryAssignment.id == assignment_id)
    if lock:
        q = q.with_for_update()
    a = db.scalars(q).first()
    # Someone else's assignment is "not found": nothing confirms that it exists.
    if a is None or a.juror_user_id != p.id or a.recused_at is not None:
        raise not_found("assignment")
    comp = db.get(Competition, a.submission.competition_id)
    p.require(P.SUBMISSION_EVALUATE, Target(competition_id=str(comp.id)))
    if comp.status != CompetitionStatus.JUDGING or a.submission.status != SubmissionStatus.READY:
        raise not_found("assignment")
    return a


@router.get("/jury/assignments", response_model=list[JuryAssignmentOut])
def my_assignments(request: Request, competition_id: uuid.UUID | None = None,
                   p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Pending first, then marked ones; ordered by anonymous code, never by upload or name."""
    comp_ids = [a.scope_id for a in p.assignments if a.role == Role.JUROR and a.scope_type == ScopeType.COMPETITION]
    if competition_id is not None:
        comp_ids = [c for c in comp_ids if c == str(competition_id)]
    if not comp_ids:
        return []
    comps = {c.id: c for c in db.scalars(select(Competition).where(
        Competition.id.in_([uuid.UUID(c) for c in comp_ids]), Competition.status == CompetitionStatus.JUDGING)).all()}
    rows = db.scalars(select(JuryAssignment).join(Submission).where(
        JuryAssignment.juror_user_id == p.id, JuryAssignment.recused_at.is_(None),
        Submission.competition_id.in_(list(comps)), Submission.status == SubmissionStatus.READY)
        .order_by(Submission.anon_code)).all()
    out = [_out(a, comps[a.submission.competition_id], request) for a in rows]
    return sorted(out, key=lambda x: x.evaluation is not None)


@router.get("/jury/assignments/{assignment_id}", response_model=JuryAssignmentOut)
def one_assignment(assignment_id: uuid.UUID, request: Request, p: Principal = Depends(current_principal),
                   db: Session = Depends(get_db)):
    a = _my_assignment(db, assignment_id, p)
    return _out(a, db.get(Competition, a.submission.competition_id), request)


@router.get("/jury/assignments/{assignment_id}/audio", name="jury_audio", include_in_schema=False)
def audio(assignment_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """The anonymised copy only (audio, no metadata). The raw upload no longer exists."""
    a = _my_assignment(db, assignment_id, p)
    asset = a.submission.media
    if asset is None or not asset.anon_path:
        raise not_found("audio")
    # Plain bytes: no Last-Modified or ETag that could hint at when the candidate sent it.
    return Response(media.abs_path(asset.anon_path).read_bytes(), media_type="audio/mp4",
                    headers={"Cache-Control": "private, no-store",
                             "Content-Disposition": f'inline; filename="{a.submission.anon_code}.m4a"'})


@router.put("/jury/assignments/{assignment_id}/evaluation", response_model=EvaluationOut)
def evaluate(assignment_id: uuid.UUID, data: EvaluationIn, p: Principal = Depends(current_principal),
             db: Session = Depends(get_db)):
    """Independent marks on every criterion of the grid; final once sent (no later edits)."""
    a = _my_assignment(db, assignment_id, p, lock=True)
    if a.evaluation is not None:
        raise conflict("already_evaluated", "Marks are final once sent")
    comp = db.get(Competition, a.submission.competition_id)
    criteria = {c.code: c for c in comp.criteria}
    if set(data.scores) != set(criteria):
        raise DomainError(422, "scores_incomplete", "Mark every criterion of the grid, and only those")
    for code, pts in data.scores.items():
        if not 0 <= pts <= criteria[code].max_points:
            raise DomainError(422, "score_out_of_range", f"{code}: 0 to {criteria[code].max_points}")
    weights = sum(c.weight for c in criteria.values())
    total = round(100 * sum(c.weight * data.scores[c.code] / c.max_points for c in criteria.values()) / weights, 2)
    ev = Evaluation(assignment_id=a.id, scores=data.scores, total=total, feedback=data.feedback.strip())
    db.add(ev)
    audit(db, p.id, "evaluation.submitted", "jury_assignment", a.id)  # the marks stay out of the log
    db.commit()
    return _eval_out(ev)


@router.post("/jury/assignments/{assignment_id}/recuse", status_code=204)
def recuse(assignment_id: uuid.UUID, data: RecuseIn, p: Principal = Depends(current_principal),
           db: Session = Depends(get_db)) -> None:
    """"I recognise this voice" or another conflict: the audition goes to another juror.
    The juror says nothing about whom they recognised."""
    a = _my_assignment(db, assignment_id, p, lock=True)
    if a.evaluation is not None:
        raise conflict("already_evaluated", "Ask the committee: marks were already sent")
    a.recused_at, a.recusal_reason = utcnow(), data.reason
    db.flush()
    comp = db.get(Competition, a.submission.competition_id)
    missing = jury_service.fill(db, comp, a.submission)
    audit(db, p.id, "jury.recused", "jury_assignment", a.id, reason=data.reason, missing_slots=missing)
    db.commit()


def _juror_of(p: Principal, comp_id: uuid.UUID) -> None:
    target = Target(competition_id=str(comp_id))
    if not (p.can(P.SUBMISSION_EVALUATE, target) or p.can(P.COI_DECLARE, target)):
        raise DomainError(403, "forbidden", "Only this competition's jurors declare conflicts here")


@router.post("/competitions/{comp_id}/conflicts", response_model=ConflictOut, status_code=201)
def declare_conflict(comp_id: uuid.UUID, data: ConflictIn, p: Principal = Depends(current_principal),
                     db: Session = Depends(get_db)):
    """Name the people you are close to (family, students, school...). The committee matches them
    against the candidates; you are never told whether someone matched."""
    _juror_of(p, comp_id)
    comp = db.get(Competition, comp_id)
    if comp is None:
        raise not_found("competition")
    if comp.status not in (CompetitionStatus.DRAFT, CompetitionStatus.OPEN):
        # During judging, use "I recognise this voice" on the audition itself.
        raise conflict("judging_started", "Declare conflicts before judging starts")
    d = ConflictDeclaration(competition_id=comp_id, juror_user_id=p.id, person_name=data.person_name.strip(),
                            relation=data.relation.strip())
    db.add(d)
    db.flush()
    audit(db, p.id, "conflict.declared", "conflict_declaration", d.id, competition=comp_id)
    db.commit()
    return ConflictOut(id=d.id, person_name=d.person_name, relation=d.relation, created_at=d.created_at,
                       reviewed=False)


@router.get("/competitions/{comp_id}/my-conflicts", response_model=list[ConflictOut])
def my_conflicts(comp_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    _juror_of(p, comp_id)
    rows = db.scalars(select(ConflictDeclaration).where(ConflictDeclaration.competition_id == comp_id,
                                                        ConflictDeclaration.juror_user_id == p.id)
                      .order_by(ConflictDeclaration.created_at)).all()
    return [ConflictOut(id=d.id, person_name=d.person_name, relation=d.relation, created_at=d.created_at,
                        reviewed=d.reviewed_at is not None) for d in rows]
