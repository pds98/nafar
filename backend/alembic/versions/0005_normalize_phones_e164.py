"""Normalise stored phone numbers to E.164 (leading '+', +221 for Senegalese national numbers).

Mirrors app/phone.py:normalize_phone. Refuses to run if two accounts would end up with the
same number (an operator must merge or detach them first): silently skipping a row would
leave an account unreachable. Outstanding codes are retired because their hashes bind the
old spelling.

Revision ID: 0005
Revises: 0004
"""
from alembic import op

revision = "0005"
down_revision = "0004"
branch_labels = None
depends_on = None

# Every statement below is a fixed literal: the normalisation lives in a temporary SQL
# function instead of being spliced into strings, and nothing is interpolated.
CREATE_FN = r"""
CREATE FUNCTION pg_temp.nafar_e164(raw text) RETURNS text LANGUAGE sql IMMUTABLE AS $fn$
    SELECT CASE
        WHEN p ~ '^[+]' THEN p
        WHEN p ~ '^00' THEN '+' || substr(p, 3)
        WHEN p ~ '^[73][0-9]{8}$' THEN '+221' || p
        ELSE '+' || p
    END
    FROM (SELECT regexp_replace(raw, '[[:space:]().-]', '', 'g') AS p) s
$fn$
"""

CHECK_COLLISIONS = """
DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM users WHERE phone IS NOT NULL
        GROUP BY pg_temp.nafar_e164(phone) HAVING count(*) > 1
    ) THEN
        RAISE EXCEPTION 'Two accounts normalise to the same phone number; resolve them before migrating';
    END IF;
END $$;
"""


def upgrade() -> None:
    op.execute(CREATE_FN)
    op.execute(CHECK_COLLISIONS)
    op.execute(
        "UPDATE users SET phone = pg_temp.nafar_e164(phone)"
        " WHERE phone IS NOT NULL AND phone <> pg_temp.nafar_e164(phone)"
    )
    op.execute("UPDATE phone_otps SET expires_at = now() WHERE used_at IS NULL AND expires_at > now()")
    op.execute("UPDATE assisted_otps SET expires_at = now() WHERE used_at IS NULL AND expires_at > now()")
    op.execute(
        "UPDATE notification_outbox SET phone = pg_temp.nafar_e164(phone)"
        " WHERE phone IS NOT NULL AND phone <> pg_temp.nafar_e164(phone)"
    )
    op.execute("DROP FUNCTION pg_temp.nafar_e164(text)")
    op.create_check_constraint("users_phone_e164", "users", "phone IS NULL OR phone ~ '^[+][1-9][0-9]{7,14}$'")


def downgrade() -> None:
    op.drop_constraint("users_phone_e164", "users", type_="check")
