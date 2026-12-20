"""The big night: arrival waves per gate, door status and partner screenings.

Revision ID: 0018
Revises: 0017
Create Date: 2026-12-20 08:23:20.679942
"""
import sqlalchemy as sa

from alembic import op

revision = '0018'
down_revision = '0017'
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table('arrival_waves',
    sa.Column('id', sa.Uuid(), nullable=False),
    sa.Column('event_venue_id', sa.Uuid(), nullable=False),
    sa.Column('gate', sa.String(length=40), nullable=False),
    sa.Column('starts_at', sa.DateTime(timezone=True), nullable=False),
    sa.Column('ends_at', sa.DateTime(timezone=True), nullable=False),
    sa.Column('capacity', sa.Integer(), nullable=False),
    sa.Column('assigned', sa.Integer(), nullable=False),
    sa.CheckConstraint('assigned >= 0 AND assigned <= capacity', name='wave_assigned_within_capacity'),
    sa.CheckConstraint('capacity > 0', name='wave_capacity_positive'),
    sa.CheckConstraint('ends_at > starts_at', name='wave_ends_after_start'),
    sa.ForeignKeyConstraint(['event_venue_id'], ['event_venues.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('id')
    )
    op.create_index(op.f('ix_arrival_waves_event_venue_id'), 'arrival_waves', ['event_venue_id'], unique=False)
    op.add_column('event_venues', sa.Column('screening', sa.Boolean(), server_default='false', nullable=False))
    op.add_column('event_venues', sa.Column('door_override', sa.String(length=10), nullable=True))
    op.add_column('event_venues', sa.Column('door_message', sa.String(length=280), server_default='', nullable=False))
    op.add_column('event_venues', sa.Column('door_updated_at', sa.DateTime(timezone=True), nullable=True))
    op.add_column('tickets', sa.Column('wave_id', sa.Uuid(), nullable=True))
    op.create_foreign_key('fk_tickets_wave_id', 'tickets', 'arrival_waves', ['wave_id'], ['id'], ondelete='SET NULL')


def downgrade() -> None:
    op.drop_constraint('fk_tickets_wave_id', 'tickets', type_='foreignkey')
    op.drop_column('tickets', 'wave_id')
    op.drop_column('event_venues', 'door_updated_at')
    op.drop_column('event_venues', 'door_message')
    op.drop_column('event_venues', 'door_override')
    op.drop_column('event_venues', 'screening')
    op.drop_index(op.f('ix_arrival_waves_event_venue_id'), table_name='arrival_waves')
    op.drop_table('arrival_waves')
