from __future__ import annotations

from timia_mcp.auth import assert_writable
from timia_mcp.http_client import TimiaHttpClient


def _trim_workspace(row: dict) -> dict:
    return {
        "id": row["id"],
        "name": row["name"],
        "description": row.get("description"),
        "color": row.get("color"),
        "role": row.get("role"),
        "is_favorite": row.get("is_favorite", False),
    }


def _trim_project(row: dict) -> dict:
    return {
        "id": row["id"],
        "workspace_id": row.get("workspace_id"),
        "name": row["name"],
        "description": row.get("description"),
        "color": row.get("color"),
        "archived": row.get("archived", False),
        "is_favorite": row.get("is_favorite", False),
        "can_manage": row.get("can_manage", False),
    }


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
    return _trim_workspace(data)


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
    return _trim_workspace(data)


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
    return _trim_project(data)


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
    return _trim_project(data)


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

