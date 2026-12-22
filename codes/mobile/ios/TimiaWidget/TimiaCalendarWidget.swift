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
    @Environment(\.colorScheme) private var colorScheme
    let entry: HomeWidgetEntry

    var body: some View {
        calendar
            .widgetURL(HomeWidgetLink.calendarURL())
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
        let rows = homeWidgetVisibleMonthRows(cells)
        let large = family == .systemLarge
        return VStack(alignment: .leading, spacing: large ? 4 : 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(monthTitle(year: year, month: month))
                    .font(large ? .title3.weight(.bold) : .headline.weight(.bold))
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
                        .font(.system(size: large ? 11 : 9, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                        dayCell(cell, todayKey: todayKey, large: large)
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
    private func dayCell(_ cell: HomeWidgetMonthCell, todayKey: String, large: Bool) -> some View {
        let isToday = cell.dayKey == todayKey
        let shares = priorityShares(for: cell.dayKey)
        let content = VStack(spacing: 2) {
            if let dayNumber = cell.dayNumber {
                Text("\(dayNumber)")
                    .font(.system(size: large ? 15 : 12, weight: isToday ? .bold : .regular))
                    .foregroundStyle(isToday ? Color.white : Color.primary)
                    .frame(width: large ? 24 : 18, height: large ? 24 : 18)
                    .background(isToday ? Color.red : .clear, in: Circle())
                priorityBar(shares, large: large)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

        if let key = cell.dayKey {
            Link(destination: HomeWidgetLink.calendarURL(dayKey: key)) { content }
        } else {
            content
        }
    }

    private func priorityShares(for dayKey: String?) -> [HomeWidgetPriorityShare] {
        guard let dayKey else { return [] }
        let tasks = entry.snapshot.monthTasksByDay[dayKey] ?? []
        return homeWidgetPriorityShares(priorities: tasks.map(\.priority))
    }

    @ViewBuilder
    private func priorityBar(_ shares: [HomeWidgetPriorityShare], large: Bool) -> some View {
        let height: CGFloat = large ? 4 : 3
        let width: CGFloat = large ? 18 : 14
        if shares.isEmpty {
            Color.clear.frame(width: width, height: height)
        } else {
            HStack(spacing: 0) {
                ForEach(Array(shares.enumerated()), id: \.offset) { _, share in
                    Rectangle()
                        .fill(priorityColor(share.band))
                        .frame(width: max(width * share.fraction, 1))
                }
            }
            .frame(width: width, height: height, alignment: .leading)
            .clipShape(Capsule())
        }
    }

    private func priorityColor(_ band: SchedulePriorityBand) -> Color {
        Color(
            hex: SchedulePriorityAccent.palette(
                for: band,
                isDark: colorScheme == .dark
            ).accent
        )
    }

    private func monthTitle(year: Int, month: Int) -> String {
        let currentYear = Calendar.current.component(.year, from: entry.date)
        if year == currentYear {
            return "\(month)月"
        }
        return "\(year)年\(month)月"
    }
}
