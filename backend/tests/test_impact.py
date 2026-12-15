"""Nafar Impact: daaras and needs validated by the committee, simulated pledges, no ranking, no child data."""

import threading

from sqlalchemy import select

from app.api.impact import CHARTER_VERSION
from app.db import SessionLocal
from app.models import AuditLog, Role, RoleAssignment, ScopeType
from tests.conftest import make_user

DAARA = {"name": "Daara fictif de Ndiaganiao", "region": "Thiès", "city": "Ndiaganiao",
         "description": "Daara de démonstration (données fictives)", "riwayat": ["hafs"], "languages": ["wo", "ar"],
         "learners_count": 60, "teachers_count": 3, "adult_confirmed": True, "charter_version": CHARTER_VERSION}
NEED = {"title": "Lampes solaires pour les cours du soir", "category": "lighting", "target_xof": 100000,
        "learners_helped": 60, "description": "Dix lampes solaires (démo)"}
REPORT = "Dix lampes achetées et installées le 3 janvier, merci à tous (démo)."


def approved_daara(client, committee, data=DAARA):
    rep = make_user(None, name="Représentant")
    r = client.post("/impact/daaras", json=data, headers=rep.h)
    assert r.status_code == 201, r.text
    did = r.json()["id"]
    r = client.put(f"/impact/review/daaras/{did}", json={"status": "approved"}, headers=committee.h)
    assert r.status_code == 200, r.text
    return rep, did


def open_need(client, rep, committee, did, data=NEED):
    r = client.post(f"/impact/daaras/{did}/needs", json=data, headers=rep.h)
    assert r.status_code == 201, r.text
    nid = r.json()["id"]
    r = client.put(f"/impact/review/needs/{nid}", json={"status": "open"}, headers=committee.h)
    assert r.status_code == 200, r.text
    return nid


def test_daara_hidden_until_committee_approves(client, make):
    committee = make(Role.COMMITTEE)
    rep = make(None)
    assert client.post("/impact/daaras", json={**DAARA, "adult_confirmed": False}, headers=rep.h).status_code == 409
    assert client.post("/impact/daaras", json={**DAARA, "charter_version": "old"}, headers=rep.h).status_code == 409
    r = client.post("/impact/daaras", json=DAARA, headers=rep.h)
    assert r.status_code == 201 and r.json()["status"] == "pending"
    did = r.json()["id"]
    assert client.get("/impact/daaras").json() == []
    assert client.get(f"/impact/daaras/{did}").status_code == 404
    assert client.get(f"/impact/daaras/{did}", headers=rep.h).status_code == 200  # its representative sees it
    # a pending daara cannot publish needs
    assert client.post(f"/impact/daaras/{did}/needs", json=NEED, headers=rep.h).status_code == 403
    # a listener cannot review; rejecting needs a reason
    assert client.get("/impact/review/daaras", headers=make().h).status_code == 403
    assert client.put(f"/impact/review/daaras/{did}", json={"status": "rejected"},
                      headers=committee.h).status_code == 422
    r = client.put(f"/impact/review/daaras/{did}", json={"status": "rejected", "note": "Adresse à préciser"},
                   headers=committee.h)
    assert r.json()["status"] == "rejected"
    # the representative corrects and resubmits; the reason reaches them, not the public
    mine = client.get("/impact/my/daaras", headers=rep.h).json()
    assert mine[0]["daara"]["review_note"] == "Adresse à préciser"
    assert client.put(f"/impact/daaras/{did}", json={**DAARA, "city": "Ndiaganiao centre"},
                      headers=rep.h).json()["status"] == "pending"
    assert client.put(f"/impact/review/daaras/{did}", json={"status": "approved"},
                      headers=committee.h).status_code == 200
    public = client.get("/impact/daaras").json()
    assert [d["id"] for d in public] == [did] and public[0]["review_note"] == ""
    # approval makes them the daara's representative, scoped to this daara only
    with SessionLocal() as db:
        ra = db.scalars(select(RoleAssignment).where(RoleAssignment.user_id == rep.id)).all()
        assert [(a.role, a.scope_type, a.scope_id) for a in ra] == [(Role.SCHOOL_REP, ScopeType.SCHOOL, did)]


def test_admin_reviews_too_but_never_their_own_daara(client, make):
    admin = make(Role.PLATFORM_ADMIN)
    r = client.post("/impact/daaras", json=DAARA, headers=admin.h)
    did = r.json()["id"]
    assert client.put(f"/impact/review/daaras/{did}", json={"status": "approved"}, headers=admin.h).status_code == 403
    rep, other = approved_daara(client, admin, {**DAARA, "name": "Daara fictif de Pire"})
    assert client.get(f"/impact/daaras/{other}").status_code == 200


