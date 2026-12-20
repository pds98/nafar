"""The big night: arrival waves, door status for everyone, partner screenings, watch from here."""

from app.models import Role
from tests.conftest import make_user
from tests.helpers import build_world, commit_close_draw
from tests.test_tickets_offline import _confirm, _confirmed_party, _scan


def _waves(client, w):
    for gate, start, end, cap in (("Porte A", "17:00", "17:30", 3), ("Porte B", "17:00", "17:30", 2),
                                  ("Porte A", "17:30", "18:00", 10)):
        r = client.post(f"/event-venues/{w.event_venue_id}/waves", headers=w.organizer.h, json={
            "gate": gate, "starts_at": f"2027-03-01T{start}:00Z", "ends_at": f"2027-03-01T{end}:00Z",
            "capacity": cap})
        assert r.status_code == 201, r.text


def test_parties_get_the_earliest_wave_with_room_and_give_it_back(client):
    w = build_world(client, capacity=10)
    _waves(client, w)
    big, duo, solo = (_confirmed_party(client, w, size=n) for n in (3, 2, 2))
    commit_close_draw(client, w)
    got = {}
    for who in (big, duo, solo):
        t = _confirm(client, who)
        assert len({x["arrival_gate"] for x in t}) == 1  # a party arrives together
        got[who.id] = (t[0]["arrival_gate"], t[0]["arrival_from"][11:16])
    assert sorted(got.values()) == [("Porte A", "17:00"), ("Porte A", "17:30"), ("Porte B", "17:00")]
    waves = client.get(f"/event-venues/{w.event_venue_id}/waves", headers=w.organizer.h).json()
    assert [x["assigned"] for x in waves] == [3, 2, 2]
    assert all(x["assigned"] <= x["capacity"] for x in waves)
    # declining gives the wave back; a used wave cannot be deleted
    app = client.get("/me/applications", headers=big.h).json()[0]
    assert client.post(f"/applications/{app['id']}/decline", headers=big.h).status_code == 200
    waves = client.get(f"/event-venues/{w.event_venue_id}/waves", headers=w.organizer.h).json()
    assert sum(x["assigned"] for x in waves) == 4
    used = next(x for x in waves if x["assigned"])
    assert client.delete(f"/event-venues/{w.event_venue_id}/waves/{used['id']}",
                         headers=w.organizer.h).json()["detail"]["code"] == "wave_in_use"
    listener = make_user(Role.LISTENER)
    assert client.post(f"/event-venues/{w.event_venue_id}/waves", headers=listener.h, json={
        "gate": "X", "starts_at": "2027-03-01T17:00:00Z", "ends_at": "2027-03-01T18:00:00Z",
        "capacity": 5}).status_code == 403


def test_tonight_says_full_do_not_come_and_where_else_to_watch(client):
    w = build_world(client, capacity=4)
    parties = [_confirmed_party(client, w, size=2) for _ in range(2)]
    commit_close_draw(client, w)
    tickets = [t for who in parties for t in _confirm(client, who)]
    t = client.get(f"/events/{w.event_id}/tonight").json()  # public, no account needed
    v = t["venues"][0]
    assert v["sold_out"] is True and v["door"] == "open" and v["fill_percent"] == 0
    assert "user" not in str(t) and t["remote_enabled"] is True
    for x in tickets[:3]:
        assert _scan(client, w, qr_payload=x["qr_payload"]).json()["result"] == "accepted"
    v = client.get(f"/events/{w.event_id}/tonight").json()["venues"][0]
    assert v["door"] == "filling" and v["fill_percent"] == 75
    assert _scan(client, w, qr_payload=tickets[3]["qr_payload"]).json()["result"] == "accepted"
    assert client.get(f"/events/{w.event_id}/tonight").json()["venues"][0]["door"] == "full"
    # the venue team closes the doors with a message, then goes back to automatic
    r = client.put(f"/event-venues/{w.event_venue_id}/door", headers=w.venue_manager.h,
                   json={"status": "closed", "message": "Portes fermées : regardez sur l'écran du centre de Pikine."})
    assert r.status_code == 200 and r.json()["door"] == "closed" and r.json()["door_setting"] == "closed"
    assert client.get(f"/event-venues/{w.event_venue_id}/door").json()["door"] == "closed"
    assert client.get(f"/events/{w.event_id}/tonight").json()["venues"][0]["message"].startswith("Portes")
    assert client.put(f"/event-venues/{w.event_venue_id}/door", headers=make_user(Role.LISTENER).h,
                      json={"status": "open"}).status_code == 403
    # a partner centre with a giant screen is listed after the main venues
    assert client.put(f"/event-venues/{w.event_venue_id}/screening", headers=w.organizer.h,
                      json={"screening": True}).json() == {"screening": True}
    assert client.get(f"/events/{w.event_id}/tonight").json()["venues"][0]["screening"] is True
