"""Self-hosted video (MediaMTX): private videos, and replays of recitals sent from a phone.

Revision ID: 0021
Revises: 0020
Create Date: 2026-12-20 18:00:00
"""
import sqlalchemy as sa

from alembic import op

revision = '0021'
down_revision = '0020'
branch_labels = None
depends_on = None

OLD = "'uploading', 'processing', 'pending_review', 'published', 'rejected', 'removed'"
NEW = "'uploading', 'processing', 'pending_review', 'published', 'private', 'rejected', 'removed'"


def upgrade() -> None:
    op.add_column('clips', sa.Column('private', sa.Boolean(), server_default='false', nullable=False))
    op.drop_constraint('clip_status', 'clips', type_='check')
    op.create_check_constraint('clip_status', 'clips', f"status IN ({NEW})")
    # MediaMTX records WebRTC (phone) lives too: a replay no longer needs an encoder.
    op.drop_constraint('recital_replay_needs_encoder', 'recitals', type_='check')


def downgrade() -> None:
    op.execute("UPDATE recitals SET keep_replay = false WHERE broadcast <> 'encoder'")
    op.create_check_constraint('recital_replay_needs_encoder', 'recitals', "broadcast = 'encoder' OR NOT keep_replay")
    op.execute("UPDATE clips SET status = 'removed' WHERE status = 'private'")
    op.drop_constraint('clip_status', 'clips', type_='check')
    op.create_check_constraint('clip_status', 'clips', f"status IN ({OLD})")
    op.drop_column('clips', 'private')