def test_need_validated_before_pledges(client, make):
    committee = make(Role.COMMITTEE)
    rep, did = approved_daara(client, committee)
    r = client.post(f"/impact/daaras/{did}/needs", json=NEED, headers=rep.h)
    nid = r.json()["id"]
    assert r.json()["status"] == "pending"
    assert client.get("/impact/needs").json() == []
    assert client.get(f"/impact/needs/{nid}").status_code == 404
    donor = make()
    assert client.post(f"/impact/needs/{nid}/pledges", json={"amount_xof": 5000}, headers=donor.h).status_code == 404
    # another representative cannot touch this daara
    other_rep, _ = approved_daara(client, committee, {**DAARA, "name": "Daara fictif de Mboro"})
    assert client.post(f"/impact/daaras/{did}/needs", json=NEED, headers=other_rep.h).status_code == 404
    assert client.put(f"/impact/needs/{nid}", json=NEED, headers=other_rep.h).status_code == 404
    # editable while pending
    assert client.put(f"/impact/needs/{nid}", json={**NEED, "target_xof": 120000},
                      headers=rep.h).json()["target_xof"] == 120000
    assert client.put(f"/impact/review/needs/{nid}", json={"status": "open"}, headers=committee.h).status_code == 200
    assert [n["id"] for n in client.get("/impact/needs").json()] == [nid]
    # locked once validated
    assert client.put(f"/impact/needs/{nid}", json=NEED, headers=rep.h).status_code == 409


def test_pledges_are_simulated_and_never_overshoot(client, make):
    committee = make(Role.COMMITTEE)
    rep, did = approved_daara(client, committee)
    nid = open_need(client, rep, committee, did)
    a, b = make(), make()
    assert client.post(f"/impact/needs/{nid}/pledges", json={"amount_xof": 5000}, headers=rep.h).status_code == 409
    r = client.post(f"/impact/needs/{nid}/pledges", json={"amount_xof": 60000}, headers=a.h)
    assert r.status_code == 201 and r.json()["simulated"] is True and r.json()["need"]["pledged_xof"] == 60000
    r = client.post(f"/impact/needs/{nid}/pledges", json={"amount_xof": 50000}, headers=b.h)
    assert r.status_code == 409 and "40000" in r.json()["detail"]["message"]
    r = client.post(f"/impact/needs/{nid}/pledges", json={"amount_xof": 40000}, headers=b.h)
    assert r.json()["need"]["status"] == "funded"
    assert client.post(f"/impact/needs/{nid}/pledges", json={"amount_xof": 500}, headers=a.h).status_code == 409
    # a funded need leaves the open list but stays visible on the daara
    assert client.get("/impact/needs").json() == []
    assert client.get(f"/impact/daaras/{did}").json()["needs"][0]["status"] == "funded"
    # cancelling reopens it
    r = client.post(f"/impact/pledges/{r.json()['id']}/cancel", headers=b.h)
    assert r.json()["status"] == "cancelled" and r.json()["need"]["status"] == "open"
    assert r.json()["need"]["pledged_xof"] == 60000
    assert client.post(f"/impact/pledges/{r.json()['id']}/cancel", headers=a.h).status_code == 404
    summary = client.get("/impact/summary").json()
    assert summary == {"daaras": 1, "open_needs": 1, "closed_needs": 0, "pledged_xof": 60000, "simulated": True}


def test_idempotent_pledge(client, make):
    committee = make(Role.COMMITTEE)
    rep, did = approved_daara(client, committee)
    nid = open_need(client, rep, committee, did)
    donor = make()
    h = {**donor.h, "Idempotency-Key": "pledge-key-123"}
    first = client.post(f"/impact/needs/{nid}/pledges", json={"amount_xof": 5000}, headers=h).json()
    again = client.post(f"/impact/needs/{nid}/pledges", json={"amount_xof": 5000}, headers=h).json()
    assert first["id"] == again["id"]
    assert len(client.get("/impact/my/pledges", headers=donor.h).json()) == 1


def test_concurrent_pledges_never_exceed_target(client, make):
    committee = make(Role.COMMITTEE)
    rep, did = approved_daara(client, committee)
    nid = open_need(client, rep, committee, did, {**NEED, "target_xof": 10000})
    donors = [make() for _ in range(6)]
    codes = []

    def go(d):
        codes.append(client.post(f"/impact/needs/{nid}/pledges", json={"amount_xof": 3000}, headers=d.h).status_code)

    threads = [threading.Thread(target=go, args=(d,)) for d in donors]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    assert sorted(codes) == [201, 201, 201, 409, 409, 409]
    assert client.get(f"/impact/needs/{nid}").json()["pledged_xof"] == 9000


