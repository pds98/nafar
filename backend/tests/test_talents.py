"""Increment 6: Nafar Talents and the anonymous jury.

Exit criterion: a juror marks 20 auditions without ever receiving an identity through the API.
"""

import json
import subprocess
import tempfile
import uuid
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

import pytest

from app.api.talents import CONSENT_TEXT_VERSION
from app.db import SessionLocal
from app.models import MediaAsset, Role, ScopeType, Submission
from app.services import media
from app.services.media import process_pending
from tests.conftest import make_user

TUS = {"Tus-Resumable": "1.0.0"}
RUBRIC = [
    {"code": "tajwid", "label": "Règles de tajwid", "max_points": 40, "weight": 2},
    {"code": "makharij", "label": "Articulation (makharij)", "max_points": 30},
    {"code": "souffle", "label": "Souffle et régularité", "max_points": 30},
]


def audition_file(freq: int, title: str = "", comment: str = "", seconds: float = 6.0, fmt: str = "mp3") -> bytes:
    """A synthetic test tone (never a voice), optionally tagged with identifying metadata."""
    with tempfile.TemporaryDirectory() as d:
        out = Path(d) / f"a.{fmt}"
        cmd = ["ffmpeg", "-nostdin", "-v", "error", "-y", "-f", "lavfi", "-i",
               f"sine=frequency={freq}:duration={seconds}"]
        for k, v in (("title", title), ("artist", title), ("comment", comment), ("album", comment)):
            if v:
                cmd += ["-metadata", f"{k}={v}"]
        subprocess.run([*cmd, str(out)], check=True)
        return out.read_bytes()


def committee_competition(client, jurors=3, per=3, **extra):
    committee = make_user(Role.COMMITTEE)
    body = {"title": "Concours de récitation (démo)", "riwaya": "hafs", "jurors_per_submission": per,
            "closes_at": (datetime.now(timezone.utc) + timedelta(days=10)).isoformat(), **extra}
    r = client.post("/competitions", headers=committee.h, json=body)
    assert r.status_code == 201, r.text
    cid = r.json()["id"]
    assert client.put(f"/competitions/{cid}/rubric", headers=committee.h, json=RUBRIC).status_code == 200
    assert client.post(f"/competitions/{cid}/open", headers=committee.h).status_code == 200
    juror_list = []
    for i in range(jurors):
        j = make_user(None)
        if i == 0:  # the committee usually knows a juror by the e-mail or phone they sign in with
            with SessionLocal() as db:
                from app.models import User

                body = {"contact": db.get(User, j.id).email.upper()}
        else:
            body = {"user_id": str(j.id)}
        assert client.post(f"/competitions/{cid}/jurors", headers=committee.h, json=body).status_code == 201
        juror_list.append(j)
    return cid, committee, juror_list


def candidate(client, manager, name, region, minor=False, birth=None):
    birth = birth or (date(2014, 5, 2) if minor else date(1995, 3, 14))
    body = {"is_self": not minor, "full_name": name, "birth_date": birth.isoformat(), "region": region}
    if minor:
        body["consent"] = {"accepted": True, "text_version": CONSENT_TEXT_VERSION}
    r = client.post("/talent/candidates", headers=manager.h, json=body)
    assert r.status_code == 201, r.text
    return r.json()["id"]


def upload(client, actor, submission_id, data: bytes, cut: int | None = None):
    """tus upload in two pieces, as after a network cut: create, send, ask where we are, resume."""
    r = client.post(f"/talent/submissions/{submission_id}/upload", headers={**actor.h, **TUS,
                                                                            "Upload-Length": str(len(data))})
    assert r.status_code == 201, r.text
    url = r.headers["Location"]
    cut = cut if cut is not None else len(data) // 2
    h = {**actor.h, **TUS, "Content-Type": "application/offset+octet-stream"}
    r = client.patch(url, headers={**h, "Upload-Offset": "0"}, content=data[:cut])
    assert r.status_code == 204 and r.headers["Upload-Offset"] == str(cut)
    offset = int(client.head(url, headers={**actor.h, **TUS}).headers["Upload-Offset"])  # after the cut
    r = client.patch(url, headers={**h, "Upload-Offset": str(offset)}, content=data[offset:])
    assert r.status_code == 204 and r.headers["Upload-Offset"] == str(len(data))
    return url


