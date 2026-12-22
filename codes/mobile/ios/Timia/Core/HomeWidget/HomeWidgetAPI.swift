import Foundation

enum HomeWidgetAPI {
    static func refreshSnapshot(now: Date = Date()) async -> HomeWidgetSnapshot {
        let previous = HomeWidgetSnapshotStore.load()
        guard let baseURL = HomeWidgetSnapshotStore.apiBaseURL() else {
            return previous ?? .signedOutPlaceholder
        }
        do {
            let token = try await SharedMobileSession.refreshIfNeeded(baseURL: baseURL, now: now)
            let snapshot = try await fetchSnapshot(
                baseURL: baseURL,
                token: token,
                previous: previous,
                now: now
            )
            HomeWidgetSnapshotStore.save(snapshot)
            return snapshot
        } catch APIError.unauthorized {
            if let previous, previous.signedIn {
                return previous
            }
            return .signedOutPlaceholder
        } catch {
            if var previous, previous.signedIn {
                previous.lastError = "暂时无法更新"
                HomeWidgetSnapshotStore.save(previous)
                return previous
            }
            var signedOut = HomeWidgetSnapshot.signedOutPlaceholder
            signedOut.lastError = "暂时无法更新"
            return signedOut
        }
    }

    static func toggle(taskID: String) async {
        var snapshot = HomeWidgetSnapshotStore.load() ?? .signedOutPlaceholder
        guard let task = find(taskID, in: snapshot) else {
            snapshot = await refreshSnapshot()
            guard find(taskID, in: snapshot) != nil else { return }
            await toggle(taskID: taskID)
            return
        }
        let original = task
        let next = nextHomeWidgetTodoStatus(task.status)
        let completedAt = next == "done" ? ISO8601DateFormatter().string(from: Date()) : nil
        apply(taskID: taskID, status: next, completedAt: completedAt, version: task.version, to: &snapshot)
        HomeWidgetSnapshotStore.save(snapshot)

        guard let baseURL = HomeWidgetSnapshotStore.apiBaseURL() else {
            restore(original, in: &snapshot)
            snapshot.lastError = "未能更新"
            HomeWidgetSnapshotStore.save(snapshot)
            return
        }
        do {
            let token = try await SharedMobileSession.refreshIfNeeded(baseURL: baseURL)
            let response: ItemResponse = try await request(
                baseURL: baseURL,
                token: token,
                path: "/workspaces/\(task.workspaceId)/projects/\(task.projectId)/items/\(task.id)",
                method: "PATCH",
                body: TodoTaskStatusUpdatePayload(
                    version: task.version,
                    status: next,
                    completedAt: completedAt
                )
            )
            apply(
                taskID: taskID,
                status: response.status,
                completedAt: response.completedAt,
                version: response.version,
                to: &snapshot
            )
            snapshot.lastError = nil
            HomeWidgetSnapshotStore.save(snapshot)
        } catch APIError.server(_, let message) where message == "version_conflict" || message.contains("已被他人更新") {
            _ = await refreshSnapshot()
        } catch {
            restore(original, in: &snapshot)
            snapshot.lastError = "未能更新"
            HomeWidgetSnapshotStore.save(snapshot)
        }
    }

    private static func fetchSnapshot(
        baseURL: URL,
        token: String,
        previous: HomeWidgetSnapshot?,
        now: Date
    ) async throws -> HomeWidgetSnapshot {
        let calendar = Calendar.current
        let dayKey = calendarDayKey(now, calendar: calendar)
        let involvement = previous?.involvement ?? "any"
        let timezone = TimeZone.current.identifier
        let weekStartsOn = previous?.weekStartsOn ?? 1

        async let month: ScheduleCalendar = request(
            baseURL: baseURL,
            token: token,
            path: "/views/schedule/calendar",
            query: [
                URLQueryItem(name: "scope", value: "me"),
                URLQueryItem(name: "view", value: "month"),
                URLQueryItem(name: "anchor", value: dayKey),
                URLQueryItem(name: "timezone", value: timezone),
            ]
        )
        async let swimlane: ScheduleColumns = request(
            baseURL: baseURL,
            token: token,
            path: "/views/schedule/swimlane",
            query: [
                URLQueryItem(name: "scope", value: "me"),
                URLQueryItem(name: "anchor", value: dayKey),
                URLQueryItem(name: "timezone", value: timezone),
                URLQueryItem(name: "involvement", value: involvement),
                URLQueryItem(name: "completed_limit", value: "20"),
            ]
        )
        async let future: ScheduleOverdue = request(
            baseURL: baseURL,
            token: token,
            path: "/views/schedule/future",
            query: bucketQuery(involvement: involvement, timezone: timezone)
        )
        async let overdue: ScheduleOverdue = request(
            baseURL: baseURL,
            token: token,
            path: "/views/schedule/overdue",
            query: bucketQuery(involvement: involvement, timezone: timezone)
        )
        async let undated: ScheduleUndated = request(
            baseURL: baseURL,
            token: token,
            path: "/views/schedule/undated",
            query: [
                URLQueryItem(name: "scope", value: "me"),
                URLQueryItem(name: "involvement", value: involvement),
            ]
        )
        let swimlaneColumns = try await swimlane
        let columns = try await todayColumns(
            baseURL: baseURL,
            token: token,
            dayKey: dayKey,
            timezone: timezone,
            involvement: involvement,
            initial: swimlaneColumns
        )
        let futurePage = try await future
        let overduePage = try await overdue
        return HomeWidgetSnapshotBuilder.make(
            columns: columns,
            future: futurePage.items,
            overdue: overduePage.items,
            weeks: try await month.weeks ?? [],
            weekStartsOn: weekStartsOn,
            involvement: involvement,
            totals: swimlaneColumns.totals,
            undated: try await undated.items,
            futureTotal: futurePage.total,
            overdueTotal: overduePage.total,
            now: now,
            calendar: calendar
        )
    }

