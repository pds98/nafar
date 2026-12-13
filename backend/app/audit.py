import uuid
from typing import Any

from sqlalchemy.orm import Session

from app.models import AuditLog


def audit(db: Session, actor_id: uuid.UUID | None, action: str, entity_type: str, entity_id: Any, **data: Any) -> None:
    """Add an audit row to the current transaction (committed together with the change it describes)."""
    db.add(
        AuditLog(
            actor_id=actor_id,
            action=action,
            entity_type=entity_type,
            entity_id=str(entity_id),
            data={k: (str(v) if isinstance(v, uuid.UUID) else v) for k, v in data.items()},
        )
    )