def apply(client, actor, cid, cand_id, data: bytes):
    r = client.post(f"/competitions/{cid}/submissions", headers=actor.h,
                    json={"candidate_id": cand_id, "riwaya": "hafs"})
    assert r.status_code == 201, r.text
    sid = r.json()["id"]
    upload(client, actor, sid, data)
    return sid


def process():
    with SessionLocal() as db:
        n = process_pending(db, limit=100)
        db.commit()
    return n


def my_sub(client, actor, sid):
    return next(s for s in client.get("/talent/submissions", headers=actor.h).json() if s["id"] == sid)


def test_a_juror_marks_20_auditions_without_ever_receiving_an_identity(client):
    cid, committee, jurors = committee_competition(client)
    secrets: list[str] = []  # everything that would identify a candidate
    for i in range(20):
        manager = make_user(Role.LISTENER, name=f"Parent Identifiable{i:02d}")
        name, region = f"Moussa Identifiable{i:02d}", f"Louga-Secret{i:02d}"
        cand = candidate(client, manager, name, region, minor=i % 2 == 0)
        # The file itself carries the name and region in its tags: anonymisation must drop them.
        sid = apply(client, manager, cid, cand, audition_file(300 + 15 * i, title=name, comment=region))
        secrets += [name, region, f"Identifiable{i:02d}", f"Secret{i:02d}", cand, str(manager.id), sid]
    assert process() == 20
    r = client.post(f"/competitions/{cid}/start-judging", headers=committee.h)
    assert r.status_code == 200 and r.json()["missing_juror_slots"] == 0

    juror = jurors[0]
    received: list[bytes] = []
    r = client.get("/jury/assignments", headers=juror.h)
    received.append(r.content)
    assignments = r.json()
    assert len(assignments) == 20
    for a in assignments:
        one = client.get(f"/jury/assignments/{a['id']}", headers=juror.h)
        received.append(one.content)
        assert set(one.json()) == {"id", "anon_code", "competition_id", "competition_title", "riwaya", "criteria",
                                   "duration_s", "peaks", "audio_url", "evaluation"}
        audio = client.get(a["audio_url"], headers=juror.h)
        assert audio.status_code == 200 and audio.headers["content-type"] == "audio/mp4"
        received += [audio.content, json.dumps(dict(audio.headers)).encode()]
        with tempfile.NamedTemporaryFile(suffix=".m4a") as f:
            f.write(audio.content)
            f.flush()
            probe = json.loads(subprocess.run(["ffprobe", "-v", "error", "-show_format", "-show_streams", "-of",
                                               "json", f.name], capture_output=True, check=True).stdout)
        assert [s["codec_type"] for s in probe["streams"]] == ["audio"]  # no video, no cover picture
        tags = {**probe["format"].get("tags", {}), **probe["streams"][0].get("tags", {})}
        assert not set(tags) & {"title", "artist", "comment", "album", "encoder"}, tags
        ev = client.put(f"/jury/assignments/{a['id']}/evaluation", headers=juror.h, json={
            "scores": {"tajwid": 30, "makharij": 20, "souffle": 25},
            "feedback": "Belle régularité ; travaillez les prolongations (madd)."})
        assert ev.status_code == 200, ev.text
        received.append(ev.content)
    final = client.get("/jury/assignments", headers=juror.h)
    received.append(final.content)
    assert all(a["evaluation"] is not None for a in final.json())

    blob = b"\n".join(received)
    for s in secrets:
        assert s.encode() not in blob, f"identity leaked to a juror: {s}"
    assert b"birth" not in blob and b"region" not in blob and b"candidate" not in blob


