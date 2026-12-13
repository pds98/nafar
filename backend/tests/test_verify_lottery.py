"""The public lottery page alone is enough for an outside observer to replay the draw."""

import copy
import hashlib
import json
import subprocess
import sys
import uuid
from pathlib import Path

from sqlalchemy import select, update

from app.db import SessionLocal
from app.models import AllocationCategory, Application, Role
from tests.conftest import make_user
from tests.helpers import apply, build_world, commit_close_draw
from tools.verify_lottery import verify

TOOL = Path(__file__).resolve().parents[1] / "tools" / "verify_lottery.py"


def drawn_run(client):
    w = build_world(client, capacity=12, quotas={"accessibility": 4, "families": 8})
    for i in range(30):
        apply(client, w, make_user(Role.LISTENER), party_size=1 + i % 4,
              category="accessibility" if i % 3 == 0 else "families")
    run = commit_close_draw(client, w, entropy="tirage-public-2027")
    # Observers read the public page, not the drawer's response.
    public = client.get(f"/allocation-runs/{run['id']}")
    assert public.status_code == 200
    return public.json()


def test_external_observer_replays_the_draw_exactly(client, tmp_path):
    run = drawn_run(client)
    assert run["draw_quotas"] == {"accessibility": 4, "families": 8}
    assert run["draw_capacity"] == 12
    assert run["algorithm_version"] == "nafar-lottery-v2"
    assert run["draw_category_order"] == ["accessibility", "families"]
    outcomes = {r["outcome"] for r in run["results"]}
    assert outcomes == {"selected", "waitlisted"}
    assert verify(run) == []

    # Same check as a stranger would run it: isolated interpreter, no NAFAR code on the path.
    saved = tmp_path / "run.json"
    saved.write_text(json.dumps(run))
    proc = subprocess.run([sys.executable, "-I", str(TOOL), str(saved)], capture_output=True, text=True,
                          cwd=tmp_path)
    assert proc.returncode == 0, proc.stdout + proc.stderr
    assert "OK" in proc.stdout


def test_replay_detects_tampering(client, tmp_path):
    run = drawn_run(client)

    def broken(mutate):
        bad = copy.deepcopy(run)
        mutate(bad)
        return verify(bad)

    # A different seed than the one committed.
    assert any("seed_hash" in e for e in broken(lambda r: r.update(seed="0" * 64)))
    # A different public entropy reorders the draw.
    assert any("order" in e for e in broken(lambda r: r.update(public_entropy="autre")))
    # Flipping one outcome breaks the replay and the results digest.
    def flip(r):
        r["results"][-1]["outcome"] = "selected" if r["results"][-1]["outcome"] == "waitlisted" else "waitlisted"
    errs = broken(flip)
    assert any("replay gives" in e for e in errs) and any("results_digest" in e for e in errs)
    # Dropping an entry (someone removed after registration closed).
    assert any("entries_digest" in e for e in broken(lambda r: r["results"].pop()))
    # An applicant moved to another category after registration closed.
    def move(r):
        r["results"][0]["category_code"] = "families" if r["results"][0]["category_code"] == "accessibility" \
            else "accessibility"
    assert any("entries_digest" in e for e in broken(move))
    # Categories drawn in another order than published.
    assert any("published order" in e for e in broken(lambda r: r["draw_category_order"].reverse()))
    # Entropy announced at commit but not used.
    assert any("entropy" in e for e in broken(lambda r: r.update(entropy_source="loto du 1er mars",
                                                                  public_entropy=None)))
    # Publishing different free seats than the draw really used.
    assert any("replay gives" in e for e in broken(lambda r: r["draw_quotas"].update(families=0)))
    assert any("replay gives" in e for e in broken(lambda r: r.update(draw_capacity=1)))

    bad = copy.deepcopy(run)
    bad["seed"] = "0" * 64
    saved = tmp_path / "bad.json"
    saved.write_text(json.dumps(bad))
    proc = subprocess.run([sys.executable, "-I", str(TOOL), str(saved)], capture_output=True, text=True,
                          cwd=tmp_path)
    assert proc.returncode == 1 and "FAILED" in proc.stdout


def test_undrawn_run_is_not_verifiable(client):
    w = build_world(client)
    apply(client, w, make_user(Role.LISTENER))
    r = client.post(f"/event-venues/{w.event_venue_id}/allocation/commit", headers=w.organizer.h)
    run = client.get(f"/allocation-runs/{r.json()['run_id']}").json()
    assert run["seed"] is None
    assert verify(run) == ["the lottery has not been drawn yet: the seed is only revealed at the draw"]


def test_server_refuses_to_draw_after_a_category_move(client):
    w = build_world(client, capacity=4, quotas={"accessibility": 2, "general": 2})
    a = make_user(Role.LISTENER)
    app_id = apply(client, w, a, category="general").json()["id"]
    r = client.post(f"/event-venues/{w.event_venue_id}/allocation/commit", headers=w.organizer.h)
    run_id = r.json()["run_id"]
    assert client.post(f"/events/{w.event_id}/close-registration", headers=w.organizer.h).status_code == 200
    with SessionLocal() as db:
        cat = db.scalars(select(AllocationCategory).where(
            AllocationCategory.event_venue_id == uuid.UUID(w.event_venue_id),
            AllocationCategory.code == "accessibility")).one()
        db.execute(update(Application).where(Application.id == uuid.UUID(app_id)).values(category_id=cat.id))
        db.commit()
    r = client.post(f"/allocation-runs/{run_id}/draw", headers=w.organizer2.h, json={"public_entropy": "x"})
    assert r.status_code == 409 and r.json()["detail"]["code"] == "entries_changed"


def test_early_v1_runs_replay_without_recorded_capacity(client):
    run = drawn_run(client)
    v1 = copy.deepcopy(run)
    v1.update(algorithm_version="nafar-lottery-v1", draw_capacity=None, draw_category_order=None)
    v1["entries_digest"] = hashlib.sha256("\n".join(sorted(
        f"{r['application_id_hash']}:{r['party_size']}" for r in v1["results"])).encode()).hexdigest()
    notes: list[str] = []
    assert verify(v1, notes) == [] and notes == []
    v1.update(draw_quotas=None)
    assert verify(v1, notes) == [] and any("not replayed" in n for n in notes)
    # v2 runs must carry everything.
    assert any("missing" in e for e in verify({**run, "draw_capacity": None}))


def test_plain_http_url_is_refused():
    import pytest

    from tools.verify_lottery import load

    with pytest.raises(SystemExit):
        load("http://api.example.org/allocation-runs/x")
