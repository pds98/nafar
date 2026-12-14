"""Give a platform-wide role to an existing account (first administrators of a new server).

The person first signs in once from the app (phone + SMS code), then an operator runs:
    docker compose exec api python -m tools.grant_role +221771234567 platform_admin
Only platform-scoped roles are granted here; scoped roles (an event, a venue, a competition)
are given from the admin console. Every grant is written to the audit log.
"""

import argparse
import sys

from sqlalchemy import or_, select

from app.audit import audit
from app.db import SessionLocal
from app.models import Role, RoleAssignment, ScopeType, User
from app.phone import looks_like_phone, normalize_phone


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("contact", help="phone (E.164) or e-mail of an existing account")
    ap.add_argument("role", choices=[r.value for r in Role])
    args = ap.parse_args(argv)
    contact = normalize_phone(args.contact) if looks_like_phone(args.contact) else args.contact.strip().lower()
    with SessionLocal() as db:
        user = db.scalars(select(User).where(or_(User.phone == contact, User.email == contact))).first()
        if user is None:
            print("no account with this phone or e-mail: sign in once from the app first", file=sys.stderr)
            return 1
        role = Role(args.role)
        if any(a.role == role and a.scope_type == ScopeType.PLATFORM for a in user.roles):
            print("already granted")
            return 0
        user.roles.append(RoleAssignment(role=role, scope_type=ScopeType.PLATFORM))
        db.flush()
        audit(db, None, "role.granted_cli", "user", user.id, role=role.value)
        db.commit()
    print(f"granted {role.value} (platform-wide)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
