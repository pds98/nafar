"""Event sessions (several dates per event, each venue/session with its own capacity) and the
category quotas recorded with each lottery draw (quotas can now be redistributed afterwards).

Existing event venues keep session_id NULL, which means "the event's own schedule".
Downgrade requires at most one row per (event, venue): delete extra session rows first.

Revision ID: 0006
Revises: 0005
"""
import sqlalchemy as sa

from alembic import op

revision = "0006"
down_revision = "0005"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "event_sessions",
        sa.Column("id", sa.Uuid(), primary_key=True),
        sa.Column("event_id", sa.Uuid(), sa.ForeignKey("events.id", ondelete="CASCADE"), nullable=False),
        sa.Column("label", sa.String(120), nullable=False),
        sa.Column("starts_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("ends_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint("ends_at IS NULL OR ends_at > starts_at", name="session_ends_after_start"),
        sa.UniqueConstraint("event_id", "id", name="uq_event_session_event"),
    )
    op.create_index("ix_event_sessions_event_id", "event_sessions", ["event_id"])
    op.add_column("event_venues", sa.Column("session_id", sa.Uuid(), nullable=True))
    # MATCH SIMPLE: rows with session_id NULL are not checked; others must point to a session of the same event.
    op.create_foreign_key("fk_event_venue_session_same_event", "event_venues", "event_sessions",
                          ["event_id", "session_id"], ["event_id", "id"])
    op.create_index("ix_event_venues_session_id", "event_venues", ["session_id"])
    op.drop_constraint("uq_event_venue", "event_venues", type_="unique")
    op.create_unique_constraint("uq_event_venue_session", "event_venues", ["event_id", "venue_id", "session_id"],
                                postgresql_nulls_not_distinct=True)
    op.add_column("allocation_runs", sa.Column("draw_quotas", sa.JSON(), nullable=True))


def downgrade() -> None:
    op.drop_column("allocation_runs", "draw_quotas")
    op.drop_constraint("uq_event_venue_session", "event_venues", type_="unique")
    op.create_unique_constraint("uq_event_venue", "event_venues", ["event_id", "venue_id"])
    op.drop_index("ix_event_venues_session_id", "event_venues")
    op.drop_constraint("fk_event_venue_session_same_event", "event_venues", type_="foreignkey")
    op.drop_column("event_venues", "session_id")
    op.drop_index("ix_event_sessions_event_id", "event_sessions")
    op.drop_table("event_sessions")
