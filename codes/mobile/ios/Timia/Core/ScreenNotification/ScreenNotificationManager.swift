import ActivityKit
import BackgroundTasks
import Foundation
import os
import UIKit

/// Starts, updates, and ends the Timia lock-screen Live Activity.
@MainActor
final class ScreenNotificationManager: ObservableObject {
    static let shared = ScreenNotificationManager()

    /// Periodic poll while the activity is allowed (fallback when no mutation hook fires).
    static let periodicRefreshInterval: Duration = .seconds(20)
    /// Coalesce bursty schedule edits into one ActivityKit update.
    static let mutationDebounceInterval: Duration = .milliseconds(350)
    /// Cold background launch waits this long for session restore to attach an API client.
    static let apiWaitSeconds: TimeInterval = 8

    @Published private(set) var isActivityActive = false
    @Published private(set) var lastError: String?

    private var activity: Activity<TimiaScreenActivityAttributes>?
    private var refreshTask: Task<Void, Never>?
    private var debouncedRefreshTask: Task<Void, Never>?
    private var midnightTask: Task<Void, Never>?
    private var lastSuccessfulRefreshAt: Date?
    private var lastCheckedDayKey: String?
    private var api: APIClient?
    private var dayChangeObservers: [NSObjectProtocol] = []
    private var dayChangeTasks: [Task<Void, Never>] = []
    /// Drops stale fetch results when a newer refresh started later.
    private var refreshGeneration = 0
    /// Invalidates in-flight day-change / midnight work after monitoring stops.
    private var monitoringEpoch = 0
    /// Background wakes cannot start a new Live Activity; retry on the next active scene.
    private var pendingForegroundStart = false
    /// False after sign-out / preference off so late Health or BG wakes cannot rebind.
    private var acceptingUpdates = true

    var canScheduleBackgroundRefresh: Bool {
        // A wake may miss the API attach window; still keep the next midnight request.
        acceptingUpdates && preference == .allowed && Self.hasStoredSession()
    }

    private static func hasStoredSession() -> Bool {
        let keychain = KeychainStore()
        let refresh = keychain.readString(KeychainStore.Account.refreshToken) != nil
        let session = keychain.readString(KeychainStore.Account.sessionID) != nil
        let legacy = keychain.readString(KeychainStore.Account.legacyAccessToken) != nil
        return (refresh && session) || legacy
    }

    private init() {
        activity = Activity<TimiaScreenActivityAttributes>.activities.first
        isActivityActive = activity != nil
    }

    var preference: ScreenNotificationPreference {
        get { ScreenNotificationPreference.current }
        set {
            ScreenNotificationPreference.current = newValue
            objectWillChange.send()
        }
    }

    func bind(api: APIClient) {
        self.api = api
    }

    /// Call when a signed-in scene appears so later refreshes are accepted again.
    func beginSession(api: APIClient) {
        acceptingUpdates = true
        bind(api: api)
    }

    func applyPreference(_ value: ScreenNotificationPreference, api: APIClient?) async {
        preference = value
        switch value {
        case .allowed:
            guard let api else { return }
            acceptingUpdates = true
            bind(api: api)
            await startOrUpdate(api: api)
            guard acceptingUpdates, preference == .allowed else { return }
            startPeriodicRefresh(api: api)
            startDayChangeMonitoring(api: api)
        case .denied, .unset:
            acceptingUpdates = false
            invalidateInFlightWork()
            stopMonitoring()
            self.api = nil
            pendingForegroundStart = false
            await endActivity()
        }
    }

    func startIfAllowed(api: APIClient) async {
        guard acceptingUpdates, preference == .allowed else { return }
        bind(api: api)
        await startOrUpdate(api: api)
        guard acceptingUpdates, preference == .allowed else { return }
        startPeriodicRefresh(api: api)
        startDayChangeMonitoring(api: api)
    }

    func refresh(api: APIClient) async {
        guard acceptingUpdates, preference == .allowed else { return }
        bind(api: api)
        await startOrUpdate(api: api)
    }

