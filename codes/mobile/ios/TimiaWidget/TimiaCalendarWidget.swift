import SwiftUI
import WidgetKit

struct TimiaCalendarWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: HomeWidgetSnapshotStore.calendarKind, provider: HomeWidgetProvider()) { entry in
            TimiaCalendarWidgetView(entry: entry)
                .containerBackground(for: .widget) { TimiaTheme.canvas }
        }
        .configurationDisplayName("月历")
        .description("查看当月日程。")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct TimiaCalendarWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    let entry: HomeWidgetEntry

    var body: some View {
        if !entry.snapshot.signedIn {
            signedOut
        } else {
            calendar
        }
    }

    private var signedOut: some View {
        Text("打开 Timia")
            .font(.headline)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .widgetURL(URL(string: "timia://schedule/calendar"))
    }

    private var calendar: some View {
        let chipLimit = family == .systemLarge ? 1 : 0
        let cells = homeWidgetMonthCells(
            year: entry.snapshot.year,
            month: entry.snapshot.month,
            weekStartsOn: entry.snapshot.weekStartsOn,
            tasksByDay: entry.snapshot.monthScheduleTasks(),
            chipLimit: chipLimit
        )
        let todayKey = calendarDayKey(entry.date)
        return VStack(alignment: .leading, spacing: 4) {
            Text(String(format: "%d年%02d月", entry.snapshot.year, entry.snapshot.month))
                .font(.caption.weight(.semibold))
            HStack(spacing: 0) {
                ForEach(Array(weekdayHeaderLabels(weekStartsOn: entry.snapshot.weekStartsOn).enumerated()), id: \.offset) { _, label in
                    Text(label)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            let rows = stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<min($0 + 7, cells.count)]) }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 1) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                        dayCell(cell, todayKey: todayKey, chipLimit: chipLimit)
                    }
                }
            }
            if let error = entry.snapshot.lastError {
                Text(error)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func dayCell(_ cell: HomeWidgetMonthCell, todayKey: String, chipLimit: Int) -> some View {
        let isToday = cell.dayKey == todayKey
        let content = VStack(spacing: 1) {
            if let dayNumber = cell.dayNumber {
                Text("\(dayNumber)")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isToday ? Color.white : Color.primary)
                    .frame(width: 16, height: 16)
                    .background(isToday ? Color.primary.opacity(0.8) : .clear, in: Circle())
                if chipLimit == 0, let key = cell.dayKey, !(entry.snapshot.monthTasksByDay[key] ?? []).isEmpty {
                    Circle()
                        .fill(TimiaTheme.primary)
                        .frame(width: 4, height: 4)
                }
                if chipLimit > 0, let title = cell.chipTitle, let key = cell.dayKey {
                    let priority = entry.snapshot.monthTasksByDay[key]?.first?.priority
                    let palette = SchedulePriorityAccent.palette(
                        for: priority,
                        isDark: colorScheme == .dark,
                        isCompleted: cell.isCompleted
                    )
                    Text(title)
                        .font(.system(size: 8, weight: .medium))
                        .strikethrough(cell.isCompleted)
                        .foregroundStyle(Color(hex: palette.foreground))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 1)
                        .background(Color(hex: palette.background), in: RoundedRectangle(cornerRadius: 2))
                    if cell.extraCount > 0 {
                        Text("+\(cell.extraCount)")
                            .font(.system(size: 8))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

        if let key = cell.dayKey, let url = URL(string: "timia://schedule/calendar?date=\(key)") {
            Link(destination: url) { content }
        } else {
            content
        }
    }
}
