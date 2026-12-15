"""Nafar Impact: daaras validated by the committee, their needs (validated too) and simulated
pledges. No learner profile, no child's name or photo.

Revision ID: 0014
Revises: 0013
"""

import sqlalchemy as sa

from alembic import op

revision = '0014'
down_revision = '0013'
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table('daaras',
    sa.Column('id', sa.Uuid(), nullable=False),
    sa.Column('rep_user_id', sa.Uuid(), nullable=False),
    sa.Column('name', sa.String(length=160), nullable=False),
    sa.Column('region', sa.String(length=100), nullable=False),
    sa.Column('city', sa.String(length=100), nullable=False),
    sa.Column('description', sa.Text(), nullable=False),
    sa.Column('riwayat', sa.JSON(), nullable=False),
    sa.Column('languages', sa.JSON(), nullable=False),
    sa.Column('learners_count', sa.Integer(), nullable=False),
    sa.Column('teachers_count', sa.Integer(), nullable=False),
    sa.Column('charter_version', sa.String(length=20), nullable=False),
    sa.Column('status', sa.Enum('pending', 'approved', 'rejected', 'suspended', name='daara_status', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('review_note', sa.Text(), nullable=False),
    sa.Column('reviewed_by', sa.Uuid(), nullable=True),
    sa.Column('reviewed_at', sa.DateTime(timezone=True), nullable=True),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.CheckConstraint('learners_count BETWEEN 0 AND 5000', name='daara_learners_range'),
    sa.CheckConstraint('teachers_count BETWEEN 0 AND 500', name='daara_teachers_range'),
    sa.ForeignKeyConstraint(['rep_user_id'], ['users.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['reviewed_by'], ['users.id'], ),
    sa.PrimaryKeyConstraint('id')
    )
    op.create_index(op.f('ix_daaras_rep_user_id'), 'daaras', ['rep_user_id'], unique=False)
    op.create_index(op.f('ix_daaras_status'), 'daaras', ['status'], unique=False)
    op.create_table('daara_needs',
    sa.Column('id', sa.Uuid(), nullable=False),
    sa.Column('daara_id', sa.Uuid(), nullable=False),
    sa.Column('title', sa.String(length=160), nullable=False),
    sa.Column('description', sa.Text(), nullable=False),
    sa.Column('category', sa.Enum('food', 'books', 'lighting', 'water', 'health', 'shelter', 'teacher_support', 'other', name='need_category', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('target_xof', sa.Integer(), nullable=False),
    sa.Column('pledged_xof', sa.Integer(), nullable=False),
    sa.Column('learners_helped', sa.Integer(), nullable=False),
    sa.Column('status', sa.Enum('pending', 'open', 'funded', 'closed', 'rejected', 'withdrawn', name='need_status', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('review_note', sa.Text(), nullable=False),
    sa.Column('reviewed_by', sa.Uuid(), nullable=True),
    sa.Column('reviewed_at', sa.DateTime(timezone=True), nullable=True),
    sa.Column('report', sa.Text(), nullable=False),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.Column('opened_at', sa.DateTime(timezone=True), nullable=True),
    sa.Column('closed_at', sa.DateTime(timezone=True), nullable=True),
    sa.CheckConstraint('learners_helped BETWEEN 0 AND 5000', name='need_learners_range'),
    sa.CheckConstraint('pledged_xof >= 0 AND pledged_xof <= target_xof', name='need_pledged_range'),
    sa.CheckConstraint('target_xof BETWEEN 1000 AND 50000000', name='need_target_range'),
    sa.ForeignKeyConstraint(['daara_id'], ['daaras.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['reviewed_by'], ['users.id'], ),
    sa.PrimaryKeyConstraint('id')
    )
    op.create_index(op.f('ix_daara_needs_daara_id'), 'daara_needs', ['daara_id'], unique=False)
    op.create_index(op.f('ix_daara_needs_status'), 'daara_needs', ['status'], unique=False)
    op.create_table('pledges',
    sa.Column('id', sa.Uuid(), nullable=False),
    sa.Column('need_id', sa.Uuid(), nullable=False),
    sa.Column('donor_user_id', sa.Uuid(), nullable=False),
    sa.Column('amount_xof', sa.Integer(), nullable=False),
    sa.Column('status', sa.Enum('promised', 'cancelled', name='pledge_status', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('simulated', sa.Boolean(), nullable=False),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.Column('cancelled_at', sa.DateTime(timezone=True), nullable=True),
    sa.CheckConstraint('amount_xof BETWEEN 500 AND 5000000', name='pledge_amount_range'),
    sa.ForeignKeyConstraint(['donor_user_id'], ['users.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['need_id'], ['daara_needs.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('id')
    )
    op.create_index(op.f('ix_pledges_donor_user_id'), 'pledges', ['donor_user_id'], unique=False)
    op.create_index(op.f('ix_pledges_need_id'), 'pledges', ['need_id'], unique=False)


def downgrade() -> None:
    op.drop_index(op.f('ix_pledges_need_id'), table_name='pledges')
    op.drop_index(op.f('ix_pledges_donor_user_id'), table_name='pledges')
    op.drop_table('pledges')
    op.drop_index(op.f('ix_daara_needs_status'), table_name='daara_needs')
    op.drop_index(op.f('ix_daara_needs_daara_id'), table_name='daara_needs')
    op.drop_table('daara_needs')
    op.drop_index(op.f('ix_daaras_status'), table_name='daaras')
    op.drop_index(op.f('ix_daaras_rep_user_id'), table_name='daaras')
    op.drop_table('daaras')
