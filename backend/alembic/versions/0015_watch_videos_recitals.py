"""Nafar Watch: recitation videos reviewed before publication (likes, views, comments, follows) and
live recitals hosted by the community (fixed places, waiting list, audience, stage requests,
chat paused during recitation, moderators and blocks).

Revision ID: 0015
Revises: 0014
"""

import sqlalchemy as sa

from alembic import op

revision = '0015'
down_revision = '0014'
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table('clips',
    sa.Column('id', sa.Uuid(), nullable=False),
    sa.Column('author_id', sa.Uuid(), nullable=False),
    sa.Column('title', sa.String(length=160), nullable=False),
    sa.Column('description', sa.Text(), nullable=False),
    sa.Column('riwaya', sa.Enum('hafs', 'warsh', name='riwaya', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('surah', sa.Integer(), nullable=True),
    sa.Column('ayah_from', sa.Integer(), nullable=True),
    sa.Column('ayah_to', sa.Integer(), nullable=True),
    sa.Column('region', sa.String(length=100), nullable=False),
    sa.Column('features_minor', sa.Boolean(), nullable=False),
    sa.Column('consent_text_version', sa.String(length=20), nullable=True),
    sa.Column('status', sa.Enum('uploading', 'processing', 'pending_review', 'published', 'rejected', 'removed', name='clip_status', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('status_reason', sa.Text(), nullable=False),
    sa.Column('upload_length', sa.Integer(), nullable=False),
    sa.Column('upload_offset', sa.Integer(), nullable=False),
    sa.Column('raw_path', sa.String(length=300), nullable=True),
    sa.Column('video_key', sa.String(length=300), nullable=True),
    sa.Column('poster_key', sa.String(length=300), nullable=True),
    sa.Column('audio_only', sa.Boolean(), nullable=False),
    sa.Column('duration_s', sa.Float(), nullable=True),
    sa.Column('completed_at', sa.DateTime(timezone=True), nullable=True),
    sa.Column('claimed_at', sa.DateTime(timezone=True), nullable=True),
    sa.Column('reviewed_by', sa.Uuid(), nullable=True),
    sa.Column('reviewed_at', sa.DateTime(timezone=True), nullable=True),
    sa.Column('published_at', sa.DateTime(timezone=True), nullable=True),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.CheckConstraint('NOT features_minor OR consent_text_version IS NOT NULL', name='clip_minor_consent'),
    sa.CheckConstraint('ayah_from IS NULL OR ayah_to IS NULL OR ayah_from <= ayah_to', name='clip_ayah_order'),
    sa.CheckConstraint('surah IS NULL OR surah BETWEEN 1 AND 114', name='clip_surah_range'),
    sa.CheckConstraint('upload_offset >= 0 AND upload_offset <= upload_length', name='clip_upload_offset'),
    sa.ForeignKeyConstraint(['author_id'], ['users.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['reviewed_by'], ['users.id'], ),
    sa.PrimaryKeyConstraint('id')
    )
    op.create_index(op.f('ix_clips_author_id'), 'clips', ['author_id'], unique=False)
    op.create_index('ix_clips_published', 'clips', ['status', 'published_at'], unique=False)
    op.create_table('creator_profiles',
    sa.Column('user_id', sa.Uuid(), nullable=False),
    sa.Column('bio', sa.Text(), nullable=False),
    sa.Column('verified_at', sa.DateTime(timezone=True), nullable=True),
    sa.Column('verified_by', sa.Uuid(), nullable=True),
    sa.Column('discovered_note', sa.String(length=200), nullable=False),
    sa.ForeignKeyConstraint(['user_id'], ['users.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['verified_by'], ['users.id'], ),
    sa.PrimaryKeyConstraint('user_id')
    )
    op.create_table('follows',
    sa.Column('follower_id', sa.Uuid(), nullable=False),
    sa.Column('creator_id', sa.Uuid(), nullable=False),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.CheckConstraint('follower_id <> creator_id', name='follow_not_self'),
    sa.ForeignKeyConstraint(['creator_id'], ['users.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['follower_id'], ['users.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('follower_id', 'creator_id')
    )
    op.create_index(op.f('ix_follows_creator_id'), 'follows', ['creator_id'], unique=False)
    op.create_table('recitals',
    sa.Column('id', sa.Uuid(), nullable=False),
    sa.Column('host_id', sa.Uuid(), nullable=False),
    sa.Column('title', sa.String(length=160), nullable=False),
    sa.Column('description', sa.Text(), nullable=False),
    sa.Column('scheduled_at', sa.DateTime(timezone=True), nullable=False),
    sa.Column('riwaya', sa.Enum('hafs', 'warsh', name='riwaya', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('audience', sa.Enum('public', 'followers', 'invite', name='recital_audience', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('invite_code', sa.String(length=16), nullable=True),
    sa.Column('capacity', sa.Integer(), nullable=False),
    sa.Column('seats_taken', sa.Integer(), nullable=False),
    sa.Column('speak_policy', sa.Enum('none', 'request', 'invited', name='speak_policy', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('status', sa.Enum('scheduled', 'live', 'ended', 'cancelled', name='recital_status', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('recitation_active', sa.Boolean(), nullable=False),
    sa.Column('entries_closed', sa.Boolean(), nullable=False),
    sa.Column('slow_mode_s', sa.Integer(), nullable=False),
    sa.Column('blocked_words', sa.JSON(), nullable=False),
    sa.Column('provider', sa.String(length=40), nullable=False),
    sa.Column('provider_ref', sa.String(length=120), nullable=False),
    sa.Column('provider_purged_at', sa.DateTime(timezone=True), nullable=True),
    sa.Column('started_at', sa.DateTime(timezone=True), nullable=True),
    sa.Column('ended_at', sa.DateTime(timezone=True), nullable=True),
    sa.Column('ended_by_moderator', sa.Boolean(), nullable=False),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.CheckConstraint("audience <> 'invite' OR invite_code IS NOT NULL", name='recital_invite_has_code'),
    sa.CheckConstraint('capacity BETWEEN 1 AND 50000', name='recital_capacity_range'),
    sa.CheckConstraint('seats_taken >= 0 AND seats_taken <= capacity', name='recital_seats_within_capacity'),
    sa.CheckConstraint('slow_mode_s BETWEEN 0 AND 600', name='recital_slow_mode_range'),
    sa.ForeignKeyConstraint(['host_id'], ['users.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('id'),
    sa.UniqueConstraint('invite_code')
    )
    op.create_index(op.f('ix_recitals_host_id'), 'recitals', ['host_id'], unique=False)
    op.create_index('ix_recitals_status_time', 'recitals', ['status', 'scheduled_at'], unique=False)
    op.create_index('uq_recital_host_one_live', 'recitals', ['host_id'], unique=True, postgresql_where=sa.text("status = 'live'"))
    op.create_table('clip_comments',
    sa.Column('id', sa.Uuid(), nullable=False),
    sa.Column('clip_id', sa.Uuid(), nullable=False),
    sa.Column('user_id', sa.Uuid(), nullable=False),
    sa.Column('body', sa.String(length=500), nullable=False),
    sa.Column('removed_by', sa.Uuid(), nullable=True),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.ForeignKeyConstraint(['clip_id'], ['clips.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['removed_by'], ['users.id'], ),
    sa.ForeignKeyConstraint(['user_id'], ['users.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('id')
    )
    op.create_index('ix_clip_comments_clip_created', 'clip_comments', ['clip_id', 'created_at'], unique=False)
    op.create_table('clip_likes',
    sa.Column('clip_id', sa.Uuid(), nullable=False),
    sa.Column('user_id', sa.Uuid(), nullable=False),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.ForeignKeyConstraint(['clip_id'], ['clips.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['user_id'], ['users.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('clip_id', 'user_id')
    )
    op.create_table('clip_reports',
    sa.Column('clip_id', sa.Uuid(), nullable=False),
    sa.Column('reporter_id', sa.Uuid(), nullable=False),
    sa.Column('reason', sa.Enum('spam', 'harassment', 'hate', 'inappropriate', 'minor_safety', 'other', name='report_reason', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('note', sa.Text(), nullable=False),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.ForeignKeyConstraint(['clip_id'], ['clips.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['reporter_id'], ['users.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('clip_id', 'reporter_id')
    )
    op.create_table('clip_saves',
    sa.Column('clip_id', sa.Uuid(), nullable=False),
    sa.Column('user_id', sa.Uuid(), nullable=False),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.ForeignKeyConstraint(['clip_id'], ['clips.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['user_id'], ['users.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('clip_id', 'user_id')
    )
    op.create_index(op.f('ix_clip_saves_user_id'), 'clip_saves', ['user_id'], unique=False)
    op.create_table('clip_views',
    sa.Column('clip_id', sa.Uuid(), nullable=False),
    sa.Column('user_id', sa.Uuid(), nullable=False),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.ForeignKeyConstraint(['clip_id'], ['clips.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['user_id'], ['users.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('clip_id', 'user_id')
    )
    op.create_table('recital_bans',
    sa.Column('recital_id', sa.Uuid(), nullable=False),
    sa.Column('user_id', sa.Uuid(), nullable=False),
    sa.Column('banned_by', sa.Uuid(), nullable=False),
    sa.Column('reason', sa.String(length=300), nullable=False),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.ForeignKeyConstraint(['banned_by'], ['users.id'], ),
    sa.ForeignKeyConstraint(['recital_id'], ['recitals.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['user_id'], ['users.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('recital_id', 'user_id')
    )
    op.create_table('recital_messages',
    sa.Column('id', sa.Uuid(), nullable=False),
    sa.Column('recital_id', sa.Uuid(), nullable=False),
    sa.Column('user_id', sa.Uuid(), nullable=False),
    sa.Column('body', sa.String(length=300), nullable=False),
    sa.Column('removed_by', sa.Uuid(), nullable=True),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.ForeignKeyConstraint(['recital_id'], ['recitals.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['removed_by'], ['users.id'], ),
    sa.ForeignKeyConstraint(['user_id'], ['users.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('id')
    )
    op.create_index('ix_recital_messages_time', 'recital_messages', ['recital_id', 'created_at'], unique=False)
    op.create_table('recital_moderators',
    sa.Column('recital_id', sa.Uuid(), nullable=False),
    sa.Column('user_id', sa.Uuid(), nullable=False),
    sa.Column('added_by', sa.Uuid(), nullable=False),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.ForeignKeyConstraint(['added_by'], ['users.id'], ),
    sa.ForeignKeyConstraint(['recital_id'], ['recitals.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['user_id'], ['users.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('recital_id', 'user_id')
    )
    op.create_table('recital_seats',
    sa.Column('recital_id', sa.Uuid(), nullable=False),
    sa.Column('user_id', sa.Uuid(), nullable=False),
    sa.Column('state', sa.Enum('seated', 'waiting', name='seat_state', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('joined_at', sa.DateTime(timezone=True), nullable=False),
    sa.ForeignKeyConstraint(['recital_id'], ['recitals.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['user_id'], ['users.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('recital_id', 'user_id')
    )
    op.create_index(op.f('ix_recital_seats_user_id'), 'recital_seats', ['user_id'], unique=False)
    op.create_index('ix_recital_seats_waiting', 'recital_seats', ['recital_id', 'state', 'joined_at'], unique=False)
    op.create_table('speak_requests',
    sa.Column('id', sa.Uuid(), nullable=False),
    sa.Column('recital_id', sa.Uuid(), nullable=False),
    sa.Column('user_id', sa.Uuid(), nullable=False),
    sa.Column('note', sa.String(length=200), nullable=False),
    sa.Column('for_minor', sa.Boolean(), nullable=False),
    sa.Column('consent_text_version', sa.String(length=20), nullable=True),
    sa.Column('status', sa.Enum('pending', 'invited', 'on_stage', 'refused', 'done', 'cancelled', name='speak_status', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('muted', sa.Boolean(), nullable=False),
    sa.Column('decided_by', sa.Uuid(), nullable=True),
    sa.Column('decided_at', sa.DateTime(timezone=True), nullable=True),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.CheckConstraint('NOT for_minor OR consent_text_version IS NOT NULL', name='speak_minor_consent'),
    sa.ForeignKeyConstraint(['decided_by'], ['users.id'], ),
    sa.ForeignKeyConstraint(['recital_id'], ['recitals.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['user_id'], ['users.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('id')
    )
    op.create_index(op.f('ix_speak_requests_recital_id'), 'speak_requests', ['recital_id'], unique=False)
    op.create_index('uq_speak_open', 'speak_requests', ['recital_id', 'user_id'], unique=True, postgresql_where=sa.text("status IN ('pending', 'invited', 'on_stage')"))


def downgrade() -> None:
    op.drop_index('uq_speak_open', table_name='speak_requests', postgresql_where=sa.text("status IN ('pending', 'invited', 'on_stage')"))
    op.drop_index(op.f('ix_speak_requests_recital_id'), table_name='speak_requests')
    op.drop_table('speak_requests')
    op.drop_index('ix_recital_seats_waiting', table_name='recital_seats')
    op.drop_index(op.f('ix_recital_seats_user_id'), table_name='recital_seats')
    op.drop_table('recital_seats')
    op.drop_table('recital_moderators')
    op.drop_index('ix_recital_messages_time', table_name='recital_messages')
    op.drop_table('recital_messages')
    op.drop_table('recital_bans')
    op.drop_table('clip_views')
    op.drop_index(op.f('ix_clip_saves_user_id'), table_name='clip_saves')
    op.drop_table('clip_saves')
    op.drop_table('clip_reports')
    op.drop_table('clip_likes')
    op.drop_index('ix_clip_comments_clip_created', table_name='clip_comments')
    op.drop_table('clip_comments')
    op.drop_index('uq_recital_host_one_live', table_name='recitals', postgresql_where=sa.text("status = 'live'"))
    op.drop_index('ix_recitals_status_time', table_name='recitals')
    op.drop_index(op.f('ix_recitals_host_id'), table_name='recitals')
    op.drop_table('recitals')
    op.drop_index(op.f('ix_follows_creator_id'), table_name='follows')
    op.drop_table('follows')
    op.drop_table('creator_profiles')
    op.drop_index('ix_clips_published', table_name='clips')
    op.drop_index(op.f('ix_clips_author_id'), table_name='clips')
    op.drop_table('clips')
