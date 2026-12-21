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
