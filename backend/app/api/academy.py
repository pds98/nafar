"""Nafar Academy: teachers validated by the committee, courses (one riwaya each), learners managed
by themselves or by a parent, enrollments and memorisation progress validated by the teacher.

Rules
- A course only references verses (surah, first and last verse) checked against verified metadata
  for its riwaya. No Quranic text is generated or stored here; Hafs and Warsh are never mixed.
- Only the teacher validates a step, after listening. The learner says "learning" or "I know it".
- Progress is private (learner, parent or guardian, teacher). No ranking, no leaderboard.
- A teacher sees a learner's name and whether a parent manages the account, never a phone number
  or a date of birth.
- Free: no payment anywhere.
"""

import uuid
from datetime import date

from fastapi import APIRouter, Depends, Query
from sqlalchemy import func, select
from sqlalchemy.orm import Session, selectinload

from app.api.deps import Principal, current_principal, current_principal_optional
from app.audit import audit
from app.db import get_db
from app.errors import DomainError, conflict, forbidden, not_found
from app.models import (
    Course,
    CourseLevel,
    CourseStatus,
    CourseStep,
    Enrollment,
    EnrollmentStatus,
    Learner,
    Riwaya,
    Role,
    RoleAssignment,
    ScopeType,
    StepProgress,
    StepState,
    TeacherProfile,
    TeacherStatus,
    utcnow,
)
from app.rbac import P
from app.schemas import (
    CourseIn,
    CourseOut,
    CourseStepIn,
    CourseStepOut,
    EnrollIn,
    EnrollmentOut,
    LearnerIn,
    LearnerOut,
    ReviewIn,
    StepProgressOut,
    StepStateIn,
    SurahOut,
    TeacherProfileIn,
    TeacherProfileOut,
    TeacherReviewIn,
    TeacherRevisitIn,
    TeacherValidateIn,
    TeachingCourseOut,
    TeachingLearnerOut,
)
from app.services import academy as meta

router = APIRouter(prefix="/academy", tags=["academy"])

# Version of the consent text a parent or guardian accepts before enrolling a child. Bump it with the text.
CONSENT_TEXT_VERSION = "2026-12-academy"
ADULT_AGE = 18
MIN_AGE = 4
MAX_CHILDREN = 12
MAX_STEPS = 200


def age_on(birth: date, day: date) -> int:
    return day.year - birth.year - ((day.month, day.day) < (birth.month, birth.day))


# ------------------------------------------------------------------ metadata
@router.get("/surahs", response_model=list[SurahOut])
def list_surahs(riwaya: Riwaya = Query(...)):
    """Surah names and verse counts in the riwaya's own counting (source: quran-meta, MIT)."""
    return [SurahOut(number=s.number, name_ar=s.name_ar, name_translit=s.name_translit, ayahs=s.ayahs[riwaya])
            for s in meta.surahs()]


# ------------------------------------------------------------------ helpers
def _active_counts(db: Session, course_ids: list[uuid.UUID]) -> dict[uuid.UUID, int]:
    if not course_ids:
        return {}
    return dict(db.execute(select(Enrollment.course_id, func.count()).where(
        Enrollment.course_id.in_(course_ids), Enrollment.status == EnrollmentStatus.ACTIVE)
        .group_by(Enrollment.course_id)).all())


def _courses_out(db: Session, courses: list[Course]) -> list[CourseOut]:
    ids = [c.id for c in courses]
    counts = _active_counts(db, ids)
    names = dict(db.execute(select(TeacherProfile.user_id, TeacherProfile.display_name).where(
        TeacherProfile.user_id.in_({c.teacher_user_id for c in courses}))).all()) if courses else {}
    return [CourseOut(
        id=c.id, teacher_user_id=c.teacher_user_id, teacher_name=names.get(c.teacher_user_id, ""), title=c.title,
        description=c.description, riwaya=c.riwaya, level=c.level, language=c.language, mode=c.mode,
        min_age=c.min_age, max_age=c.max_age, max_learners=c.max_learners,
        seats_left=max(0, c.max_learners - counts.get(c.id, 0)), status=c.status,
        steps=[CourseStepOut.model_validate(s) for s in c.steps], published_at=c.published_at) for c in courses]


def _course_out(db: Session, course: Course) -> CourseOut:
    return _courses_out(db, [course])[0]