def test_report_closes_need_and_donors_read_it(client, make):
    committee = make(Role.COMMITTEE)
    rep, did = approved_daara(client, committee)
    nid = open_need(client, rep, committee, did)
    donor = make()
    client.post(f"/impact/needs/{nid}/pledges", json={"amount_xof": 100000}, headers=donor.h)
    # a need with promises cannot be withdrawn; it is closed with a report
    assert client.post(f"/impact/needs/{nid}/withdraw", headers=rep.h).status_code == 409
    assert client.post(f"/impact/needs/{nid}/close", json={"report": "court"}, headers=rep.h).status_code == 422
    r = client.post(f"/impact/needs/{nid}/close", json={"report": REPORT}, headers=rep.h)
    assert r.json()["status"] == "closed"
    mine = client.get("/impact/my/pledges", headers=donor.h).json()
    assert mine[0]["need"]["report"] == REPORT and mine[0]["status"] == "promised"
    pid = mine[0]["id"]
    assert client.post(f"/impact/pledges/{pid}/cancel", headers=donor.h).status_code == 409
    assert client.get("/impact/summary").json()["closed_needs"] == 1


def test_withdraw_without_pledges_and_committee_close(client, make):
    committee = make(Role.COMMITTEE)
    rep, did = approved_daara(client, committee)
    n1 = open_need(client, rep, committee, did)
    assert client.post(f"/impact/needs/{n1}/withdraw", headers=rep.h).json()["status"] == "withdrawn"
    n2 = open_need(client, rep, committee, did)
    donor = make()
    client.post(f"/impact/needs/{n2}/pledges", json={"amount_xof": 2000}, headers=donor.h)
    assert client.put(f"/impact/review/needs/{n2}", json={"status": "closed"}, headers=committee.h).status_code == 422
    r = client.put(f"/impact/review/needs/{n2}", json={"status": "closed", "note": "Besoin en double"},
                   headers=committee.h)
    assert r.json()["status"] == "closed" and r.json()["pledged_xof"] == 0
    assert client.get("/impact/my/pledges", headers=donor.h).json()[0]["status"] == "cancelled"


def test_suspension_hides_daara_and_needs(client, make):
    committee = make(Role.COMMITTEE)
    rep, did = approved_daara(client, committee)
    nid = open_need(client, rep, committee, did)
    assert client.put(f"/impact/review/daaras/{did}", json={"status": "suspended"},
                      headers=committee.h).status_code == 422
    client.put(f"/impact/review/daaras/{did}", json={"status": "suspended", "note": "Vérification en cours"},
               headers=committee.h)
    assert client.get("/impact/daaras").json() == [] and client.get("/impact/needs").json() == []
    assert client.post(f"/impact/needs/{nid}/pledges", json={"amount_xof": 500}, headers=make().h).status_code == 404
    assert client.post(f"/impact/daaras/{did}/needs", json=NEED, headers=rep.h).status_code == 403
    assert client.put(f"/impact/daaras/{did}", json=DAARA, headers=rep.h).status_code == 409
    with SessionLocal() as db:
        assert db.scalars(select(RoleAssignment).where(RoleAssignment.user_id == rep.id)).all() == []
    client.put(f"/impact/review/daaras/{did}", json={"status": "approved"}, headers=committee.h)
    assert [n["id"] for n in client.get("/impact/needs").json()] == [nid]


def test_renaming_an_approved_daara_goes_back_to_review(client, make):
    committee = make(Role.COMMITTEE)
    rep, did = approved_daara(client, committee)
    assert client.put(f"/impact/daaras/{did}", json={**DAARA, "learners_count": 70},
                      headers=rep.h).json()["status"] == "approved"
    assert client.put(f"/impact/daaras/{did}", json={**DAARA, "name": "Autre nom fictif"},
                      headers=rep.h).json()["status"] == "pending"
    assert client.get("/impact/daaras").json() == []


def test_no_ranking_and_no_child_data(client, make):
    committee = make(Role.COMMITTEE)
    _, z = approved_daara(client, committee, {**DAARA, "name": "Zawiya fictive"})
    rep, a = approved_daara(client, committee, {**DAARA, "name": "abc daara fictif"})
    big = open_need(client, rep, committee, a)
    donor = make()
    client.post(f"/impact/needs/{big}/pledges", json={"amount_xof": 90000}, headers=donor.h)
    # alphabetical, whatever the support received
    assert [d["name"] for d in client.get("/impact/daaras").json()] == ["abc daara fictif", "Zawiya fictive"]
    # nothing about who pledged, and no field for a child's name or photo
    need = client.get(f"/impact/needs/{big}").json()
    assert not {"donors", "pledges", "photo", "learners"} & set(need)
    assert not {"photo", "learners", "rep_user_id"} & set(client.get(f"/impact/daaras/{a}").json()["daara"])
    for path in ("/impact/daaras", "/impact/needs"):
        assert client.get(path, params={"sort": "pledged"}).status_code == 200  # unknown params are ignored
    with SessionLocal() as db:
        actions = set(db.scalars(select(AuditLog.action)).all())
    assert {"daara.proposed", "daara.approved", "need.created", "pledge.promised"} <= actions
