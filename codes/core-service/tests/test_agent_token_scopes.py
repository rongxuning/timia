import pytest

from app.services.agent_tokens import required_scope_for_request


@pytest.mark.parametrize(
    ("method", "path", "expected"),
    [
        ("GET", "/auth/me", "profile:read"),
        ("PATCH", "/auth/me", "profile:read"),
        ("GET", "/views/me/analytics", "profile:read"),
        ("GET", "/auth/agent-tokens", "admin:tokens"),
        ("POST", "/auth/agent-tokens", "admin:tokens"),
        ("DELETE", "/auth/agent-tokens/abc", "admin:tokens"),
        ("POST", "/auth/agent-tokens/audit", None),
        ("GET", "/workspaces", "workspace:read"),
        ("GET", "/views/workspace/x/activity", "workspace:read"),
        ("POST", "/workspaces/w/projects/p/items/i/comments", "workspace:write"),
        ("POST", "/workspaces", "workspace:write"),
        ("PATCH", "/workspaces/w", "workspace:write"),
        ("PATCH", "/workspaces/w/favorite", "workspace:write"),
        ("POST", "/workspaces/w/projects", "workspace:write"),
        ("PATCH", "/workspaces/w/projects/p", "workspace:write"),
        ("PATCH", "/workspaces/w/projects/p/favorite", "workspace:write"),
        ("GET", "/workspaces/w/members", "workspace:read"),
        ("POST", "/workspaces/w/members", "__deny__"),
        ("PATCH", "/workspaces/w/members/u", "__deny__"),
        ("DELETE", "/workspaces/w/members/u", "__deny__"),
        ("POST", "/workspaces/w/projects/p/members", "__deny__"),
        ("PATCH", "/workspaces/w/projects/p/members/u", "__deny__"),
        ("DELETE", "/workspaces/w/projects/p/members/u", "__deny__"),
        ("GET", "/views/schedule/calendar", "schedule:read"),
        ("GET", "/workspaces/w/projects/p/items", "schedule:read"),
        ("POST", "/workspaces/w/projects/p/items", "schedule:write"),
        ("PATCH", "/workspaces/w/projects/p/items/i", "schedule:write"),
        ("POST", "/views/schedule/natural-language/parse", "schedule:write"),
        ("GET", "/sticky-notes", "notes:read"),
        ("GET", "/sticky-notes/n1", "notes:read"),
        ("POST", "/sticky-notes", "notes:write"),
        ("POST", "/sticky-notes/n1/ai-parse", "notes:write"),
        ("POST", "/sticky-notes/n1/convert", "notes:write"),
        ("PATCH", "/sticky-notes/n1", "notes:write"),
        ("GET", "/views/plans", "plans:read"),
        ("GET", "/views/plans/p1", "plans:read"),
        ("GET", "/views/plan-notifications", "plans:read"),
        ("POST", "/plan-templates/t1/subscribe", "plans:write"),
        ("POST", "/plan-templates/t1/apply", "plans:write"),
        ("POST", "/plan-subscriptions/s1/import-current-period", "plans:write"),
        ("POST", "/plan-subscriptions/s1/cancel", "plans:write"),
        ("GET", "/plan-subscriptions/s1/current-period", "plans:read"),
        ("POST", "/plan-apply-runs/r1/confirm", "plans:write"),
        ("POST", "/plan-apply-runs/r1/skip", "plans:write"),
        ("POST", "/plan-notifications/n1/read", "plans:write"),
        ("GET", "/views/me/health", "health:read"),
        ("GET", "/views/me/health/workouts", "health:read"),
        ("GET", "/views/me/health/workouts/w1", "health:read"),
        ("GET", "/views/me/health/cards/steps", "health:read"),
        ("GET", "/views/me/assets", "assets:read"),
        ("GET", "/views/me/assets/accounts/a1/stocks", "assets:read"),
        ("GET", "/views/me/assets/accounts/a1/bank", "assets:read"),
        ("POST", "/asset-accounts", "assets:write"),
        ("POST", "/asset-accounts/a1/stocks", "assets:write"),
        ("POST", "/asset-accounts/a1/stocks/p1/marks", "assets:write"),
        ("POST", "/asset-accounts/a1/bank-products", "assets:write"),
        ("POST", "/asset-accounts/a1/bank-products/p1/savings-txns", "assets:write"),
        ("POST", "/asset-accounts/a1/bank-products/p1/investment-ops", "assets:write"),
        ("POST", "/asset-accounts/a1/bank-products/p1/credit-bills", "assets:write"),
        ("PUT", "/asset-fx-rates", "assets:write"),
        ("POST", "/asset-holdings", "__deny__"),
        ("PUT", "/asset-profile", "__deny__"),
    ],
)
def test_required_scope_for_request(method, path, expected):
    assert required_scope_for_request(method, path) == expected


def test_unknown_path_returns_sentinel():
    assert required_scope_for_request("GET", "/health/sync/samples") == "__deny__"
    assert required_scope_for_request("DELETE", "/health/data") == "__deny__"
    assert required_scope_for_request("GET", "/dev/db-tables") == "__deny__"
    assert required_scope_for_request("GET", "/views/me/assets") == "assets:read"
    assert required_scope_for_request("POST", "/asset-accounts/a1/stock-cash") == "__deny__"
    assert required_scope_for_request("PATCH", "/asset-holdings/h1") == "__deny__"
    assert required_scope_for_request("DELETE", "/sticky-notes/n1") == "__deny__"
    assert required_scope_for_request("POST", "/plan-templates/t1/apply") == "plans:write"
    assert required_scope_for_request("POST", "/workspaces/w/members") == "__deny__"
    assert required_scope_for_request("PATCH", "/workspaces/w/members/u") == "__deny__"
    assert required_scope_for_request("PATCH", "/workspaces/w/projects/p") == "workspace:write"
