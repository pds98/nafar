"""Idempotent POSTs via the `Idempotency-Key` header.

The key row is inserted in the SAME transaction as the business change. A concurrent
duplicate blocks on the primary key until the first transaction finishes, then replays
the stored response. If the first attempt fails, its key row is rolled back with it, so
the client can retry with the same key.
"""

import json
import uuid
from collections.abc import Callable

from pydantic import BaseModel
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app.errors import DomainError
from app.models import IdempotencyRecord
from app.security import sha256_hex


def idempotency_hash(route: str, body: dict) -> str:
    return sha256_hex(route + "|" + json.dumps(body, sort_keys=True, default=str))


def run_idempotent(
    db: Session,
    *,
    user_id: uuid.UUID,
    key: str | None,
    route: str,
    body: dict,
    fn: Callable[[], BaseModel],
) -> dict:
    if key is None:
        try:
            result = fn().model_dump(mode="json")
            db.commit()
            return result
        except Exception:
            db.rollback()
            raise
    if not (8 <= len(key) <= 100):
        raise DomainError(400, "bad_idempotency_key", "Idempotency-Key must be 8-100 characters")

    request_hash = idempotency_hash(route, body)
    inserted = db.execute(
        insert(IdempotencyRecord)
        .values(user_id=user_id, key=key, route=route, request_hash=request_hash)
        .on_conflict_do_nothing()
        .returning(IdempotencyRecord.key)
    ).first()

    if inserted is None:
        rec = db.get(IdempotencyRecord, (user_id, key))
        db.rollback()
        if rec is None or rec.route != route or rec.request_hash != request_hash:
            raise DomainError(422, "idempotency_key_reused", "This Idempotency-Key was used for a different request")
        return rec.response  # type: ignore[return-value]

    try:
        result = fn().model_dump(mode="json")
        db.query(IdempotencyRecord).filter_by(user_id=user_id, key=key).update(
            {"status_code": 200, "response": result}
        )
        db.commit()
        return result
    except Exception:
        db.rollback()
        raise
