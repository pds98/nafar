"""Blocking someone: neither sees the other any more (videos, comments, messages, lives, search).

The person blocked is never told. Moderators keep seeing everything where they moderate.
"""

import uuid

from sqlalchemy import exists, or_, select
from sqlalchemy.orm import Session

from app.models import UserBlock


def hidden(user_id: uuid.UUID):
    """The people this member does not see: `Model.author_id.not_in(hidden(me))`."""
    return select(UserBlock.blocked_id).where(UserBlock.blocker_id == user_id).union(
        select(UserBlock.blocker_id).where(UserBlock.blocked_id == user_id))


def blocked_between(db: Session, a: uuid.UUID, b: uuid.UUID) -> bool:
    return bool(db.scalar(select(exists().where(or_(
        (UserBlock.blocker_id == a) & (UserBlock.blocked_id == b),
        (UserBlock.blocker_id == b) & (UserBlock.blocked_id == a))))))
