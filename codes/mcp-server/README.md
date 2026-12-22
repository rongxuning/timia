# Timia MCP Server (`timia`)

MCP server for Timia schedule, workspace, and item tools. Calls go through
core-service REST with a Personal Access Token (`tm_pat_…`).

Supports two transports:

| Mode | When to use |
|------|-------------|
| **stdio** (default) | Local Cursor / Claude Desktop process |
| **http** (Streamable HTTP) | Hosted at `https://timia.online/mcp` |

## Install

```bash
make mcp-server-install
# or: cd codes/mcp-server && uv sync
```

## Create a PAT

1. Start core-service (`make core-service`) and obtain a Web JWT.
2. Mint a PAT:

```bash
# local
curl -s -X POST http://127.0.0.1:8000/auth/agent-tokens \
  -H "Authorization: Bearer <jwt>" \
  -H "Content-Type: application/json" \
  -d '{"name":"cursor-local"}'

# production
curl -s -X POST https://timia.online/core-service/auth/agent-tokens \
  -H "Authorization: Bearer <jwt>" \
  -H "Content-Type: application/json" \
  -d '{"name":"cursor-prod"}'
```

Save the one-time `token` value (`tm_pat_…`).

Cursor `mcpServers` key is **`timia`**. That key is the name shown in Cursor. The process command remains `timia-mcp`. Do not use `timia-prod`. Pick one mode; do not register the same key twice.

The server advertises the Timia App icon in MCP `serverInfo.icons` (`src`, `mimeType`, `sizes`). Cursor `mcp.json` has no icon field.

## Mode A — stdio → local API

`~/.cursor/mcp.json`:

```json
{
  "mcpServers": {
    "timia": {
      "command": "uv",
      "args": ["--directory", "/abs/path/codes/mcp-server", "run", "timia-mcp"],
      "env": {
        "TIMIA_API_BASE": "http://127.0.0.1:8000",
        "TIMIA_PAT": "tm_pat_…",
        "TIMIA_TOOL_PROFILE": "full"
      }
    }
  }
}
```

## Mode B — stdio → production API

Same as Mode A, but point at production core-service (no hosted MCP required):

```json
{
  "mcpServers": {
    "timia": {
      "command": "uv",
      "args": ["--directory", "/abs/path/codes/mcp-server", "run", "timia-mcp"],
      "env": {
        "TIMIA_API_BASE": "https://timia.online/core-service",
        "TIMIA_PAT": "tm_pat_…",
        "TIMIA_TOOL_PROFILE": "full"
      }
    }
  }
}
```

## Mode C — remote HTTP (production MCP)

After deploy, Cursor connects over HTTPS (no local `uv` process):

```json
{
  "mcpServers": {
    "timia": {
      "url": "https://timia.online/mcp",
      "headers": {
        "Authorization": "Bearer tm_pat_…"
      }
    }
  }
}
```

Health check (no auth):

```bash
curl -fsS https://timia.online/mcp-health
# {"ok":true,"transport":"http"}
```

Local HTTP for debugging:

```bash
make mcp-server-http
# TIMIA_API_BASE=http://127.0.0.1:8000 TIMIA_MCP_TRANSPORT=http \
#   TIMIA_MCP_HOST=127.0.0.1 uv run timia-mcp
```

## Environment variables

| Variable | Required | Default | Description |
|----------|----------|---------|-------------|
| `TIMIA_API_BASE` | yes | — | core-service root URL |
| `TIMIA_PAT` | stdio: yes; http: no | — | Process PAT (HTTP uses per-request Bearer) |
| `TIMIA_MCP_TRANSPORT` | no | `stdio` | `stdio` or `http` |
| `TIMIA_MCP_HOST` | no | `127.0.0.1` | HTTP bind host (`0.0.0.0` in compose) |
| `TIMIA_MCP_PORT` | no | `8100` | HTTP port |
| `TIMIA_MCP_PATH` | no | `/mcp` | Streamable HTTP mount path |
| `TIMIA_READONLY` | no | `false` | When `true`, blocks write tools |
| `TIMIA_TOOL_PROFILE` | no | `full` | `p0`, `p1`, or `full` |
| `TIMIA_TIMEOUT_SECONDS` | no | `30` | HTTP timeout per request |
| `TIMIA_DEFAULT_TIMEZONE` | no | `Asia/Shanghai` | Default timezone for schedule tools |

## P0 tools (`TIMIA_TOOL_PROFILE=p0`)