def _load_course(db: Session, course_id: uuid.UUID, lock: bool = False) -> Course:
    q = select(Course).where(Course.id == course_id)
    q = q.with_for_update() if lock else q.options(selectinload(Course.steps))
    course = db.scalars(q).first()
    if course is None:
        raise not_found("course")
    return course


def _is_public(db: Session, course: Course) -> bool:
    if course.status != CourseStatus.PUBLISHED:
        return False
    return db.scalar(select(TeacherProfile.status).where(
        TeacherProfile.user_id == course.teacher_user_id)) == TeacherStatus.APPROVED


def _approved_teacher(db: Session, p: Principal) -> TeacherProfile:
    p.require(P.COURSE_MANAGE)
    prof = db.get(TeacherProfile, p.id)
    if prof is None or prof.status != TeacherStatus.APPROVED:
        raise forbidden("Your teacher profile must be approved by the committee")
    return prof


def _own_course(db: Session, course_id: uuid.UUID, p: Principal, lock: bool = False) -> Course:
    _approved_teacher(db, p)
    course = _load_course(db, course_id, lock=lock)
    if course.teacher_user_id != p.id:
        raise not_found("course")
    return course


def _learner_out(lr: Learner) -> LearnerOut:
    return LearnerOut(id=lr.id, is_self=lr.is_self, full_name=lr.full_name, birth_date=lr.birth_date,
                      is_minor=age_on(lr.birth_date, date.today()) < ADULT_AGE)


def _progress_out(course: Course, rows: list[StepProgress]) -> list[StepProgressOut]:
    by_step = {r.step_id: r for r in rows}
    now = utcnow()
    out = []
    for step in course.steps:
        r = by_step.get(step.id)
        if r is None:
            out.append(StepProgressOut(step_id=step.id, state=None))
            continue
        due = (r.state == StepState.VALIDATED and r.next_review_at is not None
               and r.next_review_at - meta.REVIEW_EARLY <= now)
        out.append(StepProgressOut(step_id=step.id, state=r.state, teacher_note=r.teacher_note,
                                   validated_at=r.validated_at, next_review_at=r.next_review_at, review_due=due))
    return out


