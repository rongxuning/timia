import XCTest
@testable import Timia

final class ScreenNotificationContentBuilderTests: XCTestCase {
    func testIsAllDayWhenSpanAtLeast23Hours() {
        XCTAssertTrue(
            ScreenNotificationContentBuilder.isAllDay(
                startAt: "2026-09-05T00:00:00+08:00",
                endAt: "2026-09-06T00:00:00+08:00"
            )
        )
    }

    func testIsNotAllDayForShortTimedTask() {
        XCTAssertFalse(
            ScreenNotificationContentBuilder.isAllDay(
                startAt: "2026-09-05T09:00:00+08:00",
                endAt: "2026-09-05T10:00:00+08:00"
            )
        )
    }

    func testIsAllDayWhenStartMissing() {
        XCTAssertTrue(ScreenNotificationContentBuilder.isAllDay(startAt: nil, endAt: nil))
    }

    func testFiltersPendingAllDayTodosOnly() {
        let todos = [
            task(id: "1", title: "晨跑", status: "todo", startAt: "2026-09-05T00:00:00+08:00", endAt: "2026-09-06T00:00:00+08:00"),
            task(id: "2", title: "已完成", status: "done", startAt: "2026-09-05T00:00:00+08:00", endAt: "2026-09-06T00:00:00+08:00"),
            task(id: "3", title: "开会", status: "todo", startAt: "2026-09-05T09:00:00+08:00", endAt: "2026-09-05T10:00:00+08:00"),
            task(id: "4", title: "进行中", status: "doing", startAt: "2026-09-05T00:00:00+08:00", endAt: "2026-09-06T00:00:00+08:00"),
        ]

        let filtered = ScreenNotificationContentBuilder.allDayPendingTodos(from: todos)
        XCTAssertEqual(filtered.map(\.id), ["1", "4"])
    }

    func testMakeContentStateKeepsAllDayPendingAndOmitsHealth() {
        let todos = [
            task(id: "1", title: "全天待办", status: "todo", startAt: "2026-09-05T00:00:00+08:00", endAt: "2026-09-06T00:00:00+08:00"),
        ]
        let state = ScreenNotificationContentBuilder.makeContentState(todos: todos)
        XCTAssertFalse(state.healthEnabled)
        XCTAssertEqual(state.healthTitle, "")
        XCTAssertEqual(state.healthTimeLabel, "")
        XCTAssertEqual(state.todos.count, 1)
        XCTAssertEqual(state.todos[0].title, "全天待办")
        XCTAssertEqual(state.todos[0].timeLabel, "全天")
        XCTAssertEqual(state.workingCount, 0)
        XCTAssertEqual(state.allDayCount, 1)
        XCTAssertTrue(state.notStartedTodos.isEmpty)
        XCTAssertTrue(state.overdueTodos.isEmpty)
        XCTAssertTrue(state.doingTodos.isEmpty)
        XCTAssertTrue(state.hasDisplayableTasks)
        XCTAssertEqual(ScreenNotificationContentBuilder.refreshAction(for: state), .startOrUpdate)
        XCTAssertEqual(state.lockScreenItems().map(\.id), ["1"])
    }

