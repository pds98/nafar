"""Nafar Academy: validated teachers, single-riwaya courses, parental consent, teacher-validated progress."""

from datetime import date, timedelta

from sqlalchemy import update

from app.api.academy import CONSENT_TEXT_VERSION
from app.db import SessionLocal
from app.models import AuditLog, Role, StepProgress
from app.services import academy as meta
from tests.conftest import make_user

ADULT = (date.today() - timedelta(days=365 * 30)).isoformat()
CHILD = (date.today() - timedelta(days=365 * 10)).isoformat()
CONSENT = {"accepted": True, "text_version": CONSENT_TEXT_VERSION}
PROFILE = {"display_name": "Oustaz Fictif", "bio": "Enseignant fictif (données de démonstration)",
           "riwayat": ["hafs"], "ijaza": "Ijaza fictive, à vérifier", "languages": ["fr", "wo"]}
COURSE = {"title": "Juz 'Amma pour débutants", "riwaya": "hafs", "level": "beginner", "language": "fr",
          "mode": "Daara fictive, Thiès", "max_learners": 2}
STEPS = [{"surah": 1, "ayah_from": 1, "ayah_to": 7}, {"surah": 114, "ayah_from": 1, "ayah_to": 6},
         {"surah": 78, "ayah_from": 1, "ayah_to": 20}]


def approved_teacher(client, committee, profile=PROFILE):
    t = make_user(None, name="Teacher")
    assert client.put("/academy/teacher-profile", json=profile, headers=t.h).status_code == 200
    r = client.put(f"/academy/teachers/{t.id}/review", json={"status": "approved"}, headers=committee.h)
    assert r.status_code == 200, r.text
    return t


def published_course(client, teacher, course=COURSE, steps=STEPS):
    c = client.post("/academy/courses", json=course, headers=teacher.h)
    assert c.status_code == 201, c.text
    cid = c.json()["id"]
    assert client.put(f"/academy/courses/{cid}/steps", json=steps, headers=teacher.h).status_code == 200
    r = client.post(f"/academy/courses/{cid}/publish", headers=teacher.h)
    assert r.status_code == 200, r.text
    return r.json()


def test_surah_metadata_counts_per_riwaya(client):
    assert sum(s.ayahs[meta.Riwaya.HAFS] for s in meta.surahs()) == 6236
    assert sum(s.ayahs[meta.Riwaya.WARSH] for s in meta.surahs()) == 6214
    hafs = client.get("/academy/surahs", params={"riwaya": "hafs"}).json()
    warsh = client.get("/academy/surahs", params={"riwaya": "warsh"}).json()
    assert len(hafs) == 114 and hafs[1]["ayahs"] == 286 and warsh[1]["ayahs"] == 285


def test_teacher_must_be_approved_by_committee(client, make):
    committee = make(Role.COMMITTEE)
    t = make(None)
    assert client.put("/academy/teacher-profile", json=PROFILE, headers=t.h).json()["status"] == "pending"
    assert client.post("/academy/courses", json=COURSE, headers=t.h).status_code == 403
    # a listener cannot review; nobody reviews their own profile
    assert client.get("/academy/teachers", headers=make().h).status_code == 403
    client.put("/academy/teacher-profile", json=PROFILE, headers=committee.h)
    assert client.put(f"/academy/teachers/{committee.id}/review", json={"status": "approved"},
                      headers=committee.h).status_code == 403
    # rejecting needs a reason for the teacher
    assert client.put(f"/academy/teachers/{t.id}/review", json={"status": "rejected"},
                      headers=committee.h).status_code == 422
    pending = client.get("/academy/teachers", params={"status": "pending"}, headers=committee.h).json()
    assert {p["user_id"] for p in pending} == {str(t.id), str(committee.id)}
    assert client.put(f"/academy/teachers/{t.id}/review", json={"status": "approved"},
                      headers=committee.h).status_code == 200
    assert client.post("/academy/courses", json=COURSE, headers=t.h).status_code == 201
    # a riwaya the profile was not approved for
    assert client.post("/academy/courses", json={**COURSE, "riwaya": "warsh"}, headers=t.h).status_code == 403


