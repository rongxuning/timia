import Foundation

struct HomeWidgetTodo: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var status: String
    var version: Int
    var workspaceId: String
    var projectId: String
    var timeLabel: String
    var completedAt: String?
}

struct HomeWidgetMonthTask: Codable, Equatable, Sendable {
    var id: String
    var title: String
    var status: String
    var priority: String?
}

struct HomeWidgetSnapshot: Codable, Equatable, Sendable {
    var updatedAt: Date
    var signedIn: Bool
    var weekStartsOn: Int
    var involvement: String
    var year: Int
    var month: Int
    var monthTasksByDay: [String: [HomeWidgetMonthTask]]
    var today: [HomeWidgetTodo]
    var todayOverflow: Int
    var future: [HomeWidgetTodo]
    var overdue: [HomeWidgetTodo]
    var lastError: String?

    static var signedOutPlaceholder: HomeWidgetSnapshot {
        placeholder(signedIn: false)
    }

    /// Widget gallery / lock-screen preview. Always signed-in sample content so the
    /// home-screen chrome is never just an "open app" label.
    static var previewPlaceholder: HomeWidgetSnapshot {
        var snapshot = placeholder(signedIn: true)
        let todayKey = calendarDayKey(Date())
        snapshot.today = [
            HomeWidgetTodo(
                id: "preview-today",
                title: "写周报",
                status: "todo",
                version: 1,
                workspaceId: "preview",
                projectId: "preview",
                timeLabel: "09:00",
                completedAt: nil
            ),
            HomeWidgetTodo(
                id: "preview-doing",
                title: "核对日程",
                status: "doing",
                version: 1,
                workspaceId: "preview",
                projectId: "preview",
                timeLabel: "14:30",
                completedAt: nil
            ),
        ]
        snapshot.monthTasksByDay = [
            todayKey: [
                HomeWidgetMonthTask(id: "preview-today", title: "写周报", status: "todo", priority: nil)
            ]
        ]
        return snapshot
    }

    private static func placeholder(signedIn: Bool) -> HomeWidgetSnapshot {
        let now = Date()
        let parts = Calendar.current.dateComponents([.year, .month], from: now)
        return HomeWidgetSnapshot(
            updatedAt: now,
            signedIn: signedIn,
            weekStartsOn: 1,
            involvement: "any",
            year: parts.year ?? 2026,
            month: parts.month ?? 1,
            monthTasksByDay: [:],
            today: [],
            todayOverflow: 0,
            future: [],
            overdue: [],
            lastError: nil
        )
    }

    func monthScheduleTasks() -> [String: [ScheduleTask]] {
        monthTasksByDay.mapValues { tasks in
            tasks.map { task in
                ScheduleTask(
                    id: task.id,
                    title: task.title,
                    body: nil,
                    color: "#64748B",
                    status: task.status,
                    priority: task.priority,
                    startAt: nil,
                    endAt: nil,
                    completedAt: nil,
                    details: nil,
                    version: 1,
                    createdBy: nil,
                    assignee: nil,
                    participants: nil,
                    location: nil,
                    workspaceId: "",
                    workspaceName: "",
                    projectId: "",
                    projectName: ""
                )
            }
        }
    }
}

enum HomeWidgetReload {
    static func nextDate(after now: Date, calendar: Calendar = .current) -> Date {
        let thirty = now.addingTimeInterval(30 * 60)
        let start = calendar.startOfDay(for: now)
        let midnight = calendar.date(byAdding: .day, value: 1, to: start) ?? thirty
        return min(thirty, midnight)
    }
}

enum HomeWidgetSnapshotStore {
    static let appGroupID = "group.online.timia.ios"
    static let snapshotFileName = "home-widget-snapshot.json"
    static let apiBaseURLKey = "homeWidget.apiBaseURL"
    static let snapshotAccount = "home-widget-snapshot"
    static let calendarKind = "TimiaCalendarWidget"
    static let todoKind = "TimiaTodoWidget"
    static let releaseAPIBaseURL = URL(string: "https://timia.online/core-service")!