| Tool | Scope | Description |
|------|-------|-------------|
| `whoami` | `profile:read` | Current user identity and calendar preferences |
| `update_profile` | `profile:read` | Update `week_starts_on` and `show_lunar_calendar` |
| `get_analytics` | `profile:read` | Personal analytics summary |
| `list_workspaces` | `workspace:read` | Workspaces the user belongs to |
| `list_projects` | `workspace:read` | Projects in a workspace |
| `create_workspace` | `workspace:write` | Create a workspace |
| `update_workspace` | `workspace:write` | Update workspace name, description, or color |
| `set_workspace_favorite` | `workspace:write` | Favorite or unfavorite a workspace |
| `create_project` | `workspace:write` | Create a project in a workspace |
| `update_project` | `workspace:write` | Update or archive a project |
| `set_project_favorite` | `workspace:write` | Favorite or unfavorite a project |
| `list_workspace_members` | `workspace:read` | Workspace members |
| `list_project_members` | `workspace:read` | Project members |
| `get_workspace_dashboard` | `workspace:read` | Workspace home dashboard |
| `get_project_dashboard` | `workspace:read` | Project home dashboard |
| `get_activity` | `workspace:read` | Recent workspace activity |
| `list_comments` | `workspace:read` | Comments on an item |
| `add_comment` | `workspace:write` | Add a comment to an item |
| `list_assets` | `assets:read` | Personal asset book, institutions, and account ids |
| `get_stock_account` | `assets:read` | One stock account's positions for a date range |
| `get_bank_account` | `assets:read` | One bank account's products for a date range |
| `import_stock_positions` | `assets:write` | Write stock positions, optionally at a `recorded_at` snapshot time |
| `upsert_asset_fx_rate` | `assets:write` | Upsert a display FX rate (CNY per 1 unit of a currency) |
| `get_stock_day_snapshot` | `assets:read` | Whether a stock account already has marks on a calendar day |
| `get_schedule` | `schedule:read` | Calendar items (day/week/month) or year heatmap summaries |
| `get_schedule_dashboard` | `schedule:read` | Personal schedule dashboard |
| `list_overdue` | `schedule:read` | Overdue items |
| `list_undated` | `schedule:read` | Items without dates |
| `list_priority` | `schedule:read` | Priority quadrant items |
| `list_future` | `schedule:read` | Upcoming items |
| `get_schedule_map` | `schedule:read` | Items with map coordinates |
| `get_schedule_swimlane` | `schedule:read` | Items grouped by status columns |
| `get_item` | `schedule:read` | Single item summary |
| `get_item_detail` | `schedule:read` | Item body, people, location, version, comments |
| `list_items` | `schedule:read` | Items in a project |
| `create_item` | `schedule:write` | Create a schedule item |
| `update_item` | `schedule:write` | Update an item (requires `version`) |
| `complete_item` | `schedule:write` | Mark item done |
| `parse_natural_language` | `schedule:write` | Parse NL text into a draft (no persist) |

Default PATs include profile, schedule, workspace, assets, notes, plans, and health read scopes. A token minted before a scope existed must be recreated to call the matching tools.

### Stock snapshots

`import_stock_positions` writes real balances. Pass `recorded_at` when the snapshot belongs to a calendar day rather than the moment of the call.

- `recorded_at: "2026-11-20"` is stored as `2026-11-20T00:00:00+08:00` when `TIMIA_DEFAULT_TIMEZONE` is `Asia/Shanghai`. A datetime without a zone uses that same timezone.
- `recorded_at: "2026-11-20T16:00:00+08:00"` is stored at that instant.
- Omit `recorded_at` and the server stamps its own clock. The tool does not substitute `now` when a value is provided.
- `account_id` selects the stock account. When it is set, the tool never creates another account. Omit it only when the user has one stock account, or to create `普通交易`.
- Prices stay decimal strings (`200.819` becomes minor `200819`). `cost_price` may be negative. `market` is `a_share` (CNY) or `hk_share` (HKD).
- Symbols are 1–12 letters or digits (`300757`, not `300757.SZ`). An existing symbol on the account gets a new mark.
- `reason` defaults to `券商持仓导入`.

Check the day before importing, so a weekday 16:00 reminder does not write a duplicate:

```text
get_stock_day_snapshot(account_id, day="2026-11-20", timezone="Asia/Shanghai")
```

`has_snapshot` is true only when a mark's local time falls on that calendar day. Each position includes `symbol`, `shares`, `cost_price_minor`, `market_price_minor`, `currency`, and `recorded_at`. Marks from earlier days are left out.

