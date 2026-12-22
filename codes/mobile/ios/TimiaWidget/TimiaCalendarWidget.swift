import SwiftUI
import WidgetKit

struct TimiaCalendarWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: HomeWidgetSnapshotStore.calendarKind, provider: HomeWidgetProvider()) { entry in
            TimiaCalendarWidgetView(entry: entry)
                .containerBackground(for: .widget) { Color(.systemBackground) }
        }
        .configurationDisplayName("月历")
        .description("查看当月日程。")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct TimiaCalendarWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: HomeWidgetEntry

    var body: some View {
        calendar
            .widgetURL(URL(string: "timia://schedule/calendar"))
    }

    private var calendar: some View {
        let parts = Calendar.current.dateComponents([.year, .month], from: entry.date)
        let year = parts.year ?? entry.snapshot.year
        let month = parts.month ?? entry.snapshot.month
        let weekStartsOn = entry.snapshot.weekStartsOn
        let cells = homeWidgetMonthCells(
            year: year,
            month: month,
            weekStartsOn: weekStartsOn,
            tasksByDay: entry.snapshot.monthScheduleTasks(),
            chipLimit: 0
        )
        let todayKey = calendarDayKey(entry.date)
        let rows = stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<min($0 + 7, cells.count)]) }
        return VStack(alignment: .leading, spacing: family == .systemLarge ? 6 : 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(monthTitle(year: year, month: month))
                    .font(family == .systemLarge ? .title3.weight(.bold) : .headline.weight(.bold))
                    .foregroundStyle(Color.red)
                Spacer(minLength: 0)
                if !entry.snapshot.signedIn {
                    Text("登录后显示日程")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 0) {
                ForEach(Array(weekdayHeaderLabels(weekStartsOn: weekStartsOn).enumerated()), id: \.offset) { _, label in
                    Text(label)
                        .font(.system(size: family == .systemLarge ? 11 : 9, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                        dayCell(cell, todayKey: todayKey)
                    }
                }
                .frame(maxHeight: .infinity)
            }
            if let error = entry.snapshot.lastError {
                Text(error)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func dayCell(_ cell: HomeWidgetMonthCell, todayKey: String) -> some View {
        let isToday = cell.dayKey == todayKey
        let hasTasks = cell.dayKey.flatMap { entry.snapshot.monthTasksByDay[$0] }?.isEmpty == false
        let content = VStack(spacing: 2) {
            if let dayNumber = cell.dayNumber {
                Text("\(dayNumber)")
                    .font(.system(size: family == .systemLarge ? 15 : 12, weight: isToday ? .bold : .regular))
                    .foregroundStyle(isToday ? Color.white : Color.primary)
                    .frame(width: family == .systemLarge ? 24 : 18, height: family == .systemLarge ? 24 : 18)
                    .background(isToday ? Color.red : .clear, in: Circle())
                Circle()
                    .fill(hasTasks ? Color.red.opacity(isToday ? 0.9 : 0.75) : .clear)
                    .frame(width: 4, height: 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

        if let key = cell.dayKey, let url = URL(string: "timia://schedule/calendar?date=\(key)") {
            Link(destination: url) { content }
        } else {
            content
        }
    }

    private func monthTitle(year: Int, month: Int) -> String {
        let currentYear = Calendar.current.component(.year, from: entry.date)
        if year == currentYear {
            return "\(month)月"
        }
        return "\(year)年\(month)月"
    }
}
