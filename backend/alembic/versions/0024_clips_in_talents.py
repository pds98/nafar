"""Videos their author adds to the Talents page.

Revision ID: 0024
Revises: 0023
Create Date: 2026-12-22 08:30:00
"""
import sqlalchemy as sa

from alembic import op

revision = '0024'
down_revision = '0023'
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column('clips', sa.Column('in_talents', sa.Boolean(), nullable=False, server_default='false'))
    # Videos people already published themselves (not replays) open the Talents page.
    op.execute("UPDATE clips SET in_talents = true WHERE kind = 'upload' AND NOT private")


def downgrade() -> None:
    op.drop_column('clips', 'in_talents')
