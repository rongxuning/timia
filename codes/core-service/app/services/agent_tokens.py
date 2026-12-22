from __future__ import annotations

import hashlib
import secrets
import uuid
from datetime import datetime

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.config import settings
from app.models.agent_token import AgentToken, AgentToolCall
from app.models._mixins import utcnow
from app.models.user import User
from app.schemas.agent_tokens import AgentTokenOut


def _workspace_write_scope_for_path(path: str) -> str:
    """Allow only workspace/project create, update, and favorite writes for PATs."""
    parts = [part for part in path.split("/") if part]
    if parts == ["workspaces"]:
        return "workspace:write"
    if len(parts) == 2 and parts[0] == "workspaces":
        return "workspace:write"
    if len(parts) == 3 and parts[0] == "workspaces" and parts[2] in {"favorite", "projects"}:
        return "workspace:write"
    if (
        len(parts) == 4
        and parts[0] == "workspaces"
        and parts[2] == "projects"
    ):
        return "workspace:write"
    if (
        len(parts) == 5
        and parts[0] == "workspaces"
        and parts[2] == "projects"
        and parts[4] == "favorite"
    ):
        return "workspace:write"
    return "__deny__"


PAT_PREFIX = "tm_pat_"
DEFAULT_SCOPES: list[str] = [
    "profile:read",
    "schedule:read",
    "schedule:write",
    "workspace:read",
    "workspace:write",
    "admin:tokens",
    "assets:read",
    "assets:write",
    "notes:read",
    "notes:write",
    "plans:read",
    "plans:write",
    "health:read",
]
ALL_SCOPES = frozenset(
    {
        *DEFAULT_SCOPES,
        "notes:read",
        "notes:write",
        "plans:read",
        "plans:write",
        "health:read",
        "assets:read",
        "assets:write",
    }
)


def hash_pat(token: str) -> str:
    return hashlib.sha256(f"{settings.jwt_secret}:{token}".encode()).hexdigest()


def generate_pat() -> tuple[str, str, str]:
    body = secrets.token_urlsafe(32)
    full = f"{PAT_PREFIX}{body}"
    prefix = full[:12]
    return full, prefix, hash_pat(full)


def required_scope_for_request(method: str, path: str) -> str | None:
    """Return required scope, None for audit-only, or '__deny__' if PAT cannot call path."""
    m = method.upper()
    p = path.rstrip("/") or "/"

    if m == "POST" and p == "/auth/agent-tokens/audit":
        return None
    if p == "/auth/me" and m == "GET":
        return "profile:read"
    if p == "/auth/me" and m == "PATCH":
        return "profile:read"
    if m == "GET" and p == "/views/me/analytics":
        return "profile:read"
    if p.startswith("/auth/agent-tokens") and m in {"GET", "POST", "DELETE"}:
        return "admin:tokens"
    if m == "GET" and (
        p.startswith("/workspaces")
        or p.startswith("/views/workspace")
        or p.startswith("/users")
        or p.startswith("/views/users")
    ):
        # item GET under /workspaces/.../items is schedule:read — check before generic workspace
        if "/items" in p:
            return "schedule:read"
        return "workspace:read"
    if m in {"POST", "PATCH"} and "/comments" in p:
        return "workspace:write"
    if m in {"POST", "PATCH"} and (
        p == "/workspaces" or p.startswith("/workspaces/")
    ) and "/items" not in p:
        return _workspace_write_scope_for_path(p)
    if m == "GET" and (p.startswith("/views/schedule") or "/items" in p):
        return "schedule:read"
    if m in {"POST", "PATCH"} and (
        "/items" in p or p == "/views/schedule/natural-language/parse"
    ):
        return "schedule:write"
    if p.startswith("/sticky-notes"):
        if m == "GET":
            return "notes:read"
        if m in {"POST", "PATCH"}:
            return "notes:write"
    if m == "GET" and (
        p.startswith("/views/plans") or p.startswith("/views/plan-notifications")
    ):
        return "plans:read"
    if m == "GET" and p.startswith("/plan-subscriptions/"):
        return "plans:read"
    if m == "POST" and (
        (p.startswith("/plan-templates/") and (p.endswith("/subscribe") or p.endswith("/apply")))
        or (
            p.startswith("/plan-subscriptions/")
            and (p.endswith("/import-current-period") or p.endswith("/cancel"))
        )
        or (p.startswith("/plan-apply-runs/") and (p.endswith("/confirm") or p.endswith("/skip")))
        or (p.startswith("/plan-notifications/") and p.endswith("/read"))
    ):
        return "plans:write"
    if m == "GET" and p.startswith("/views/me/health"):
        return "health:read"
    if m == "GET" and (p == "/views/me/assets" or p.startswith("/views/me/assets/")):
        return "assets:read"
    if m == "POST" and p == "/asset-accounts":
        return "assets:write"
    if m == "POST" and p.startswith("/asset-accounts/") and (
        p.endswith("/stocks")
        or p.endswith("/marks")
        or p.endswith("/bank-products")
        or p.endswith("/savings-txns")
        or p.endswith("/investment-ops")
        or p.endswith("/credit-bills")
    ):
        return "assets:write"
    if m == "PUT" and p == "/asset-fx-rates":
        return "assets:write"
    return "__deny__"


