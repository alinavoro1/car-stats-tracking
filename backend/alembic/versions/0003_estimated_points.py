"""mark reconstructed route points as estimated

Revision ID: 0003_estimated_points
Revises: 0002_user_roles
Create Date: 2026-11-26
"""

import sqlalchemy as sa
from alembic import op

revision = "0003_estimated_points"
down_revision = "0002_user_roles"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "gps_points",
        sa.Column(
            "is_estimated",
            sa.Boolean(),
            nullable=False,
            server_default=sa.false(),
        ),
    )


def downgrade() -> None:
    op.drop_column("gps_points", "is_estimated")
