import Foundation

func homeWidgetTodayTasks(
    columns: [String: [ScheduleTask]],
    totals: [String: Int]? = nil,
    limit: Int = 50
) -> (tasks: [ScheduleTask], overflow: Int) {
    let ordered = ["todo", "doing", "done"].flatMap { columns[$0] ?? [] }
    let capped = Array(ordered.prefix(max(limit, 0)))
    let total: Int
    if let totals {
        total = ["todo", "doing", "done"].reduce(0) { sum, status in
            sum + (totals[status] ?? (columns[status]?.count ?? 0))
        }
    } else {
        total = ordered.count
    }
    return (capped, max(total - capped.count, 0))
}

/// The swimlane API returns at most 20 completed tasks unless the request pages `status=done`.
func homeWidgetNeedsMoreDone(
    activeCount: Int,
    fetchedDone: Int,
    doneTotal: Int,
    limit: Int = 50
) -> Bool {
    let target = min(max(limit, 0), max(activeCount, 0) + max(doneTotal, 0))
    return max(activeCount, 0) + max(fetchedDone, 0) < target
}

func homeWidgetPrefix(_ tasks: [ScheduleTask], limit: Int) -> [ScheduleTask] {
    Array(tasks.prefix(max(limit, 0)))
}

/// Home-screen todo order: 未开始, 进行中, 已完成, 逾期, 未来, 待启动.
func homeWidgetOrderedTodos(
    today: [HomeWidgetTodo],
    overdue: [HomeWidgetTodo],
    future: [HomeWidgetTodo],
    undated: [HomeWidgetTodo]
) -> [HomeWidgetTodo] {
    let todayTodo = today.filter { $0.status == "todo" }
    let todayDoing = today.filter { $0.status == "doing" }
    let todayDone = today.filter { $0.status == "done" }
    let seen = Set((todayTodo + todayDoing + todayDone).map(\.id))
    return todayTodo
        + todayDoing
        + todayDone
        + overdue.filter { !seen.contains($0.id) }
        + future.filter { !seen.contains($0.id) }
        + undated.filter { !seen.contains($0.id) }
}

struct HomeWidgetTodoVisible: Equatable {
    let tasks: [HomeWidgetTodo]
    let showsMore: Bool
}

/// WidgetKit on iOS 17 cannot scroll. Keep `rowBudget` rows; if anything is hidden,
/// the last row is the overflow affordance.
func homeWidgetVisibleTodos(
    _ tasks: [HomeWidgetTodo],
    overflow: Int,
    rowBudget: Int
) -> HomeWidgetTodoVisible {
    let budget = max(rowBudget, 0)
    let hidden = max(overflow, 0)
    if hidden == 0, tasks.count <= budget {
        return HomeWidgetTodoVisible(tasks: tasks, showsMore: false)
    }
    let visibleCount = max(budget - 1, 0)
    return HomeWidgetTodoVisible(tasks: Array(tasks.prefix(visibleCount)), showsMore: true)
}

/// Keep widget rows the app has not loaded yet.
/// `knownIDs` are rows this filter already loaded; missing ones were removed.
/// `droppedIDs` are rows completed, deleted, or moved out since the last page.
/// A different people filter must not reuse the previous bucket.
func homeWidgetMergedBucket(
    existing: [HomeWidgetTodo],
    loaded: [HomeWidgetTodo],
    loadedIsComplete: Bool,
    knownIDs: Set<String> = [],
    droppedIDs: Set<String> = [],
    sameFilter: Bool = true,
    limit: Int = 20
) -> [HomeWidgetTodo] {
    let capped = Array(loaded.prefix(max(limit, 0)))
    if !sameFilter || loadedIsComplete {
        return capped
    }
    let loadedIDs = Set(capped.map(\.id))
    let blocked = knownIDs.union(droppedIDs)
    let tail = existing.filter { !loadedIDs.contains($0.id) && !blocked.contains($0.id) }
    return Array((capped + tail).prefix(max(limit, 0)))
}

/// Drop a task only when it actually left a bucket. Tasks that were never in
/// that bucket stay eligible to appear later, including beyond the first page.
func homeWidgetDroppedIDs(
    _ dropped: Set<String>,
    taskID: String,
    wasInBucket: Bool,
    stillInBucket: Bool
) -> Set<String> {
    var next = dropped
    if stillInBucket {
        next.remove(taskID)
    } else if wasInBucket {
        next.insert(taskID)
    }
    return next
}

/// A first-page reload may move a still-valid task onto a later page.
/// Keep explicit removals, and clear them only when the task is back on this page.
func homeWidgetDroppedAfterReload(dropped: Set<String>, newPageIDs: Set<String>) -> Set<String> {
    dropped.subtracting(newPageIDs)
}

