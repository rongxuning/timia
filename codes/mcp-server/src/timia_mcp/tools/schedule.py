from __future__ import annotations

from typing import Any

from timia_mcp.http_client import TimiaHttpClient, TimiaHttpError

_ITEM_KEYS = (
    "id",
    "title",
    "status",
    "start_at",
    "end_at",
    "project_id",
    "workspace_id",
    "priority",
)


def trim_schedule_item(item: dict[str, Any]) -> dict[str, Any]:
    return {key: item[key] for key in _ITEM_KEYS if key in item}


def extract_calendar_items(data: dict[str, Any]) -> list[dict[str, Any]]:
    items: list[dict[str, Any]] = []
    seen: set[str] = set()

    for week in data.get("weeks", []):
        for segment in week.get("segments", []):
            raw = segment.get("item")
            if not raw:
                continue
            item_id = raw.get("id")
            if item_id in seen:
                continue
            seen.add(item_id)
            items.append(trim_schedule_item(raw))

    day = data.get("day")
    if day:
        for raw in day.get("items", []):
            item_id = raw.get("id")
            if item_id in seen:
                continue
            seen.add(item_id)
            items.append(trim_schedule_item(raw))

    return items


def extract_item_list(data: dict[str, Any]) -> list[dict[str, Any]]:
    return [trim_schedule_item(item) for item in data.get("items", [])]


def extract_priority_items(data: dict[str, Any]) -> list[dict[str, Any]]:
    items: list[dict[str, Any]] = []
    for quadrant_items in data.get("quadrants", {}).values():
        for raw in quadrant_items:
            items.append(trim_schedule_item(raw))
    return items


def _schedule_scope_params(
    scope: str,
    workspace_id: str | None,
    project_id: str | None,
) -> dict[str, Any]:
    params: dict[str, Any] = {"scope": scope}
    if workspace_id is not None:
        params["workspace_id"] = workspace_id
    if project_id is not None:
        params["project_id"] = project_id
    return params


async def get_schedule_impl(
    client: TimiaHttpClient,
    view: str = "week",
    anchor: str | None = None,
    scope: str = "me",
    workspace_id: str | None = None,
    project_id: str | None = None,
    timezone: str | None = None,
) -> list[dict[str, Any]] | dict[str, Any]:
    params: dict[str, Any] = {
        "view": view,
        "timezone": timezone or client._settings.default_timezone,
        **_schedule_scope_params(scope, workspace_id, project_id),
    }
    if anchor is not None:
        params["anchor"] = anchor
    data = await client.request("GET", "/views/schedule/calendar", params=params)
    if view == "year":
        return {
            "view": "year",
            "year": data.get("year"),
            "anchor": data.get("anchor"),
            "months": data.get("months") or [],
        }
    return extract_calendar_items(data)


async def get_schedule_dashboard_impl(client: TimiaHttpClient) -> dict[str, Any]:
    return await client.request("GET", "/views/schedule/dashboard")


async def list_overdue_impl(
    client: TimiaHttpClient,
    scope: str = "me",
    workspace_id: str | None = None,
    project_id: str | None = None,
    timezone: str | None = None,
) -> list[dict[str, Any]]:
    params: dict[str, Any] = {
        "timezone": timezone or client._settings.default_timezone,
        **_schedule_scope_params(scope, workspace_id, project_id),
    }
    data = await client.request("GET", "/views/schedule/overdue", params=params)
    return extract_item_list(data)


async def list_undated_impl(
    client: TimiaHttpClient,
    scope: str = "me",
    workspace_id: str | None = None,
    project_id: str | None = None,
) -> list[dict[str, Any]]:
    params = _schedule_scope_params(scope, workspace_id, project_id)
    data = await client.request("GET", "/views/schedule/undated", params=params)
    return extract_item_list(data)


async def list_priority_impl(
    client: TimiaHttpClient,
    scope: str = "me",
    workspace_id: str | None = None,
    project_id: str | None = None,
) -> list[dict[str, Any]]:
    params = _schedule_scope_params(scope, workspace_id, project_id)
    data = await client.request("GET", "/views/schedule/priority", params=params)
    return extract_priority_items(data)


async def list_future_impl(
    client: TimiaHttpClient,
    scope: str = "me",
    workspace_id: str | None = None,
    project_id: str | None = None,
    timezone: str | None = None,
    limit: int = 10,
    offset: int = 0,
) -> dict[str, Any]:
    params: dict[str, Any] = {
        "timezone": timezone or client._settings.default_timezone,
        "limit": limit,
        "offset": offset,
        **_schedule_scope_params(scope, workspace_id, project_id),
    }
    data = await client.request("GET", "/views/schedule/future", params=params)
    return {
        "items": extract_item_list(data),
        "total": data.get("total", 0),
        "has_more": data.get("has_more", False),
    }


async def get_schedule_map_impl(
    client: TimiaHttpClient,
    workspace_id: str | None = None,
    project_id: str | None = None,
    status: list[str] | None = None,
    limit: int = 500,
) -> dict[str, Any]:
    if project_id is not None and workspace_id is None:
        raise TimiaHttpError(400, "project_id_requires_workspace_id")
    params: dict[str, Any] = {"scope": "me", "limit": limit}
    if workspace_id is not None:
        params["workspace_id"] = workspace_id
    if project_id is not None:
        params["project_id"] = project_id
    if status:
        params["status"] = status
    data = await client.request("GET", "/views/schedule/map", params=params)
    items = []
    for raw in data.get("items") or []:
        row = trim_schedule_item(raw)
        if "location" in raw:
            row["location"] = raw.get("location")
        if "location_lat" in raw:
            row["location_lat"] = raw.get("location_lat")
        if "location_lng" in raw:
            row["location_lng"] = raw.get("location_lng")
        items.append(row)
    return {
        "items": items,
        "total": data.get("total", 0),
        "truncated": data.get("truncated", False),
    }


async def get_schedule_swimlane_impl(
    client: TimiaHttpClient,
    scope: str = "me",
    workspace_id: str | None = None,
    project_id: str | None = None,
    status: str | None = None,
    limit: int = 10,
    offset: int = 0,
    timezone: str | None = None,
    anchor: str | None = None,
) -> dict[str, Any]:
    params: dict[str, Any] = {
        "limit": limit,
        "offset": offset,
        "timezone": timezone or client._settings.default_timezone,
        **_schedule_scope_params(scope, workspace_id, project_id),
    }
    if status is not None:
        params["status"] = status
    if anchor is not None:
        params["anchor"] = anchor
    data = await client.request("GET", "/views/schedule/swimlane", params=params)
    columns = {}
    for key, rows in (data.get("columns") or {}).items():
        columns[key] = [trim_schedule_item(row) for row in rows]
    return {
        "columns": columns,
        "totals": data.get("totals") or {},
        "has_more": data.get("has_more") or {},
    }