    /// Call after create / edit / status / reschedule so the lock screen tracks app changes promptly.
    func scheduleDidChange(api: APIClient) {
        guard acceptingUpdates, preference == .allowed else { return }
        bind(api: api)
        startPeriodicRefresh(api: api)
        startDayChangeMonitoring(api: api)
        debouncedRefreshTask?.cancel()
        debouncedRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: Self.mutationDebounceInterval)
            guard !Task.isCancelled else { return }
            await self?.startOrUpdate(api: api)
        }
    }

    /// Refresh when returning to the foreground (skips if we just refreshed on the same day).
    func refreshIfStale(api: APIClient, olderThan interval: TimeInterval = 5) async {
        guard acceptingUpdates, preference == .allowed else { return }
        bind(api: api)
        startPeriodicRefresh(api: api)
        startDayChangeMonitoring(api: api)
        guard acceptingUpdates else { return }
        if pendingForegroundStart
            || ScreenNotificationDaySchedule.dayRolledOver(previousDayKey: lastCheckedDayKey) {
            await startOrUpdate(api: api)
            return
        }
        if let lastSuccessfulRefreshAt,
           Date().timeIntervalSince(lastSuccessfulRefreshAt) < interval {
            return
        }
        await startOrUpdate(api: api)
    }

    /// Best-effort wake after midnight: wait for the API client, then rebuild today's card.
    func refreshFromBackgroundWake() async {
        guard acceptingUpdates, preference == .allowed else { return }
        let epoch = monitoringEpoch
        let deadline = Date().addingTimeInterval(Self.apiWaitSeconds)
        while api == nil && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(200))
        }
        guard epoch == monitoringEpoch, preference == .allowed, let api else { return }
        await startOrUpdate(api: api)
        guard epoch == monitoringEpoch, preference == .allowed, self.api != nil else { return }
        startDayChangeMonitoring(api: api)
    }

    func endActivity() async {
        reattachActivityIfNeeded()
        guard let current = activity else {
            isActivityActive = false
            return
        }
        let finalState = current.content.state
        activity = nil
        isActivityActive = false
        await Self.end(LiveActivityRef(activity: current), state: finalState)
    }

    /// Sign-out / preference off: stop timers and dismiss the Live Activity.
    func stopAndEnd() async {
        acceptingUpdates = false
        invalidateInFlightWork()
        stopMonitoring()
        self.api = nil
        pendingForegroundStart = false
        lastCheckedDayKey = nil
        lastSuccessfulRefreshAt = nil
        await endActivity()
    }

    private func startPeriodicRefresh(api: APIClient) {
        guard acceptingUpdates, preference == .allowed else { return }
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.periodicRefreshInterval)
                guard !Task.isCancelled else { break }
                guard let self, self.acceptingUpdates, self.preference == .allowed, self.api != nil else { break }
                await self.startOrUpdate(api: api)
            }
        }
    }

    private func startDayChangeMonitoring(api: APIClient) {
        guard acceptingUpdates, preference == .allowed else { return }
        bind(api: api)
        observeDayChangesIfNeeded()
        if midnightTask == nil {
            startMidnightWatch(api: api)
        }
        ScreenNotificationBackgroundRefresh.scheduleNextMidnight()
    }

    private func startMidnightWatch(api: APIClient) {
        midnightTask?.cancel()
        midnightTask = Task { [weak self] in
            while !Task.isCancelled {
                let delay = ScreenNotificationDaySchedule.intervalUntilNextCheck()
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { break }
                guard let self, self.preference == .allowed, self.api != nil else { break }
                await self.startOrUpdate(api: api)
                guard !Task.isCancelled, self.preference == .allowed, self.api != nil else { break }
                ScreenNotificationBackgroundRefresh.scheduleNextMidnight()
            }
        }
    }

    private func observeDayChangesIfNeeded() {
        guard dayChangeObservers.isEmpty else { return }
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            .NSCalendarDayChanged,
            UIApplication.significantTimeChangeNotification,
        ]
        for name in names {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    let epoch = self.monitoringEpoch
                    let work = Task { @MainActor in
                        guard epoch == self.monitoringEpoch,
                              self.preference == .allowed,
                              let api = self.api else { return }
                        await self.startOrUpdate(api: api)
                        guard epoch == self.monitoringEpoch,
                              self.preference == .allowed,
                              self.api != nil else { return }
                        self.startMidnightWatch(api: api)
                        ScreenNotificationBackgroundRefresh.scheduleNextMidnight()
                    }
                    self.dayChangeTasks.append(work)
                    await work.value
                }
            }
            dayChangeObservers.append(observer)
        }
    }

    private func invalidateInFlightWork() {
        refreshGeneration += 1
        monitoringEpoch += 1
    }

    private func stopMonitoring() {
        refreshTask?.cancel()
        refreshTask = nil
        debouncedRefreshTask?.cancel()
        debouncedRefreshTask = nil
        midnightTask?.cancel()
        midnightTask = nil
        for task in dayChangeTasks {
            task.cancel()
        }
        dayChangeTasks.removeAll()
        let center = NotificationCenter.default
        for observer in dayChangeObservers {
            center.removeObserver(observer)
        }
        dayChangeObservers.removeAll()
        ScreenNotificationBackgroundRefresh.cancel()
    }

    private func startOrUpdate(api: APIClient) async {
        guard acceptingUpdates, preference == .allowed else { return }
        refreshGeneration += 1
        let generation = refreshGeneration

        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            lastError = "系统未开启实时活动，请在设置中允许 Timia 使用实时活动。"
            return
        }

        reattachActivityIfNeeded()

        let state: TimiaScreenActivityAttributes.ContentState
        do {
            state = try await buildContentState(api: api)
            guard generation == refreshGeneration, acceptingUpdates, preference == .allowed, self.api != nil else { return }
            lastError = nil
            lastSuccessfulRefreshAt = Date()
            lastCheckedDayKey = ScreenNotificationContentBuilder.dayKey(Date())
        } catch {
            guard generation == refreshGeneration, acceptingUpdates, preference == .allowed, self.api != nil else { return }
            // A failed fetch is not "today has no tasks". Keep a card that already
            // shows pending work, but drop a health-only or empty activity.
            lastError = error.localizedDescription
            if let current = activity, !current.content.state.hasDisplayableTasks {
                await endActivity()
            }
            return
        }

        guard generation == refreshGeneration, acceptingUpdates, preference == .allowed, self.api != nil else { return }

        if ScreenNotificationContentBuilder.refreshAction(for: state) == .endImmediately {
            pendingForegroundStart = false
            await endActivity()
            return
        }

        if let current = activity {
            await Self.update(LiveActivityRef(activity: current), state: state)
            isActivityActive = true
            pendingForegroundStart = false
            return
        }

        guard generation == refreshGeneration, acceptingUpdates, preference == .allowed, self.api != nil else { return }

        let isAppActive = UIApplication.shared.applicationState == .active
        if ScreenNotificationDaySchedule.shouldDeferNewActivityStart(
            hasExistingActivity: false,
            isAppActive: isAppActive
        ) {
            // ActivityKit rejects Activity.request while the app is backgrounded.
            pendingForegroundStart = true
            return
        }

        let attributes = TimiaScreenActivityAttributes(title: "Timia")
        do {
            let activity = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: Date().addingTimeInterval(15 * 60)),
                pushType: nil
            )
            self.activity = activity
            isActivityActive = true
            pendingForegroundStart = false
        } catch {
            lastError = error.localizedDescription
            isActivityActive = false
            pendingForegroundStart = true
        }
    }

    /// Recover a live handle after the system ended or dismissed the previous activity.
    private func reattachActivityIfNeeded() {
        if let current = activity {
            switch current.activityState {
            case .ended, .dismissed:
                activity = nil
                isActivityActive = false
            default:
                break
            }
        }
        if activity == nil {
            activity = Activity<TimiaScreenActivityAttributes>.activities.first { candidate in
                candidate.activityState == .active || candidate.activityState == .stale
            }
            isActivityActive = activity != nil
        }
    }

    private func buildContentState(api: APIClient) async throws -> TimiaScreenActivityAttributes.ContentState {
        async let dayTodos = fetchTodayTodos(api: api)
        async let overdueTodos = fetchOverdueTodos(api: api)
        return ScreenNotificationContentBuilder.makeContentState(
            todos: try await dayTodos,
            overdue: try await overdueTodos
        )
    }

    private func fetchTodayTodos(api: APIClient) async throws -> [ScheduleTask] {
        let calendar = try await api.request(
            "/views/schedule/calendar",
            query: scheduleQuery(extra: [
                URLQueryItem(name: "view", value: "day"),
                URLQueryItem(name: "anchor", value: ScreenNotificationContentBuilder.dayKey(Date())),
            ]),
            response: ScheduleCalendar.self
        )
        return calendar.day?.items ?? []
    }

    private func fetchOverdueTodos(api: APIClient) async throws -> [ScheduleTask] {
        let overdue = try await api.request(
            "/views/schedule/overdue",
            query: scheduleQuery(extra: [
                URLQueryItem(name: "limit", value: "10"),
                URLQueryItem(name: "offset", value: "0"),
            ]),
            response: ScheduleOverdue.self
        )
        return overdue.items
    }

    private func scheduleQuery(extra: [URLQueryItem] = []) -> [URLQueryItem] {
        [
            URLQueryItem(name: "scope", value: "me"),
            URLQueryItem(name: "timezone", value: TimeZone.current.identifier),
        ] + extra
    }

    /// Activity is not Sendable; this box lets MainActor hand the handle to
    /// ActivityKit's nonisolated update/end without a region isolation error.
    private struct LiveActivityRef: @unchecked Sendable {
        let activity: Activity<TimiaScreenActivityAttributes>
    }

    nonisolated private static func update(
        _ ref: LiveActivityRef,
        state: TimiaScreenActivityAttributes.ContentState
    ) async {
        await ref.activity.update(
            ActivityContent(state: state, staleDate: Date().addingTimeInterval(15 * 60))
        )
    }

    nonisolated private static func end(
        _ ref: LiveActivityRef,
        state: TimiaScreenActivityAttributes.ContentState
    ) async {
        await ref.activity.end(
            ActivityContent(state: state, staleDate: nil),
            dismissalPolicy: .immediate
        )
    }
}

