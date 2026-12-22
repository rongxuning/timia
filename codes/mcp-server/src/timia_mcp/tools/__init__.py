from __future__ import annotations

from collections.abc import Awaitable, Callable
from dataclasses import dataclass

from timia_mcp.config import Settings
from timia_mcp.http_client import TimiaHttpClient
from timia_mcp.profiles import is_tool_enabled
from timia_mcp.tools.assets import (
    get_bank_account_impl,
    get_stock_account_impl,
    get_stock_day_snapshot_impl,
    import_stock_positions_impl,
    list_assets_impl,
    upsert_asset_fx_rate_impl,
)
from timia_mcp.tools.comments import add_comment_impl, list_comments_impl
from timia_mcp.tools.health import (
    get_health_metric_impl,
    get_health_summary_impl,
    get_workout_impl,
    list_workouts_impl,
)
from timia_mcp.tools.items import (
    complete_item_impl,
    create_item_impl,
    get_item_detail_impl,
    get_item_impl,
    list_items_impl,
    parse_natural_language_impl,
    update_item_impl,
)
from timia_mcp.tools.notes import (
    ai_parse_sticky_note_impl,
    convert_sticky_note_impl,
    create_sticky_note_impl,
    get_sticky_note_impl,
    list_sticky_note_parses_impl,
    list_sticky_notes_impl,
    update_sticky_note_impl,
)
from timia_mcp.tools.plans import (
    apply_plan_impl,
    cancel_plan_subscription_impl,
    confirm_plan_run_impl,
    get_plan_impl,
    import_plan_period_impl,
    list_imported_plans_impl,
    list_plan_notifications_impl,
    list_subscribed_plans_impl,
    mark_plan_notification_read_impl,
    preview_plan_period_impl,
    search_plans_impl,
    skip_plan_run_impl,
    subscribe_plan_impl,
)
from timia_mcp.tools.profile import get_analytics_impl, update_profile_impl, whoami_impl
from timia_mcp.tools.prompts import register_prompts
from timia_mcp.tools.resources import register_resources
from timia_mcp.tools.schedule import (
    get_schedule_dashboard_impl,
    get_schedule_impl,
    get_schedule_map_impl,
    get_schedule_swimlane_impl,
    list_future_impl,
    list_overdue_impl,
    list_priority_impl,
    list_undated_impl,
)
from timia_mcp.tools.workspace import (
    create_project_impl,
    create_workspace_impl,
    get_activity_impl,
    get_project_dashboard_impl,
    get_workspace_dashboard_impl,
    list_project_members_impl,
    list_projects_impl,
    list_workspace_members_impl,
    list_workspaces_impl,
    set_project_favorite_impl,
    set_workspace_favorite_impl,
    update_project_impl,
    update_workspace_impl,
)

try:
    from mcp.server.fastmcp import FastMCP as _MCPApp
except ImportError:
    from mcp.server.mcpserver import MCPServer as _MCPApp

RunTool = Callable[..., Awaitable[str]]


@dataclass(frozen=True)
class ToolContext:
    settings: Settings
    client: TimiaHttpClient
    run_tool: RunTool


def registered_tool_names(mcp: _MCPApp) -> set[str]:
    return set(mcp._tool_manager._tools.keys())


