import AppIntents
import SwiftUI
import WidgetKit

struct TimiaTodoWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: HomeWidgetSnapshotStore.todoKind, provider: HomeWidgetProvider()) { entry in
            TimiaTodoWidgetView(entry: entry)
                .containerBackground(for: .widget) { Color(.systemBackground) }
        }
        .configurationDisplayName("待办")
        .description("查看并完成当天、未来和逾期任务。")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct TimiaTodoWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: HomeWidgetEntry

    var body: some View {
        content
            .widgetURL(URL(string: "timia://schedule/todo"))
    }

    private var content: some View {
        let large = family == .systemLarge
        let todayLimit = large ? 5 : 4
        let visibleToday = Array(entry.snapshot.today.prefix(todayLimit))
        let hiddenToday = max(entry.snapshot.today.count - visibleToday.count, 0) + entry.snapshot.todayOverflow
        let overdue = Array(entry.snapshot.overdue.prefix(large ? 3 : 0))
        let future = Array(entry.snapshot.future.prefix(large ? 2 : 0))
        let listedCount = visibleToday.count + overdue.count + future.count
        return VStack(alignment: .leading, spacing: 6) {
            header(count: listedCount + hiddenToday)
            if !entry.snapshot.signedIn {
                emptyState("登录后查看待办")
            } else if listedCount == 0 {
                emptyState(entry.snapshot.lastError ?? "暂无待办")
            } else {
                if large, !overdue.isEmpty {
                    section(title: "逾期", tint: .red, tasks: overdue)
                }
                ForEach(visibleToday) { task in
                    row(task, overdue: false)
                }
                if large, !future.isEmpty {
                    section(title: "未来", tint: .secondary, tasks: future)
                }
                if hiddenToday > 0, let url = URL(string: "timia://schedule/todo") {
                    Link(destination: url) {
                        Text("还有 \(hiddenToday) 项")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let error = entry.snapshot.lastError {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func header(count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "checklist")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(TimiaTheme.primary)
            Text("待办")
                .font(.headline.weight(.semibold))
                .foregroundStyle(TimiaTheme.primary)
            Spacer(minLength: 0)
            if entry.snapshot.signedIn, count > 0 {
                Text("\(count)")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(TimiaTheme.primary)
            }
        }
    }

    private func emptyState(_ title: String) -> some View {
        Text(title)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private func section(title: String, tint: Color, tasks: [HomeWidgetTodo]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
            ForEach(tasks) { task in
                row(task, overdue: title == "逾期")
            }
        }
    }

    private func row(_ task: HomeWidgetTodo, overdue: Bool) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Toggle(isOn: task.status == "done", intent: ToggleTodoIntent(taskID: task.id)) {
                Image(systemName: task.status == "done" ? "checkmark.circle.fill" : "circle")
                    .font(.body)
                    .foregroundStyle(task.status == "done" ? TimiaTheme.primary : Color.secondary)
            }
            .toggleStyle(.button)
            .labelsHidden()
            .accessibilityLabel(task.status == "done" ? "标为未完成" : "标为完成")

            if let url = URL(string: "timia://schedule/todo?item=\(task.id)") {
                Link(destination: url) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(task.title)
                            .font(.subheadline)
                            .strikethrough(task.status == "done")
                            .foregroundStyle(task.status == "done" ? .secondary : .primary)
                            .lineLimit(1)
                        if !task.timeLabel.isEmpty {
                            Text(task.timeLabel)
                                .font(.caption2)
                                .foregroundStyle(overdue ? Color.red : Color.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}