def test_minors_need_a_guardian_and_revoking_consent_erases_the_audition(client):
    cid, committee, _ = committee_competition(client)
    parent = make_user(Role.LISTENER)
    child = {"is_self": True, "full_name": "Enfant fictif", "birth_date": "2014-05-02", "region": "Louga"}
    assert client.post("/talent/candidates", headers=parent.h, json=child).json()["detail"]["code"] == \
        "guardian_required"
    child["is_self"] = False
    assert client.post("/talent/candidates", headers=parent.h, json=child).json()["detail"]["code"] == \
        "consent_required"
    child["consent"] = {"accepted": True, "text_version": "2020-01"}
    assert client.post("/talent/candidates", headers=parent.h, json=child).json()["detail"]["code"] == \
        "consent_outdated"
    child["consent"]["text_version"] = CONSENT_TEXT_VERSION
    r = client.post("/talent/candidates", headers=parent.h, json=child)
    assert r.status_code == 201 and r.json()["is_minor"] and r.json()["consent_active"]
    cand = r.json()["id"]
    adult = {**child, "birth_date": "1990-01-01"}
    assert client.post("/talent/candidates", headers=parent.h, json=adult).json()["detail"]["code"] == \
        "adult_applies_alone"

    sid = apply(client, parent, cid, cand, audition_file(440))
    process()
    with SessionLocal() as db:
        asset = db.query(MediaAsset).filter_by(submission_id=uuid.UUID(sid)).one()
        anon = Path(media.abs_path(asset.anon_path))
    assert anon.exists()
    assert my_sub(client, parent, sid)["status"] == "ready"

    r = client.post(f"/talent/candidates/{cand}/consent/revoke", headers=parent.h)
    assert r.status_code == 200 and not r.json()["consent_active"]
    sub = my_sub(client, parent, sid)
    assert sub["status"] == "withdrawn" and sub["status_reason"] == "consent_revoked"
    assert not anon.exists()  # the recording is gone, not just hidden
    assert client.get(f"/competitions/{cid}/candidates", headers=committee.h).json() == []
    # Without consent, no new audition; with it again, a new one is possible.
    r = client.post(f"/competitions/{cid}/submissions", headers=parent.h, json={"candidate_id": cand, "riwaya": "hafs"})
    assert r.json()["detail"]["code"] == "consent_required"
    client.post(f"/talent/candidates/{cand}/consent", headers=parent.h,
                json={"accepted": True, "text_version": CONSENT_TEXT_VERSION})
    r = client.post(f"/competitions/{cid}/submissions", headers=parent.h, json={"candidate_id": cand, "riwaya": "hafs"})
    assert r.status_code == 201


def test_the_upload_resumes_and_refuses_what_does_not_fit(client):
    cid, _, _ = committee_competition(client)
    me = make_user(Role.LISTENER)
    cand = candidate(client, me, "Récitant fictif", "Thiès")
    sid = client.post(f"/competitions/{cid}/submissions", headers=me.h,
                      json={"candidate_id": cand, "riwaya": "hafs"}).json()["id"]
    data = audition_file(500)
    assert client.post(f"/talent/submissions/{sid}/upload",
                       headers={**me.h, "Upload-Length": str(len(data))}).status_code == 412  # tus header
    first = client.post(f"/talent/submissions/{sid}/upload", headers={**me.h, **TUS, "Upload-Length": str(len(data))})
    again = client.post(f"/talent/submissions/{sid}/upload", headers={**me.h, **TUS, "Upload-Length": str(len(data))})
    assert first.headers["Location"] == again.headers["Location"]  # the app finds its upload back
    url = first.headers["Location"]
    h = {**me.h, **TUS, "Content-Type": "application/offset+octet-stream"}
    assert client.patch(url, headers={**h, "Content-Type": "audio/mpeg", "Upload-Offset": "0"},
                        content=data[:10]).status_code == 415
    assert client.patch(url, headers={**h, "Upload-Offset": "0"}, content=data[:1000]).status_code == 204
    r = client.patch(url, headers={**h, "Upload-Offset": "0"}, content=data[:1000])  # a resent piece
    assert r.status_code == 409 and r.json()["detail"]["code"] == "offset_mismatch"
    assert client.patch(url, headers={**h, "Upload-Offset": "1000"}, content=data[1000:] + b"x").status_code == 413
    stranger = make_user(Role.LISTENER)
    assert client.head(url, headers={**stranger.h, **TUS}).status_code == 404
    assert client.head(url, headers={**me.h, **TUS}).headers["Upload-Offset"] == "1000"
    assert client.patch(url, headers={**h, "Upload-Offset": "1000"}, content=data[1000:]).status_code == 204
    assert my_sub(client, me, sid)["status"] == "processing"
    process()
    assert my_sub(client, me, sid)["status"] == "ready"

    # Not audio at all: rejected, file deleted, reason given to the candidate.
    other = make_user(Role.LISTENER)
    sid2 = client.post(f"/competitions/{cid}/submissions", headers=other.h, json={
        "candidate_id": candidate(client, other, "Autre fictif", "Thiès"), "riwaya": "hafs"}).json()["id"]
    url2 = client.post(f"/talent/submissions/{sid2}/upload",
                       headers={**other.h, **TUS, "Upload-Length": "20"}).headers["Location"]
    client.patch(url2, headers={**other.h, **TUS, "Content-Type": "application/offset+octet-stream",
                                "Upload-Offset": "0"}, content=b"not an audio file...")
    process()
    sub = my_sub(client, other, sid2)
    assert sub["status"] == "rejected" and sub["status_reason"] == "no_audio"