/// IDs to remember after the app reloads only the first future/overdue page.
/// A different people filter starts from that page alone.
func homeWidgetIDsAfterFirstPageReload(
    dropped: Set<String>,
    pageIDs: [String],
    sameFilter: Bool
) -> (head: Set<String>, loaded: Set<String>, dropped: Set<String>) {
    let next = Set(pageIDs)
    let kept = sameFilter
        ? homeWidgetDroppedAfterReload(dropped: dropped, newPageIDs: next)
        : []
    return (next, next, kept)
}

struct HomeWidgetPriorityShare: Equatable, Sendable {
    let band: SchedulePriorityBand
    let fraction: Double
}

func homeWidgetPriorityShares(priorities: [String?]) -> [HomeWidgetPriorityShare] {
    guard !priorities.isEmpty else { return [] }
    var counts: [SchedulePriorityBand: Int] = [:]
    for priority in priorities {
        counts[SchedulePriorityAccent.band(for: priority), default: 0] += 1
    }
    let total = Double(priorities.count)
    return SchedulePriorityBand.topToBottom.compactMap { band in
        guard let count = counts[band], count > 0 else { return nil }
        return HomeWidgetPriorityShare(band: band, fraction: Double(count) / total)
    }
}

/// Drop trailing weeks that contain no in-month day so a 5-week month is not
/// stretched by an empty sixth row.
func homeWidgetVisibleMonthRows(_ cells: [HomeWidgetMonthCell]) -> [[HomeWidgetMonthCell]] {
    var rows = stride(from: 0, to: cells.count, by: 7).map {
        Array(cells[$0..<min($0 + 7, cells.count)])
    }
    while let last = rows.last, last.allSatisfy({ $0.dayNumber == nil }) {
        rows.removeLast()
    }
    return rows
}

func nextHomeWidgetTodoStatus(_ status: String) -> String {
    status == "todo" || status == "doing" ? "done" : "todo"
}

struct HomeWidgetMonthCell: Equatable {
    let dayKey: String?
    let dayNumber: Int?
    let chipTitle: String?
    let extraCount: Int
    let isCompleted: Bool
}

func homeWidgetMonthCells(
    year: Int,
    month: Int,
    weekStartsOn: Int,
    tasksByDay: [String: [ScheduleTask]],
    chipLimit: Int
) -> [HomeWidgetMonthCell] {
    let calendar = timiaCalendar(weekStartsOn: weekStartsOn)
    guard let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
          let dayCount = calendar.range(of: .day, in: .month, for: first)?.count else {
        return (0..<42).map { _ in
            HomeWidgetMonthCell(dayKey: nil, dayNumber: nil, chipTitle: nil, extraCount: 0, isCompleted: false)
        }
    }
    let leading = leadingWeekdayBlanks(for: first, calendar: calendar)
    return (0..<42).map { index in
        let dayNumber = index - leading + 1
        guard dayNumber >= 1, dayNumber <= dayCount else {
            return HomeWidgetMonthCell(dayKey: nil, dayNumber: nil, chipTitle: nil, extraCount: 0, isCompleted: false)
        }
        let key = String(format: "%04d-%02d-%02d", year, month, dayNumber)
        let tasks = tasksByDay[key] ?? []
        let chip = chipLimit > 0 ? tasks.first : nil
        return HomeWidgetMonthCell(
            dayKey: key,
            dayNumber: dayNumber,
            chipTitle: chip.map { monthTaskTitle($0.title) },
            extraCount: max(tasks.count - max(chipLimit, 0), 0),
            isCompleted: chip.map { isCalendarTaskCompleted($0.status) } ?? false
        )
    }
}

/// Same coverage rule as the schedule month grid: a segment belongs to each day it spans.
func homeWidgetMonthTasks(from weeks: [CalendarWeek]) -> [String: [ScheduleTask]] {
    var result: [String: [ScheduleTask]] = [:]
    for week in weeks {
        for (index, day) in week.days.enumerated() where day.inMonth {
            result[day.key] = week.segments
                .filter { index + 1 >= $0.colStart && index + 1 < $0.colStart + $0.colSpan }
                .sorted { $0.lane < $1.lane }
                .map(\.item)
        }
    }
    return result
}

func homeWidgetParseISO(_ value: String?) -> Date? {
    guard let value else { return nil }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = formatter.date(from: value) { return date }
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: value)
}

func homeWidgetTimeLabel(
    startAt: String?,
    endAt: String?,
    includeDate: Bool,
    calendar: Calendar = .current
) -> String {
    guard let date = homeWidgetParseISO(startAt) ?? homeWidgetParseISO(endAt) else { return "" }
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = includeDate ? "M月d日 HH:mm" : "HH:mm"
    return formatter.string(from: date)
}
