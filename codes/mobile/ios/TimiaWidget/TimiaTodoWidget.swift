import AppIntents
import SwiftUI
import WidgetKit

struct TimiaTodoWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: HomeWidgetSnapshotStore.todoKind, provider: HomeWidgetProvider()) { entry in
            TimiaTodoWidgetView(entry: entry)
                .containerBackground(for: .widget) { TimiaTheme.canvas }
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
        if !entry.snapshot.signedIn {
            Text("打开 Timia")
                .font(.headline)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .widgetURL(URL(string: "timia://schedule/todo"))
        } else {
            content
        }
    }

    private var content: some View {
        let large = family == .systemLarge
        let todayLimit = large ? 4 : 6
        let visibleToday = Array(entry.snapshot.today.prefix(todayLimit))
        let hiddenToday = max(entry.snapshot.today.count - visibleToday.count, 0) + entry.snapshot.todayOverflow
        return VStack(alignment: .leading, spacing: 6) {
            if large {
                section(title: "逾期", tasks: Array(entry.snapshot.overdue.prefix(3)))
                section(title: "未来", tasks: Array(entry.snapshot.future.prefix(3)))
            }
            section(title: "今天", tasks: visibleToday)
            if hiddenToday > 0, let url = URL(string: "timia://schedule/todo") {
                Link(destination: url) {
                    Text("还有 \(hiddenToday) 项")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            if let error = entry.snapshot.lastError {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private func section(title: String, tasks: [HomeWidgetTodo]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            if tasks.isEmpty {
                Text("暂无任务")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            } else {
                ForEach(tasks) { task in
                    row(task)
                }
            }
        }
    }

    private func row(_ task: HomeWidgetTodo) -> some View {
        HStack(spacing: 6) {
            if let url = URL(string: "timia://schedule/todo?item=\(task.id)") {
                Link(destination: url) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(task.title)
                            .font(.caption.weight(.medium))
                            .strikethrough(task.status == "done")
                            .lineLimit(1)
                        if !task.timeLabel.isEmpty {
                            Text(task.timeLabel)
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Toggle(isOn: task.status == "done", intent: ToggleTodoIntent(taskID: task.id)) {
                Image(systemName: task.status == "done" ? "checkmark.circle.fill" : "circle")
            }
            .toggleStyle(.button)
            .labelsHidden()
            .accessibilityLabel(task.status == "done" ? "标为未完成" : "标为完成")
        }
    }
}