def test_the_same_recording_cannot_be_entered_twice(client):
    cid, _, _ = committee_competition(client)
    a, b = make_user(Role.LISTENER), make_user(Role.LISTENER)
    s1 = apply(client, a, cid, candidate(client, a, "Premier fictif", "Dakar"), audition_file(610, title="A"))
    s2 = apply(client, b, cid, candidate(client, b, "Second fictif", "Dakar"), audition_file(610, title="B"))
    process()
    assert my_sub(client, a, s1)["status"] == "ready"
    sub = my_sub(client, b, s2)
    assert sub["status"] == "duplicate" and sub["status_reason"] == "same_audio"  # held for the committee


def test_conflicts_and_recusals_take_auditions_away_without_revealing_anyone(client):
    cid, committee, jurors = committee_competition(client, jurors=4, per=3)
    j0 = jurors[0]
    # A juror who is also a parent of a candidate never gets their own child.
    own = candidate(client, j0, "Enfant du juré (fictif)", "Saint-Louis", minor=True)
    own_sid = apply(client, j0, cid, own, audition_file(700))
    other_mgr = make_user(Role.LISTENER)
    other = candidate(client, other_mgr, "Élève du juré (fictif)", "Saint-Louis")
    other_sid = apply(client, other_mgr, cid, other, audition_file(720))
    process()
    # Declared before judging, matched by the committee.
    r = client.post(f"/competitions/{cid}/conflicts", headers=j0.h,
                    json={"person_name": "Élève du juré", "relation": "élève"})
    assert r.status_code == 201
    assert client.post(f"/competitions/{cid}/conflicts", headers=make_user(Role.LISTENER).h,
                       json={"person_name": "x" * 3, "relation": "ami"}).status_code == 403
    decl = client.get(f"/competitions/{cid}/conflicts", headers=committee.h).json()[0]
    assert decl["juror_user_id"] == str(j0.id)
    names = {c["full_name"]: c["candidate_id"] for c in
             client.get(f"/competitions/{cid}/candidates", headers=committee.h).json()}
    assert client.get(f"/competitions/{cid}/candidates", headers=j0.h).status_code == 403  # jurors never see this
    r = client.put(f"/conflicts/{decl['id']}/review", headers=committee.h,
                   json={"matched_candidate_id": names["Élève du juré (fictif)"]})
    assert r.status_code == 200 and r.json()["reviewed"]
    assert client.get(f"/competitions/{cid}/my-conflicts", headers=j0.h).json()[0] == {
        **{k: decl[k] for k in ("id", "person_name", "relation", "created_at")}, "reviewed": True}

    client.post(f"/competitions/{cid}/start-judging", headers=committee.h)
    assert client.get("/jury/assignments", headers=j0.h).json() == []  # neither audition reaches them
    with SessionLocal() as db:
        from app.models import JuryAssignment

        for sid in (own_sid, other_sid):
            got = {a.juror_user_id for a in db.query(JuryAssignment).filter_by(submission_id=uuid.UUID(sid))}
            assert j0.id not in got and len(got) == 3

    # "I recognise this voice": the audition goes to the next juror, the code reveals nothing.
    j1 = jurors[1]
    mine = client.get("/jury/assignments", headers=j1.h).json()
    assert client.post(f"/jury/assignments/{mine[0]['id']}/recuse", headers=j1.h,
                       json={"reason": "recognised_voice"}).status_code == 204
    assert len(client.get("/jury/assignments", headers=j1.h).json()) == len(mine) - 1
    assert client.get(f"/jury/assignments/{mine[0]['id']}", headers=j1.h).status_code == 404
    admin = client.get(f"/competitions/{cid}/admin", headers=committee.h).json()
    assert admin["missing_juror_slots"] == 1  # 4 jurors: j0 excluded twice, j1 recused once


