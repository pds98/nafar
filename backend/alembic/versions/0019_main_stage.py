"""Main stage: co-host, Surprise invitations, highlights cut from the replay.

Revision ID: 0019
Revises: 0018
"""

import sqlalchemy as sa

from alembic import op

revision = "0019"
down_revision = "0018"
branch_labels = None
depends_on = None

highlight_state = sa.Enum("marked", "cut", "skipped", "failed", name="highlight_state", native_enum=False,
                          create_constraint=True, length=32)


def upgrade() -> None:
    op.add_column("recitals", sa.Column("cohost_id", sa.Uuid(), nullable=True))
    op.add_column("recitals", sa.Column("cohost_accepted", sa.Boolean(), server_default=sa.false(), nullable=False))
    op.create_foreign_key("fk_recitals_cohost_id", "recitals", "users", ["cohost_id"], ["id"], ondelete="SET NULL")
    op.create_check_constraint("recital_cohost_not_host", "recitals", "cohost_id IS NULL OR cohost_id <> host_id")
    op.create_check_constraint("recital_cohost_accepted_needs_cohost", "recitals",
                               "cohost_id IS NOT NULL OR NOT cohost_accepted")

    op.add_column("speak_requests", sa.Column("surprise_from", sa.String(200), server_default="", nullable=False))

    op.add_column("clips", sa.Column("kind", sa.String(12), server_default="upload", nullable=False))
    op.execute("UPDATE clips SET kind = 'replay' WHERE recital_id IS NOT NULL")

    op.create_table(
        "recital_highlights",
        sa.Column("id", sa.Uuid(), nullable=False),
        sa.Column("recital_id", sa.Uuid(), nullable=False),
        sa.Column("title", sa.String(160), nullable=False),
        sa.Column("at_s", sa.Integer(), nullable=False),
        sa.Column("duration_s", sa.Integer(), nullable=False),
        sa.Column("state", highlight_state, nullable=False),
        sa.Column("clip_id", sa.Uuid(), nullable=True),
        sa.Column("marked_by", sa.Uuid(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint("at_s >= 0", name="highlight_at_positive"),
        sa.CheckConstraint("duration_s BETWEEN 10 AND 180", name="highlight_duration_range"),
        sa.ForeignKeyConstraint(["recital_id"], ["recitals.id"], ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["clip_id"], ["clips.id"], ondelete="SET NULL"),
        sa.ForeignKeyConstraint(["marked_by"], ["users.id"]),
        sa.PrimaryKeyConstraint("id"),
    )
    op.create_index("ix_recital_highlights_recital", "recital_highlights", ["recital_id", "at_s"])


def downgrade() -> None:
    op.drop_index("ix_recital_highlights_recital", table_name="recital_highlights")
    op.drop_table("recital_highlights")
    op.drop_column("clips", "kind")
    op.drop_column("speak_requests", "surprise_from")
    op.drop_constraint("recital_cohost_accepted_needs_cohost", "recitals", type_="check")
    op.drop_constraint("recital_cohost_not_host", "recitals", type_="check")
    op.drop_constraint("fk_recitals_cohost_id", "recitals", type_="foreignkey")
    op.drop_column("recitals", "cohost_accepted")
    op.drop_column("recitals", "cohost_id")