    /// `completed_limit` cannot exceed 20, so today's done column is paged with `status=done`.
    private static func todayColumns(
        baseURL: URL,
        token: String,
        dayKey: String,
        timezone: String,
        involvement: String,
        initial: ScheduleColumns
    ) async throws -> [String: [ScheduleTask]] {
        var columns = initial.columns
        var done = columns["done"] ?? []
        let activeCount = (columns["todo"]?.count ?? 0) + (columns["doing"]?.count ?? 0)
        let doneTotal = initial.totals["done"] ?? done.count
        var offset = done.count
        var hasMore = initial.hasMore["done"] == true
        while hasMore, homeWidgetNeedsMoreDone(
            activeCount: activeCount,
            fetchedDone: done.count,
            doneTotal: doneTotal
        ) {
            let page: ScheduleColumns = try await request(
                baseURL: baseURL,
                token: token,
                path: "/views/schedule/swimlane",
                query: [
                    URLQueryItem(name: "scope", value: "me"),
                    URLQueryItem(name: "anchor", value: dayKey),
                    URLQueryItem(name: "timezone", value: timezone),
                    URLQueryItem(name: "involvement", value: involvement),
                    URLQueryItem(name: "status", value: "done"),
                    URLQueryItem(name: "limit", value: "20"),
                    URLQueryItem(name: "offset", value: String(offset)),
                ]
            )
            let next = page.columns["done"] ?? []
            if next.isEmpty { break }
            let existing = Set(done.map(\.id))
            done.append(contentsOf: next.filter { !existing.contains($0.id) })
            offset += next.count
            hasMore = page.hasMore["done"] == true
        }
        columns["done"] = done
        return columns
    }

    private static func bucketQuery(involvement: String, timezone: String) -> [URLQueryItem] {
        [
            URLQueryItem(name: "scope", value: "me"),
            URLQueryItem(name: "timezone", value: timezone),
            URLQueryItem(name: "involvement", value: involvement),
            URLQueryItem(name: "limit", value: "20"),
            URLQueryItem(name: "offset", value: "0"),
        ]
    }

    private static func find(_ id: String, in snapshot: HomeWidgetSnapshot) -> HomeWidgetTodo? {
        (snapshot.today + snapshot.future + snapshot.overdue + snapshot.undatedTasks).first { $0.id == id }
    }

    private static func apply(
        taskID: String,
        status: String,
        completedAt: String?,
        version: Int,
        to snapshot: inout HomeWidgetSnapshot
    ) {
        func update(_ rows: inout [HomeWidgetTodo]) {
            guard let index = rows.firstIndex(where: { $0.id == taskID }) else { return }
            rows[index].status = status
            rows[index].completedAt = completedAt
            rows[index].version = version
        }
        update(&snapshot.today)
        update(&snapshot.future)
        update(&snapshot.overdue)
        var undated = snapshot.undatedTasks
        update(&undated)
        snapshot.undated = undated
        for key in snapshot.monthTasksByDay.keys {
            guard var tasks = snapshot.monthTasksByDay[key],
                  let index = tasks.firstIndex(where: { $0.id == taskID }) else { continue }
            tasks[index].status = status
            snapshot.monthTasksByDay[key] = tasks
        }
    }

    private static func restore(_ task: HomeWidgetTodo, in snapshot: inout HomeWidgetSnapshot) {
        apply(
            taskID: task.id,
            status: task.status,
            completedAt: task.completedAt,
            version: task.version,
            to: &snapshot
        )
    }

    private static func request<Response: Decodable>(
        baseURL: URL,
        token: String,
        path: String,
        method: String = "GET",
        query: [URLQueryItem] = [],
        body: (any Encodable)? = nil
    ) async throws -> Response {
        guard var components = URLComponents(url: baseURL.appending(path: path), resolvingAgainstBaseURL: false) else {
            throw APIError.invalidConfiguration
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw APIError.invalidConfiguration }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            let encoder = JSONEncoder()
            encoder.keyEncodingStrategy = .convertToSnakeCase
            request.httpBody = try encoder.encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, raw) = try await URLSession.shared.data(for: request)
        guard let http = raw as? HTTPURLResponse else { throw APIError.invalidResponse }
        if http.statusCode == 401 { throw APIError.unauthorized }
        guard (200..<300).contains(http.statusCode) else {
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let envelope = try? decoder.decode(HomeWidgetErrorEnvelope.self, from: data)
            throw APIError.server(status: http.statusCode, message: envelope?.detail ?? "request_failed")
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Response.self, from: data)
    }
}

private struct HomeWidgetErrorEnvelope: Decodable {
    let detail: String?
}
