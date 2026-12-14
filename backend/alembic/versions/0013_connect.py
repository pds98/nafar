"""Nafar Connect: community profiles (adults), family / community / regional rooms, members and
bans, posts and likes, room lives (with parental consent and review when a child appears), reports.

Revision ID: 0013
Revises: 0012
"""

import sqlalchemy as sa

from alembic import op

revision = "0013"
down_revision = "0012"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table('connect_profiles',
    sa.Column('user_id', sa.Uuid(), nullable=False),
    sa.Column('display_name', sa.String(length=80), nullable=False),
    sa.Column('region', sa.String(length=100), nullable=False),
    sa.Column('country', sa.String(length=2), nullable=True),
    sa.Column('adult_confirmed_at', sa.DateTime(timezone=True), nullable=False),
    sa.Column('rules_version', sa.String(length=20), nullable=False),
    sa.Column('status', sa.Enum('active', 'banned', name='connect_status', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('status_reason', sa.Text(), nullable=False),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.ForeignKeyConstraint(['user_id'], ['users.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('user_id')
    )
    op.create_table('rooms',
    sa.Column('id', sa.Uuid(), nullable=False),
    sa.Column('kind', sa.Enum('family', 'community', 'regional', name='room_kind', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('name', sa.String(length=120), nullable=False),
    sa.Column('description', sa.Text(), nullable=False),
    sa.Column('language', sa.String(length=8), nullable=False),
    sa.Column('region', sa.String(length=100), nullable=True),
    sa.Column('country', sa.String(length=2), nullable=True),
    sa.Column('is_private', sa.Boolean(), nullable=False),
    sa.Column('invite_code', sa.String(length=16), nullable=True),
    sa.Column('members_can_host', sa.Boolean(), nullable=False),
    sa.Column('status', sa.Enum('active', 'suspended', 'archived', name='room_status', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('status_reason', sa.Text(), nullable=False),
    sa.Column('created_by', sa.Uuid(), nullable=False),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.CheckConstraint("kind <> 'family' OR is_private", name='room_family_private'),
    sa.CheckConstraint("kind <> 'regional' OR (region IS NOT NULL AND NOT is_private)", name='room_regional_public'),
    sa.CheckConstraint('NOT is_private OR invite_code IS NOT NULL', name='room_private_has_code'),
    sa.ForeignKeyConstraint(['created_by'], ['users.id'], ),
    sa.PrimaryKeyConstraint('id'),
    sa.UniqueConstraint('invite_code')
    )
    op.create_index(op.f('ix_rooms_region'), 'rooms', ['region'], unique=False)
    op.create_table('reports',
    sa.Column('id', sa.Uuid(), nullable=False),
    sa.Column('target_type', sa.Enum('post', 'live', 'room', 'member', name='report_target', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('target_id', sa.Uuid(), nullable=False),
    sa.Column('room_id', sa.Uuid(), nullable=False),
    sa.Column('reporter_id', sa.Uuid(), nullable=False),
    sa.Column('reason', sa.Enum('spam', 'harassment', 'hate', 'inappropriate', 'minor_safety', 'other', name='report_reason', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('note', sa.Text(), nullable=False),
    sa.Column('status', sa.Enum('open', 'actioned', 'dismissed', name='report_status', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('reviewed_by', sa.Uuid(), nullable=True),
    sa.Column('reviewed_at', sa.DateTime(timezone=True), nullable=True),
    sa.Column('review_note', sa.Text(), nullable=False),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.ForeignKeyConstraint(['reporter_id'], ['users.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['reviewed_by'], ['users.id'], ),
    sa.ForeignKeyConstraint(['room_id'], ['rooms.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('id')
    )
    op.create_index(op.f('ix_reports_room_id'), 'reports', ['room_id'], unique=False)
    op.create_index('ix_reports_status_created', 'reports', ['status', 'created_at'], unique=False)
    op.create_index('uq_report_open', 'reports', ['target_type', 'target_id', 'reporter_id'], unique=True, postgresql_where=sa.text("status = 'open'"))
    op.create_table('room_bans',
    sa.Column('room_id', sa.Uuid(), nullable=False),
    sa.Column('user_id', sa.Uuid(), nullable=False),
    sa.Column('banned_by', sa.Uuid(), nullable=False),
    sa.Column('reason', sa.Text(), nullable=False),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.ForeignKeyConstraint(['banned_by'], ['users.id'], ),
    sa.ForeignKeyConstraint(['room_id'], ['rooms.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['user_id'], ['users.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('room_id', 'user_id')
    )
    op.create_table('room_lives',
    sa.Column('id', sa.Uuid(), nullable=False),
    sa.Column('room_id', sa.Uuid(), nullable=False),
    sa.Column('host_id', sa.Uuid(), nullable=False),
    sa.Column('title', sa.String(length=200), nullable=False),
    sa.Column('scheduled_at', sa.DateTime(timezone=True), nullable=False),
    sa.Column('status', sa.Enum('pending_review', 'scheduled', 'live', 'ended', 'rejected', name='room_live_status', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('features_minor', sa.Boolean(), nullable=False),
    sa.Column('consent_text_version', sa.String(length=20), nullable=True),
    sa.Column('reviewed_by', sa.Uuid(), nullable=True),
    sa.Column('review_note', sa.Text(), nullable=False),
    sa.Column('recitation_active', sa.Boolean(), nullable=False),
    sa.Column('provider', sa.String(length=40), nullable=False),
    sa.Column('provider_ref', sa.String(length=120), nullable=False),
    sa.Column('provider_purged_at', sa.DateTime(timezone=True), nullable=True),
    sa.Column('started_at', sa.DateTime(timezone=True), nullable=True),
    sa.Column('ended_at', sa.DateTime(timezone=True), nullable=True),
    sa.Column('ended_by_moderator', sa.Boolean(), nullable=False),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.CheckConstraint('NOT features_minor OR consent_text_version IS NOT NULL', name='room_live_minor_consent'),
    sa.ForeignKeyConstraint(['host_id'], ['users.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['reviewed_by'], ['users.id'], ),
    sa.ForeignKeyConstraint(['room_id'], ['rooms.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('id')
    )
    op.create_index(op.f('ix_room_lives_host_id'), 'room_lives', ['host_id'], unique=False)
    op.create_index(op.f('ix_room_lives_room_id'), 'room_lives', ['room_id'], unique=False)
    op.create_index('uq_room_one_live', 'room_lives', ['room_id'], unique=True, postgresql_where=sa.text("status = 'live'"))
    op.create_table('room_members',
    sa.Column('room_id', sa.Uuid(), nullable=False),
    sa.Column('user_id', sa.Uuid(), nullable=False),
    sa.Column('role', sa.Enum('owner', 'moderator', 'member', name='member_role', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('joined_at', sa.DateTime(timezone=True), nullable=False),
    sa.ForeignKeyConstraint(['room_id'], ['rooms.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['user_id'], ['users.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('room_id', 'user_id')
    )
    op.create_index(op.f('ix_room_members_user_id'), 'room_members', ['user_id'], unique=False)
    op.create_index('uq_room_one_owner', 'room_members', ['room_id'], unique=True, postgresql_where=sa.text("role = 'owner'"))
    op.create_table('room_posts',
    sa.Column('id', sa.Uuid(), nullable=False),
    sa.Column('room_id', sa.Uuid(), nullable=False),
    sa.Column('author_id', sa.Uuid(), nullable=False),
    sa.Column('body', sa.Text(), nullable=False),
    sa.Column('status', sa.Enum('visible', 'hidden', 'removed', name='post_status', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('removed_by', sa.Uuid(), nullable=True),
    sa.Column('removal_reason', sa.Text(), nullable=False),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.ForeignKeyConstraint(['author_id'], ['users.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['removed_by'], ['users.id'], ),
    sa.ForeignKeyConstraint(['room_id'], ['rooms.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('id')
    )
    op.create_index(op.f('ix_room_posts_author_id'), 'room_posts', ['author_id'], unique=False)
    op.create_index('ix_room_posts_room_created', 'room_posts', ['room_id', 'created_at'], unique=False)
    op.create_table('post_likes',
    sa.Column('post_id', sa.Uuid(), nullable=False),
    sa.Column('user_id', sa.Uuid(), nullable=False),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.ForeignKeyConstraint(['post_id'], ['room_posts.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['user_id'], ['users.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('post_id', 'user_id')
    )
    op.create_table('room_live_likes',
    sa.Column('live_id', sa.Uuid(), nullable=False),
    sa.Column('user_id', sa.Uuid(), nullable=False),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.ForeignKeyConstraint(['live_id'], ['room_lives.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['user_id'], ['users.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('live_id', 'user_id')
    )


def downgrade() -> None:
    op.drop_table('room_live_likes')
    op.drop_table('post_likes')
    op.drop_index('ix_room_posts_room_created', table_name='room_posts')
    op.drop_index(op.f('ix_room_posts_author_id'), table_name='room_posts')
    op.drop_table('room_posts')
    op.drop_index('uq_room_one_owner', table_name='room_members', postgresql_where=sa.text("role = 'owner'"))
    op.drop_index(op.f('ix_room_members_user_id'), table_name='room_members')
    op.drop_table('room_members')
    op.drop_index('uq_room_one_live', table_name='room_lives', postgresql_where=sa.text("status = 'live'"))
    op.drop_index(op.f('ix_room_lives_room_id'), table_name='room_lives')
    op.drop_index(op.f('ix_room_lives_host_id'), table_name='room_lives')
    op.drop_table('room_lives')
    op.drop_table('room_bans')
    op.drop_index('uq_report_open', table_name='reports', postgresql_where=sa.text("status = 'open'"))
    op.drop_index('ix_reports_status_created', table_name='reports')
    op.drop_index(op.f('ix_reports_room_id'), table_name='reports')
    op.drop_table('reports')
    op.drop_index(op.f('ix_rooms_region'), table_name='rooms')
    op.drop_table('rooms')
    op.drop_table('connect_profiles')