def test_steps_follow_the_course_riwaya_counting(client, make):
    t = approved_teacher(client, make(Role.COMMITTEE), {**PROFILE, "riwayat": ["hafs", "warsh"]})
    hafs = client.post("/academy/courses", json=COURSE, headers=t.h).json()["id"]
    warsh = client.post("/academy/courses", json={**COURSE, "riwaya": "warsh"}, headers=t.h).json()["id"]
    whole_baqara_hafs = [{"surah": 2, "ayah_from": 1, "ayah_to": 286}]
    assert client.put(f"/academy/courses/{hafs}/steps", json=whole_baqara_hafs, headers=t.h).status_code == 200
    r = client.put(f"/academy/courses/{warsh}/steps", json=whole_baqara_hafs, headers=t.h)
    assert r.status_code == 422 and "285" in r.json()["detail"]["message"]
    assert client.put(f"/academy/courses/{warsh}/steps", json=[{"surah": 2, "ayah_from": 1, "ayah_to": 285}],
                      headers=t.h).status_code == 200
    assert client.put(f"/academy/courses/{hafs}/steps", json=[{"surah": 115, "ayah_from": 1, "ayah_to": 1}],
                      headers=t.h).status_code == 422
    # switching a draft to warsh with a step that only exists in hafs counting is refused
    r = client.put(f"/academy/courses/{hafs}", json={**COURSE, "riwaya": "warsh"}, headers=t.h)
    assert r.status_code == 409 and r.json()["detail"]["code"] == "steps_invalid_for_riwaya"
    # published: riwaya and steps are frozen
    assert client.post(f"/academy/courses/{hafs}/publish", headers=t.h).status_code == 200
    assert client.put(f"/academy/courses/{hafs}/steps", json=STEPS, headers=t.h).status_code == 409
    r = client.put(f"/academy/courses/{hafs}", json={**COURSE, "riwaya": "warsh"}, headers=t.h)
    assert r.json()["detail"]["code"] == "riwaya_locked"


def test_catalogue_shows_only_published_courses_of_approved_teachers(client, make):
    committee = make(Role.COMMITTEE)
    t = approved_teacher(client, committee)
    course = published_course(client, t)
    draft = client.post("/academy/courses", json={**COURSE, "title": "Brouillon"}, headers=t.h).json()
    listed = client.get("/academy/courses").json()
    assert [c["id"] for c in listed] == [course["id"]] and listed[0]["teacher_name"] == "Oustaz Fictif"
    assert client.get(f"/academy/courses/{draft['id']}").status_code == 404
    assert client.get(f"/academy/courses/{draft['id']}", headers=t.h).status_code == 200
    assert len(client.get("/academy/courses", params={"all": "true"}, headers=committee.h).json()) == 2
    assert client.get("/academy/courses", params={"all": "true"}, headers=t.h).status_code == 403
    assert client.get("/academy/courses", params={"riwaya": "warsh"}).json() == []
    # suspension hides the courses at once and takes the teacher role away
    r = client.put(f"/academy/teachers/{t.id}/review", json={"status": "suspended", "note": "Vérification en cours"},
                   headers=committee.h)
    assert r.status_code == 200
    assert client.get("/academy/courses").json() == []
    assert client.get("/academy/teaching/courses", headers=t.h).status_code == 403


def test_minor_enrolled_by_guardian_with_consent(client, make):
    t = approved_teacher(client, make(Role.COMMITTEE))
    course = published_course(client, t)
    parent = make()
    assert client.post("/academy/learners", json={"is_self": True, "full_name": "Enfant", "birth_date": CHILD},
                       headers=parent.h).json()["detail"]["code"] == "guardian_required"
    child = client.post("/academy/learners", json={"is_self": False, "full_name": "Awa Fictive",
                                                   "birth_date": CHILD}, headers=parent.h).json()
    assert child["is_minor"]
    r = client.post(f"/academy/courses/{course['id']}/enroll", json={"learner_id": child["id"]}, headers=parent.h)
    assert r.json()["detail"]["code"] == "consent_required"
    r = client.post(f"/academy/courses/{course['id']}/enroll", headers=parent.h,
                    json={"learner_id": child["id"], "consent": {**CONSENT, "text_version": "old"}})
    assert r.json()["detail"]["code"] == "consent_outdated"
    r = client.post(f"/academy/courses/{course['id']}/enroll", headers=parent.h,
                    json={"learner_id": child["id"], "consent": CONSENT})
    assert r.status_code == 201, r.text
    # someone else cannot enroll that child
    other = make()
    r = client.post(f"/academy/courses/{course['id']}/enroll", headers=other.h,
                    json={"learner_id": child["id"], "consent": CONSENT})
    assert r.status_code == 404
    # the teacher sees a name and the minor flag, no phone and no date of birth
    cls = client.get(f"/academy/teaching/courses/{course['id']}", headers=t.h).json()
    learner = cls["learners"][0]
    assert learner["learner_name"] == "Awa Fictive" and learner["is_minor"]
    assert "birth_date" not in learner and "phone" not in str(cls)


def test_seats_and_age_range(client, make):
    t = approved_teacher(client, make(Role.COMMITTEE))
    course = published_course(client, t, {**COURSE, "min_age": 6, "max_age": 14})
    adult = make()
    me = client.post("/academy/learners", json={"is_self": True, "full_name": "Adulte", "birth_date": ADULT},
                     headers=adult.h).json()
    r = client.post(f"/academy/courses/{course['id']}/enroll", json={"learner_id": me["id"]}, headers=adult.h)
    assert r.json()["detail"]["code"] == "age_out_of_range"
    parent = make()
    kids = [client.post("/academy/learners", json={"is_self": False, "full_name": f"Enfant {i}",
                                                   "birth_date": CHILD}, headers=parent.h).json() for i in range(3)]
    codes = [client.post(f"/academy/courses/{course['id']}/enroll", headers=parent.h,
                         json={"learner_id": k["id"], "consent": CONSENT}).status_code for k in kids]
    assert codes == [201, 201, 409]
    assert client.get(f"/academy/courses/{course['id']}").json()["seats_left"] == 0
    # the teacher cannot enroll in their own course
    own = client.post("/academy/learners", json={"is_self": True, "full_name": "Moi", "birth_date": ADULT},
                      headers=t.h).json()
    assert client.post(f"/academy/courses/{course['id']}/enroll", json={"learner_id": own["id"]},
                       headers=t.h).status_code == 409


