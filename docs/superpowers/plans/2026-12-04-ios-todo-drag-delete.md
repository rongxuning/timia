# iOS Todo 长按拖到垃圾桶删除 — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (or executing-plans). Steps use checkbox (`- [ ]`) syntax.

**Goal:** In iOS Schedule **Todo mode only**, long-press a task card to lift it, drag freely, and drop on a red circular trash zone above the bottom dock to delete with a shrink-into-trash animation.

**Architecture:** Pure geometry/helpers in `TodoDragDelete.swift` (unit-tested). `SwipeTaskCard` gains an optional lift gesture (Todo-only). Lift session state lives in `ScheduleHomeView` so the trash overlay can sit above `schedule-bottom-controls`. Horizontal swipe for status/priority remains exclusive: movement before long-press completes cancels lift (system LongPress); while lifted, the swipe gesture is disabled.

**Tech stack:** SwiftUI, iOS 17+, existing `DELETE /workspaces/.../items/{id}`, `ScreenNotificationManager`.

---

## File map

| File | Responsibility |
|------|----------------|
| `Timia/Features/Schedule/TodoDragDelete.swift` | Math helpers, session model, trash + floating card overlay |
| `Timia/Features/Schedule/ScheduleHomeView.swift` | Wire session, overlay, `deleteTodoTask`, scroll lock; extend `SwipeTaskCard` + `TodoScheduleView` |
| `TimiaTests/TodoDragDeleteTests.swift` | Hit-test / horizontal-intent / trash frame tests |

**Out of scope:** Web, `ProjectTasksView`, calendar mode, second confirm Alert.

## Gesture rule (confirmed)

1. Finger moves (esp. left/right) **before** long-press (~0.35s) fires → system `LongPressGesture` fails → existing horizontal swipe for status/priority runs; **no** float / trash.
2. Hold still ≥0.35s → lift + trash appears; free drag (any direction); swipe disabled on that card.
3. Drop on trash → shrink-into animation → DELETE → remove from todo lists. Miss → snap back.
4. Voice dock active → lift disabled.

---

### Task 1: Helpers + tests

- [x] Add `TodoDragDeleteMath` (horizontal intent ratio aligned with `SwipeTaskCard` 1.25, trash diameter/gap, `trashFrame`, `isOverTrash`).
- [x] Add `TodoDragDeleteSession` (task, origin frame, translation, scale, opacity, isOverTrash, phase).
- [x] Unit tests for math.

### Task 2: Overlay UI

- [x] `TodoDeleteDropZone` — red circle + trash SF Symbol, scales when hot.
- [x] `TodoDragDeleteOverlay` — drop zone + floating card clone following translation.
- [x] `accessibilityIdentifier("todo-delete-dropzone")`.

### Task 3: SwipeTaskCard lift

- [x] Optional `liftEnabled` + lift callbacks (began/moved/ended/cancelled).
- [x] `LongPress(0.35).sequenced(before: DragGesture global)`.
- [x] Disable `swipeGesture` while lifting; collapse reveal on lift began.
- [x] Source card fades while lifted (placeholder).

### Task 4: Wire TodoScheduleView + ScheduleHomeView

- [x] Pass `liftEnabled: true` only from Todo mode.
- [x] Session state + overlay in `ScheduleHomeView` ZStack / overlay.
- [x] Hide trash while `voiceDock.isActive`.
- [x] `deleteTodoTask` optimistic remove + API + tip on failure + `scheduleDidChange`.
- [x] `scrollDisabled` while session active; date-swipe ignore while lifting.

### Task 5: Verify + ship

- [x] Tests compile-ready; note Linux cannot run `xcodebuild`.
- [ ] Commit, push, open PR.
