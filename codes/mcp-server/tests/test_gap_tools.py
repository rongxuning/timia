import respx
from httpx import Response

from timia_mcp.tools.assets import list_assets_impl
from timia_mcp.tools.items import get_item_detail_impl
from timia_mcp.tools.notes import get_sticky_note_impl, update_sticky_note_impl
from timia_mcp.tools.plans import apply_plan_impl
from timia_mcp.tools.profile import update_profile_impl, whoami_impl
from timia_mcp.tools.schedule import get_schedule_impl, list_future_impl
from timia_mcp.tools.workspace import (
    create_workspace_impl,
    list_workspace_members_impl,
    update_project_impl,
    update_workspace_impl,
)


@respx.mock
async def test_whoami_includes_calendar_prefs(client):
    respx.get("http://timia.test/auth/me").mock(
        return_value=Response(
            200,
            json={
                "id": "u1",
                "email": "a@b.c",
                "display_name": "A",
                "system_role": "user",
                "week_starts_on": 1,
                "show_lunar_calendar": True,
            },
        )
    )
    out = await whoami_impl(client)
    assert out["week_starts_on"] == 1
    assert out["show_lunar_calendar"] is True


@respx.mock
async def test_update_profile_patches_me(client):
    route = respx.patch("http://timia.test/auth/me").mock(
        return_value=Response(
            200,
            json={
                "id": "u1",
                "email": "a@b.c",
                "display_name": "A",
                "system_role": "user",
                "week_starts_on": 7,
                "show_lunar_calendar": False,
            },
        )
    )
    out = await update_profile_impl(client, week_starts_on=7, show_lunar_calendar=False)
    assert route.called
    assert route.calls.last.request.content
    assert out["week_starts_on"] == 7


@respx.mock
async def test_year_schedule_returns_month_summaries(client):
    respx.get("http://timia.test/views/schedule/calendar").mock(
        return_value=Response(
            200,
            json={
                "view": "year",
                "anchor": "2026-01-01",
                "year": 2026,
                "months": [{"month": 1, "task_count": 2, "todo_count": 1, "done_count": 1, "days": []}],
            },
        )
    )
    out = await get_schedule_impl(client, view="year", anchor="2026-01-01")
    assert out["view"] == "year"
    assert out["months"][0]["task_count"] == 2


@respx.mock
async def test_list_future_trims_items(client):
    respx.get("http://timia.test/views/schedule/future").mock(
        return_value=Response(
            200,
            json={
                "items": [
                    {
                        "id": "i1",
                        "title": "Later",
                        "status": "todo",
                        "start_at": "2026-12-23T09:00:00Z",
                        "end_at": None,
                        "project_id": "p1",
                        "workspace_id": "ws1",
                        "priority": "1",
                        "body": "hidden",
                    }
                ],
                "total": 1,
                "has_more": False,
            },
        )
    )
    out = await list_future_impl(client)
    assert out["items"][0]["id"] == "i1"
    assert "body" not in out["items"][0]


@respx.mock
async def test_get_item_detail_keeps_body_and_version(client):
    respx.get(
        "http://timia.test/views/workspace/ws1/projects/p1/items/i1/detail"
    ).mock(
        return_value=Response(
            200,
            json={
                "workspace_id": "ws1",
                "project_id": "p1",
                "id": "i1",
                "title": "Task",
                "body": "hello",
                "status": "todo",
                "version": 4,
                "comments": [],
            },
        )
    )
    out = await get_item_detail_impl(client, "ws1", "p1", "i1")
    assert out["body"] == "hello"
    assert out["version"] == 4


@respx.mock
async def test_create_workspace_posts_name(client):
    route = respx.post("http://timia.test/workspaces").mock(
        return_value=Response(
            201,
            json={"id": "ws1", "name": "Home", "description": None, "color": "#FFFFFF"},
        )
    )
    respx.get("http://timia.test/workspaces").mock(
        return_value=Response(
            200,
            json=[{"id": "ws1", "name": "Home", "role": "owner", "is_favorite": False}],
        )
    )
    out = await create_workspace_impl(client, "Home")
    assert route.called
    assert out["id"] == "ws1"
    assert out["role"] == "owner"
    assert out["is_favorite"] is False


@respx.mock
async def test_update_workspace_keeps_favorite_from_list(client):
    respx.patch("http://timia.test/workspaces/ws1").mock(
        return_value=Response(
            200,
            json={
                "id": "ws1",
                "name": "Renamed",
                "description": None,
                "color": "#FFFFFF",
                "role": None,
                "is_favorite": False,
            },
        )
    )
    respx.get("http://timia.test/workspaces").mock(
        return_value=Response(
            200,
            json=[{"id": "ws1", "name": "Renamed", "role": "owner", "is_favorite": True}],
        )
    )
    out = await update_workspace_impl(client, "ws1", name="Renamed")
    assert out["name"] == "Renamed"
    assert out["role"] == "owner"
    assert out["is_favorite"] is True


