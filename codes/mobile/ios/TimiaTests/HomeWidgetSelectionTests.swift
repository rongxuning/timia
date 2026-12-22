import XCTest
@testable import Timia

final class HomeWidgetSelectionTests: XCTestCase {
    func testTodayKeepsTodoDoingDoneAndDropsArchived() {
        let columns = [
            "todo": [task("t1", status: "todo")],
            "doing": [task("d1", status: "doing")],
            "done": [task("c1", status: "done")],
            "archived": [task("a1", status: "archived")],
        ]
        let result = homeWidgetTodayTasks(columns: columns)
        XCTAssertEqual(result.tasks.map(\.id), ["t1", "d1", "c1"])
        XCTAssertEqual(result.overflow, 0)
    }

    func testTodayCapsAtFiftyAndReportsOverflow() {
        let todos = (0..<51).map { task("t\($0)", status: "todo") }
        let result = homeWidgetTodayTasks(columns: ["todo": todos])
        XCTAssertEqual(result.tasks.count, 50)
        XCTAssertEqual(result.overflow, 1)
        XCTAssertEqual(result.tasks.first?.id, "t0")
    }

    func testTodayOverflowUsesServerTotalsWhenDonePageIsPartial() {
        let columns = [
            "todo": [task("t1", status: "todo")],
            "doing": [task("d1", status: "doing")],
            "done": (0..<20).map { task("c\($0)", status: "done") },
        ]
        let result = homeWidgetTodayTasks(
            columns: columns,
            totals: ["todo": 1, "doing": 1, "done": 60]
        )
        XCTAssertEqual(result.tasks.count, 22)
        XCTAssertEqual(result.overflow, 40)
        XCTAssertTrue(
            homeWidgetNeedsMoreDone(activeCount: 2, fetchedDone: 20, doneTotal: 60)
        )
        XCTAssertFalse(
            homeWidgetNeedsMoreDone(activeCount: 40, fetchedDone: 10, doneTotal: 60)
        )
    }

    func testFutureAndOverdueKeepThree() {
        let items = (0..<5).map { task("f\($0)", status: "todo") }
        XCTAssertEqual(homeWidgetPrefix(items, limit: 3).map(\.id), ["f0", "f1", "f2"])
    }

    func testTodoOrderIsTodayThenOverdueFutureUndated() {
        let ordered = homeWidgetOrderedTodos(
            today: [
                todo("done-1", status: "done"),
                todo("todo-1", status: "todo"),
                todo("doing-1", status: "doing"),
            ],
            overdue: [todo("overdue-1", status: "todo")],
            future: [todo("future-1", status: "todo")],
            undated: [todo("undated-1", status: "todo")]
        )
        XCTAssertEqual(
            ordered.map(\.id),
            ["todo-1", "doing-1", "done-1", "overdue-1", "future-1", "undated-1"]
        )
    }

    func testVisibleTodosUseMoreWhenListDoesNotFit() {
        let tasks = (0..<6).map { todo("t\($0)", status: "todo") }
        let fitted = homeWidgetVisibleTodos(tasks, overflow: 0, rowBudget: 6)
        XCTAssertEqual(fitted.tasks.map(\.id), tasks.map(\.id))
        XCTAssertFalse(fitted.showsMore)

        let clipped = homeWidgetVisibleTodos(tasks, overflow: 0, rowBudget: 4)
        XCTAssertEqual(clipped.tasks.map(\.id), ["t0", "t1", "t2"])
        XCTAssertTrue(clipped.showsMore)

        let hidden = homeWidgetVisibleTodos(Array(tasks.prefix(3)), overflow: 2, rowBudget: 4)
        XCTAssertEqual(hidden.tasks.map(\.id), ["t0", "t1", "t2"])
        XCTAssertTrue(hidden.showsMore)
    }

    func testMergedBucketKeepsLaterWidgetRowsWhenAppPageIsPartial() {
        let existing = (0..<8).map { todo("f\($0)", status: "todo") }
        let loaded = [
            todo("f0", status: "doing"),
            todo("f1", status: "todo"),
            todo("f2", status: "todo"),
            todo("f3", status: "todo"),
            todo("f4", status: "todo"),
        ]
        let merged = homeWidgetMergedBucket(
            existing: existing,
            loaded: loaded,
            loadedIsComplete: false,
            knownIDs: Set(loaded.map(\.id))
        )
        XCTAssertEqual(merged.map(\.id), ["f0", "f1", "f2", "f3", "f4", "f5", "f6", "f7"])
        XCTAssertEqual(merged.first?.status, "doing")
        XCTAssertEqual(
            homeWidgetMergedBucket(existing: existing, loaded: loaded, loadedIsComplete: true).map(\.id),
            loaded.map(\.id)
        )
    }