def test_marks_are_independent_and_people_decide(client):
    cid, committee, jurors = committee_competition(client, jurors=2, per=2)
    mgr = make_user(Role.LISTENER)
    sid = apply(client, mgr, cid, candidate(client, mgr, "Fatou fictive", "Kaolack"), audition_file(800))
    process()
    client.post(f"/competitions/{cid}/start-judging", headers=committee.h)
    a0 = client.get("/jury/assignments", headers=jurors[0].h).json()[0]
    a1 = client.get("/jury/assignments", headers=jurors[1].h).json()[0]
    assert client.get(f"/jury/assignments/{a1['id']}", headers=jurors[0].h).status_code == 404  # not theirs
    good = {"tajwid": 36, "makharij": 25, "souffle": 27}
    for bad in ({"tajwid": 36}, {**good, "extra": 1}, {**good, "tajwid": 41}):
        r = client.put(f"/jury/assignments/{a0['id']}/evaluation", headers=jurors[0].h,
                       json={"scores": bad, "feedback": "Retour écrit pour le candidat."})
        assert r.status_code == 422
    r = client.put(f"/jury/assignments/{a0['id']}/evaluation", headers=jurors[0].h,
                   json={"scores": good, "feedback": "Très belle maîtrise du tajwid."})
    assert r.status_code == 200 and r.json()["total"] == pytest.approx(100 * (2 * 36 / 40 + 25 / 30 + 27 / 30) / 4, 0.01)
    assert client.put(f"/jury/assignments/{a0['id']}/evaluation", headers=jurors[0].h,
                      json={"scores": good, "feedback": "Changement d'avis..."}).status_code == 409
    # The other juror still sees nothing of the first juror's marks.
    assert client.get(f"/jury/assignments/{a1['id']}", headers=jurors[1].h).json()["evaluation"] is None

    assert client.get(f"/competitions/{cid}/results", headers=jurors[0].h).status_code == 403
    decision = {"decision": "qualified", "note": "Qualifié pour la finale régionale."}
    r = client.put(f"/submissions/{sid}/decision", headers=committee.h, json=decision)
    assert r.status_code == 409 and r.json()["detail"]["code"] == "evaluations_pending"
    assert client.post(f"/competitions/{cid}/publish", headers=committee.h).json()["detail"]["code"] == \
        "decisions_pending"
    client.put(f"/jury/assignments/{a1['id']}/evaluation", headers=jurors[1].h,
               json={"scores": {"tajwid": 30, "makharij": 20, "souffle": 20}, "feedback": "Souffle à travailler."})
    row = client.get(f"/competitions/{cid}/results", headers=committee.h).json()[0]
    assert row["evaluations"] == 2 and row["spread"] > 0 and "full_name" not in row
    assert my_sub(client, mgr, sid)["feedback"] is None  # nothing before publication
    assert client.put(f"/submissions/{sid}/decision", headers=committee.h, json=decision).status_code == 200
    assert client.post(f"/competitions/{cid}/publish", headers=committee.h).json()["status"] == "published"
    sub = my_sub(client, mgr, sid)
    assert sub["decision"] == "qualified" and len(sub["feedback"]) == 2 and sub["mean_total"] is not None
    assert client.get("/jury/assignments", headers=jurors[0].h).json() == []  # judging is over


