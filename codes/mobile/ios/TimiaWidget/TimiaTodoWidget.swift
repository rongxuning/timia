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
        .description("查看并完成当天、逾期、未来和待启动任务。")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct TimiaTodoWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: HomeWidgetEntry

    var body: some View {
        content
            .widgetURL(HomeWidgetLink.todoURL())
    }

    private var content: some View {
        let ordered = homeWidgetOrderedTodos(
            today: entry.snapshot.today,
            overdue: entry.snapshot.overdue,
            future: entry.snapshot.future,
            undated: entry.snapshot.undatedTasks
        )
        let overflow = entry.snapshot.todayOverflow
            + (entry.snapshot.overdueOverflow ?? 0)
            + (entry.snapshot.futureOverflow ?? 0)
            + (entry.snapshot.undatedOverflow ?? 0)
        let visible = homeWidgetVisibleTodos(
            ordered,
            overflow: overflow,
            rowBudget: family == .systemLarge ? 8 : 4
        )
        let overdueIDs = Set(entry.snapshot.overdue.map(\.id))
        let undatedIDs = Set(entry.snapshot.undatedTasks.map(\.id))
        return VStack(alignment: .leading, spacing: 6) {
            header(count: ordered.count + overflow)
            if !entry.snapshot.signedIn {
                emptyState("登录后查看待办")
            } else if ordered.isEmpty && overflow == 0 {
                emptyState(entry.snapshot.lastError ?? "暂无待办")
            } else {
                ForEach(visible.tasks) { task in
                    row(
                        task,
                        overdue: overdueIDs.contains(task.id),
                        canToggle: !undatedIDs.contains(task.id)
                    )
                }
                if visible.showsMore {
                    Link(destination: HomeWidgetLink.todoURL()) {
                        Text("more")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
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

    private func row(_ task: HomeWidgetTodo, overdue: Bool, canToggle: Bool) -> some View {
        HStack(alignment: .center, spacing: 8) {
            if canToggle {
                Toggle(isOn: task.status == "done", intent: ToggleTodoIntent(taskID: task.id)) {
                    Image(systemName: task.status == "done" ? "checkmark.circle.fill" : "circle")
                        .font(.body)
                        .foregroundStyle(task.status == "done" ? TimiaTheme.primary : Color.secondary)
                }
                .toggleStyle(.button)
                .labelsHidden()
                .accessibilityLabel(task.status == "done" ? "标为未完成" : "标为完成")
            } else {
                Image(systemName: "circle")
                    .font(.body)
                    .foregroundStyle(Color.secondary)
                    .accessibilityHidden(true)
            }

            Link(destination: HomeWidgetLink.todoURL(itemID: task.id)) {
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
