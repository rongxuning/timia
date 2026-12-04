# Lunar + Solar Terms Implementation Plan

> **For agentic workers:** Implement task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show 农历 / 节气 under calendar day numbers on Web + iOS; shared solar-term data (1900–2100); account toggle `show_lunar_calendar` default on.

**Architecture:** One generator under `codes/shared/calendar/` produces `solar-terms.json`. Web and iOS only look up that file. Lunar uses platform calendars. Preference lives on `users` and `/auth/me`. Schedule APIs unchanged.

**Tech Stack:** Python (stdlib) generator; FastAPI + Alembic; Next.js/React; SwiftUI iOS.

## Constraints

- Solar-term day → only term name (no lunar under it)
- No festivals / holidays
- Secondary label **below** Gregorian day number
- Keep cell outer size; shrink weekday + secondary fonts; day number stays largest
- Year heatmap: no secondary labels
- Field: `show_lunar_calendar` boolean, default `true`

## Label rules

When `show_lunar_calendar` is true:

1. If `dateKey` in solar-terms map → term name
2. Else lunar label (初一 → month name e.g. `正月`; else `初二` / `十五` / …)

When false: do not render secondary line.

---

## File map

| File | Role |
|------|------|
| `codes/shared/calendar/solar_terms.py` | Sole solar-term math + CLI to emit JSON |
| `codes/shared/calendar/solar-terms.json` | Shared data 1900–2100 |
| `codes/shared/calendar/README.md` | Regen + sync instructions |
| `codes/web/src/data/solar-terms.json` | Copy of shared JSON (CI/check identical) |
| `codes/web/src/components/schedule/calendarCulture.ts` | Lookup + lunar + secondary label |
| `codes/web/src/components/schedule/calendarNav.ts` | Drop/replace old `lunarDateLabel` usage |
| `ScheduleCalendar{Day,Week,Month}.tsx` | Vertical date stack + font sizes |
| `codes/core-service` migration `0048_…` | `users.show_lunar_calendar` |
| auth schemas/routes | expose + PATCH |
| Web account page + hooks | toggle |
| iOS Bundle JSON + helpers | same lookup |
| iOS MonthDayCell / date headers | secondary under date |
| iOS AccountView + AppSession | toggle |

---

### Task 1: Shared solar terms

- [x] Implement `solar_terms.py` (Asia/Shanghai day of each of 24 terms, years 1900–2100)
- [x] Emit `solar-terms.json` (`{"YYYY-MM-DD":"立春",...}`)
- [x] Anchor tests: e.g. 2024-02-04/2025-02-03/2026-02-04 立春; 2024-12-21 冬至
- [x] README with regen command
- [x] Commit: `feat: add shared solar-terms data 1900-2100`

### Task 2: Backend preference

- [x] Migration `show_lunar_calendar BOOLEAN NOT NULL DEFAULT true`
- [x] Model + `MeResponse` / `MeUpdate` + `update_me`
- [x] Tests for GET default and PATCH
- [x] `make codegen`
- [x] Commit: `feat: add show_lunar_calendar user preference`

### Task 3: Web culture labels + layout

- [x] Copy/sync JSON into web; `calendarCulture.ts` secondary label helper + unit tests
- [x] Wire day/week/month: date large, secondary small below; shrink weekday fonts
- [x] Account toggle + `useAccountShowLunar` (or fold into me hooks)
- [x] i18n keys for account toggle
- [x] Commit: `feat(web): calendar lunar/jieqi under day with toggle`

### Task 4: iOS culture labels + layout

- [x] Bundle same JSON (resource + project.yml if needed)
- [x] Helper + XCTest anchors matching shared data
- [x] MonthDayCell + day/week date headers; metrics keep row height stable
- [x] Account toggle + `AppSession.updateShowLunarCalendar`
- [x] Commit: `feat(ios): calendar lunar/jieqi under day with toggle`

### Task 5: Verify

- [x] `uv run pytest` (auth + any shared tests)
- [x] Web: culture unit tests + `npm run test:i18n`
- [ ] iOS: TimiaTests for labels/metrics when runnable
- [x] Ensure web/iOS JSON byte-identical to shared (or hash check script)

---

## Typography targets (guidelines)

| Element | Web | iOS |
|---------|-----|-----|
| Day number | ~13–15px / medium–semibold | keep ~15–17pt dominant |
| Weekday | ~10–11px muted | caption2 / similar |
| Lunar/jieqi | ~10–11px muted, truncate | ~9–10pt secondary under date |