def test_only_the_teacher_validates_then_spaced_review(client, make):
    t = approved_teacher(client, make(Role.COMMITTEE))
    course = published_course(client, t, {**COURSE, "max_learners": 10})
    step = course["steps"][0]["id"]
    learner_user = make()
    me = client.post("/academy/learners", json={"is_self": True, "full_name": "Moussa Fictif", "birth_date": ADULT},
                     headers=learner_user.h).json()
    e = client.post(f"/academy/courses/{course['id']}/enroll", json={"learner_id": me["id"]},
                    headers=learner_user.h).json()
    assert [p["state"] for p in e["progress"]] == [None, None, None]
    base = f"/academy/enrollments/{e['id']}/steps/{step}"
    assert client.put(base, json={"state": "validated"}, headers=learner_user.h).status_code == 422
    assert client.put(base, json={"state": "ready"}, headers=learner_user.h).json()["state"] == "ready"
    # another teacher cannot validate it
    other_teacher = approved_teacher(client, make(Role.COMMITTEE))
    tv = f"/academy/teaching/enrollments/{e['id']}/steps/{step}"
    assert client.post(f"{tv}/validate", json={}, headers=other_teacher.h).status_code == 404
    r = client.post(f"{tv}/validate", json={"note": "Très bien, attention aux madd"}, headers=t.h)
    assert r.status_code == 200 and r.json()["state"] == "validated" and not r.json()["review_due"]
    assert client.put(base, json={"state": "learning"}, headers=learner_user.h).json()["detail"]["code"] == \
        "already_validated"
    # review not due yet
    assert client.post(f"{base}/review", json={"result": "good"}, headers=learner_user.h).status_code == 409
    with SessionLocal() as db:
        db.execute(update(StepProgress).values(next_review_at=StepProgress.validated_at))
        db.commit()
    mine = client.get("/academy/enrollments", headers=learner_user.h).json()
    assert mine[0]["progress"][0]["review_due"] and mine[0]["progress"][0]["teacher_note"].startswith("Très bien")
    r = client.post(f"{base}/review", json={"result": "good"}, headers=learner_user.h).json()
    assert not r["review_due"]
    with SessionLocal() as db:
        row = db.query(StepProgress).one()
        assert row.review_level == 1 and (row.next_review_at - row.last_reviewed_at).days == 3
        assert db.query(AuditLog).filter(AuditLog.action == "academy.step_validated").count() == 1
    # the teacher asks to work on it again
    r = client.post(f"{tv}/revisit", json={"note": "Revoir la fin"}, headers=t.h).json()
    assert r["state"] == "learning" and r["next_review_at"] is None


def test_withdraw_and_erase_learner(client, make):
    t = approved_teacher(client, make(Role.COMMITTEE))
    course = published_course(client, t)
    parent = make()
    child = client.post("/academy/learners", json={"is_self": False, "full_name": "Enfant", "birth_date": CHILD},
                        headers=parent.h).json()
    e = client.post(f"/academy/courses/{course['id']}/enroll", headers=parent.h,
                    json={"learner_id": child["id"], "consent": CONSENT}).json()
    assert client.post(f"/academy/enrollments/{e['id']}/withdraw", headers=parent.h).json()["status"] == "withdrawn"
    assert client.get(f"/academy/teaching/courses/{course['id']}", headers=t.h).json()["learners"] == []
    e = client.post(f"/academy/courses/{course['id']}/enroll", headers=parent.h,
                    json={"learner_id": child["id"], "consent": CONSENT})
    assert e.status_code == 201
    assert client.delete(f"/academy/learners/{child['id']}", headers=make().h).status_code == 404
    assert client.delete(f"/academy/learners/{child['id']}", headers=parent.h).status_code == 204
    assert client.get("/academy/learners", headers=parent.h).json() == []
    assert client.get(f"/academy/teaching/courses/{course['id']}", headers=t.h).json()["learners"] == []


def test_changing_ijaza_sends_profile_back_to_committee(client, make):
    committee = make(Role.COMMITTEE)
    t = approved_teacher(client, committee)
    r = client.put("/academy/teacher-profile", json={**PROFILE, "bio": "Nouvelle bio"}, headers=t.h).json()
    assert r["status"] == "approved"
    r = client.put("/academy/teacher-profile", json={**PROFILE, "ijaza": "Autre ijaza"}, headers=t.h).json()
    assert r["status"] == "pending"
    assert client.post("/academy/courses", json=COURSE, headers=t.h).status_code == 403
