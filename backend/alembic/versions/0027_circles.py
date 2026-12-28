"""Group Quran (khatm) and group prayer: open to anyone with the link, no community profile."""
import sqlalchemy as sa
from sqlalchemy.dialects.postgresql import JSONB

from alembic import op

revision = "0027"
down_revision = "0026"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "circles",
        sa.Column("id", sa.Uuid(), primary_key=True),
        sa.Column("kind", sa.String(10), nullable=False),
        sa.Column("owner", sa.Uuid(), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
        sa.Column("body", JSONB(), nullable=False),
        sa.Column("starts_at", sa.DateTime(timezone=True)),
        sa.Column("reminded", sa.Boolean(), nullable=False, server_default=sa.false()),
        sa.Column("created", sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint("kind IN ('khatm', 'prayer')", name="circle_kind"),
        sa.CheckConstraint("kind <> 'prayer' OR starts_at IS NOT NULL", name="circle_prayer_time"),
    )
    op.create_index("ix_circle_members", "circles", [sa.text("(body -> 'members')")], postgresql_using="gin")
    op.create_index("ix_circle_due", "circles", ["starts_at"],
                    postgresql_where=sa.text("kind = 'prayer' AND NOT reminded"))


def downgrade():
    op.drop_table("circles")
