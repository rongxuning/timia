"""Account preference endpoints on /auth/me."""

from __future__ import annotations

import secrets

from fastapi.testclient import TestClient
from sqlalchemy import delete, select

from app.db.deps import get_db
from app.main import app
from app.models.user import User

PASSWORD = "password123!"


def _register_and_login(client: TestClient) -> tuple[str, str]:
    suffix = secrets.token_hex(8)
    email = f"me-pref-{suffix}@example.com"
    display_name = f"me-pref-{suffix}"
    register = client.post(
        "/auth/register",
        json={"email": email, "password": PASSWORD, "display_name": display_name},
    )
    assert register.status_code == 201, register.text
    body = register.json()
    assert body["show_lunar_calendar"] is True
    assert body["week_starts_on"] == 1
    login = client.post("/auth/login", json={"email": email, "password": PASSWORD})
    assert login.status_code == 200, login.text
    return email, login.json()["access_token"]


def _cleanup(email: str) -> None:
    db = next(get_db())
    try:
        user = db.scalar(select(User).where(User.email == email))
        if user:
            db.execute(delete(User).where(User.id == user.id))
            db.commit()
    finally:
        db.close()


def test_me_defaults_show_lunar_calendar_true():
    client = TestClient(app)
    email, token = _register_and_login(client)
    try:
        me = client.get("/auth/me", headers={"Authorization": f"Bearer {token}"})
        assert me.status_code == 200, me.text
        assert me.json()["show_lunar_calendar"] is True
    finally:
        _cleanup(email)


def test_patch_show_lunar_calendar():
    client = TestClient(app)
    email, token = _register_and_login(client)
    headers = {"Authorization": f"Bearer {token}"}
    try:
        off = client.patch(
            "/auth/me",
            headers=headers,
            json={"show_lunar_calendar": False},
        )
        assert off.status_code == 200, off.text
        assert off.json()["show_lunar_calendar"] is False

        me = client.get("/auth/me", headers=headers)
        assert me.status_code == 200, me.text
        assert me.json()["show_lunar_calendar"] is False

        on = client.patch(
            "/auth/me",
            headers=headers,
            json={"show_lunar_calendar": True},
        )
        assert on.status_code == 200, on.text
        assert on.json()["show_lunar_calendar"] is True
    finally:
        _cleanup(email)