    func testMergedBucketDropsRowsRemovedFromTheLoadedPage() {
        let existing = (0..<8).map { todo("f\($0)", status: "todo") }
        let loaded = [
            todo("f1", status: "todo"),
            todo("f2", status: "todo"),
            todo("f3", status: "todo"),
            todo("f4", status: "todo"),
        ]
        let merged = homeWidgetMergedBucket(
            existing: existing,
            loaded: loaded,
            loadedIsComplete: false,
            knownIDs: ["f0", "f1", "f2", "f3", "f4"],
            droppedIDs: ["f0"]
        )
        XCTAssertEqual(merged.map(\.id), ["f1", "f2", "f3", "f4", "f5", "f6", "f7"])
    }

    func testMergedBucketDropsLaterRowsMarkedRemoved() {
        let existing = (0..<8).map { todo("f\($0)", status: "todo") }
        let loaded = (0..<5).map { todo("f\($0)", status: "todo") }
        let merged = homeWidgetMergedBucket(
            existing: existing,
            loaded: loaded,
            loadedIsComplete: false,
            knownIDs: Set(loaded.map(\.id)),
            droppedIDs: ["f6"]
        )
        XCTAssertEqual(merged.map(\.id), ["f0", "f1", "f2", "f3", "f4", "f5", "f7"])
    }

    func testDroppedIDsIgnoreTasksThatWereNeverInTheBucket() {
        let dropped = homeWidgetDroppedIDs(
            [],
            taskID: "today",
            wasInBucket: false,
            stillInBucket: false
        )
        XCTAssertTrue(dropped.isEmpty)

        let removed = homeWidgetDroppedIDs(
            [],
            taskID: "future",
            wasInBucket: true,
            stillInBucket: false
        )
        XCTAssertEqual(removed, ["future"])
        XCTAssertTrue(
            homeWidgetDroppedIDs(removed, taskID: "future", wasInBucket: true, stillInBucket: true).isEmpty
        )
    }

    func testAllFilterUsesTheRealCreatorAfterReassignment() {
        let me = "me"
        var reassigned = peopleTask("f6", assignee: "other", participants: [])
        reassigned.createdBy = UserBrief(id: "other", displayName: "other")
        XCTAssertFalse(taskMatchesTodoPeopleFilter(reassigned, userId: me, filter: .all))

        var mistakenCreator = reassigned
        mistakenCreator.createdBy = UserBrief(id: me, displayName: me)
        XCTAssertTrue(taskMatchesTodoPeopleFilter(mistakenCreator, userId: me, filter: .all))

        let existing = (0..<8).map { todo("f\($0)", status: "todo") }
        let dropped = homeWidgetDroppedIDs(
            [],
            taskID: "f6",
            wasInBucket: true,
            stillInBucket: taskMatchesTodoPeopleFilter(reassigned, userId: me, filter: .all)
        )
        let page = (0..<5).map { todo("f\($0)", status: "todo") }
        let reconciled = homeWidgetIDsAfterFirstPageReload(
            dropped: dropped,
            pageIDs: page.map(\.id),
            sameFilter: true
        )
        let merged = homeWidgetMergedBucket(
            existing: existing,
            loaded: page,
            loadedIsComplete: false,
            knownIDs: reconciled.loaded,
            droppedIDs: reconciled.dropped
        )
        XCTAssertEqual(reconciled.dropped, ["f6"])
        XCTAssertEqual(merged.map(\.id), ["f0", "f1", "f2", "f3", "f4", "f5", "f7"])
    }

