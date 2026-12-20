"""Recitals: broadcast from the phone or an encoder, and replays reviewed before publication.

Revision ID: 0017
Revises: 0016
Create Date: 2026-12-20 08:06:10.785588
"""
import sqlalchemy as sa

from alembic import op

revision = '0017'
down_revision = '0016'
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column('clips', sa.Column('recital_id', sa.Uuid(), nullable=True))
    op.create_index(op.f('ix_clips_recital_id'), 'clips', ['recital_id'], unique=False)
    op.create_foreign_key('fk_clips_recital_id', 'clips', 'recitals', ['recital_id'], ['id'], ondelete='SET NULL')
    op.add_column('recitals', sa.Column('broadcast', sa.Enum('phone', 'encoder', name='recital_broadcast',
                                                             native_enum=False, create_constraint=True, length=32),
                                        nullable=False, server_default='phone'))
    op.add_column('recitals', sa.Column('keep_replay', sa.Boolean(), nullable=False, server_default=sa.false()))
    op.add_column('recitals', sa.Column('replay_state', sa.String(length=20), nullable=False, server_default=''))
    op.add_column('recitals', sa.Column('replay_ref', sa.String(length=120), nullable=False, server_default=''))
    op.create_check_constraint('recital_replay_needs_encoder', 'recitals', "broadcast = 'encoder' OR NOT keep_replay")
    for col in ('broadcast', 'keep_replay', 'replay_state', 'replay_ref'):
        op.alter_column('recitals', col, server_default=None)
    # A replay can be several gigabytes.
    op.alter_column('clips', 'upload_length', type_=sa.BigInteger(), existing_type=sa.Integer(), existing_nullable=False)
    op.alter_column('clips', 'upload_offset', type_=sa.BigInteger(), existing_type=sa.Integer(), existing_nullable=False)


def downgrade() -> None:
    op.alter_column('clips', 'upload_offset', type_=sa.Integer(), existing_type=sa.BigInteger(), existing_nullable=False)
    op.alter_column('clips', 'upload_length', type_=sa.Integer(), existing_type=sa.BigInteger(), existing_nullable=False)
    op.drop_constraint('recital_replay_needs_encoder', 'recitals', type_='check')
    op.drop_column('recitals', 'replay_ref')
    op.drop_column('recitals', 'replay_state')
    op.drop_column('recitals', 'keep_replay')
    op.drop_column('recitals', 'broadcast')
    op.drop_constraint('fk_clips_recital_id', 'clips', type_='foreignkey')
    op.drop_index(op.f('ix_clips_recital_id'), table_name='clips')
    op.drop_column('clips', 'recital_id')
