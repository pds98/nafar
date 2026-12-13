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

# Static SQL only: the table names below are constants, nothing user-supplied is interpolated.
def _expr(col: str) -> str:
    p = f"regexp_replace({col}, '[[:space:]().-]', '', 'g')"
    return (
        f"(CASE WHEN {p} ~ '^[+]' THEN {p}"
        f" WHEN {p} ~ '^00' THEN '+' || substr({p}, 3)"
        f" WHEN {p} ~ '^[73][0-9]{{8}}$' THEN '+221' || {p}"
        f" ELSE '+' || {p} END)"
    )


def upgrade() -> None:
    expr = _expr("phone")
    op.execute(f"""
        DO $$
        BEGIN
            IF EXISTS (
                SELECT 1 FROM users WHERE phone IS NOT NULL
                GROUP BY {expr} HAVING count(*) > 1
            ) THEN
                RAISE EXCEPTION 'Two accounts normalise to the same phone number; resolve them before migrating';
            END IF;
        END $$;
    """)
    op.execute(f"UPDATE users SET phone = {expr} WHERE phone IS NOT NULL AND phone <> {expr}")
    op.execute("UPDATE phone_otps SET expires_at = now() WHERE used_at IS NULL AND expires_at > now()")
    op.execute("UPDATE assisted_otps SET expires_at = now() WHERE used_at IS NULL AND expires_at > now()")
    op.execute(f"UPDATE notification_outbox SET phone = {expr} WHERE phone IS NOT NULL AND phone <> {expr}")
    op.create_check_constraint("users_phone_e164", "users", "phone IS NULL OR phone ~ '^[+][1-9][0-9]{7,14}$'")


def downgrade() -> None:
    op.drop_constraint("users_phone_e164", "users", type_="check")