    func testLeavingThePeopleFilterDropsTheRowAcrossReload() {
        let me = "me"
        let assigned = peopleTask("f0", assignee: me, participants: [])
        let reassigned = peopleTask("f0", assignee: "other", participants: [])
        XCTAssertTrue(taskMatchesTodoPeopleFilter(assigned, userId: me, filter: .assignee))
        XCTAssertFalse(taskMatchesTodoPeopleFilter(reassigned, userId: me, filter: .assignee))

        let existing = (0..<8).map { todo("f\($0)", status: "todo") }
        let dropped = homeWidgetDroppedIDs(
            [],
            taskID: "f0",
            wasInBucket: true,
            stillInBucket: taskMatchesTodoPeopleFilter(reassigned, userId: me, filter: .assignee)
        )
        let page = ["f1", "f2", "f3", "f4", "f5"].map { todo($0, status: "todo") }
        let reconciled = homeWidgetIDsAfterFirstPageReload(
            dropped: dropped,
            pageIDs: page.map(\.id),
            sameFilter: true
        )
        let merged = homeWidgetMergedBucket(
            existing: existing,
            loaded: page,
            loadedIsComplete: false,
            knownIDs: reconciled.loaded,
            droppedIDs: reconciled.dropped
        )
        XCTAssertEqual(reconciled.dropped, ["f0"])
        XCTAssertEqual(merged.map(\.id), ["f1", "f2", "f3", "f4", "f5", "f6", "f7"])
    }

    func testEditorRemovalStaysOffTheWidgetAfterFirstPageReload() {
        let existing = (0..<8).map { todo("f\($0)", status: "todo") }
        var dropped = homeWidgetDroppedIDs(
            [],
            taskID: "f0",
            wasInBucket: true,
            stillInBucket: false
        )
        let page = ["f1", "f2", "f3", "f4", "f5"].map { todo($0, status: "todo") }
        let reconciled = homeWidgetIDsAfterFirstPageReload(
            dropped: dropped,
            pageIDs: page.map(\.id),
            sameFilter: true
        )
        dropped = reconciled.dropped
        let restoredWithoutDrop = homeWidgetMergedBucket(
            existing: existing,
            loaded: page,
            loadedIsComplete: false,
            knownIDs: reconciled.loaded,
            droppedIDs: []
        )
        let merged = homeWidgetMergedBucket(
            existing: existing,
            loaded: page,
            loadedIsComplete: false,
            knownIDs: reconciled.loaded,
            droppedIDs: dropped
        )
        XCTAssertEqual(restoredWithoutDrop.map(\.id), ["f1", "f2", "f3", "f4", "f5", "f0", "f6", "f7"])
        XCTAssertEqual(dropped, ["f0"])
        XCTAssertEqual(merged.map(\.id), ["f1", "f2", "f3", "f4", "f5", "f6", "f7"])
    }

    func testEditorRemovalOfALaterRowStaysOffAfterReload() {
        let existing = (0..<8).map { todo("f\($0)", status: "todo") }
        let dropped = homeWidgetDroppedIDs(
            [],
            taskID: "f6",
            wasInBucket: true,
            stillInBucket: false
        )
        let page = (0..<5).map { todo("f\($0)", status: "todo") }
        let reconciled = homeWidgetIDsAfterFirstPageReload(
            dropped: dropped,
            pageIDs: page.map(\.id),
            sameFilter: true
        )
        let merged = homeWidgetMergedBucket(
            existing: existing,
            loaded: page,
            loadedIsComplete: false,
            knownIDs: reconciled.loaded,
            droppedIDs: reconciled.dropped
        )
        XCTAssertEqual(merged.map(\.id), ["f0", "f1", "f2", "f3", "f4", "f5", "f7"])
    }

    func testReloadKeepsAFirstPageTaskThatOnlyMovedLater() {
        let existing = (0..<8).map { todo("f\($0)", status: "todo") }
        let page = ["f1", "f2", "f3", "f4", "f5"].map { todo($0, status: "todo") }
        let reconciled = homeWidgetIDsAfterFirstPageReload(
            dropped: [],
            pageIDs: page.map(\.id),
            sameFilter: true
        )
        let merged = homeWidgetMergedBucket(
            existing: existing,
            loaded: page,
            loadedIsComplete: false,
            knownIDs: reconciled.loaded,
            droppedIDs: reconciled.dropped
        )
        XCTAssertTrue(reconciled.dropped.isEmpty)
        XCTAssertEqual(merged.map(\.id), ["f1", "f2", "f3", "f4", "f5", "f0", "f6", "f7"])
    }

