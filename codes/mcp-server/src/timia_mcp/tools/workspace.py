from __future__ import annotations

from timia_mcp.auth import assert_writable
from timia_mcp.http_client import TimiaHttpClient, TimiaHttpError

_WORKSPACE_KEYS = ("id", "name", "description", "color", "role", "is_favorite")
_PROJECT_KEYS = (
    "id",
    "workspace_id",
    "name",
    "description",
    "color",
    "archived",
    "is_favorite",
    "can_manage",
)


def _trim_present(row: dict, keys: tuple[str, ...]) -> dict:
    return {key: row[key] for key in keys if key in row}


def _trim_workspace(row: dict) -> dict:
    return _trim_present(row, _WORKSPACE_KEYS)


def _trim_project(row: dict) -> dict:
    return _trim_present(row, _PROJECT_KEYS)


def _overlay_present(base: dict, source: dict, keys: tuple[str, ...]) -> dict:
    out = dict(base)
    for key in keys:
        if key in source:
            out[key] = source[key]
    return out


async def _workspace_membership_row(client: TimiaHttpClient, workspace_id: str) -> dict | None:
    rows = await client.request("GET", "/workspaces")
    if not isinstance(rows, list):
        return None
    return next((row for row in rows if row.get("id") == workspace_id), None)


async def _project_list_row(
    client: TimiaHttpClient, workspace_id: str, project_id: str
) -> dict | None:
    rows = await client.request("GET", f"/workspaces/{workspace_id}/projects")
    if not isinstance(rows, list):
        return None
    return next((row for row in rows if row.get("id") == project_id), None)


async def _trim_workspace_write(client: TimiaHttpClient, data: dict) -> dict:
    out = _trim_workspace(data)
    # Create/update responses default missing membership fields to null/false.
    out.pop("role", None)
    out.pop("is_favorite", None)
    try:
        listed = await _workspace_membership_row(client, data["id"])
    except TimiaHttpError:
        return out
    if listed is None:
        return out
    return _overlay_present(out, listed, ("role", "is_favorite"))


async def _trim_project_write(client: TimiaHttpClient, data: dict) -> dict:
    out = _trim_project(data)
    # Create/update responses default missing favorite to false.
    out.pop("is_favorite", None)
    workspace_id = data.get("workspace_id")
    project_id = data.get("id")
    if not workspace_id or not project_id:
        return out
    try:
        listed = await _project_list_row(client, workspace_id, project_id)
    except TimiaHttpError:
        return out
    if listed is None:
        return out
    return _overlay_present(out, listed, ("is_favorite",))


def _trim_member(row: dict) -> dict:
    return {
        "user_id": row.get("user_id"),
        "email": row.get("email"),
        "display_name": row.get("display_name"),
        "role": row.get("role"),
        "status": row.get("status"),
    }


async def list_workspaces_impl(client: TimiaHttpClient, favorite_only: bool = False) -> list[dict]:
    data = await client.request("GET", "/workspaces")
    rows = [
        {
            "id": row["id"],
            "name": row["name"],
            "role": row.get("role"),
            "is_favorite": row.get("is_favorite", False),
        }
        for row in data
    ]
    if favorite_only:
        rows = [row for row in rows if row["is_favorite"]]
    return rows


async def list_projects_impl(client: TimiaHttpClient, workspace_id: str) -> list[dict]:
    data = await client.request("GET", f"/workspaces/{workspace_id}/projects")
    return [{"id": row["id"], "name": row["name"], "archived": row["archived"]} for row in data]


async def get_workspace_dashboard_impl(client: TimiaHttpClient, workspace_id: str) -> dict:
    return await client.request("GET", f"/views/workspace/{workspace_id}/dashboard")


async def get_project_dashboard_impl(
    client: TimiaHttpClient, workspace_id: str, project_id: str
) -> dict:
    return await client.request(
        "GET", f"/views/workspace/{workspace_id}/projects/{project_id}/dashboard"
    )


async def get_activity_impl(
    client: TimiaHttpClient, workspace_id: str, limit: int = 20
) -> dict:
    return await client.request(
        "GET",
        f"/views/workspace/{workspace_id}/activity",
        params={"limit": limit},
    )


async def create_workspace_impl(
    client: TimiaHttpClient,
    name: str,
    description: str | None = None,
    color: str | None = None,
) -> dict:
    assert_writable(client._settings)
    payload: dict = {"name": name}
    if description is not None:
        payload["description"] = description
    if color is not None:
        payload["color"] = color
    data = await client.request("POST", "/workspaces", json=payload)
    return await _trim_workspace_write(client, data)


async def update_workspace_impl(
    client: TimiaHttpClient,
    workspace_id: str,
    name: str | None = None,
    description: str | None = None,
    color: str | None = None,
) -> dict:
    assert_writable(client._settings)
    payload: dict = {}
    if name is not None:
        payload["name"] = name
    if description is not None:
        payload["description"] = description
    if color is not None:
        payload["color"] = color
    data = await client.request("PATCH", f"/workspaces/{workspace_id}", json=payload)
    return await _trim_workspace_write(client, data)


async def set_workspace_favorite_impl(
    client: TimiaHttpClient, workspace_id: str, is_favorite: bool
) -> dict:
    assert_writable(client._settings)
    return await client.request(
        "PATCH",
        f"/workspaces/{workspace_id}/favorite",
        json={"is_favorite": is_favorite},
    )


async def create_project_impl(
    client: TimiaHttpClient,
    workspace_id: str,
    name: str,
    description: str | None = None,
    color: str | None = None,
) -> dict:
    assert_writable(client._settings)
    payload: dict = {"name": name}
    if description is not None:
        payload["description"] = description
    if color is not None:
        payload["color"] = color
    data = await client.request(
        "POST", f"/workspaces/{workspace_id}/projects", json=payload
    )
    return await _trim_project_write(client, data)


async def update_project_impl(
    client: TimiaHttpClient,
    workspace_id: str,
    project_id: str,
    name: str | None = None,
    description: str | None = None,
    color: str | None = None,
    archived: bool | None = None,
) -> dict:
    assert_writable(client._settings)
    payload: dict = {}
    if name is not None:
        payload["name"] = name
    if description is not None:
        payload["description"] = description
    if color is not None:
        payload["color"] = color
    if archived is not None:
        payload["archived"] = archived
    data = await client.request(
        "PATCH",
        f"/workspaces/{workspace_id}/projects/{project_id}",
        json=payload,
    )
    return await _trim_project_write(client, data)


async def set_project_favorite_impl(
    client: TimiaHttpClient,
    workspace_id: str,
    project_id: str,
    is_favorite: bool,
) -> dict:
    assert_writable(client._settings)
    return await client.request(
        "PATCH",
        f"/workspaces/{workspace_id}/projects/{project_id}/favorite",
        json={"is_favorite": is_favorite},
    )


async def list_workspace_members_impl(client: TimiaHttpClient, workspace_id: str) -> list[dict]:
    data = await client.request("GET", f"/workspaces/{workspace_id}/members")
    return [_trim_member(row) for row in data]


async def list_project_members_impl(
    client: TimiaHttpClient, workspace_id: str, project_id: str
) -> list[dict]:
    data = await client.request(
        "GET", f"/workspaces/{workspace_id}/projects/{project_id}/members"
    )
    return [_trim_member(row) for row in data]