`upsert_asset_fx_rate` sets the display rate used to value foreign listings, for example `currency="HKD"` and `cny_per_unit="0.84944"`. CNY is fixed and cannot be set.

## P1 tools (`TIMIA_TOOL_PROFILE=p1`)

P1 is P0 plus sticky notes and plans. `p1` and `full` also expose read-only resources (`timia://me`, `timia://schedule/today`, `timia://workspace/{id}`, `timia://item/{workspace}/{project}/{item}`) and prompts (`daily_briefing`, `triage_overdue`, `nl_to_schedule`, `sticky_to_item`). Prompts only return instructions.

| Tool | Scope | Description |
|------|-------|-------------|
| `list_sticky_notes` | `notes:read` | List sticky notes |
| `get_sticky_note` | `notes:read` | One sticky note |
| `create_sticky_note` | `notes:write` | Create a sticky note |
| `update_sticky_note` | `notes:write` | Update a sticky note |
| `ai_parse_sticky_note` | `notes:write` | Parse a note into a draft (no item yet) |
| `list_sticky_note_parses` | `notes:read` | List parse drafts for a note |
| `convert_sticky_note` | `notes:write` | Create a real item; requires `workspace_id` and `project_id` |
| `search_plans` | `plans:read` | Search plan templates |
| `get_plan` | `plans:read` | Plan detail and slots |
| `list_imported_plans` | `plans:read` | Templates already imported |
| `list_subscribed_plans` | `plans:read` | Current subscriptions |
| `apply_plan` | `plans:write` | Apply a plan-mode template and create real tasks |
| `subscribe_plan` | `plans:write` | Subscribe and may create real tasks; requires workspace and project |
| `preview_plan_period` | `plans:read` | Preview the current subscription period |
| `import_plan_period` | `plans:write` | Import the current period as real tasks |
| `confirm_plan_run` | `plans:write` | Confirm a pending apply run and create real tasks |
| `skip_plan_run` | `plans:write` | Skip a pending apply run |
| `cancel_plan_subscription` | `plans:write` | Cancel a subscription |
| `list_plan_notifications` | `plans:read` | Plan notifications |
| `mark_plan_notification_read` | `plans:write` | Mark a plan notification read |

Example PAT that can call P1:

```bash
curl -s -X POST http://127.0.0.1:8000/auth/agent-tokens \
  -H "Authorization: Bearer <jwt>" \
  -H "Content-Type: application/json" \
  -d '{"name":"cursor-p1","scopes":["profile:read","schedule:read","schedule:write","workspace:read","workspace:write","admin:tokens","notes:read","notes:write","plans:read","plans:write"]}'
```

## Full profile (`TIMIA_TOOL_PROFILE=full`)

Full is P1 plus read-only health views. Sync, deletion, and `/dev/*` are not exposed. Add `health:read` to the PAT.

| Tool | Scope | Description |
|------|-------|-------------|
| `get_health_summary` | `health:read` | Current metrics, scores, insight, five recent workouts |
| `list_workouts` | `health:read` | Workout list |
| `get_workout` | `health:read` | Workout summary; route is a point count, not the full track |
| `get_health_metric` | `health:read` | One health card |

## Troubleshooting

### HTTP 401 / `unauthorized`

- Missing or non-`tm_pat_…` `Authorization` header (remote HTTP).
- PAT revoked or expired — mint a new one via `POST /auth/agent-tokens`.
- Wrong `TIMIA_API_BASE` for stdio mode.

### nginx 502 / timeouts

- Confirm `mcp-server` is up: `docker compose ps mcp-server`.
- `/mcp` uses `proxy_buffering off` and long read timeouts; reload nginx after config changes.
- DNS rebinding: Host must be `timia.online` (allowed in the HTTP app).

### TLS / Cursor remote

- URL must be `https://timia.online/mcp` (not the container port).
- If Cursor only supports stdio, use Mode B.

### `readonly_mode`

- `TIMIA_READONLY=true` blocks write tools. Set `false` or omit.

### `version_conflict` (HTTP 409)

- Re-fetch `version` via `get_item` / `list_items`, then retry.

## Tests

```bash
make mcp-server-test
```

- Design: [Phase 0](../../docs/superpowers/specs/2026-09-11-mcp-server-design.md) · [Phase 1 remote](../../docs/superpowers/specs/2026-09-12-mcp-phase1-remote-design.md)
- Deploy: [docs/deploy/cloud.md](../../docs/deploy/cloud.md) (MCP section)
