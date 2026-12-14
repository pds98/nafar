"""Nafar Academy: teacher profiles, courses and steps (verse references only), learners,
enrollments with parental consent, memorisation progress with spaced review.

Revision ID: 0012
Revises: 0011
"""

import sqlalchemy as sa

from alembic import op

revision = "0012"
down_revision = "0011"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table('learners',
    sa.Column('id', sa.Uuid(), nullable=False),
    sa.Column('manager_user_id', sa.Uuid(), nullable=False),
    sa.Column('is_self', sa.Boolean(), nullable=False),
    sa.Column('full_name', sa.String(length=200), nullable=False),
    sa.Column('birth_date', sa.Date(), nullable=False),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.ForeignKeyConstraint(['manager_user_id'], ['users.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('id')
    )
    op.create_index(op.f('ix_learners_manager_user_id'), 'learners', ['manager_user_id'], unique=False)
    op.create_index('uq_learner_self', 'learners', ['manager_user_id'], unique=True, postgresql_where=sa.text('is_self'))
    op.create_table('teacher_profiles',
    sa.Column('user_id', sa.Uuid(), nullable=False),
    sa.Column('display_name', sa.String(length=120), nullable=False),
    sa.Column('bio', sa.Text(), nullable=False),
    sa.Column('riwayat', sa.JSON(), nullable=False),
    sa.Column('ijaza', sa.Text(), nullable=False),
    sa.Column('languages', sa.JSON(), nullable=False),
    sa.Column('status', sa.Enum('pending', 'approved', 'rejected', 'suspended', name='teacher_status', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('review_note', sa.Text(), nullable=False),
    sa.Column('reviewed_by', sa.Uuid(), nullable=True),
    sa.Column('reviewed_at', sa.DateTime(timezone=True), nullable=True),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.ForeignKeyConstraint(['reviewed_by'], ['users.id'], ),
    sa.ForeignKeyConstraint(['user_id'], ['users.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('user_id')
    )
    op.create_table('courses',
    sa.Column('id', sa.Uuid(), nullable=False),
    sa.Column('teacher_user_id', sa.Uuid(), nullable=False),
    sa.Column('title', sa.String(length=200), nullable=False),
    sa.Column('description', sa.Text(), nullable=False),
    sa.Column('riwaya', sa.Enum('hafs', 'warsh', name='riwaya', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('level', sa.Enum('beginner', 'intermediate', 'advanced', name='course_level', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('language', sa.String(length=8), nullable=False),
    sa.Column('mode', sa.String(length=120), nullable=False),
    sa.Column('min_age', sa.Integer(), nullable=True),
    sa.Column('max_age', sa.Integer(), nullable=True),
    sa.Column('max_learners', sa.Integer(), nullable=False),
    sa.Column('status', sa.Enum('draft', 'published', 'archived', name='course_status', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.Column('published_at', sa.DateTime(timezone=True), nullable=True),
    sa.CheckConstraint('max_learners BETWEEN 1 AND 500', name='course_max_learners_range'),
    sa.CheckConstraint('min_age IS NULL OR max_age IS NULL OR min_age <= max_age', name='course_age_range'),
    sa.ForeignKeyConstraint(['teacher_user_id'], ['teacher_profiles.user_id'], ),
    sa.PrimaryKeyConstraint('id')
    )
    op.create_index(op.f('ix_courses_teacher_user_id'), 'courses', ['teacher_user_id'], unique=False)
    op.create_table('course_steps',
    sa.Column('id', sa.Uuid(), nullable=False),
    sa.Column('course_id', sa.Uuid(), nullable=False),
    sa.Column('position', sa.Integer(), nullable=False),
    sa.Column('surah', sa.Integer(), nullable=False),
    sa.Column('ayah_from', sa.Integer(), nullable=False),
    sa.Column('ayah_to', sa.Integer(), nullable=False),
    sa.CheckConstraint('ayah_from >= 1 AND ayah_from <= ayah_to', name='course_step_ayah_range'),
    sa.CheckConstraint('surah BETWEEN 1 AND 114', name='course_step_surah_range'),
    sa.ForeignKeyConstraint(['course_id'], ['courses.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('id'),
    sa.UniqueConstraint('course_id', 'position', name='uq_course_step_position')
    )
    op.create_index(op.f('ix_course_steps_course_id'), 'course_steps', ['course_id'], unique=False)
    op.create_table('enrollments',
    sa.Column('id', sa.Uuid(), nullable=False),
    sa.Column('course_id', sa.Uuid(), nullable=False),
    sa.Column('learner_id', sa.Uuid(), nullable=False),
    sa.Column('status', sa.Enum('active', 'withdrawn', name='enrollment_status', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('consent_text_version', sa.String(length=20), nullable=True),
    sa.Column('consent_by', sa.Uuid(), nullable=True),
    sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
    sa.Column('ended_at', sa.DateTime(timezone=True), nullable=True),
    sa.ForeignKeyConstraint(['consent_by'], ['users.id'], ),
    sa.ForeignKeyConstraint(['course_id'], ['courses.id'], ),
    sa.ForeignKeyConstraint(['learner_id'], ['learners.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('id')
    )
    op.create_index(op.f('ix_enrollments_course_id'), 'enrollments', ['course_id'], unique=False)
    op.create_index(op.f('ix_enrollments_learner_id'), 'enrollments', ['learner_id'], unique=False)
    op.create_index('uq_enrollment_active', 'enrollments', ['course_id', 'learner_id'], unique=True, postgresql_where=sa.text("status = 'active'"))
    op.create_table('step_progress',
    sa.Column('id', sa.Uuid(), nullable=False),
    sa.Column('enrollment_id', sa.Uuid(), nullable=False),
    sa.Column('step_id', sa.Uuid(), nullable=False),
    sa.Column('state', sa.Enum('learning', 'ready', 'validated', name='step_state', native_enum=False, create_constraint=True, length=32), nullable=False),
    sa.Column('updated_at', sa.DateTime(timezone=True), nullable=False),
    sa.Column('validated_by', sa.Uuid(), nullable=True),
    sa.Column('validated_at', sa.DateTime(timezone=True), nullable=True),
    sa.Column('teacher_note', sa.Text(), nullable=False),
    sa.Column('review_level', sa.Integer(), nullable=False),
    sa.Column('last_reviewed_at', sa.DateTime(timezone=True), nullable=True),
    sa.Column('next_review_at', sa.DateTime(timezone=True), nullable=True),
    sa.CheckConstraint('review_level BETWEEN 0 AND 10', name='step_progress_review_level'),
    sa.ForeignKeyConstraint(['enrollment_id'], ['enrollments.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['step_id'], ['course_steps.id'], ondelete='CASCADE'),
    sa.ForeignKeyConstraint(['validated_by'], ['users.id'], ),
    sa.PrimaryKeyConstraint('id'),
    sa.UniqueConstraint('enrollment_id', 'step_id', name='uq_step_progress')
    )
    op.create_index(op.f('ix_step_progress_enrollment_id'), 'step_progress', ['enrollment_id'], unique=False)
    op.create_index(op.f('ix_step_progress_next_review_at'), 'step_progress', ['next_review_at'], unique=False)


def downgrade() -> None:
    op.drop_index(op.f('ix_step_progress_next_review_at'), table_name='step_progress')
    op.drop_index(op.f('ix_step_progress_enrollment_id'), table_name='step_progress')
    op.drop_table('step_progress')
    op.drop_index('uq_enrollment_active', table_name='enrollments', postgresql_where=sa.text("status = 'active'"))
    op.drop_index(op.f('ix_enrollments_learner_id'), table_name='enrollments')
    op.drop_index(op.f('ix_enrollments_course_id'), table_name='enrollments')
    op.drop_table('enrollments')
    op.drop_index(op.f('ix_course_steps_course_id'), table_name='course_steps')
    op.drop_table('course_steps')
    op.drop_index(op.f('ix_courses_teacher_user_id'), table_name='courses')
    op.drop_table('courses')
    op.drop_table('teacher_profiles')
    op.drop_index('uq_learner_self', table_name='learners', postgresql_where=sa.text('is_self'))
    op.drop_index(op.f('ix_learners_manager_user_id'), table_name='learners')
    op.drop_table('learners')