    func testUndoClearsTheDropBeforeTheReloadKeepsTheRow() {
        var dropped = homeWidgetDroppedIDs(
            [],
            taskID: "f0",
            wasInBucket: true,
            stillInBucket: false
        )
        dropped = homeWidgetDroppedIDs(
            dropped,
            taskID: "f0",
            wasInBucket: true,
            stillInBucket: true
        )
        let page = (0..<5).map { todo("f\($0)", status: "todo") }
        let reconciled = homeWidgetIDsAfterFirstPageReload(
            dropped: dropped,
            pageIDs: page.map(\.id),
            sameFilter: true
        )
        let existing = (0..<8).map { todo("f\($0)", status: "todo") }
        let merged = homeWidgetMergedBucket(
            existing: existing,
            loaded: page,
            loadedIsComplete: false,
            knownIDs: reconciled.loaded,
            droppedIDs: reconciled.dropped
        )
        XCTAssertTrue(reconciled.dropped.isEmpty)
        XCTAssertEqual(merged.map(\.id), existing.map(\.id))
    }

    func testPeopleFilterReloadDropsPreviousRemovalsAndUsesTheNewPage() {
        let reconciled = homeWidgetIDsAfterFirstPageReload(
            dropped: ["old0"],
            pageIDs: ["new0", "new1"],
            sameFilter: false
        )
        XCTAssertTrue(reconciled.dropped.isEmpty)
        let merged = homeWidgetMergedBucket(
            existing: (0..<8).map { todo("old\($0)", status: "todo") },
            loaded: [todo("new0", status: "todo"), todo("new1", status: "todo")],
            loadedIsComplete: false,
            knownIDs: reconciled.loaded,
            droppedIDs: reconciled.dropped,
            sameFilter: false
        )
        XCTAssertEqual(merged.map(\.id), ["new0", "new1"])
    }

    func testReloadDoesNotDropATaskThatOnlyLeftTheFirstPage() {
        XCTAssertEqual(
            homeWidgetDroppedAfterReload(dropped: ["done"], newPageIDs: ["f1", "f2"]),
            ["done"]
        )
        let existing = (0..<8).map { todo("f\($0)", status: "todo") }
        let loaded = ["f1", "f2", "f3", "f4", "f5"].map { todo($0, status: "todo") }
        let merged = homeWidgetMergedBucket(
            existing: existing,
            loaded: loaded,
            loadedIsComplete: false,
            knownIDs: Set(loaded.map(\.id)),
            droppedIDs: homeWidgetDroppedAfterReload(dropped: [], newPageIDs: Set(loaded.map(\.id)))
        )
        XCTAssertEqual(merged.map(\.id), ["f1", "f2", "f3", "f4", "f5", "f0", "f6", "f7"])
    }

    func testMergedBucketDoesNotReuseAnotherPeopleFilter() {
        let existing = (0..<8).map { todo("old\($0)", status: "todo") }
        let loaded = (0..<5).map { todo("new\($0)", status: "todo") }
        let merged = homeWidgetMergedBucket(
            existing: existing,
            loaded: loaded,
            loadedIsComplete: false,
            sameFilter: false
        )
        XCTAssertEqual(merged.map(\.id), loaded.map(\.id))
    }

    func testPrioritySharesFollowExistingBands() {
        let shares = homeWidgetPriorityShares(priorities: ["4", "2", "2", "1"])
        XCTAssertEqual(shares.map(\.band), [.high, .low, .other])
        XCTAssertEqual(shares.map(\.fraction), [0.25, 0.5, 0.25])
    }

    func testDecember2026DropsEmptySixthWeek() {
        let cells = homeWidgetMonthCells(
            year: 2026,
            month: 12,
            weekStartsOn: 1,
            tasksByDay: [:],
            chipLimit: 0
        )
        XCTAssertEqual(cells.count, 42)
        let rows = homeWidgetVisibleMonthRows(cells)
        XCTAssertEqual(rows.count, 5)
        XCTAssertEqual(rows.last?.compactMap(\.dayNumber), [28, 29, 30, 31])
    }

    func testAugust2026KeepsSixWeeks() {
        let cells = homeWidgetMonthCells(
            year: 2026,
            month: 8,
            weekStartsOn: 1,
            tasksByDay: [:],
            chipLimit: 0
        )
        XCTAssertEqual(homeWidgetVisibleMonthRows(cells).count, 6)
    }

    func testToggleStatus() {
        XCTAssertEqual(nextHomeWidgetTodoStatus("todo"), "done")
        XCTAssertEqual(nextHomeWidgetTodoStatus("doing"), "done")
        XCTAssertEqual(nextHomeWidgetTodoStatus("done"), "todo")
    }