def test_competition_rules_and_roles(client):
    listener = make_user(Role.LISTENER)
    r = client.post("/competitions", headers=listener.h, json={
        "title": "Concours", "riwaya": "hafs", "closes_at": "2027-01-01T00:00:00Z"})
    assert r.status_code == 403
    cid, committee, _ = committee_competition(client, min_age=8, max_age=16)
    assert client.put(f"/competitions/{cid}/rubric", headers=committee.h,
                      json=RUBRIC + [RUBRIC[0]]).status_code == 422  # duplicate code
    me = make_user(Role.LISTENER)
    adult = candidate(client, me, "Adulte fictif", "Ziguinchor")
    r = client.post(f"/competitions/{cid}/submissions", headers=me.h, json={"candidate_id": adult, "riwaya": "warsh"})
    assert r.json()["detail"]["code"] == "riwaya_mismatch"  # Hafs and Warsh are never mixed
    r = client.post(f"/competitions/{cid}/submissions", headers=me.h, json={"candidate_id": adult, "riwaya": "hafs"})
    assert r.json()["detail"]["code"] == "age_out_of_range"
    stranger = make_user(Role.LISTENER)
    r = client.post(f"/competitions/{cid}/submissions", headers=stranger.h, json={"candidate_id": adult, "riwaya": "hafs"})
    assert r.status_code == 404  # someone else's candidate
    draft = client.post("/competitions", headers=committee.h, json={
        "title": "Brouillon", "riwaya": "warsh", "closes_at": "2027-01-01T00:00:00Z"}).json()["id"]
    assert client.get(f"/competitions/{draft}").status_code == 404
    assert all(c["id"] != draft for c in client.get("/competitions").json())
    assert client.post(f"/competitions/{cid}/start-judging", headers=committee.h).status_code == 200
    assert client.put(f"/competitions/{cid}/rubric", headers=committee.h, json=RUBRIC).status_code == 409  # frozen
    child = candidate(client, me, "Enfant fictif", "Ziguinchor", minor=True)
    r = client.post(f"/competitions/{cid}/submissions", headers=me.h, json={"candidate_id": child, "riwaya": "hafs"})
    assert r.json()["detail"]["code"] == "applications_closed"


def test_juror_of_one_competition_sees_nothing_of_another(client):
    cid_a, committee_a, jurors_a = committee_competition(client, jurors=1, per=1)
    cid_b, committee_b, _ = committee_competition(client, jurors=1, per=1)
    mgr = make_user(Role.LISTENER)
    apply(client, mgr, cid_b, candidate(client, mgr, "Candidat B fictif", "Matam"), audition_file(900))
    process()
    client.post(f"/competitions/{cid_b}/start-judging", headers=committee_b.h)
    assert client.get("/jury/assignments", headers=jurors_a[0].h).json() == []
    with SessionLocal() as db:
        from app.models import JuryAssignment

        other = db.query(JuryAssignment).first()
    assert client.get(f"/jury/assignments/{other.id}/audio", headers=jurors_a[0].h).status_code == 404
    assert client.post(f"/competitions/{cid_b}/conflicts", headers=jurors_a[0].h,
                       json={"person_name": "Quelqu'un", "relation": "voisin"}).status_code == 403
    assert ScopeType.COMPETITION and Submission  # imported models used above


def test_revoking_consent_after_marks_erases_everything(client):
    cid, committee, jurors = committee_competition(client, jurors=1, per=1)
    parent = make_user(Role.LISTENER)
    cand = candidate(client, parent, "Enfant fictif", "Fatick", minor=True)
    sid = apply(client, parent, cid, cand, audition_file(1000))
    process()
    client.post(f"/competitions/{cid}/start-judging", headers=committee.h)
    a = client.get("/jury/assignments", headers=jurors[0].h).json()[0]
    client.put(f"/jury/assignments/{a['id']}/evaluation", headers=jurors[0].h,
               json={"scores": {"tajwid": 20, "makharij": 20, "souffle": 20}, "feedback": "Retour écrit du juré."})
    r = client.post(f"/talent/candidates/{cand}/consent/revoke", headers=parent.h)
    assert r.status_code == 200, r.text
    assert my_sub(client, parent, sid)["status"] == "withdrawn"
    assert client.get("/jury/assignments", headers=jurors[0].h).json() == []
    with SessionLocal() as db:
        from app.models import Evaluation, JuryAssignment

        asset = db.query(MediaAsset).filter_by(submission_id=uuid.UUID(sid)).one()
        assert (asset.anon_path, asset.peaks, asset.pcm_sha256, asset.duration_s) == (None, None, None, None)
        assert db.query(JuryAssignment).count() == 0 and db.query(Evaluation).count() == 0