    static func containerURL() -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }

    static func load(directory: URL? = nil) -> HomeWidgetSnapshot? {
        if let directory {
            return decodeSnapshot(fromFile: directory.appendingPathComponent(snapshotFileName))
        }
        if let url = snapshotURL(directory: nil),
           let snapshot = decodeSnapshot(fromFile: url) {
            return snapshot
        }
        guard let data = SharedMobileSession.readSharedData(snapshotAccount) else { return nil }
        return try? decoder.decode(HomeWidgetSnapshot.self, from: data)
    }

    static func save(_ snapshot: HomeWidgetSnapshot, directory: URL? = nil) {
        guard let data = try? encoder.encode(snapshot) else { return }
        if let directory {
            try? data.write(to: directory.appendingPathComponent(snapshotFileName), options: .atomic)
            return
        }
        if let url = snapshotURL(directory: nil) {
            try? data.write(to: url, options: .atomic)
        }
        SharedMobileSession.writeSharedData(data, account: snapshotAccount)
    }

    static func clear(directory: URL? = nil) {
        if let directory {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(snapshotFileName))
            return
        }
        if let url = snapshotURL(directory: nil) {
            try? FileManager.default.removeItem(at: url)
        }
        SharedMobileSession.deleteSharedData(snapshotAccount)
    }

    static func saveAPIBaseURL(_ url: URL) {
        defaults()?.set(url.absoluteString, forKey: apiBaseURLKey)
        SharedMobileSession.writeSharedData(Data(url.absoluteString.utf8), account: apiBaseURLKey)
    }

    static func apiBaseURL() -> URL? {
        if let raw = defaults()?.string(forKey: apiBaseURLKey), let url = URL(string: raw) {
            return url
        }
        if let data = SharedMobileSession.readSharedData(apiBaseURLKey),
           let raw = String(data: data, encoding: .utf8),
           let url = URL(string: raw) {
            return url
        }
        if let raw = Bundle.main.object(forInfoDictionaryKey: "TIMIA_API_BASE_URL") as? String,
           !raw.isEmpty,
           !raw.contains("$("),
           let url = URL(string: raw) {
            return url
        }
        return releaseAPIBaseURL
    }

    private static func decodeSnapshot(fromFile url: URL) -> HomeWidgetSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(HomeWidgetSnapshot.self, from: data)
    }

    private static func snapshotURL(directory: URL?) -> URL? {
        let root = directory ?? containerURL()
        return root?.appendingPathComponent(snapshotFileName)
    }

    private static func defaults() -> UserDefaults? {
        UserDefaults(suiteName: appGroupID)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

enum HomeWidgetSnapshotBuilder {
    static func make(
        columns: [String: [ScheduleTask]],
        future: [ScheduleTask],
        overdue: [ScheduleTask],
        weeks: [CalendarWeek],
        weekStartsOn: Int,
        involvement: String,
        totals: [String: Int] = [:],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> HomeWidgetSnapshot {
        let today = homeWidgetTodayTasks(columns: columns, totals: totals.isEmpty ? nil : totals)
        let parts = calendar.dateComponents([.year, .month], from: now)
        let monthTasks = homeWidgetMonthTasks(from: weeks).mapValues { tasks in
            tasks.map {
                HomeWidgetMonthTask(id: $0.id, title: $0.title, status: $0.status, priority: $0.priority)
            }
        }
        return HomeWidgetSnapshot(
            updatedAt: now,
            signedIn: true,
            weekStartsOn: weekStartsOn,
            involvement: involvement,
            year: parts.year ?? 2026,
            month: parts.month ?? 1,
            monthTasksByDay: monthTasks,
            today: today.tasks.map { todoRow($0, includeDate: false, calendar: calendar) },
            todayOverflow: today.overflow,
            future: homeWidgetPrefix(future, limit: 3).map { todoRow($0, includeDate: true, calendar: calendar) },
            overdue: homeWidgetPrefix(overdue, limit: 3).map { todoRow($0, includeDate: true, calendar: calendar) },
            lastError: nil
        )
    }

    static func todoRow(_ task: ScheduleTask, includeDate: Bool, calendar: Calendar = .current) -> HomeWidgetTodo {
        HomeWidgetTodo(
            id: task.id,
            title: task.title,
            status: task.status,
            version: task.version,
            workspaceId: task.workspaceId,
            projectId: task.projectId,
            timeLabel: homeWidgetTimeLabel(
                startAt: task.startAt,
                endAt: task.endAt,
                includeDate: includeDate,
                calendar: calendar
            ),
            completedAt: task.completedAt
        )
    }
}
