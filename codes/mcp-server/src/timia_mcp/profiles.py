from __future__ import annotations

P0_TOOLS: set[str] = {
    "whoami",
    "update_profile",
    "get_analytics",
    "list_workspaces",
    "list_projects",
    "create_workspace",
    "update_workspace",
    "set_workspace_favorite",
    "create_project",
    "update_project",
    "set_project_favorite",
    "list_workspace_members",
    "list_project_members",
    "get_schedule",
    "get_schedule_dashboard",
    "list_overdue",
    "list_undated",
    "list_priority",
    "list_future",
    "get_schedule_map",
    "get_schedule_swimlane",
    "get_item",
    "get_item_detail",
    "list_items",
    "create_item",
    "update_item",
    "complete_item",
    "parse_natural_language",
    "get_workspace_dashboard",
    "get_project_dashboard",
    "get_activity",
    "list_comments",
    "add_comment",
    "list_assets",
    "get_stock_account",
    "get_bank_account",
    "import_stock_positions",
    "upsert_asset_fx_rate",
    "get_stock_day_snapshot",
}

P1_TOOLS: set[str] = P0_TOOLS | {
    "list_sticky_notes",
    "get_sticky_note",
    "create_sticky_note",
    "update_sticky_note",
    "ai_parse_sticky_note",
    "list_sticky_note_parses",
    "convert_sticky_note",
    "search_plans",
    "get_plan",
    "list_imported_plans",
    "list_subscribed_plans",
    "apply_plan",
    "subscribe_plan",
    "preview_plan_period",
    "import_plan_period",
    "confirm_plan_run",
    "skip_plan_run",
    "cancel_plan_subscription",
    "list_plan_notifications",
    "mark_plan_notification_read",
}
FULL_TOOLS: set[str] = P1_TOOLS | {
    "get_health_summary",
    "list_workouts",
    "get_workout",
    "get_health_metric",
}

_PROFILE_TOOLS: dict[str, set[str]] = {
    "p0": P0_TOOLS,
    "p1": P1_TOOLS,
    "full": FULL_TOOLS,
}


def is_tool_enabled(profile: str, name: str) -> bool:
    tools = _PROFILE_TOOLS.get(profile, P0_TOOLS)
    return name in tools