@respx.mock
async def test_update_project_keeps_favorite_from_list(client):
    respx.patch("http://timia.test/workspaces/ws1/projects/p1").mock(
        return_value=Response(
            200,
            json={
                "id": "p1",
                "workspace_id": "ws1",
                "name": "Renamed",
                "description": None,
                "color": "#FFFFFF",
                "archived": False,
                "is_favorite": False,
                "can_manage": True,
            },
        )
    )
    respx.get("http://timia.test/workspaces/ws1/projects").mock(
        return_value=Response(
            200,
            json=[
                {
                    "id": "p1",
                    "workspace_id": "ws1",
                    "name": "Renamed",
                    "archived": False,
                    "is_favorite": True,
                    "can_manage": True,
                }
            ],
        )
    )
    out = await update_project_impl(client, "ws1", "p1", name="Renamed")
    assert out["name"] == "Renamed"
    assert out["is_favorite"] is True
    assert out["can_manage"] is True


@respx.mock
async def test_update_workspace_succeeds_when_list_reread_fails(client):
    respx.patch("http://timia.test/workspaces/ws1").mock(
        return_value=Response(
            200,
            json={
                "id": "ws1",
                "name": "Renamed",
                "description": None,
                "color": "#FFFFFF",
                "role": None,
                "is_favorite": False,
            },
        )
    )
    respx.get("http://timia.test/workspaces").mock(
        return_value=Response(403, json={"detail": "insufficient_scope"})
    )
    out = await update_workspace_impl(client, "ws1", name="Renamed")
    assert out["id"] == "ws1"
    assert out["name"] == "Renamed"
    assert "role" not in out
    assert "is_favorite" not in out


@respx.mock
async def test_update_project_succeeds_when_list_reread_fails(client):
    respx.patch("http://timia.test/workspaces/ws1/projects/p1").mock(
        return_value=Response(
            200,
            json={
                "id": "p1",
                "workspace_id": "ws1",
                "name": "Renamed",
                "description": None,
                "color": "#FFFFFF",
                "archived": False,
                "is_favorite": False,
                "can_manage": True,
            },
        )
    )
    respx.get("http://timia.test/workspaces/ws1/projects").mock(
        return_value=Response(403, json={"detail": "insufficient_scope"})
    )
    out = await update_project_impl(client, "ws1", "p1", name="Renamed")
    assert out["id"] == "p1"
    assert out["name"] == "Renamed"
    assert out["can_manage"] is True
    assert "is_favorite" not in out


@respx.mock
async def test_list_workspace_members_trims(client):
    respx.get("http://timia.test/workspaces/ws1/members").mock(
        return_value=Response(
            200,
            json=[
                {
                    "id": "m1",
                    "user_id": "u1",
                    "email": "a@b.c",
                    "display_name": "A",
                    "role": "owner",
                    "status": "active",
                    "is_creator": True,
                }
            ],
        )
    )
    out = await list_workspace_members_impl(client, "ws1")
    assert out == [
        {
            "user_id": "u1",
            "email": "a@b.c",
            "display_name": "A",
            "role": "owner",
            "status": "active",
        }
    ]


@respx.mock
async def test_list_assets_returns_account_ids(client):
    respx.get("http://timia.test/views/me/assets").mock(
        return_value=Response(
            200,
            json={
                "summary": {
                    "display_currency": "CNY",
                    "total_assets_minor": 1,
                    "total_liabilities_minor": 0,
                    "net_worth_minor": 1,
                    "fx_incomplete": False,
                    "holding_count": 9,
                },
                "parties": [
                    {
                        "id": "party1",
                        "code": "P1",
                        "name": "Broker",
                        "institution_kind": "broker",
                        "display_minor": 1,
                        "accounts": [
                            {
                                "id": "acc1",
                                "code": "A1",
                                "name": "普通交易",
                                "account_kind": "stock",
                                "display_minor": 1,
                                "fx_incomplete": False,
                                "balances": [],
                            }
                        ],
                    }
                ],
                "rates": [{"currency": "HKD", "cny_per_unit": "0.85", "updated_at": "x"}],
            },
        )
    )
    out = await list_assets_impl(client)
    assert out["parties"][0]["accounts"][0]["id"] == "acc1"
    assert "holding_count" not in out["summary"]


@respx.mock
async def test_update_sticky_note_patches(client):
    route = respx.patch("http://timia.test/sticky-notes/n1").mock(
        return_value=Response(
            200,
            json={
                "id": "n1",
                "title": "New",
                "content": "body",
                "recorded_at": "2026-09-26T01:00:00Z",
                "timezone": "Asia/Shanghai",
                "converted_count": 0,
                "archived_at": None,
            },
        )
    )
    out = await update_sticky_note_impl(client, "n1", title="New")
    assert route.called
    assert out["title"] == "New"


@respx.mock
async def test_get_sticky_note(client):
    respx.get("http://timia.test/sticky-notes/n1").mock(
        return_value=Response(
            200,
            json={
                "id": "n1",
                "title": "Note",
                "content": "body",
                "recorded_at": "2026-09-26T01:00:00Z",
                "timezone": "Asia/Shanghai",
                "converted_count": 0,
                "archived_at": None,
            },
        )
    )
    out = await get_sticky_note_impl(client, "n1")
    assert out["id"] == "n1"


@respx.mock
async def test_apply_plan_creates_period(client):
    route = respx.post("http://timia.test/plan-templates/t1/apply").mock(
        return_value=Response(
            201,
            json={
                "id": "run1",
                "status": "applied",
                "item_count": 2,
                "template_version": 1,
                "workspace_id": "ws1",
                "project_id": "p1",
                "period_start": "2026-12-21",
            },
        )
    )
    out = await apply_plan_impl(client, "t1", "ws1", "p1", "2026-12-21")
    assert route.called
    assert out["id"] == "run1"