def test_a_rejected_file_can_be_replaced_and_a_withdrawal_during_processing_keeps_nothing(client):
    cid, _, _ = committee_competition(client)
    me = make_user(Role.LISTENER)
    cand = candidate(client, me, "Récitant fictif", "Kolda")
    assert client.post("/talent/candidates", headers=me.h, json={
        "is_self": True, "full_name": "Encore moi", "birth_date": "1990-01-01", "region": "Kolda"}).json()["detail"][
        "code"] == "already_registered"
    sid = apply(client, me, cid, cand, audition_file(1100, seconds=2))  # too short
    process()
    assert my_sub(client, me, sid)["status_reason"] == "too_short"
    sid2 = apply(client, me, cid, cand, audition_file(1100))  # a new try is allowed
    # Withdrawn while the worker anonymises it: the worker's result is thrown away.
    from app.services.media import _claim, _finish, anonymise

    with SessionLocal() as db:
        asset_id, raw = _claim(db)
        out = anonymise(media.abs_path(raw), media.abs_path("anon/race-test.m4a"))
        assert client.post(f"/talent/submissions/{sid2}/withdraw", headers=me.h).status_code == 200
        _finish(db, asset_id, ("anon/race-test.m4a", *out))
    assert not media.abs_path("anon/race-test.m4a").exists()
    assert my_sub(client, me, sid2)["status"] == "withdrawn"


def test_judging_waits_for_processing_and_conflicts_and_committee_cannot_judge(client):
    cid, committee, jurors = committee_competition(client, jurors=1, per=1)
    other_committee = make_user(Role.COMMITTEE)
    r = client.post(f"/competitions/{cid}/jurors", headers=committee.h, json={"user_id": str(other_committee.id)})
    assert r.json()["detail"]["code"] == "committee_cannot_judge"
    me = make_user(Role.LISTENER)
    apply(client, me, cid, candidate(client, me, "Récitant fictif", "Matam"), audition_file(1200))
    r = client.post(f"/competitions/{cid}/start-judging", headers=committee.h)
    assert r.json()["detail"]["code"] == "processing_pending"  # a complete upload is never thrown away
    process()
    client.post(f"/competitions/{cid}/conflicts", headers=jurors[0].h, json={"person_name": "Voisin", "relation": "voisin"})
    assert client.post(f"/competitions/{cid}/start-judging", headers=committee.h).json()["detail"]["code"] == \
        "conflicts_pending"
    decl = client.get(f"/competitions/{cid}/conflicts", headers=committee.h).json()[0]
    client.put(f"/conflicts/{decl['id']}/review", headers=committee.h, json={"matched_candidate_id": None})
    assert client.post(f"/competitions/{cid}/start-judging", headers=committee.h).status_code == 200
    r = client.post(f"/competitions/{cid}/conflicts", headers=jurors[0].h, json={"person_name": "Autre", "relation": "ami"})
    assert r.json()["detail"]["code"] == "judging_started"  # no matching mid-judging: it would reveal a code
    a = client.get("/jury/assignments", headers=jurors[0].h).json()[0]
    audio = client.get(a["audio_url"], headers=jurors[0].h)
    assert "last-modified" not in audio.headers and "etag" not in audio.headers


def test_the_committee_rules_on_held_duplicates(client):
    cid, committee, _ = committee_competition(client, jurors=3, per=3)
    a, b = make_user(Role.LISTENER), make_user(Role.LISTENER)
    apply(client, a, cid, candidate(client, a, "Premier fictif", "Dakar"), audio := audition_file(1300))
    s2 = apply(client, b, cid, candidate(client, b, "Second fictif", "Dakar"), audio)
    process()
    assert my_sub(client, b, s2)["status"] == "duplicate"
    client.post(f"/competitions/{cid}/start-judging", headers=committee.h)
    r = client.put(f"/submissions/{s2}/duplicate-review", headers=committee.h, json={"accept": True})
    assert r.status_code == 200 and r.json()["status"] == "ready"
    assert client.get(f"/competitions/{cid}/admin", headers=committee.h).json()["missing_juror_slots"] == 0
