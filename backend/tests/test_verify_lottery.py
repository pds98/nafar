"""The public lottery page alone is enough for an outside observer to replay the draw."""

import copy
import json
import subprocess
import sys
from pathlib import Path

from app.models import Role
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
