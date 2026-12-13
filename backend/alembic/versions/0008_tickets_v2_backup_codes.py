"""Tickets v2: SMS backup codes on applications, flagged offline scan conflicts.

Revision ID: 0008
Revises: 0007
"""
import sqlalchemy as sa

from alembic import op

revision = "0008"
down_revision = "0007"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("applications", sa.Column("backup_code_lookup", sa.String(64), nullable=True))
    op.add_column("applications", sa.Column("backup_code_offline", sa.String(64), nullable=True))
    op.create_unique_constraint("uq_app_backup_code", "applications", ["event_venue_id", "backup_code_lookup"])
    op.add_column("scans", sa.Column("method", sa.String(8), nullable=False, server_default="qr"))
    op.add_column("scans", sa.Column("flagged", sa.Boolean(), nullable=False, server_default=sa.false()))
    op.add_column("scans", sa.Column("reviewed_by", sa.Uuid(), sa.ForeignKey("users.id"), nullable=True))
    op.add_column("scans", sa.Column("review_note", sa.Text(), nullable=True))
    op.create_index("ix_scans_flagged", "scans", ["flagged"])
    op.add_column("tickets", sa.Column("state_at", sa.DateTime(timezone=True), nullable=True))


def downgrade() -> None:
    op.drop_column("tickets", "state_at")
    op.drop_index("ix_scans_flagged", table_name="scans")
    op.drop_column("scans", "review_note")
    op.drop_column("scans", "reviewed_by")
    op.drop_column("scans", "flagged")
    op.drop_column("scans", "method")
    op.drop_constraint("uq_app_backup_code", "applications", type_="unique")
    op.drop_column("applications", "backup_code_offline")
    op.drop_column("applications", "backup_code_lookup")
