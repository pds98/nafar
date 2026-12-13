import os

os.environ.setdefault("NAFAR_DATABASE_URL", "postgresql+psycopg://nafar:nafar@localhost:5432/nafar_test")
os.environ.setdefault("NAFAR_REDIS_URL", "redis://localhost:6379/15")
if "NAFAR_MEDIA_DIR" not in os.environ:  # audition files of the test run stay out of the repo
    import tempfile

    os.environ["NAFAR_MEDIA_DIR"] = tempfile.mkdtemp(prefix="nafar-media-")

import uuid  # noqa: E402
from dataclasses import dataclass  # noqa: E402

import pytest  # noqa: E402
from alembic.config import Config  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402
from sqlalchemy import text  # noqa: E402

from alembic import command  # noqa: E402
from app.db import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.models import Role, RoleAssignment, ScopeType, User  # noqa: E402
from app.security import create_access_token, hash_password  # noqa: E402

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


@pytest.fixture(scope="session", autouse=True)
def migrated_db():
    cfg = Config(os.path.join(HERE, "alembic.ini"))
    cfg.set_main_option("script_location", os.path.join(HERE, "alembic"))
    command.downgrade(cfg, "base")
    command.upgrade(cfg, "head")
    yield


@pytest.fixture(autouse=True)
def clean_tables():
    from app.ratelimit import _client

    _client().flushdb()  # test Redis DB only (NAFAR_REDIS_URL defaults to db 15 in tests)
    yield
    names = ", ".join(t.name for t in Base.metadata.sorted_tables)
    with engine.begin() as conn:
        conn.execute(text("SET LOCAL session_replication_role = replica"))  # test-only: bypass audit guards
        conn.execute(text(f"TRUNCATE {names} CASCADE"))


@pytest.fixture
def client():
    return TestClient(app)


@dataclass
class Actor:
    id: uuid.UUID
    token: str

    @property
    def h(self) -> dict:
        return {"Authorization": f"Bearer {self.token}"}


def make_user(role: Role | None = Role.LISTENER, scope_type=ScopeType.PLATFORM, scope_id=None, name=None) -> Actor:
    with SessionLocal() as db:
        u = User(full_name=name or f"Test {uuid.uuid4().hex[:6]}", email=f"{uuid.uuid4().hex[:10]}@example.test",
                 password_hash=hash_password("password123"))
        if role is not None:
            u.roles.append(RoleAssignment(role=role, scope_type=scope_type, scope_id=scope_id))
        db.add(u)
        db.commit()
        return Actor(u.id, create_access_token(u.id))


def add_role(actor: Actor, role: Role, scope_type=ScopeType.PLATFORM, scope_id=None) -> None:
    with SessionLocal() as db:
        db.add(RoleAssignment(user_id=actor.id, role=role, scope_type=scope_type, scope_id=scope_id))
        db.commit()


@pytest.fixture
def make():
    return make_user
