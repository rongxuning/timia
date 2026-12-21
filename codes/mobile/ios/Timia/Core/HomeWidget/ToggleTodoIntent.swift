import AppIntents
import Foundation

struct ToggleTodoIntent: AppIntent {
    static var title: LocalizedStringResource = "切换待办完成状态"

    @Parameter(title: "任务")
    var taskID: String

    init() {
        taskID = ""
    }

    init(taskID: String) {
        self.taskID = taskID
    }

    func perform() async throws -> some IntentResult {
        await HomeWidgetAPI.toggle(taskID: taskID)
        return .result()
    }
}
