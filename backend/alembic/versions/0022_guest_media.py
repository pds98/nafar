"""Guests on stage send their own camera and microphone (WebRTC path on the live server).

Revision ID: 0022
Revises: 0021
Create Date: 2026-12-20 23:30:00
"""
import sqlalchemy as sa

from alembic import op

revision = '0022'
down_revision = '0021'
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column('speak_requests', sa.Column('media_ref', sa.String(64), nullable=True))
    op.create_index('ix_speak_media_ref', 'speak_requests', ['media_ref'], unique=True,
                    postgresql_where=sa.text('media_ref IS NOT NULL'))


def downgrade() -> None:
    op.drop_index('ix_speak_media_ref', 'speak_requests')
    op.drop_column('speak_requests', 'media_ref')
