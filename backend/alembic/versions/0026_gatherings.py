"""Private dhikr circles, live contests and one ballot per voter."""
import sqlalchemy as sa
from sqlalchemy.dialects.postgresql import JSONB

from alembic import op

revision = "0026"
down_revision = "0025"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "gatherings",
        sa.Column("id", sa.Uuid(), primary_key=True),
        sa.Column("owner", sa.Uuid(), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
        sa.Column("recital", sa.Uuid(), sa.ForeignKey("recitals.id", ondelete="CASCADE"), unique=True),
        sa.Column("body", JSONB(), nullable=False),
        sa.Column("voice", sa.LargeBinary()),
        sa.Column("created", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index("ix_gather_members", "gatherings", [sa.text("(body -> 'members')")], postgresql_using="gin")
    op.create_table(
        "contest_ballots",
        sa.Column("session_id", sa.Uuid(), sa.ForeignKey("gatherings.id", ondelete="CASCADE"), primary_key=True),
        sa.Column("voter", sa.Uuid(), sa.ForeignKey("users.id", ondelete="CASCADE"), primary_key=True),
        sa.Column("candidate", sa.Uuid(), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
        sa.Column("score", sa.Integer(), nullable=False),
        sa.Column("comment", sa.String(300), nullable=False),
        sa.CheckConstraint("score BETWEEN 1 AND 5"),
    )


def downgrade():
    op.drop_table("contest_ballots")
    op.drop_table("gatherings")