    func testNoPendingTasksEndsLiveActivity() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let state = ScreenNotificationContentBuilder.makeContentState(todos: [], now: now)
        XCTAssertFalse(state.healthEnabled)
        XCTAssertEqual(state.healthTitle, "")
        XCTAssertEqual(state.healthTimeLabel, "")
        XCTAssertEqual(state.workingCount, 0)
        XCTAssertEqual(state.totalCount, 0)
        XCTAssertFalse(state.hasDisplayableTasks)
        XCTAssertTrue(state.lockScreenItems().isEmpty)
        XCTAssertEqual(ScreenNotificationContentBuilder.refreshAction(for: state), .endImmediately)
    }

    func testFinishedTasksDoNotKeepLiveActivity() {
        let calendar = shanghaiCalendar()
        let now = calendar.date(from: DateComponents(year: 2026, month: 9, day: 7, hour: 18))!
        let state = ScreenNotificationContentBuilder.makeContentState(
            todos: [
                task(
                    id: "done",
                    title: "已完成",
                    status: "done",
                    startAt: "2026-09-07T09:00:00+08:00",
                    endAt: "2026-09-07T10:00:00+08:00"
                ),
            ],
            now: now,
            calendar: calendar
        )
        XCTAssertFalse(state.hasDisplayableTasks)
        XCTAssertEqual(ScreenNotificationContentBuilder.refreshAction(for: state), .endImmediately)
    }

    func testMakeContentStateSplitsNotStartedOverdueAndAllDay() {
        let calendar = shanghaiCalendar()
        let now = calendar.date(from: DateComponents(year: 2026, month: 9, day: 7, hour: 18))!
        let dayTasks = [
            task(
                id: "not-started",
                title: "截止提交",
                status: "todo",
                startAt: "2026-09-07T09:00:00+08:00",
                endAt: "2026-09-07T10:00:00+08:00"
            ),
            task(
                id: "doing",
                title: "写周报",
                status: "doing",
                startAt: "2026-09-07T15:00:00+08:00",
                endAt: "2026-09-07T16:00:00+08:00"
            ),
            task(
                id: "all-day",
                title: "值班",
                status: "todo",
                startAt: "2026-09-07T00:00:00+08:00",
                endAt: "2026-09-08T00:00:00+08:00"
            ),
            task(
                id: "done",
                title: "maddox",
                status: "done",
                startAt: "2026-09-07T15:00:00+08:00",
                endAt: "2026-09-07T17:00:00+08:00"
            ),
        ]
        let overdue = [
            task(
                id: "overdue",
                title: "soho 简厨",
                status: "todo",
                startAt: "2026-09-04T18:00:00+08:00",
                endAt: "2026-09-04T19:00:00+08:00"
            ),
        ]

        let state = ScreenNotificationContentBuilder.makeContentState(
            todos: dayTasks,
            overdue: overdue,
            now: now,
            calendar: calendar
        )

        XCTAssertFalse(state.healthEnabled)
        // workingCount = notStarted(1) + doing(1) + overdue(1); all-day excluded
        XCTAssertEqual(state.workingCount, 3)
        XCTAssertEqual(state.workingHeaderTitle, "3 进行中")
        XCTAssertEqual(state.doingTodos.map(\.title), ["写周报"])
        XCTAssertEqual(state.doingTodos.map(\.status), ["doing"])
        XCTAssertEqual(state.notStartedTodos.map(\.title), ["截止提交"])
        XCTAssertEqual(state.notStartedTodos[0].timeLabel, "09:00 – 10:00")
        XCTAssertEqual(state.notStartedTodos.map(\.status), ["todo"])
        XCTAssertEqual(state.overdueTodos.map(\.title), ["soho 简厨"])
        XCTAssertEqual(state.overdueTodos[0].timeLabel, "9月4日 18:00 – 19:00")
        XCTAssertEqual(state.overdueTodos.map(\.status), ["todo"])
        XCTAssertEqual(state.todos.map(\.title), ["值班"])
        XCTAssertEqual(state.todos[0].timeLabel, "全天")
        XCTAssertEqual(state.todos.map(\.status), ["todo"])
        XCTAssertEqual(state.notStartedCount, 1)
        XCTAssertEqual(state.overdueCount, 1)
        XCTAssertEqual(state.allDayCount, 1)
        // Island badge matches lock-screen header (excludes all-day).
        XCTAssertEqual(state.totalCount, 3)
        XCTAssertEqual(ScreenNotificationContentBuilder.refreshAction(for: state), .startOrUpdate)
    }

    func testTimedTodoDoesNotAppearInAllDaySection() {
        let calendar = shanghaiCalendar()
        let now = calendar.date(from: DateComponents(year: 2026, month: 9, day: 7, hour: 18))!
        let todos = [
            task(
                id: "timed",
                title: "截止提交",
                status: "todo",
                startAt: "2026-09-07T09:00:00+08:00",
                endAt: "2026-09-07T10:00:00+08:00"
            ),
        ]
        let state = ScreenNotificationContentBuilder.makeContentState(
            todos: todos,
            now: now,
            calendar: calendar
        )
        XCTAssertEqual(state.notStartedTodos.map(\.id), ["timed"])
        XCTAssertTrue(state.todos.isEmpty)
        XCTAssertEqual(state.workingCount, 1)
        XCTAssertTrue(state.showsWorkingHeader)
    }

    func testOverdueTaskIsExcludedFromTodayBuckets() {
        let calendar = shanghaiCalendar()
        let now = calendar.date(from: DateComponents(year: 2026, month: 9, day: 7, hour: 18))!
        let overdue = task(
            id: "overdue-today-dup",
            title: "旧任务",
            status: "todo",
            startAt: "2026-09-04T18:00:00+08:00",
            endAt: "2026-09-04T19:00:00+08:00"
        )
        let state = ScreenNotificationContentBuilder.makeContentState(
            todos: [overdue],
            overdue: [overdue],
            now: now,
            calendar: calendar
        )
        XCTAssertEqual(state.overdueTodos.map(\.id), ["overdue-today-dup"])
        XCTAssertTrue(state.notStartedTodos.isEmpty)
        XCTAssertTrue(state.todos.isEmpty)
        XCTAssertTrue(state.hasDisplayableTasks)
        XCTAssertEqual(ScreenNotificationContentBuilder.refreshAction(for: state), .startOrUpdate)
    }

    func testPastDeadlineInDayListGoesToOverdueWithoutApiList() {
        let calendar = shanghaiCalendar()
        let now = calendar.date(from: DateComponents(year: 2026, month: 9, day: 7, hour: 18))!
        let past = task(
            id: "past",
            title: "soho 简厨",
            status: "todo",
            startAt: "2026-09-04T18:00:00+08:00",
            endAt: "2026-09-04T19:00:00+08:00"
        )
        let state = ScreenNotificationContentBuilder.makeContentState(
            todos: [past],
            overdue: [],
            now: now,
            calendar: calendar
        )
        XCTAssertEqual(state.overdueTodos.map(\.id), ["past"])
        XCTAssertTrue(state.notStartedTodos.isEmpty)
        XCTAssertTrue(state.todos.isEmpty)
    }

    func testContentStateDecodesLegacyPayloadWithoutNewSections() throws {
        let json = """
        {"healthEnabled":true,"healthTitle":"健康数据同步","healthTimeLabel":"尚未同步","todos":[],"workingCount":1}
        """
        let state = try JSONDecoder().decode(
            TimiaScreenActivityAttributes.ContentState.self,
            from: Data(json.utf8)
        )
        XCTAssertTrue(state.healthEnabled)
        XCTAssertEqual(state.healthTitle, "健康数据同步")
        XCTAssertEqual(state.workingCount, 1)
        XCTAssertTrue(state.doingTodos.isEmpty)
        XCTAssertTrue(state.notStartedTodos.isEmpty)
        XCTAssertTrue(state.overdueTodos.isEmpty)
        XCTAssertEqual(state.totalCount, 1) // Island = workingCount only
        XCTAssertTrue(state.lockScreenItems().isEmpty)
        XCTAssertFalse(state.hasDisplayableTasks)
        XCTAssertEqual(ScreenNotificationContentBuilder.refreshAction(for: state), .endImmediately)
    }

    func testTodoRowDecodesMissingStatusAsTodo() throws {
        let json = """
        {"id":"1","title":"值班","timeLabel":"全天"}
        """
        let row = try JSONDecoder().decode(
            TimiaScreenActivityAttributes.ContentState.TodoRow.self,
            from: Data(json.utf8)
        )
        XCTAssertEqual(row.id, "1")
        XCTAssertEqual(row.title, "值班")
        XCTAssertEqual(row.timeLabel, "全天")
        XCTAssertEqual(row.status, "todo")
    }

    func testLockScreenItemsFlattenBucketsWithoutStatusHeaders() {
        let state = lockScreenState(
            healthEnabled: true,
            doing: [todoRow("doing", "trailmo.看店", "12:00 – 19:00")],
            notStarted: [
                todoRow("ns-1", "减脂塑形", "18:15 – 19:00"),
                todoRow("ns-2", "胸背塑造", "19:00 – 20:00"),
            ],
            overdue: [todoRow("overdue", "soho 简厨", "09:10 – 10:00")],
            allDay: [todoRow("all-day", "值班", "全天")]
        )

        XCTAssertEqual(
            state.lockScreenItems(maxRows: 8).map(\.id),
            ["doing", "ns-1", "ns-2", "overdue", "all-day"]
        )
        XCTAssertFalse(state.lockScreenItems().contains { $0.id == "health" })
        XCTAssertTrue(state.showsWorkingHeader)
        XCTAssertEqual(state.workingHeaderTitle, "4 进行中")
        XCTAssertEqual(state.workingCount, 4)
    }

    func testLockScreenItemsFitWithoutMoreRow() {
        let state = lockScreenState(
            healthEnabled: true,
            doing: [todoRow("doing", "trailmo.看店", "12:00 – 19:00")],
            notStarted: [
                todoRow("ns-1", "减脂塑形", "18:15 – 19:00"),
                todoRow("ns-2", "胸背塑造", "19:00 – 20:00"),
            ],
            overdue: [todoRow("overdue", "soho 简厨", "09:10 – 10:00")]
        )

        let items = state.lockScreenItems(maxRows: 5)
        XCTAssertEqual(items.map(\.id), ["doing", "ns-1", "ns-2", "overdue"])
        XCTAssertFalse(items.contains { if case .more = $0 { return true }; return false })
    }

    func testLockScreenItemsOverflowUsesCompleteMoreRow() {
        let state = lockScreenState(
            healthEnabled: true,
            doing: [todoRow("doing", "trailmo.看店", "12:00 – 19:00")],
            notStarted: [
                todoRow("ns-1", "减脂塑形", "18:15 – 19:00"),
                todoRow("ns-2", "胸背塑造", "19:00 – 20:00"),
            ],
            overdue: [todoRow("overdue", "soho 简厨", "09:10 – 10:00")],
            allDay: [todoRow("all-day", "值班", "全天")]
        )

        let items = state.lockScreenItems(maxRows: 4)
        XCTAssertEqual(items.count, 4)
        XCTAssertEqual(items.last, .more(remaining: 2))
        XCTAssertEqual(items.dropLast().map(\.id), ["doing", "ns-1", "ns-2"])
        XCTAssertEqual(
            items.compactMap(\.todoTitle),
            ["trailmo.看店", "减脂塑形", "胸背塑造"]
        )
        XCTAssertEqual(
            TimiaScreenActivityAttributes.ContentState.LockScreenItem.moreTitle(remaining: 2),
            "还有 2 项"
        )
        XCTAssertEqual(
            TimiaScreenActivityAttributes.ContentState.lockScreenVisibleRowLimit,
            7
        )
    }

    func testLockScreenItemsShowsWorkingHeaderForNotStartedOnly() {
        let state = lockScreenState(
            healthEnabled: false,
            notStarted: [todoRow("ns-1", "减脂塑形", "18:15 – 19:00")]
        )
        XCTAssertTrue(state.showsWorkingHeader)
        XCTAssertEqual(state.workingHeaderTitle, "1 进行中")
        XCTAssertEqual(state.lockScreenItems(maxRows: 5).map(\.id), ["ns-1"])
    }

    func testLockScreenItemsHidesWorkingHeaderWhenOnlyAllDay() {
        let state = lockScreenState(
            healthEnabled: false,
            allDay: [todoRow("all-day", "值班", "全天")]
        )
        XCTAssertFalse(state.showsWorkingHeader)
        XCTAssertEqual(state.lockScreenItems(maxRows: 5).map(\.id), ["all-day"])
    }

    func testLockScreenItemsSingleSlotKeepsOneCompleteRow() {
        let state = lockScreenState(
            healthEnabled: true,
            doing: [todoRow("doing", "写周报", "15:00 – 16:00")],
            notStarted: [todoRow("ns", "减脂塑形", "18:15 – 19:00")]
        )
        let items = state.lockScreenItems(maxRows: 1)
        XCTAssertEqual(items.map(\.id), ["doing"])
        XCTAssertNotEqual(items.last, .more(remaining: 1))
        XCTAssertFalse(items.contains { $0.id == "health" })
    }

    func testLockScreenItemsIgnoreLegacyHealthFlag() {
        let state = lockScreenState(
            healthEnabled: true,
            doing: [todoRow("doing", "写周报", "15:00 – 16:00")]
        )
        XCTAssertTrue(state.healthEnabled)
        XCTAssertEqual(state.healthTitle, "健康数据同步")
        XCTAssertEqual(state.lockScreenItems().map(\.id), ["doing"])
        XCTAssertEqual(ScreenNotificationContentBuilder.refreshAction(for: state), .startOrUpdate)
    }

    func testNextMidnightIsStartOfFollowingDay() {
        let calendar = shanghaiCalendar()
        let lateEvening = calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 23, minute: 59))!
        let next = ScreenNotificationDaySchedule.nextMidnight(after: lateEvening, calendar: calendar)
        XCTAssertEqual(ScreenNotificationContentBuilder.dayKey(next, calendar: calendar), "2026-12-19")
        XCTAssertEqual(calendar.component(.hour, from: next), 0)
        XCTAssertEqual(calendar.component(.minute, from: next), 0)
    }

    func testNextMidnightAtExactMidnightIsTomorrow() {
        let calendar = shanghaiCalendar()
        let midnight = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 0, minute: 0))!
        let next = ScreenNotificationDaySchedule.nextMidnight(after: midnight, calendar: calendar)
        XCTAssertEqual(ScreenNotificationContentBuilder.dayKey(next, calendar: calendar), "2026-12-20")
    }

    func testDayRolledOverAfterMidnight() {
        let calendar = shanghaiCalendar()
        let afterMidnight = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 0, minute: 1))!
        XCTAssertTrue(
            ScreenNotificationDaySchedule.dayRolledOver(
                previousDayKey: "2026-12-18",
                now: afterMidnight,
                calendar: calendar
            )
        )
        XCTAssertFalse(
            ScreenNotificationDaySchedule.dayRolledOver(
                previousDayKey: "2026-12-19",
                now: afterMidnight,
                calendar: calendar
            )
        )
        XCTAssertFalse(
            ScreenNotificationDaySchedule.dayRolledOver(
                previousDayKey: nil,
                now: afterMidnight,
                calendar: calendar
            )
        )
    }

    func testBackgroundWakeDefersStartingANewLiveActivity() {
        XCTAssertTrue(
            ScreenNotificationDaySchedule.shouldDeferNewActivityStart(
                hasExistingActivity: false,
                isAppActive: false
            )
        )
        XCTAssertFalse(
            ScreenNotificationDaySchedule.shouldRequestNewActivity(
                hasExistingActivity: false,
                isAppActive: false
            )
        )
        XCTAssertTrue(
            ScreenNotificationDaySchedule.shouldRequestNewActivity(
                hasExistingActivity: false,
                isAppActive: true
            )
        )
        XCTAssertFalse(
            ScreenNotificationDaySchedule.shouldDeferNewActivityStart(
                hasExistingActivity: true,
                isAppActive: false
            )
        )
    }

    func testIntervalUntilNextCheckIsPositiveBeforeMidnight() {
        let calendar = shanghaiCalendar()
        let lateEvening = calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 23, minute: 59))!
        let interval = ScreenNotificationDaySchedule.intervalUntilNextCheck(now: lateEvening, calendar: calendar)
        XCTAssertGreaterThan(interval, 0)
        XCTAssertLessThanOrEqual(interval, 61)
    }

    func testTodayTasksAfterRolloverStartLiveActivity() {
        let calendar = shanghaiCalendar()
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 0, minute: 5))!
        let state = ScreenNotificationContentBuilder.makeContentState(
            todos: [
                task(
                    id: "today",
                    title: "晨会",
                    status: "todo",
                    startAt: "2026-12-19T09:00:00+08:00",
                    endAt: "2026-12-19T10:00:00+08:00"
                ),
            ],
            now: now,
            calendar: calendar
        )
        XCTAssertTrue(state.hasDisplayableTasks)
        XCTAssertEqual(state.notStartedTodos.map(\.id), ["today"])
        XCTAssertEqual(ScreenNotificationContentBuilder.refreshAction(for: state), .startOrUpdate)
    }

    func testCompletedAndNewTasksRebuildIslandRows() {
        let calendar = shanghaiCalendar()
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 11))!
        let before = ScreenNotificationContentBuilder.makeContentState(
            todos: [
                task(
                    id: "keep",
                    title: "写周报",
                    status: "todo",
                    startAt: "2026-12-19T15:00:00+08:00",
                    endAt: "2026-12-19T16:00:00+08:00"
                ),
                task(
                    id: "finish",
                    title: "晨会",
                    status: "todo",
                    startAt: "2026-12-19T09:00:00+08:00",
                    endAt: "2026-12-19T10:00:00+08:00"
                ),
            ],
            now: now,
            calendar: calendar
        )
        XCTAssertEqual(before.notStartedTodos.map(\.id), ["keep", "finish"])

        let afterComplete = ScreenNotificationContentBuilder.makeContentState(
            todos: [
                task(
                    id: "keep",
                    title: "写周报",
                    status: "todo",
                    startAt: "2026-12-19T15:00:00+08:00",
                    endAt: "2026-12-19T16:00:00+08:00"
                ),
                task(
                    id: "finish",
                    title: "晨会",
                    status: "done",
                    startAt: "2026-12-19T09:00:00+08:00",
                    endAt: "2026-12-19T10:00:00+08:00"
                ),
            ],
            now: now,
            calendar: calendar
        )
        XCTAssertEqual(afterComplete.notStartedTodos.map(\.id), ["keep"])
        XCTAssertEqual(afterComplete.lockScreenItems().map(\.id), ["keep"])
        XCTAssertEqual(afterComplete.workingCount, 1)

        let afterAdd = ScreenNotificationContentBuilder.makeContentState(
            todos: [
                task(
                    id: "keep",
                    title: "写周报",
                    status: "todo",
                    startAt: "2026-12-19T15:00:00+08:00",
                    endAt: "2026-12-19T16:00:00+08:00"
                ),
                task(
                    id: "new",
                    title: "新任务",
                    status: "todo",
                    startAt: "2026-12-19T18:00:00+08:00",
                    endAt: "2026-12-19T19:00:00+08:00"
                ),
            ],
            now: now,
            calendar: calendar
        )
        XCTAssertEqual(afterAdd.notStartedTodos.map(\.id), ["keep", "new"])
        XCTAssertEqual(afterAdd.lockScreenItems().map(\.id), ["keep", "new"])
        XCTAssertEqual(afterAdd.workingCount, 2)
        XCTAssertEqual(ScreenNotificationContentBuilder.refreshAction(for: afterAdd), .startOrUpdate)
    }

    func testPreferenceRoundTrip() {
        let previous = ScreenNotificationPreference.current
        defer { ScreenNotificationPreference.current = previous }

        ScreenNotificationPreference.current = .allowed
        XCTAssertEqual(ScreenNotificationPreference.current, .allowed)
        XCTAssertTrue(ScreenNotificationPreference.current.isAllowed)

        ScreenNotificationPreference.current = .denied
        XCTAssertEqual(ScreenNotificationPreference.current, .denied)
        XCTAssertFalse(ScreenNotificationPreference.current.isAllowed)

        ScreenNotificationPreference.current = .unset
        XCTAssertEqual(ScreenNotificationPreference.current, .unset)
    }

    private func lockScreenState(
        healthEnabled: Bool,
        doing: [TimiaScreenActivityAttributes.ContentState.TodoRow] = [],
        notStarted: [TimiaScreenActivityAttributes.ContentState.TodoRow] = [],
        overdue: [TimiaScreenActivityAttributes.ContentState.TodoRow] = [],
        allDay: [TimiaScreenActivityAttributes.ContentState.TodoRow] = []
    ) -> TimiaScreenActivityAttributes.ContentState {
        TimiaScreenActivityAttributes.ContentState(
            healthEnabled: healthEnabled,
            healthTitle: "健康数据同步",
            healthTimeLabel: "尚未同步",
            todos: allDay,
            workingCount: doing.count + notStarted.count + overdue.count,
            doingTodos: doing,
            notStartedTodos: notStarted,
            overdueTodos: overdue
        )
    }

    private func todoRow(
        _ id: String,
        _ title: String,
        _ time: String
    ) -> TimiaScreenActivityAttributes.ContentState.TodoRow {
        TimiaScreenActivityAttributes.ContentState.TodoRow(id: id, title: title, timeLabel: time)
    }

    private func shanghaiCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    private func task(
        id: String,
        title: String,
        status: String,
        startAt: String?,
        endAt: String?
    ) -> ScheduleTask {
        ScheduleTask(
            id: id,
            title: title,
            body: nil,
            color: "#3366FF",
            status: status,
            priority: nil,
            startAt: startAt,
            endAt: endAt,
            completedAt: nil,
            details: nil,
            version: 1,
            createdBy: nil,
            assignee: nil,
            participants: nil,
            location: nil,
            workspaceId: "ws",
            workspaceName: "WS",
            projectId: "p",
            projectName: "P"
        )
    }
}

private extension TimiaScreenActivityAttributes.ContentState.LockScreenItem {
    var todoTitle: String? {
        if case .todo(let row) = self { return row.title }
        return nil
    }
}