    func testMonthGridIsSixRowsAndKeepsOneChip() {
        let cells = homeWidgetMonthCells(
            year: 2026,
            month: 10,
            weekStartsOn: 1,
            tasksByDay: [
                "2026-10-14": [
                    task("a", status: "todo", title: "韩国旅行日记"),
                    task("b", status: "done", title: "第二件"),
                ]
            ],
            chipLimit: 1
        )
        XCTAssertEqual(cells.count, 42)
        let day = cells.first { $0.dayKey == "2026-10-14" }
        XCTAssertEqual(day?.chipTitle, "韩国旅行…")
        XCTAssertEqual(day?.extraCount, 1)
        XCTAssertEqual(day?.isCompleted, false)
    }

    func testWeekStartMovesOctober2026() {
        XCTAssertNil(homeWidgetMonthCells(year: 2026, month: 10, weekStartsOn: 1, tasksByDay: [:], chipLimit: 1)[2].dayNumber)
        XCTAssertEqual(homeWidgetMonthCells(year: 2026, month: 10, weekStartsOn: 1, tasksByDay: [:], chipLimit: 1)[3].dayNumber, 1)
        XCTAssertEqual(homeWidgetMonthCells(year: 2026, month: 10, weekStartsOn: 6, tasksByDay: [:], chipLimit: 0)[5].dayNumber, 1)
        XCTAssertEqual(homeWidgetMonthCells(year: 2026, month: 10, weekStartsOn: 7, tasksByDay: [:], chipLimit: 0)[4].dayNumber, 1)
    }

    func testMonthSegmentCoversSpannedDaysOnly() {
        let item = task("span", status: "todo")
        let week = CalendarWeek(
            days: [
                CalendarDay(key: "2026-10-12", day: 12, inMonth: true),
                CalendarDay(key: "2026-10-13", day: 13, inMonth: true),
                CalendarDay(key: "2026-10-14", day: 14, inMonth: true),
            ],
            segments: [
                CalendarSegment(
                    item: item,
                    colStart: 1,
                    colSpan: 2,
                    lane: 0,
                    roundLeft: true,
                    roundRight: true
                )
            ]
        )
        let tasks = homeWidgetMonthTasks(from: [week])
        XCTAssertEqual(tasks["2026-10-12"]?.map(\.id), ["span"])
        XCTAssertEqual(tasks["2026-10-13"]?.map(\.id), ["span"])
        XCTAssertNil(tasks["2026-10-14"])
    }

    func testReloadDateUsesMidnightWhenCloserThanThirtyMinutes() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 14, hour: 23, minute: 50))!
        let next = HomeWidgetReload.nextDate(after: now, calendar: calendar)
        let expected = calendar.date(from: DateComponents(year: 2026, month: 10, day: 15, hour: 0, minute: 0))!
        XCTAssertEqual(next, expected)
    }
}

func homeWidgetTestTask(_ id: String, status: String, title: String = "任务") -> ScheduleTask {
    ScheduleTask(
        id: id,
        title: title,
        body: nil,
        color: "#64748B",
        status: status,
        priority: nil,
        startAt: nil,
        endAt: nil,
        completedAt: nil,
        details: nil,
        version: 1,
        createdBy: nil,
        assignee: nil,
        participants: nil,
        location: nil,
        workspaceId: "ws",
        workspaceName: "空间",
        projectId: "pj",
        projectName: "项目"
    )
}

private func task(_ id: String, status: String, title: String = "任务") -> ScheduleTask {
    homeWidgetTestTask(id, status: status, title: title)
}

private func peopleTask(_ id: String, assignee: String, participants: [String]) -> ScheduleTask {
    var task = homeWidgetTestTask(id, status: "todo")
    task.assignee = UserBrief(id: assignee, displayName: assignee)
    task.participants = participants.map { UserBrief(id: $0, displayName: $0) }
    task.createdBy = UserBrief(id: "me", displayName: "me")
    return task
}

private func todo(_ id: String, status: String) -> HomeWidgetTodo {
    HomeWidgetTodo(
        id: id,
        title: id,
        status: status,
        version: 1,
        workspaceId: "ws",
        projectId: "pj",
        timeLabel: "",
        completedAt: nil
    )
}
