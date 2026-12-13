"""Record the venue capacity and category order of each lottery draw, so it can be replayed offline.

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
    op.add_column("allocation_runs", sa.Column("draw_category_order", sa.JSON(), nullable=True))


def downgrade() -> None:
    op.drop_column("allocation_runs", "draw_category_order")
    op.drop_column("allocation_runs", "draw_capacity")
