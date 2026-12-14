"""Pilot providers: SMS outbox delivery state (attempts, lease, provider reference, last error).

Revision ID: 0011
Revises: 0010
"""

import sqlalchemy as sa

from alembic import op

revision = "0011"
down_revision = "0010"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("notification_outbox", sa.Column("attempts", sa.Integer(), server_default="0", nullable=False))
    op.add_column("notification_outbox", sa.Column("claimed_at", sa.DateTime(timezone=True), nullable=True))
    op.add_column("notification_outbox", sa.Column("provider_ref", sa.String(length=80), nullable=True))
    op.add_column("notification_outbox", sa.Column("last_error", sa.String(length=200), nullable=True))
    op.create_index("ix_outbox_due", "notification_outbox", ["created_at"], unique=False,
                    postgresql_where=sa.text("status IN ('queued', 'sending')"))


def downgrade() -> None:
    op.drop_index("ix_outbox_due", table_name="notification_outbox",
                  postgresql_where=sa.text("status IN ('queued', 'sending')"))
    op.drop_column("notification_outbox", "last_error")
    op.drop_column("notification_outbox", "provider_ref")
    op.drop_column("notification_outbox", "claimed_at")
    op.drop_column("notification_outbox", "attempts")
