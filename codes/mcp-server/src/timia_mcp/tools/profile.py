from __future__ import annotations

from timia_mcp.auth import assert_writable
from timia_mcp.http_client import TimiaHttpClient


async def whoami_impl(client: TimiaHttpClient) -> dict:
    data = await client.request("GET", "/auth/me")
    return {
        "id": data["id"],
        "email": data["email"],
        "display_name": data["display_name"],
        "system_role": data["system_role"],
        "week_starts_on": data.get("week_starts_on"),
        "show_lunar_calendar": data.get("show_lunar_calendar"),
    }


async def update_profile_impl(
    client: TimiaHttpClient,
    week_starts_on: int | None = None,
    show_lunar_calendar: bool | None = None,
) -> dict:
    assert_writable(client._settings)
    payload: dict = {}
    if week_starts_on is not None:
        payload["week_starts_on"] = week_starts_on
    if show_lunar_calendar is not None:
        payload["show_lunar_calendar"] = show_lunar_calendar
    data = await client.request("PATCH", "/auth/me", json=payload)
    return {
        "id": data["id"],
        "email": data["email"],
        "display_name": data["display_name"],
        "system_role": data["system_role"],
        "week_starts_on": data.get("week_starts_on"),
        "show_lunar_calendar": data.get("show_lunar_calendar"),
    }


async def get_analytics_impl(client: TimiaHttpClient) -> dict:
    return await client.request("GET", "/views/me/analytics")