def register_all(mcp: _MCPApp, ctx: ToolContext) -> None:
    settings = ctx.settings
    run = ctx.run_tool

    if is_tool_enabled(settings.tool_profile, "whoami"):

        @mcp.tool(
            name="whoami",
            description="Return the authenticated Timia user (id, email, display_name, system_role).",
        )
        async def whoami() -> str:
            return await run("whoami", whoami_impl)

    if is_tool_enabled(settings.tool_profile, "update_profile"):

        @mcp.tool(
            name="update_profile",
            description=(
                "Update the current user's calendar preferences: week_starts_on "
                "(1 Monday, 6 Saturday, 7 Sunday) and show_lunar_calendar."
            ),
        )
        async def update_profile(
            week_starts_on: int | None = None,
            show_lunar_calendar: bool | None = None,
        ) -> str:
            return await run(
                "update_profile",
                update_profile_impl,
                week_starts_on=week_starts_on,
                show_lunar_calendar=show_lunar_calendar,
            )

    if is_tool_enabled(settings.tool_profile, "get_analytics"):

        @mcp.tool(
            name="get_analytics",
            description="Return the personal analytics summary shown on the web analytics page.",
        )
        async def get_analytics() -> str:
            return await run("get_analytics", get_analytics_impl)

    if is_tool_enabled(settings.tool_profile, "list_workspaces"):

        @mcp.tool(
            name="list_workspaces",
            description="List workspaces the user belongs to (id, name, role, is_favorite).",
        )
        async def list_workspaces(favorite_only: bool = False) -> str:
            return await run(
                "list_workspaces", list_workspaces_impl, favorite_only=favorite_only
            )

    if is_tool_enabled(settings.tool_profile, "list_projects"):

        @mcp.tool(
            name="list_projects",
            description="List projects in a workspace (id, name, archived).",
        )
        async def list_projects(workspace_id: str) -> str:
            return await run(
                "list_projects", list_projects_impl, workspace_id=workspace_id
            )

    if is_tool_enabled(settings.tool_profile, "get_workspace_dashboard"):

        @mcp.tool(
            name="get_workspace_dashboard",
            description="Return the workspace home dashboard (stats, projects, members).",
        )
        async def get_workspace_dashboard(workspace_id: str) -> str:
            return await run(
                "get_workspace_dashboard",
                get_workspace_dashboard_impl,
                workspace_id=workspace_id,
            )

    if is_tool_enabled(settings.tool_profile, "get_project_dashboard"):

        @mcp.tool(
            name="get_project_dashboard",
            description="Return the project home dashboard (stats, members, metadata).",
        )
        async def get_project_dashboard(workspace_id: str, project_id: str) -> str:
            return await run(
                "get_project_dashboard",
                get_project_dashboard_impl,
                workspace_id=workspace_id,
                project_id=project_id,
            )

    if is_tool_enabled(settings.tool_profile, "get_activity"):

        @mcp.tool(
            name="get_activity",
            description="Return recent workspace activity timeline entries.",
        )
        async def get_activity(workspace_id: str, limit: int = 20) -> str:
            return await run(
                "get_activity",
                get_activity_impl,
                workspace_id=workspace_id,
                limit=limit,
            )

    if is_tool_enabled(settings.tool_profile, "create_workspace"):

        @mcp.tool(
            name="create_workspace",
            description="Create a workspace owned by the current user.",
        )
        async def create_workspace(
            name: str,
            description: str | None = None,
            color: str | None = None,
        ) -> str:
            return await run(
                "create_workspace",
                create_workspace_impl,
                name=name,
                description=description,
                color=color,
            )

    if is_tool_enabled(settings.tool_profile, "update_workspace"):

        @mcp.tool(
            name="update_workspace",
            description="Update a workspace name, description, or color (owner only).",
        )
        async def update_workspace(
            workspace_id: str,
            name: str | None = None,
            description: str | None = None,
            color: str | None = None,
        ) -> str:
            return await run(
                "update_workspace",
                update_workspace_impl,
                workspace_id=workspace_id,
                name=name,
                description=description,
                color=color,
            )

    if is_tool_enabled(settings.tool_profile, "set_workspace_favorite"):

        @mcp.tool(
            name="set_workspace_favorite",
            description="Mark or unmark a workspace as favorite for the current user.",
        )
        async def set_workspace_favorite(workspace_id: str, is_favorite: bool) -> str:
            return await run(
                "set_workspace_favorite",
                set_workspace_favorite_impl,
                workspace_id=workspace_id,
                is_favorite=is_favorite,
            )

    if is_tool_enabled(settings.tool_profile, "create_project"):

        @mcp.tool(
            name="create_project",
            description="Create a project in a workspace (workspace owner only).",
        )
        async def create_project(
            workspace_id: str,
            name: str,
            description: str | None = None,
            color: str | None = None,
        ) -> str:
            return await run(
                "create_project",
                create_project_impl,
                workspace_id=workspace_id,
                name=name,
                description=description,
                color=color,
            )

    if is_tool_enabled(settings.tool_profile, "update_project"):

        @mcp.tool(
            name="update_project",
            description="Update a project name, description, color, or archived flag.",
        )
        async def update_project(
            workspace_id: str,
            project_id: str,
            name: str | None = None,
            description: str | None = None,
            color: str | None = None,
            archived: bool | None = None,
        ) -> str:
            return await run(
                "update_project",
                update_project_impl,
                workspace_id=workspace_id,
                project_id=project_id,
                name=name,
                description=description,
                color=color,
                archived=archived,
            )

    if is_tool_enabled(settings.tool_profile, "set_project_favorite"):

        @mcp.tool(
            name="set_project_favorite",
            description="Mark or unmark a project as favorite for the current user.",
        )
        async def set_project_favorite(
            workspace_id: str, project_id: str, is_favorite: bool
        ) -> str:
            return await run(
                "set_project_favorite",
                set_project_favorite_impl,
                workspace_id=workspace_id,
                project_id=project_id,
                is_favorite=is_favorite,
            )

    if is_tool_enabled(settings.tool_profile, "list_workspace_members"):

        @mcp.tool(
            name="list_workspace_members",
            description="List members of a workspace (user_id, display_name, role, status).",
        )
        async def list_workspace_members(workspace_id: str) -> str:
            return await run(
                "list_workspace_members",
                list_workspace_members_impl,
                workspace_id=workspace_id,
            )

    if is_tool_enabled(settings.tool_profile, "list_project_members"):

        @mcp.tool(
            name="list_project_members",
            description="List members of a project (user_id, display_name, role, status).",
        )
        async def list_project_members(workspace_id: str, project_id: str) -> str:
            return await run(
                "list_project_members",
                list_project_members_impl,
                workspace_id=workspace_id,
                project_id=project_id,
            )

    if is_tool_enabled(settings.tool_profile, "get_schedule"):

        @mcp.tool(
            name="get_schedule",
            description=(
                "Return trimmed calendar task items for day/week/month "
                "(default week), or year heatmap month summaries when view=year."
            ),
        )
        async def get_schedule(
            view: str = "week",
            anchor: str | None = None,
            scope: str = "me",
            workspace_id: str | None = None,
            project_id: str | None = None,
            timezone: str | None = None,
        ) -> str:
            return await run(
                "get_schedule",
                get_schedule_impl,
                view=view,
                anchor=anchor,
                scope=scope,
                workspace_id=workspace_id,
                project_id=project_id,
                timezone=timezone or settings.default_timezone,
            )

    if is_tool_enabled(settings.tool_profile, "get_schedule_dashboard"):

        @mcp.tool(
            name="get_schedule_dashboard",
            description="Return personal schedule dashboard counts and summary fields.",
        )
        async def get_schedule_dashboard() -> str:
            return await run("get_schedule_dashboard", get_schedule_dashboard_impl)

    if is_tool_enabled(settings.tool_profile, "list_overdue"):

        @mcp.tool(
            name="list_overdue",
            description="List overdue schedule items (trimmed summaries).",
        )
        async def list_overdue(
            scope: str = "me",
            workspace_id: str | None = None,
            project_id: str | None = None,
            timezone: str | None = None,
        ) -> str:
            return await run(
                "list_overdue",
                list_overdue_impl,
                scope=scope,
                workspace_id=workspace_id,
                project_id=project_id,
                timezone=timezone or settings.default_timezone,
            )

    if is_tool_enabled(settings.tool_profile, "list_undated"):

        @mcp.tool(
            name="list_undated",
            description="List schedule items without start/end dates.",
        )
        async def list_undated(
            scope: str = "me",
            workspace_id: str | None = None,
            project_id: str | None = None,
        ) -> str:
            return await run(
                "list_undated",
                list_undated_impl,
                scope=scope,
                workspace_id=workspace_id,
                project_id=project_id,
            )

    if is_tool_enabled(settings.tool_profile, "list_priority"):

        @mcp.tool(
            name="list_priority",
            description="List schedule items grouped by priority quadrants (flattened summaries).",
        )
        async def list_priority(
            scope: str = "me",
            workspace_id: str | None = None,
            project_id: str | None = None,
        ) -> str:
            return await run(
                "list_priority",
                list_priority_impl,
                scope=scope,
                workspace_id=workspace_id,
                project_id=project_id,
            )

    if is_tool_enabled(settings.tool_profile, "list_future"):

        @mcp.tool(
            name="list_future",
            description="List upcoming schedule items after today.",
        )
        async def list_future(
            scope: str = "me",
            workspace_id: str | None = None,
            project_id: str | None = None,
            timezone: str | None = None,
            limit: int = 10,
            offset: int = 0,
        ) -> str:
            return await run(
                "list_future",
                list_future_impl,
                scope=scope,
                workspace_id=workspace_id,
                project_id=project_id,
                timezone=timezone or settings.default_timezone,
                limit=limit,
                offset=offset,
            )

    if is_tool_enabled(settings.tool_profile, "get_schedule_map"):

        @mcp.tool(
            name="get_schedule_map",
            description=(
                "List schedule items that have map coordinates. "
                "When project_id is set, workspace_id is required."
            ),
        )
        async def get_schedule_map(
            workspace_id: str | None = None,
            project_id: str | None = None,
            status: list[str] | None = None,
            limit: int = 500,
        ) -> str:
            return await run(
                "get_schedule_map",
                get_schedule_map_impl,
                workspace_id=workspace_id,
                project_id=project_id,
                status=status,
                limit=limit,
            )

    if is_tool_enabled(settings.tool_profile, "get_schedule_swimlane"):

        @mcp.tool(
            name="get_schedule_swimlane",
            description="Return schedule items grouped into swimlane columns by status.",
        )
        async def get_schedule_swimlane(
            scope: str = "me",
            workspace_id: str | None = None,
            project_id: str | None = None,
            status: str | None = None,
            limit: int = 10,
            offset: int = 0,
            timezone: str | None = None,
            anchor: str | None = None,
        ) -> str:
            return await run(
                "get_schedule_swimlane",
                get_schedule_swimlane_impl,
                scope=scope,
                workspace_id=workspace_id,
                project_id=project_id,
                status=status,
                limit=limit,
                offset=offset,
                timezone=timezone or settings.default_timezone,
                anchor=anchor,
            )

    if is_tool_enabled(settings.tool_profile, "get_item"):

        @mcp.tool(
            name="get_item",
            description="Return a single item summary (id, version, title, start_at, end_at, status).",
        )
        async def get_item(workspace_id: str, project_id: str, item_id: str) -> str:
            return await run(
                "get_item",
                get_item_impl,
                workspace_id=workspace_id,
                project_id=project_id,
                item_id=item_id,
            )

    if is_tool_enabled(settings.tool_profile, "get_item_detail"):

        @mcp.tool(
            name="get_item_detail",
            description=(
                "Return a full item detail: body, people, location, version, and comments."
            ),
        )
        async def get_item_detail(workspace_id: str, project_id: str, item_id: str) -> str:
            return await run(
                "get_item_detail",
                get_item_detail_impl,
                workspace_id=workspace_id,
                project_id=project_id,
                item_id=item_id,
            )

    if is_tool_enabled(settings.tool_profile, "list_items"):

        @mcp.tool(
            name="list_items",
            description="List items in a project with optional status filter and limit.",
        )
        async def list_items(
            workspace_id: str,
            project_id: str,
            status: str | None = None,
            limit: int | None = None,
        ) -> str:
            return await run(
                "list_items",
                list_items_impl,
                workspace_id=workspace_id,
                project_id=project_id,
                status=status,
                limit=limit,
            )

    if is_tool_enabled(settings.tool_profile, "create_item"):

        @mcp.tool(
            name="create_item",
            description="Create a schedule item in a project (requires schedule:write).",
        )
        async def create_item(
            workspace_id: str,
            project_id: str,
            title: str,
            body: str | None = None,
            color: str | None = None,
            status: str | None = None,
            priority: str | None = None,
            start_at: str | None = None,
            end_at: str | None = None,
            location: str | None = None,
            details: str | None = None,
            assignee_user_id: str | None = None,
            participant_user_ids: list[str] | None = None,
            repeat: str | None = None,
        ) -> str:
            return await run(
                "create_item",
                create_item_impl,
                workspace_id=workspace_id,
                project_id=project_id,
                title=title,
                body=body,
                color=color,
                status=status,
                priority=priority,
                start_at=start_at,
                end_at=end_at,
                location=location,
                details=details,
                assignee_user_id=assignee_user_id,
                participant_user_ids=participant_user_ids,
                repeat=repeat,
            )

    if is_tool_enabled(settings.tool_profile, "update_item"):

        @mcp.tool(
            name="update_item",
            description="Update an item (version required; 409 returns version_conflict).",
        )
        async def update_item(
            workspace_id: str,
            project_id: str,
            item_id: str,
            version: int,
            title: str | None = None,
            body: str | None = None,
            color: str | None = None,
            status: str | None = None,
            priority: str | None = None,
            start_at: str | None = None,
            end_at: str | None = None,
            completed_at: str | None = None,
            location: str | None = None,
            details: str | None = None,
            assignee_user_id: str | None = None,
            participant_user_ids: list[str] | None = None,
            repeat: str | None = None,
        ) -> str:
            return await run(
                "update_item",
                update_item_impl,
                workspace_id=workspace_id,
                project_id=project_id,
                item_id=item_id,
                version=version,
                title=title,
                body=body,
                color=color,
                status=status,
                priority=priority,
                start_at=start_at,
                end_at=end_at,
                completed_at=completed_at,
                location=location,
                details=details,
                assignee_user_id=assignee_user_id,
                participant_user_ids=participant_user_ids,
                repeat=repeat,
            )

    if is_tool_enabled(settings.tool_profile, "complete_item"):

        @mcp.tool(
            name="complete_item",
            description="Mark an item as done (sets status=done and completed_at).",
        )
        async def complete_item(
            workspace_id: str,
            project_id: str,
            item_id: str,
            version: int,
        ) -> str:
            return await run(
                "complete_item",
                complete_item_impl,
                workspace_id=workspace_id,
                project_id=project_id,
                item_id=item_id,
                version=version,
            )

    if is_tool_enabled(settings.tool_profile, "parse_natural_language"):

        @mcp.tool(
            name="parse_natural_language",
            description=(
                "Parse natural-language task text into a draft (does not persist; "
                "use create_item to save)."
            ),
        )
        async def parse_natural_language(
            text: str,
            reference_time: str,
            selected_date: str,
            timezone: str | None = None,
        ) -> str:
            return await run(
                "parse_natural_language",
                parse_natural_language_impl,
                text=text,
                reference_time=reference_time,
                selected_date=selected_date,
                timezone=timezone or settings.default_timezone,
            )

    if is_tool_enabled(settings.tool_profile, "list_comments"):

        @mcp.tool(
            name="list_comments",
            description="List comments on an item (id, author, body, created_at).",
        )
        async def list_comments(
            workspace_id: str,
            project_id: str,
            item_id: str,
        ) -> str:
            return await run(
                "list_comments",
                list_comments_impl,
                workspace_id=workspace_id,
                project_id=project_id,
                item_id=item_id,
            )

    if is_tool_enabled(settings.tool_profile, "list_assets"):

        @mcp.tool(
            name="list_assets",
            description=(
                "Read the personal asset book: summary, institutions, and accounts. "
                "Does not write balances."
            ),
        )
        async def list_assets() -> str:
            return await run("list_assets", list_assets_impl)

    if is_tool_enabled(settings.tool_profile, "get_stock_account"):

        @mcp.tool(
            name="get_stock_account",
            description=(
                "Read one stock account's positions and flow for a date range "
                "(YYYY-MM-DD start and end)."
            ),
        )
        async def get_stock_account(
            account_id: str,
            start: str,
            end: str,
            timezone: str | None = None,
        ) -> str:
            return await run(
                "get_stock_account",
                get_stock_account_impl,
                account_id=account_id,
                start=start,
                end=end,
                timezone=timezone or settings.default_timezone,
            )

    if is_tool_enabled(settings.tool_profile, "get_bank_account"):

        @mcp.tool(
            name="get_bank_account",
            description=(
                "Read one bank account's products and summary for a date range "
                "(YYYY-MM-DD start and end)."
            ),
        )
        async def get_bank_account(
            account_id: str,
            start: str,
            end: str,
            timezone: str | None = None,
            product_id: str | None = None,
        ) -> str:
            return await run(
                "get_bank_account",
                get_bank_account_impl,
                account_id=account_id,
                start=start,
                end=end,
                timezone=timezone or settings.default_timezone,
                product_id=product_id,
            )

    if is_tool_enabled(settings.tool_profile, "import_stock_positions"):

        @mcp.tool(
            name="import_stock_positions",
            description=(
                "Write real stock positions into the personal asset book. "
                "Prices are decimal strings in the listing currency, with up to three decimals. "
                "cost_price may be negative. market is a_share or hk_share. "
                "symbol is 1-12 letters or digits and must not include an exchange suffix. "
                "recorded_at is an ISO datetime, or YYYY-MM-DD meaning 00:00 in the client "
                "timezone (default Asia/Shanghai). Omit it to let the server stamp now. "
                "An existing symbol receives a new mark instead of a second position. "
                "Omit account_id only to use the sole stock account, or to create 普通交易. "
                "A provided account_id is never replaced by a new account."
            ),
        )
        async def import_stock_positions(
            positions: list[dict],
            account_id: str | None = None,
            reason: str = "券商持仓导入",
            recorded_at: str | None = None,
        ) -> str:
            return await run(
                "import_stock_positions",
                import_stock_positions_impl,
                positions=positions,
                account_id=account_id,
                reason=reason,
                recorded_at=recorded_at,
            )

    if is_tool_enabled(settings.tool_profile, "upsert_asset_fx_rate"):

        @mcp.tool(
            name="upsert_asset_fx_rate",
            description=(
                "Upsert one display FX rate for the personal asset book. "
                "Writes a real rate. currency is a 3-letter code other than CNY. "
                "cny_per_unit is how many CNY equal 1 unit of that currency, such as HKD 0.84944. "
                "Requires assets:write."
            ),
        )
        async def upsert_asset_fx_rate(currency: str, cny_per_unit: str) -> str:
            return await run(
                "upsert_asset_fx_rate",
                upsert_asset_fx_rate_impl,
                currency=currency,
                cny_per_unit=cny_per_unit,
            )

    if is_tool_enabled(settings.tool_profile, "get_stock_day_snapshot"):

        @mcp.tool(
            name="get_stock_day_snapshot",
            description=(
                "Read whether a stock account already has position marks recorded on a "
                "calendar day (YYYY-MM-DD). timezone defaults to Asia/Shanghai. "
                "has_snapshot is true only when a mark falls on that day. "
                "positions lists those same-day holdings: symbol, shares, cost_price_minor, "
                "market_price_minor, currency, and recorded_at. "
                "Earlier marks are omitted so a weekday reminder can skip a duplicate import. "
                "Does not write balances."
            ),
        )
        async def get_stock_day_snapshot(
            account_id: str,
            day: str,
            timezone: str | None = None,
        ) -> str:
            return await run(
                "get_stock_day_snapshot",
                get_stock_day_snapshot_impl,
                account_id=account_id,
                day=day,
                timezone=timezone or settings.default_timezone,
            )

    if is_tool_enabled(settings.tool_profile, "add_comment"):

        @mcp.tool(
            name="add_comment",
            description="Add a comment to an item (requires workspace:write).",
        )
        async def add_comment(
            workspace_id: str,
            project_id: str,
            item_id: str,
            body: str,
        ) -> str:
            return await run(
                "add_comment",
                add_comment_impl,
                workspace_id=workspace_id,
                project_id=project_id,
                item_id=item_id,
                body=body,
            )

    if is_tool_enabled(settings.tool_profile, "list_sticky_notes"):

        @mcp.tool(
            name="list_sticky_notes",
            description="List the user's sticky notes (id, title, content, recorded_at).",
        )
        async def list_sticky_notes(
            limit: int = 20,
            cursor: str | None = None,
            include_archived: bool = False,
        ) -> str:
            return await run(
                "list_sticky_notes",
                list_sticky_notes_impl,
                limit=limit,
                cursor=cursor,
                include_archived=include_archived,
            )

    if is_tool_enabled(settings.tool_profile, "get_sticky_note"):

        @mcp.tool(
            name="get_sticky_note",
            description="Return one sticky note owned by the user.",
        )
        async def get_sticky_note(note_id: str) -> str:
            return await run("get_sticky_note", get_sticky_note_impl, note_id=note_id)

    if is_tool_enabled(settings.tool_profile, "create_sticky_note"):

        @mcp.tool(
            name="create_sticky_note",
            description="Create a sticky note for the user (requires notes:write).",
        )
        async def create_sticky_note(
            content: str,
            title: str | None = None,
            timezone: str | None = None,
            auto_parse: bool = False,
        ) -> str:
            return await run(
                "create_sticky_note",
                create_sticky_note_impl,
                content=content,
                title=title,
                timezone=timezone or settings.default_timezone,
                auto_parse=auto_parse,
            )

    if is_tool_enabled(settings.tool_profile, "update_sticky_note"):

        @mcp.tool(
            name="update_sticky_note",
            description="Update a sticky note title or content (requires notes:write).",
        )
        async def update_sticky_note(
            note_id: str,
            title: str | None = None,
            content: str | None = None,
        ) -> str:
            return await run(
                "update_sticky_note",
                update_sticky_note_impl,
                note_id=note_id,
                title=title,
                content=content,
            )

    if is_tool_enabled(settings.tool_profile, "ai_parse_sticky_note"):

        @mcp.tool(
            name="ai_parse_sticky_note",
            description=(
                "Parse a sticky note into a task draft (requires notes:write). "
                "Does not create a schedule item."
            ),
        )
        async def ai_parse_sticky_note(note_id: str) -> str:
            return await run(
                "ai_parse_sticky_note", ai_parse_sticky_note_impl, note_id=note_id
            )

    if is_tool_enabled(settings.tool_profile, "list_sticky_note_parses"):

        @mcp.tool(
            name="list_sticky_note_parses",
            description="List AI parse drafts for a sticky note. Does not create a schedule item.",
        )
        async def list_sticky_note_parses(note_id: str, latest: bool = False) -> str:
            return await run(
                "list_sticky_note_parses",
                list_sticky_note_parses_impl,
                note_id=note_id,
                latest=latest,
            )

    if is_tool_enabled(settings.tool_profile, "convert_sticky_note"):

        @mcp.tool(
            name="convert_sticky_note",
            description=(
                "Create a real schedule item from a sticky-note parse. "
                "Requires notes:write plus workspace_id and project_id. "
                "Pass item_id only when linking an existing item."
            ),
        )
        async def convert_sticky_note(
            note_id: str,
            parse_id: str,
            workspace_id: str,
            project_id: str,
            item_id: str | None = None,
        ) -> str:
            return await run(
                "convert_sticky_note",
                convert_sticky_note_impl,
                note_id=note_id,
                parse_id=parse_id,
                workspace_id=workspace_id,
                project_id=project_id,
                item_id=item_id,
            )

    if is_tool_enabled(settings.tool_profile, "search_plans"):

        @mcp.tool(
            name="search_plans",
            description="Search plan templates (id, title, usage_kind, period_kind, tags).",
        )
        async def search_plans(
            q: str | None = None,
            tab: str = "discover",
            limit: int = 20,
            offset: int = 0,
        ) -> str:
            return await run(
                "search_plans",
                search_plans_impl,
                q=q,
                tab=tab,
                limit=limit,
                offset=offset,
            )

    if is_tool_enabled(settings.tool_profile, "get_plan"):

        @mcp.tool(
            name="get_plan",
            description="Return a plan template with trimmed slots and the user's subscription.",
        )
        async def get_plan(plan_id: str) -> str:
            return await run("get_plan", get_plan_impl, plan_id=plan_id)

    if is_tool_enabled(settings.tool_profile, "list_imported_plans"):

        @mcp.tool(
            name="list_imported_plans",
            description="List plan templates the user has already imported.",
        )
        async def list_imported_plans(
            q: str | None = None, limit: int = 20, offset: int = 0
        ) -> str:
            return await run(
                "list_imported_plans",
                list_imported_plans_impl,
                q=q,
                limit=limit,
                offset=offset,
            )

    if is_tool_enabled(settings.tool_profile, "list_subscribed_plans"):

        @mcp.tool(
            name="list_subscribed_plans",
            description="List the user's plan subscriptions.",
        )
        async def list_subscribed_plans(
            q: str | None = None, limit: int = 20, offset: int = 0
        ) -> str:
            return await run(
                "list_subscribed_plans",
                list_subscribed_plans_impl,
                q=q,
                limit=limit,
                offset=offset,
            )

    if is_tool_enabled(settings.tool_profile, "apply_plan"):

        @mcp.tool(
            name="apply_plan",
            description=(
                "Apply a plan-mode template for one period and create real tasks. "
                "Requires plans:write, workspace_id, project_id, and period_start (YYYY-MM-DD)."
            ),
        )
        async def apply_plan(
            plan_id: str,
            workspace_id: str,
            project_id: str,
            period_start: str,
        ) -> str:
            return await run(
                "apply_plan",
                apply_plan_impl,
                plan_id=plan_id,
                workspace_id=workspace_id,
                project_id=project_id,
                period_start=period_start,
            )

    if is_tool_enabled(settings.tool_profile, "subscribe_plan"):

        @mcp.tool(
            name="subscribe_plan",
            description=(
                "Subscribe to a plan template and create real tasks for the current period "
                "when the server imports it. Requires plans:write, workspace_id, and project_id."
            ),
        )
        async def subscribe_plan(
            plan_id: str,
            workspace_id: str,
            project_id: str,
            timezone: str | None = None,
        ) -> str:
            return await run(
                "subscribe_plan",
                subscribe_plan_impl,
                plan_id=plan_id,
                workspace_id=workspace_id,
                project_id=project_id,
                timezone=timezone or settings.default_timezone,
            )

    if is_tool_enabled(settings.tool_profile, "preview_plan_period"):

        @mcp.tool(
            name="preview_plan_period",
            description="Preview the current subscription period without creating tasks.",
        )
        async def preview_plan_period(subscription_id: str) -> str:
            return await run(
                "preview_plan_period",
                preview_plan_period_impl,
                subscription_id=subscription_id,
            )

    if is_tool_enabled(settings.tool_profile, "import_plan_period"):

        @mcp.tool(
            name="import_plan_period",
            description=(
                "Import the current plan period into the subscribed project, creating real "
                "tasks. Requires plans:write. Optional slot_ids limits which slots are created."
            ),
        )
        async def import_plan_period(
            subscription_id: str,
            slot_ids: list[str] | None = None,
        ) -> str:
            return await run(
                "import_plan_period",
                import_plan_period_impl,
                subscription_id=subscription_id,
                slot_ids=slot_ids,
            )

    if is_tool_enabled(settings.tool_profile, "confirm_plan_run"):

        @mcp.tool(
            name="confirm_plan_run",
            description=(
                "Confirm a pending plan apply run and create real tasks. Requires plans:write."
            ),
        )
        async def confirm_plan_run(run_id: str) -> str:
            return await run("confirm_plan_run", confirm_plan_run_impl, run_id=run_id)

    if is_tool_enabled(settings.tool_profile, "skip_plan_run"):

        @mcp.tool(
            name="skip_plan_run",
            description="Skip a pending plan apply run without creating tasks.",
        )
        async def skip_plan_run(run_id: str) -> str:
            return await run("skip_plan_run", skip_plan_run_impl, run_id=run_id)

    if is_tool_enabled(settings.tool_profile, "cancel_plan_subscription"):

        @mcp.tool(
            name="cancel_plan_subscription",
            description="Cancel a plan subscription. Does not delete already imported tasks.",
        )
        async def cancel_plan_subscription(subscription_id: str) -> str:
            return await run(
                "cancel_plan_subscription",
                cancel_plan_subscription_impl,
                subscription_id=subscription_id,
            )

    if is_tool_enabled(settings.tool_profile, "list_plan_notifications"):

        @mcp.tool(
            name="list_plan_notifications",
            description="List plan notifications and the unread count.",
        )
        async def list_plan_notifications(limit: int = 20, offset: int = 0) -> str:
            return await run(
                "list_plan_notifications",
                list_plan_notifications_impl,
                limit=limit,
                offset=offset,
            )

    if is_tool_enabled(settings.tool_profile, "mark_plan_notification_read"):

        @mcp.tool(
            name="mark_plan_notification_read",
            description="Mark one plan notification as read.",
        )
        async def mark_plan_notification_read(notification_id: str) -> str:
            return await run(
                "mark_plan_notification_read",
                mark_plan_notification_read_impl,
                notification_id=notification_id,
            )

    if is_tool_enabled(settings.tool_profile, "get_health_summary"):

        @mcp.tool(
            name="get_health_summary",
            description=(
                "Read-only health summary (timezone, current metrics, scores, insight, "
                "up to five recent workouts). Does not sync or delete health data."
            ),
        )
        async def get_health_summary(
            selected_date: str | None = None,
            range_days: int | None = None,
        ) -> str:
            return await run(
                "get_health_summary",
                get_health_summary_impl,
                selected_date=selected_date,
                range_days=range_days,
            )

    if is_tool_enabled(settings.tool_profile, "list_workouts"):

        @mcp.tool(
            name="list_workouts",
            description="List recent workouts (read-only). Optional end date (YYYY-MM-DD) and days.",
        )
        async def list_workouts(end: str | None = None, days: int | None = None) -> str:
            return await run("list_workouts", list_workouts_impl, end=end, days=days)

    if is_tool_enabled(settings.tool_profile, "get_workout"):

        @mcp.tool(
            name="get_workout",
            description=(
                "Read one workout summary, capped splits, and route point count. "
                "Does not return the full GPS track."
            ),
        )
        async def get_workout(workout_id: str) -> str:
            return await run("get_workout", get_workout_impl, workout_id=workout_id)

    if is_tool_enabled(settings.tool_profile, "get_health_metric"):

        @mcp.tool(
            name="get_health_metric",
            description="Read one health card (metric, stats, capped hourly buckets).",
        )
        async def get_health_metric(
            metric: str,
            selected_date: str | None = None,
            range_days: int | None = None,
        ) -> str:
            return await run(
                "get_health_metric",
                get_health_metric_impl,
                metric=metric,
                selected_date=selected_date,
                range_days=range_days,
            )

    if settings.tool_profile in {"p1", "full"}:
        register_resources(mcp, ctx)
        register_prompts(mcp, ctx)
