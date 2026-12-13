"""Normalise stored phone numbers to E.164 (leading '+').

Revision ID: 0005
Revises: 0004
"""
from alembic import op

revision = "0005"
down_revision = "0004"
branch_labels = None
depends_on = None


def upgrade() -> None:
    for table in ("users", "assisted_otps", "phone_otps", "notification_outbox"):
        op.execute(f"""
            UPDATE {table} t SET phone = '+' || regexp_replace(t.phone, '^00', '')
            WHERE t.phone IS NOT NULL AND t.phone NOT LIKE '+%'
              {"AND NOT EXISTS (SELECT 1 FROM users u WHERE u.phone = '+' || regexp_replace(t.phone, '^00', ''))"
               if table == "users" else ""}
        """)


def downgrade() -> None:
    pass  # normalisation is not reversible and harmless to keep
