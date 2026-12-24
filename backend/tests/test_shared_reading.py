import uuid

import pytest

from app.api.gatherings import Formula, allocate
from app.errors import DomainError
from tests.test_connect import member


@pytest.mark.parametrize("unit,total,n", [("juz", 30, 4), ("juz", 30, 5), ("hizb", 60, 6), ("verse", 6236, 7)])
def test_partition(unit, total, n):
    ids = [uuid.uuid4() for _ in range(n)]
    plan = Formula(label="Coran", people=ids, unit=unit, total=total)
    task, = allocate([plan], {str(u): "M" for u in ids})
    cursor = 1
    for u in map(str, ids):
        assert task["starts"][u] == cursor
        cursor += task["shares"][u]
    assert cursor == total + 1
    sizes = list(task["shares"].values())
    assert max(sizes) - min(sizes) <= 1
    with pytest.raises(DomainError):
        allocate([plan.model_copy(update={"first": 2})], {str(u): "M" for u in ids})


def test_reading_private(client):
    host, reader = member(client, "Host test"), member(client, "Reader test")
    cid = client.post("/dhikr", headers=host.h, json={"name": "Lecture"}).json()["id"]
    path = "/dhikr/" + cid
    assert client.post(path, headers=reader.h, json={"action": "join"}).status_code == 200
    plan = {"unit": "verse", "label": "Coran", "first": 8, "total": 5, "people": [str(host.id), str(reader.id)]}
    assert client.post(path, headers=host.h, json={"action": "launch", "formulas": [plan]}).status_code == 200
    item = client.get(path, headers=reader.h).json()["tasks"][0]
    assert item["starts"] == {str(reader.id): 11}
    assert item["shares"] == {str(reader.id): 2}
    assert client.post(path, headers=reader.h, json={"action": "done"}).status_code == 409
    assert client.post(path, headers=reader.h, json={"action": "count", "count": 2}).status_code == 200
    assert client.post(path, headers=reader.h, json={"action": "done"}).status_code == 200


def test_separate_dhikr_shares():
    ids = [uuid.uuid4() for _ in range(5)]
    tasks = allocate([
        Formula(label="Basmala", total=100, people=ids),
        Formula(label="Astaghfirullah", total=100, people=ids[1:]),
        Formula(label="Autre", total=100, people=ids[::2]),
    ], {str(u): "M" for u in ids})
    assert list(tasks[0]["shares"].values()) == [20] * 5
    assert list(tasks[1]["shares"].values()) == [25] * 4
    assert list(tasks[2]["shares"].values()) == [33, 33, 34]
    assert str(ids[1]) not in tasks[2]["shares"]
