"""Append-only audit log; PostGIS geography for venues when the extension is available.

Revision ID: 0002
Revises: 0001
"""
from alembic import op

revision = "0002"
down_revision = "0001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.execute("""
        CREATE OR REPLACE FUNCTION nafar_audit_immutable() RETURNS trigger AS $$
        BEGIN
            RAISE EXCEPTION 'audit_log is append-only';
        END;
        $$ LANGUAGE plpgsql;
    """)
    op.execute("""
        CREATE TRIGGER audit_log_no_update_delete
        BEFORE UPDATE OR DELETE ON audit_log
        FOR EACH ROW EXECUTE FUNCTION nafar_audit_immutable();
    """)
    # PostGIS is present in the docker-compose image (postgis/postgis). On a plain PostgreSQL
    # (some CI runners) we skip it; lat/lon columns remain the source of truth.
    op.execute("""
        DO $$
        BEGIN
            IF EXISTS (SELECT 1 FROM pg_available_extensions WHERE name = 'postgis') THEN
                CREATE EXTENSION IF NOT EXISTS postgis;
                ALTER TABLE venues ADD COLUMN IF NOT EXISTS geog geography(Point, 4326)
                    GENERATED ALWAYS AS (
                        CASE WHEN latitude IS NULL OR longitude IS NULL THEN NULL
                             ELSE ST_SetSRID(ST_MakePoint(longitude, latitude), 4326)::geography END
                    ) STORED;
                CREATE INDEX IF NOT EXISTS ix_venues_geog ON venues USING GIST (geog);
            END IF;
        END $$;
    """)


def downgrade() -> None:
    op.execute("DROP INDEX IF EXISTS ix_venues_geog")
    op.execute("ALTER TABLE venues DROP COLUMN IF EXISTS geog")
    op.execute("DROP TRIGGER IF EXISTS audit_log_no_update_delete ON audit_log")
    op.execute("DROP FUNCTION IF EXISTS nafar_audit_immutable()")
