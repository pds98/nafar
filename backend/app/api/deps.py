import uuid
from dataclasses import dataclass

from fastapi import Depends, Header, Request
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy.orm import Session, selectinload

from app.db import get_db
from app.errors import DomainError, forbidden
from app.models import RoleAssignment, User
from app.rbac import P, Target, has_permission
from app.security import decode_access_token

bearer = HTTPBearer(auto_error=False)


@dataclass
class Principal:
    user: User
    assignments: list[RoleAssignment]

    @property
    def id(self) -> uuid.UUID:
        return self.user.id

    def can(self, perm: P, target: Target | None = None) -> bool:
        return has_permission(self.assignments, perm, target)

    def require(self, perm: P, target: Target | None = None) -> None:
        if not self.can(perm, target):
            raise forbidden(f"Missing permission {perm.value}")


def current_principal_optional(
    request: Request, creds: HTTPAuthorizationCredentials | None = Depends(bearer), db: Session = Depends(get_db)
) -> Principal | None:
    if creds is None:
        return None
    decoded = decode_access_token(creds.credentials)
    if decoded is None:
        raise DomainError(401, "invalid_token", "Invalid or expired token")
    user_id, version = decoded
    q = db.query(User).options(selectinload(User.roles)).filter(User.id == user_id)
    if request.method not in ("GET", "HEAD", "OPTIONS"):
        # Deleting the account waits for a write under way, and a write that comes behind it is refused.
        q = q.with_for_update(read=True, key_share=True, of=User)
    user = q.first()
    if user is None or not user.is_active or user.token_version != version:
        raise DomainError(401, "invalid_token", "Invalid or expired token")
    return Principal(user=user, assignments=list(user.roles))


def current_principal(principal: Principal | None = Depends(current_principal_optional)) -> Principal:
    if principal is None:
        raise DomainError(401, "not_authenticated", "Authentication required")
    return principal


def idempotency_key(idempotency_key: str | None = Header(default=None, alias="Idempotency-Key")) -> str | None:
    return idempotency_key