/// Best-effort wake shortly after local midnight. An existing Live Activity can
/// be updated in the background; a new one starts on the next active scene.
/// Identifier must match `BGTaskSchedulerPermittedIdentifiers` in Info.plist.
enum ScreenNotificationBackgroundRefresh {
    static let identifier = "online.timia.ios.screen-notification-midnight"

    private static let log = Logger(subsystem: "online.timia.ios", category: "ScreenNotificationRefresh")
    private static let didRegister = OSAllocatedUnfairLock(initialState: false)

    /// Call from `didFinishLaunching` before the method returns.
    static func register() {
        let already = didRegister.withLock { registered -> Bool in
            if registered { return true }
            registered = true
            return false
        }
        guard !already else { return }

        let registered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: identifier,
            using: nil
        ) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handle(refresh)
        }
        if registered {
            log.info("Registered BGAppRefresh \(identifier, privacy: .public)")
        } else {
            log.error("BGAppRefresh registration failed for \(identifier, privacy: .public)")
        }
    }

    static func scheduleNextMidnight(now: Date = Date(), calendar: Calendar = .current) {
        guard ScreenNotificationPreference.current == .allowed else { return }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = ScreenNotificationDaySchedule.nextMidnight(after: now, calendar: calendar)
        do {
            try BGTaskScheduler.shared.submit(request)
            log.info("Scheduled midnight Live Activity check")
        } catch {
            log.error("Midnight BGAppRefresh submit failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    static func cancel() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
    }

    private static func handle(_ task: BGAppRefreshTask) {
        let gate = ScreenNotificationRefreshGate()
        let box = ScreenNotificationRefreshTaskBox(task)
        task.expirationHandler = {
            gate.expire()
        }
        Task { @MainActor in
            await ScreenNotificationManager.shared.refreshFromBackgroundWake()
            box.task.setTaskCompleted(success: !gate.isExpired)
            if ScreenNotificationManager.shared.canScheduleBackgroundRefresh {
                scheduleNextMidnight()
            }
        }
    }
}

private final class ScreenNotificationRefreshTaskBox: @unchecked Sendable {
    let task: BGAppRefreshTask
    init(_ task: BGAppRefreshTask) { self.task = task }
}

private final class ScreenNotificationRefreshGate: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: false)

    var isExpired: Bool { lock.withLock { $0 } }

    func expire() {
        lock.withLock { $0 = true }
    }
}
