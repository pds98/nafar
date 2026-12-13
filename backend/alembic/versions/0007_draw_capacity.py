"""Record the venue capacity available to each lottery draw, so the draw can be replayed offline.

Revision ID: 0007
Revises: 0006
"""
import sqlalchemy as sa

from alembic import op

revision = "0007"
down_revision = "0006"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("allocation_runs", sa.Column("draw_capacity", sa.Integer(), nullable=True))


def downgrade() -> None:
    op.drop_column("allocation_runs", "draw_capacity")