# ------------------------------------------------------------------ teacher profile
@router.get("/teacher-profile", response_model=TeacherProfileOut)
def my_teacher_profile(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    prof = db.get(TeacherProfile, p.id)
    if prof is None:
        raise not_found("teacher_profile")
    return prof


@router.put("/teacher-profile", response_model=TeacherProfileOut)
def apply_as_teacher(data: TeacherProfileIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Apply, or update the profile. Changing the riwayat or the ijaza sends it back to the committee."""
    prof = db.scalars(select(TeacherProfile).where(TeacherProfile.user_id == p.id).with_for_update()).first()
    riwayat = sorted({r.value for r in data.riwayat})
    languages = sorted(set(data.languages))
    if prof is None:
        prof = TeacherProfile(user_id=p.id, display_name=data.display_name, bio=data.bio, riwayat=riwayat,
                              ijaza=data.ijaza, languages=languages, status=TeacherStatus.PENDING)
        db.add(prof)
        db.flush()
        audit(db, p.id, "teacher.applied", "teacher_profile", p.id, riwayat=riwayat)
    else:
        if prof.status == TeacherStatus.SUSPENDED:
            raise conflict("teacher_suspended", "A suspended profile can only be reopened by the committee")
        needs_review = prof.riwayat != riwayat or prof.ijaza != data.ijaza
        if prof.status == TeacherStatus.APPROVED and riwayat != prof.riwayat:
            taught = set(db.scalars(select(Course.riwaya).where(
                Course.teacher_user_id == p.id, Course.status == CourseStatus.PUBLISHED)).all())
            if any(r.value not in riwayat for r in taught):
                raise conflict("riwaya_in_use", "Archive the courses of a riwaya before removing it")
        prof.display_name, prof.bio, prof.languages = data.display_name, data.bio, languages
        prof.riwayat, prof.ijaza = riwayat, data.ijaza
        if needs_review or prof.status == TeacherStatus.REJECTED:
            if prof.status == TeacherStatus.APPROVED:
                _drop_teacher_role(db, p.id)
            prof.status, prof.reviewed_at, prof.reviewed_by = TeacherStatus.PENDING, None, None
            audit(db, p.id, "teacher.resubmitted", "teacher_profile", p.id, riwayat=riwayat)
    db.commit()
    return prof


def _drop_teacher_role(db: Session, user_id: uuid.UUID) -> None:
    for a in db.scalars(select(RoleAssignment).where(
            RoleAssignment.user_id == user_id, RoleAssignment.role == Role.TEACHER,
            RoleAssignment.scope_type == ScopeType.PLATFORM)).all():
        db.delete(a)


# ------------------------------------------------------------------ committee: teachers
@router.get("/teachers", response_model=list[TeacherProfileOut])
def list_teachers(status: TeacherStatus | None = None, p: Principal = Depends(current_principal),
                  db: Session = Depends(get_db)):
    p.require(P.TEACHER_APPROVE)
    q = select(TeacherProfile).order_by(TeacherProfile.created_at)
    if status is not None:
        q = q.where(TeacherProfile.status == status)
    return db.scalars(q.limit(500)).all()


@router.put("/teachers/{user_id}/review", response_model=TeacherProfileOut)
def review_teacher(user_id: uuid.UUID, data: TeacherReviewIn, p: Principal = Depends(current_principal),
                   db: Session = Depends(get_db)):
    """Approve after checking the ijaza with people, reject, or suspend (courses hidden at once)."""
    p.require(P.TEACHER_APPROVE)
    if user_id == p.id:
        raise forbidden("Another member of the committee reviews your own profile")
    prof = db.scalars(select(TeacherProfile).where(TeacherProfile.user_id == user_id).with_for_update()).first()
    if prof is None:
        raise not_found("teacher_profile")
    new = TeacherStatus(data.status)
    allowed = {
        TeacherStatus.APPROVED: {TeacherStatus.PENDING, TeacherStatus.SUSPENDED},
        TeacherStatus.REJECTED: {TeacherStatus.PENDING},
        TeacherStatus.SUSPENDED: {TeacherStatus.APPROVED},
    }[new]
    if prof.status not in allowed:
        raise conflict("bad_status", f"Cannot move a {prof.status.value} profile to {new.value}")
    if new != TeacherStatus.APPROVED and not data.note.strip():
        raise DomainError(422, "note_required", "Explain the decision to the teacher")
    prof.status, prof.review_note, prof.reviewed_by, prof.reviewed_at = new, data.note.strip(), p.id, utcnow()
    if new == TeacherStatus.APPROVED:
        exists = db.scalar(select(RoleAssignment.id).where(
            RoleAssignment.user_id == user_id, RoleAssignment.role == Role.TEACHER,
            RoleAssignment.scope_type == ScopeType.PLATFORM))
        if exists is None:
            db.add(RoleAssignment(user_id=user_id, role=Role.TEACHER, scope_type=ScopeType.PLATFORM, granted_by=p.id))
    else:
        _drop_teacher_role(db, user_id)
    audit(db, p.id, f"teacher.{new.value}", "teacher_profile", user_id)
    db.commit()
    return prof


# ------------------------------------------------------------------ courses (public read)
@router.get("/courses", response_model=list[CourseOut])
def list_courses(riwaya: Riwaya | None = None, level: CourseLevel | None = None, language: str | None = None,
                 include_all: bool = Query(False, alias="all"), p: Principal | None = Depends(current_principal_optional),
                 db: Session = Depends(get_db)):
    """Published courses of approved teachers. `all=true`: every course, for the committee."""
    q = select(Course).options(selectinload(Course.steps)).order_by(Course.published_at.desc().nulls_last(),
                                                                    Course.created_at.desc())
    if include_all:
        if p is None:
            raise DomainError(401, "not_authenticated", "Authentication required")
        p.require(P.TEACHER_APPROVE)
    else:
        q = q.join(TeacherProfile, TeacherProfile.user_id == Course.teacher_user_id).where(
            Course.status == CourseStatus.PUBLISHED, TeacherProfile.status == TeacherStatus.APPROVED)
    if riwaya is not None:
        q = q.where(Course.riwaya == riwaya)
    if level is not None:
        q = q.where(Course.level == level)
    if language is not None:
        q = q.where(Course.language == language)
    return _courses_out(db, list(db.scalars(q.limit(200)).all()))


@router.get("/courses/{course_id}", response_model=CourseOut)
def get_course(course_id: uuid.UUID, p: Principal | None = Depends(current_principal_optional),
               db: Session = Depends(get_db)):
    course = _load_course(db, course_id)
    if not _is_public(db, course):
        if p is None or (course.teacher_user_id != p.id and not p.can(P.TEACHER_APPROVE)):
            raise not_found("course")
    return _course_out(db, course)


# ------------------------------------------------------------------ teacher: courses
@router.post("/courses", response_model=CourseOut, status_code=201)
def create_course(data: CourseIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    prof = _approved_teacher(db, p)
    if data.riwaya.value not in prof.riwayat:
        raise forbidden(f"Your profile is not approved to teach {data.riwaya.value}")
    course = Course(teacher_user_id=p.id, **data.model_dump())
    db.add(course)
    db.flush()
    audit(db, p.id, "course.created", "course", course.id, riwaya=data.riwaya.value)
    db.commit()
    return _course_out(db, _load_course(db, course.id))


@router.put("/courses/{course_id}", response_model=CourseOut)
def update_course(course_id: uuid.UUID, data: CourseIn, p: Principal = Depends(current_principal),
                  db: Session = Depends(get_db)):
    course = _own_course(db, course_id, p, lock=True)
    prof = db.get(TeacherProfile, p.id)
    if course.status == CourseStatus.ARCHIVED:
        raise conflict("course_archived", "An archived course cannot change")
    if data.riwaya != course.riwaya:
        if course.status != CourseStatus.DRAFT:
            raise conflict("riwaya_locked", "The riwaya of a published course cannot change")
        if data.riwaya.value not in prof.riwayat:
            raise forbidden(f"Your profile is not approved to teach {data.riwaya.value}")
        for s in db.scalars(select(CourseStep).where(CourseStep.course_id == course.id)).all():
            if meta.check_step(s.surah, s.ayah_from, s.ayah_to, data.riwaya):
                raise conflict("steps_invalid_for_riwaya",
                               f"Step {s.position + 1} does not exist in {data.riwaya.value} counting")
    if course.status == CourseStatus.PUBLISHED:
        active = _active_counts(db, [course.id]).get(course.id, 0)
        if data.max_learners < active:
            raise conflict("below_enrolled", f"{active} learners are already enrolled")
    for k, v in data.model_dump().items():
        setattr(course, k, v)
    audit(db, p.id, "course.updated", "course", course.id)
    db.commit()
    db.expire_all()
    return _course_out(db, _load_course(db, course.id))


@router.put("/courses/{course_id}/steps", response_model=CourseOut)
def set_steps(course_id: uuid.UUID, data: list[CourseStepIn], p: Principal = Depends(current_principal),
              db: Session = Depends(get_db)):
    """The memorisation plan, in order. Frozen once published, so progress always points at the same verses."""
    course = _own_course(db, course_id, p, lock=True)
    if course.status != CourseStatus.DRAFT:
        raise conflict("steps_frozen", "Steps cannot change once the course is published")
    if not 1 <= len(data) <= MAX_STEPS:
        raise DomainError(422, "invalid_steps", f"1 to {MAX_STEPS} steps")
    for i, s in enumerate(data):
        reason = meta.check_step(s.surah, s.ayah_from, s.ayah_to, course.riwaya)
        if reason:
            raise DomainError(422, "invalid_step", f"Step {i + 1}: {reason}")
    for old in db.scalars(select(CourseStep).where(CourseStep.course_id == course.id)).all():
        db.delete(old)
    db.flush()
    for i, s in enumerate(data):
        db.add(CourseStep(course_id=course.id, position=i, **s.model_dump()))
    audit(db, p.id, "course.steps_set", "course", course.id, steps=len(data))
    db.commit()
    db.expire_all()
    return _course_out(db, _load_course(db, course.id))


@router.post("/courses/{course_id}/publish", response_model=CourseOut)
def publish_course(course_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    course = _own_course(db, course_id, p, lock=True)
    if course.status != CourseStatus.DRAFT:
        raise conflict("bad_status", f"Cannot publish a {course.status.value} course")
    if not db.scalar(select(func.count()).select_from(CourseStep).where(CourseStep.course_id == course.id)):
        raise conflict("steps_missing", "Add the memorisation steps before publishing")
    course.status, course.published_at = CourseStatus.PUBLISHED, utcnow()
    audit(db, p.id, "course.published", "course", course.id)
    db.commit()
    db.expire_all()
    return _course_out(db, _load_course(db, course.id))


@router.post("/courses/{course_id}/archive", response_model=CourseOut)
def archive_course(course_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """No new enrollments. Enrolled learners keep their progress and can still be validated."""
    course = _own_course(db, course_id, p, lock=True)
    if course.status != CourseStatus.PUBLISHED:
        raise conflict("bad_status", f"Cannot archive a {course.status.value} course")
    course.status = CourseStatus.ARCHIVED
    audit(db, p.id, "course.archived", "course", course.id)
    db.commit()
    db.expire_all()
    return _course_out(db, _load_course(db, course.id))


@router.get("/teaching/courses", response_model=list[CourseOut])
def my_courses(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    p.require(P.COURSE_MANAGE)
    rows = db.scalars(select(Course).options(selectinload(Course.steps)).where(Course.teacher_user_id == p.id)
                      .order_by(Course.created_at.desc())).all()
    return _courses_out(db, list(rows))


@router.get("/teaching/courses/{course_id}", response_model=TeachingCourseOut)
def teaching_course(course_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """The teacher's class: learners in alphabetical order (never sorted by progress)."""
    course = _own_course(db, course_id, p)
    rows = db.execute(select(Enrollment, Learner).join(Learner, Learner.id == Enrollment.learner_id).options(
        selectinload(Enrollment.progress)).where(Enrollment.course_id == course.id,
                                                 Enrollment.status == EnrollmentStatus.ACTIVE)
        .order_by(func.lower(Learner.full_name))).all()
    today = date.today()
    return TeachingCourseOut(course=_course_out(db, course), learners=[TeachingLearnerOut(
        enrollment_id=e.id, learner_name=lr.full_name, is_minor=age_on(lr.birth_date, today) < ADULT_AGE,
        progress=_progress_out(course, e.progress), enrolled_at=e.created_at) for e, lr in rows])


def _teacher_progress(db: Session, enrollment_id: uuid.UUID, step_id: uuid.UUID,
                      p: Principal) -> tuple[Enrollment, StepProgress | None]:
    _approved_teacher(db, p)
    e = db.scalars(select(Enrollment).where(Enrollment.id == enrollment_id).with_for_update()).first()
    if e is None or e.status != EnrollmentStatus.ACTIVE:
        raise not_found("enrollment")
    course = _load_course(db, e.course_id)
    if course.teacher_user_id != p.id:
        raise not_found("enrollment")
    if not any(s.id == step_id for s in course.steps):
        raise not_found("step")
    row = db.scalars(select(StepProgress).where(StepProgress.enrollment_id == e.id,
                                                StepProgress.step_id == step_id).with_for_update()).first()
    return e, row


@router.post("/teaching/enrollments/{enrollment_id}/steps/{step_id}/validate", response_model=StepProgressOut)
def validate_step(enrollment_id: uuid.UUID, step_id: uuid.UUID, data: TeacherValidateIn,
                  p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """The teacher listened to the learner (in class or by call) and validates the step."""
    e, row = _teacher_progress(db, enrollment_id, step_id, p)
    now = utcnow()
    if row is None:
        row = StepProgress(enrollment_id=e.id, step_id=step_id, state=StepState.VALIDATED)
        db.add(row)
    row.state, row.validated_by, row.validated_at, row.updated_at = StepState.VALIDATED, p.id, now, now
    row.teacher_note = data.note.strip()
    row.review_level, row.last_reviewed_at, row.next_review_at = 0, None, meta.next_review(0, now)
    audit(db, p.id, "academy.step_validated", "enrollment", e.id, step_id=step_id)
    db.commit()
    return _one_progress(db, e.id, step_id)


@router.post("/teaching/enrollments/{enrollment_id}/steps/{step_id}/revisit", response_model=StepProgressOut)
def revisit_step(enrollment_id: uuid.UUID, step_id: uuid.UUID, data: TeacherRevisitIn,
                 p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Back to "learning", with a kind word on what to work on."""
    e, row = _teacher_progress(db, enrollment_id, step_id, p)
    if row is None:
        row = StepProgress(enrollment_id=e.id, step_id=step_id, state=StepState.LEARNING)
        db.add(row)
    row.state, row.updated_at, row.teacher_note = StepState.LEARNING, utcnow(), data.note.strip()
    row.validated_by = row.validated_at = row.last_reviewed_at = row.next_review_at = None
    row.review_level = 0
    audit(db, p.id, "academy.step_revisit", "enrollment", e.id, step_id=step_id)
    db.commit()
    return _one_progress(db, e.id, step_id)


def _one_progress(db: Session, enrollment_id: uuid.UUID, step_id: uuid.UUID) -> StepProgressOut:
    db.expire_all()
    e = db.get(Enrollment, enrollment_id)
    course = _load_course(db, e.course_id)
    return next(o for o in _progress_out(course, e.progress) if o.step_id == step_id)


# ------------------------------------------------------------------ learners
@router.post("/learners", response_model=LearnerOut, status_code=201)
def create_learner(data: LearnerIn, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """An adult learns for themself; a parent or guardian adds each child."""
    age = age_on(data.birth_date, date.today())
    if not MIN_AGE <= age <= 120:
        raise DomainError(422, "invalid_birth_date", "Check the date of birth")
    if data.is_self and age < ADULT_AGE:
        raise conflict("guardian_required", "A parent or guardian enrolls a minor")
    if not data.is_self and age >= ADULT_AGE:
        raise conflict("adult_learns_alone", "An adult enrolls with their own account")
    mine = dict(db.execute(select(Learner.is_self, func.count()).where(Learner.manager_user_id == p.id)
                           .group_by(Learner.is_self)).all())
    if data.is_self and mine.get(True):
        raise conflict("already_registered", "You are already registered as a learner")
    if not data.is_self and mine.get(False, 0) >= MAX_CHILDREN:
        raise conflict("too_many_children", f"At most {MAX_CHILDREN} children per parent account")
    lr = Learner(manager_user_id=p.id, is_self=data.is_self, full_name=data.full_name.strip(),
                 birth_date=data.birth_date)
    db.add(lr)
    db.flush()
    audit(db, p.id, "learner.created", "learner", lr.id, minor=not data.is_self)
    db.commit()
    return _learner_out(lr)


@router.get("/learners", response_model=list[LearnerOut])
def my_learners(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    rows = db.scalars(select(Learner).where(Learner.manager_user_id == p.id).order_by(Learner.created_at)).all()
    return [_learner_out(lr) for lr in rows]


@router.delete("/learners/{learner_id}", status_code=204)
def delete_learner(learner_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Erase a learner with their enrollments and progress (right to erasure, consent withdrawn)."""
    lr = db.scalars(select(Learner).where(Learner.id == learner_id).with_for_update()).first()
    if lr is None or lr.manager_user_id != p.id:
        raise not_found("learner")
    db.delete(lr)
    audit(db, p.id, "learner.erased", "learner", learner_id)
    db.commit()


@router.post("/courses/{course_id}/enroll", response_model=EnrollmentOut, status_code=201)
def enroll(course_id: uuid.UUID, data: EnrollIn, p: Principal = Depends(current_principal),
           db: Session = Depends(get_db)):
    course = _load_course(db, course_id, lock=True)  # serialises enrollments: seats never overshoot
    if not _is_public(db, course):
        raise not_found("course")
    lr = db.get(Learner, data.learner_id)
    if lr is None or lr.manager_user_id != p.id:
        raise not_found("learner")
    if course.teacher_user_id == p.id:
        raise conflict("own_course", "A teacher does not enroll in their own course")
    age = age_on(lr.birth_date, date.today())
    if (course.min_age is not None and age < course.min_age) or (course.max_age is not None and age > course.max_age):
        raise conflict("age_out_of_range", "This course is for another age group")
    consent_version = None
    if age < ADULT_AGE:
        if lr.is_self:
            raise conflict("guardian_required", "A parent or guardian enrolls a minor")
        if data.consent is None:
            raise conflict("consent_required", "Parental consent is required for a minor")
        if data.consent.text_version != CONSENT_TEXT_VERSION:
            raise conflict("consent_outdated", f"Please read and accept consent text version {CONSENT_TEXT_VERSION}")
        consent_version = data.consent.text_version
    if db.scalar(select(Enrollment.id).where(Enrollment.course_id == course.id, Enrollment.learner_id == lr.id,
                                             Enrollment.status == EnrollmentStatus.ACTIVE)):
        raise conflict("already_enrolled", "Already enrolled in this course")
    if _active_counts(db, [course.id]).get(course.id, 0) >= course.max_learners:
        raise conflict("course_full", "No seat left in this course")
    e = Enrollment(course_id=course.id, learner_id=lr.id, consent_text_version=consent_version,
                   consent_by=p.id if consent_version else None)
    db.add(e)
    db.flush()
    if consent_version:
        audit(db, p.id, "consent.granted", "enrollment", e.id, text_version=consent_version)
    audit(db, p.id, "enrollment.created", "enrollment", e.id, course_id=course.id, minor=consent_version is not None)
    db.commit()
    return _enrollment_out(db, e.id)


def _enrollment_out(db: Session, enrollment_id: uuid.UUID) -> EnrollmentOut:
    e = db.scalars(select(Enrollment).options(selectinload(Enrollment.progress))
                   .where(Enrollment.id == enrollment_id)).one()
    course = _load_course(db, e.course_id)
    return EnrollmentOut(id=e.id, status=e.status, course=_course_out(db, course),
                         learner=_learner_out(db.get(Learner, e.learner_id)),
                         progress=_progress_out(course, e.progress), created_at=e.created_at)


@router.get("/enrollments", response_model=list[EnrollmentOut])
def my_enrollments(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Active enrollments of the account holder and of the children they manage."""
    ids = db.scalars(select(Enrollment.id).join(Learner, Learner.id == Enrollment.learner_id).where(
        Learner.manager_user_id == p.id, Enrollment.status == EnrollmentStatus.ACTIVE)
        .order_by(Enrollment.created_at)).all()
    return [_enrollment_out(db, i) for i in ids]


def _own_enrollment(db: Session, enrollment_id: uuid.UUID, p: Principal) -> Enrollment:
    e = db.scalars(select(Enrollment).where(Enrollment.id == enrollment_id).with_for_update()).first()
    if e is None or e.status != EnrollmentStatus.ACTIVE:
        raise not_found("enrollment")
    if db.scalar(select(Learner.manager_user_id).where(Learner.id == e.learner_id)) != p.id:
        raise not_found("enrollment")
    return e


def _step_of(db: Session, e: Enrollment, step_id: uuid.UUID) -> None:
    if db.scalar(select(CourseStep.id).where(CourseStep.id == step_id, CourseStep.course_id == e.course_id)) is None:
        raise not_found("step")


@router.post("/enrollments/{enrollment_id}/withdraw", response_model=EnrollmentOut)
def withdraw(enrollment_id: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    e = _own_enrollment(db, enrollment_id, p)
    e.status, e.ended_at = EnrollmentStatus.WITHDRAWN, utcnow()
    audit(db, p.id, "enrollment.withdrawn", "enrollment", e.id)
    db.commit()
    return _enrollment_out(db, e.id)


@router.put("/enrollments/{enrollment_id}/steps/{step_id}", response_model=StepProgressOut)
def set_step_state(enrollment_id: uuid.UUID, step_id: uuid.UUID, data: StepStateIn,
                   p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """The learner (or their parent) says "I'm learning it" or "I know it". Only the teacher validates."""
    e = _own_enrollment(db, enrollment_id, p)
    _step_of(db, e, step_id)
    row = db.scalars(select(StepProgress).where(StepProgress.enrollment_id == e.id,
                                                StepProgress.step_id == step_id).with_for_update()).first()
    if row is not None and row.state == StepState.VALIDATED:
        raise conflict("already_validated", "The teacher already validated this step")
    if row is None:
        row = StepProgress(enrollment_id=e.id, step_id=step_id, state=StepState(data.state))
        db.add(row)
    row.state, row.updated_at = StepState(data.state), utcnow()
    db.commit()
    return _one_progress(db, e.id, step_id)


@router.post("/enrollments/{enrollment_id}/steps/{step_id}/review", response_model=StepProgressOut)
def review_step(enrollment_id: uuid.UUID, step_id: uuid.UUID, data: ReviewIn,
                p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """Spaced review of a validated step: "good" spaces the next review out, "hard" brings it back to tomorrow."""
    e = _own_enrollment(db, enrollment_id, p)
    _step_of(db, e, step_id)
    row = db.scalars(select(StepProgress).where(StepProgress.enrollment_id == e.id,
                                                StepProgress.step_id == step_id).with_for_update()).first()
    if row is None or row.state != StepState.VALIDATED:
        raise conflict("not_validated", "Only validated steps are reviewed")
    now = utcnow()
    if row.next_review_at is not None and row.next_review_at - meta.REVIEW_EARLY > now:
        raise conflict("review_not_due", "This review is not due yet")
    if data.result == "good":
        row.review_level = min(row.review_level + 1, len(meta.REVIEW_DAYS) - 1)
    else:
        row.review_level = 0
    row.last_reviewed_at, row.next_review_at = now, meta.next_review(row.review_level, now)
    db.commit()
    return _one_progress(db, e.id, step_id)
