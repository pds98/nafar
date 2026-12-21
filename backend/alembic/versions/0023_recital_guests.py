"""People a host invites by name to a recital (at most five).

Revision ID: 0023
Revises: 0022
Create Date: 2026-12-21 08:00:00
"""
import sqlalchemy as sa

from alembic import op

revision = '0023'
down_revision = '0022'
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        'recital_guests',
        sa.Column('recital_id', sa.Uuid(), sa.ForeignKey('recitals.id', ondelete='CASCADE'), primary_key=True),
        sa.Column('user_id', sa.Uuid(), sa.ForeignKey('users.id', ondelete='CASCADE'), primary_key=True),
        sa.Column('invited_by', sa.Uuid(), sa.ForeignKey('users.id'), nullable=False),
        sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index('ix_recital_guests_user_id', 'recital_guests', ['user_id'])


def downgrade() -> None:
    op.drop_index('ix_recital_guests_user_id', 'recital_guests')
    op.drop_table('recital_guests')