def verify_pat(
    db: Session, token: str, *, touch_last_used: bool = False
) -> tuple[User, AgentToken]:
    if not token.startswith(PAT_PREFIX):
        raise ValueError("invalid_token")
    row = db.scalar(select(AgentToken).where(AgentToken.token_hash == hash_pat(token)))
    now = utcnow()
    if (
        row is None
        or row.revoked_at is not None
        or (row.expires_at is not None and row.expires_at <= now)
    ):
        raise ValueError("invalid_token")
    user = db.get(User, row.user_id)
    if not user or user.status != "active":
        raise ValueError("user_disabled")
    if touch_last_used:
        touch_agent_token_last_used(db, row)
        db.refresh(row)
    return user, row


def touch_agent_token_last_used(db: Session, agent_token: AgentToken) -> None:
    agent_token.last_used_at = utcnow()
    db.add(agent_token)
    db.commit()


def token_to_out(row: AgentToken) -> AgentTokenOut:
    return AgentTokenOut(
        id=str(row.id),
        name=row.name,
        token_prefix=row.token_prefix,
        scopes=list(row.scopes or []),
        expires_at=row.expires_at,
        revoked_at=row.revoked_at,
        last_used_at=row.last_used_at,
        created_at=row.created_at,
    )


def create_agent_token(
    db: Session,
    *,
    user_id: uuid.UUID,
    name: str,
    scopes: list[str] | None = None,
    expires_at: datetime | None = None,
) -> tuple[AgentToken, str]:
    full, prefix, hashed = generate_pat()
    row = AgentToken(
        user_id=user_id,
        name=name,
        token_prefix=prefix,
        token_hash=hashed,
        scopes=list(scopes if scopes is not None else DEFAULT_SCOPES),
        expires_at=expires_at,
    )
    db.add(row)
    db.commit()
    db.refresh(row)
    return row, full


def list_agent_tokens(db: Session, user_id: uuid.UUID) -> list[AgentToken]:
    return list(
        db.scalars(
            select(AgentToken)
            .where(AgentToken.user_id == user_id)
            .order_by(AgentToken.created_at.desc())
        ).all()
    )


def revoke_agent_token(db: Session, *, user_id: uuid.UUID, token_id: uuid.UUID) -> bool:
    row = db.scalar(
        select(AgentToken).where(AgentToken.id == token_id, AgentToken.user_id == user_id)
    )
    if row is None:
        return False
    row.revoked_at = utcnow()
    db.add(row)
    db.commit()
    return True


def _truncate_request_meta(meta: dict) -> dict:
    out: dict = {}
    for key, value in meta.items():
        if isinstance(value, str) and len(value) > 200:
            out[key] = value[:200]
        elif isinstance(value, dict):
            out[key] = _truncate_request_meta(value)
        else:
            out[key] = value
    return out


def record_tool_call_audit(
    db: Session,
    *,
    user_id: uuid.UUID,
    token_id: uuid.UUID,
    tool_name: str,
    ok: bool,
    error_detail: str | None,
    latency_ms: int,
    request_meta: dict,
) -> AgentToolCall:
    row = AgentToolCall(
        user_id=user_id,
        token_id=token_id,
        tool_name=tool_name,
        ok=ok,
        error_detail=error_detail,
        latency_ms=latency_ms,
        request_meta=_truncate_request_meta(request_meta),
    )
    db.add(row)
    db.commit()
    db.refresh(row)
    return row
