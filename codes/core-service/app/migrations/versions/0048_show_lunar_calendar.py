"""Add users.show_lunar_calendar preference.

Revision ID: 0048_show_lunar_calendar
Revises: 0047_asset_bank_flows
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op

revision = "0048_show_lunar_calendar"
down_revision = "0047_asset_bank_flows"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "users",
        sa.Column(
            "show_lunar_calendar",
            sa.Boolean(),
            nullable=False,
            server_default=sa.text("true"),
        ),
    )


def downgrade() -> None:
    op.drop_column("users", "show_lunar_calendar")
