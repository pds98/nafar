from app.api.gatherings import challenge


def test_consent_ties_and_unequal_shares():
    data = {"members": {"a": "A", "b": "B", "c": "C", "d": "D"},
            "tasks": [{"shares": {"a": 20, "b": 10, "c": 1, "d": 4},
                       "counts": {"a": 10, "b": 5, "c": 1}}]}
    assert challenge(data) == []
    data["ranked"] = ["a", "b", "d"]
    assert challenge(data) == [{"name": "A", "place": 1, "score": 50},
                               {"name": "B", "place": 1, "score": 50},
                               {"name": "D", "place": 3, "score": 0}]
    data["ranked"].remove("a")
    assert challenge(data)[0]["name"] == "B"
