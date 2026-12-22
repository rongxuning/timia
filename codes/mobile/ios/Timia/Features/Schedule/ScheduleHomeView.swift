import SwiftUI
import UIKit
import WidgetKit

struct SchedulePriorityStyle {
    let background: Color
    let foreground: Color
    let accent: Color

    init(task: ScheduleTask, colorScheme: ColorScheme) {
        self.init(
            priority: task.priority,
            colorScheme: colorScheme,
            isCompleted: isCalendarTaskCompleted(task.status)
        )
    }

    init(priority: String?, colorScheme: ColorScheme, isCompleted: Bool = false) {
        let palette = SchedulePriorityAccent.palette(
            for: priority,
            isDark: colorScheme == .dark,
            isCompleted: isCompleted
        )
        background = Color(hex: palette.background)
        foreground = Color(hex: palette.foreground)
        accent = Color(hex: palette.accent)
    }
}

/// Shared sizes for the schedule idle dock (mode cluster, create, mic, range picker).
enum ScheduleDockMetrics {
    /// Square control shared by the mode, add, and voice icons. 36pt is +20% from 30pt.
    static let controlDiameter: CGFloat = 36
    /// Dock tool glyph. Tracks the control (+20% from a 17pt body mark in the old 30pt frame).
    static var toolIconFont: Font {
        .system(size: controlDiameter * CGFloat(17) / 30, weight: .semibold)
    }
    static let clusterPadding: CGFloat = 4
    static let barTopPadding: CGFloat = 10
    /// Side inset. Wider than the page margin so the mode cluster and the
    /// create/mic pair sit closer to the middle of the bar.
    static let barHorizontalPadding: CGFloat = 40
    /// Bottom padding when the dock is not drawing over a home indicator.
    static let compactBarBottomPadding: CGFloat = 10
    /// Distance kept between the tools and the physical bottom edge once the
    /// dock extends into the home-indicator inset. Replaces the tall empty
    /// band (system inset + padding) under the tools.
    static let barBottomClearance: CGFloat = 24
    /// Gap between the floating day/week/month/year picker and the mode cluster.
    static let rangePickerGap: CGFloat = 10

    static var rangePickerOffsetY: CGFloat {
        -(controlDiameter + clusterPadding * 2 + rangePickerGap)
    }

    /// Padding from the physical bottom. The dock ignores the container safe
    /// area, so this value is not added on top of the system inset.
    static func barBottomPadding(safeAreaBottom: CGFloat) -> CGFloat {
        guard safeAreaBottom > compactBarBottomPadding else {
            return compactBarBottomPadding
        }
        return min(barBottomClearance, safeAreaBottom)
    }

    /// Height of the idle floating dock, from the physical bottom through the
    /// capsules. Scroll views use it as a fixed content inset — not a measured
    /// `safeAreaInset` — so the last row can rest above the capsules while
    /// calendar content still draws through the gap between them.
    static func idleContentClearance(safeAreaBottom: CGFloat) -> CGFloat {
        barTopPadding
            + controlDiameter
            + clusterPadding * 2
            + barBottomPadding(safeAreaBottom: safeAreaBottom)
    }
}

/// Dark frosted capsule shared by the idle dock modules and the range picker.
private struct ScheduleFloatingCapsule: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay {
                        Capsule().fill(
                            colorScheme == .dark
                                ? Color.black.opacity(0.42)
                                : Color.white.opacity(0.22)
                        )
                    }
                    .overlay {
                        Capsule().strokeBorder(
                            colorScheme == .dark
                                ? Color.white.opacity(0.16)
                                : Color.black.opacity(0.08),
                            lineWidth: 0.6
                        )
                    }
                    .shadow(color: TimiaTheme.shadow, radius: 14, y: 6)
            }
    }
}

private extension View {
    func scheduleDockCapsule() -> some View {
        modifier(ScheduleFloatingCapsule())
    }
}

@MainActor
private enum WindowSafeArea {
    /// Nil when no key window is available yet.
    static var bottom: CGFloat? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.keyWindow?.safeAreaInsets.bottom
    }
}

struct ScheduleHomeView: View {
    private enum ContentMode: String, CaseIterable {
        case todo
        case calendar
        case map
        case stickyNote
    }

    private enum CalendarRange: String, CaseIterable {
        case day = "日"
        case week = "周"
        case month = "月"
        case year = "年"

        var apiValue: String {
            switch self {
            case .day: "day"
            case .week: "week"
            case .month: "month"
            case .year: "year"
            }
        }
    }

    let user: CurrentUser
    let onOpenWorkspaces: () -> Void
    let onOpenAccount: () -> Void

    @EnvironmentObject private var session: AppSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var contentMode: ContentMode = .todo
    @State private var range: CalendarRange = .day
    @State private var selectedDate = Date()
    @State private var dateStripStart = weekDaysContaining(Date()).first ?? Date()
    /// Remounts the month grid when Today is outside its generated window.
    @State private var monthFocusToken = 0
    @State private var suppressMonthAnchorEcho = false
    @State private var stickyDraft = StickyNoteDraftStore()
    @State private var isStickyNoteEditorPresented = false
    @State private var calendarData: ScheduleCalendar?
    @State private var calendarCache: [String: ScheduleCalendar] = [:]
    @State private var loadingCalendarKeys: Set<String> = []
    @State private var todoColumns: [String: [ScheduleTask]] = [:]
    @State private var todoTotals: [String: Int] = [:]
    @State private var todoHasMore: [String: Bool] = [:]
    @State private var loadingTodoStatuses: Set<String> = []
    @State private var overdueTasks: [ScheduleTask] = []
    @State private var overdueHasMore = false
    @State private var overdueTotal = 0
    @State private var futureTasks: [ScheduleTask] = []
    @State private var futureHasMore = false
    @State private var futureTotal = 0
    @State private var undatedTasks: [ScheduleTask] = []
    /// First page last loaded for the widget merge. Later pages are tracked separately
    /// so a reload of the first page does not treat still-valid later rows as removed.
    @State private var homeWidgetFutureHeadIDs: Set<String> = []
    @State private var homeWidgetOverdueHeadIDs: Set<String> = []
    @State private var homeWidgetLoadedFutureIDs: Set<String> = []
    @State private var homeWidgetLoadedOverdueIDs: Set<String> = []
    @State private var homeWidgetDroppedFutureIDs: Set<String> = []
    @State private var homeWidgetDroppedOverdueIDs: Set<String> = []
    @State private var homeWidgetBucketFilter = ""
    @AppStorage("schedule.todoPeopleFilter") private var todoPeopleFilterRaw = TodoPeopleFilter.all.rawValue
    @State private var updatingTodoTaskIds: Set<String> = []
    @State private var updatingCalendarTaskIds: Set<String> = []
    @State private var isLoading = false
    @State private var errorTip: String?
    @State private var selectedTask: ScheduleTask?
    @State private var notificationUnread = 0
    @State private var showNotifications = false
    @State private var createSelection: ScheduleCreateSelection?
    @State private var isParsing = false
    @State private var voiceParsedTask: VoiceParsedTask?
    @State private var isRangePickerExpanded = false
    @AppStorage("schedule.idleCollapseEnabled") private var idleCollapseEnabled = true
    @StateObject private var mapPlaceTitle = ScheduleMapPlaceTitle()
    @StateObject private var voiceDock = VoiceDockModel()
    @State private var mapRefreshNonce = 0
    /// Face ID phones reserve ~34pt. Used until the key window reports a real inset.
    @State private var bottomSafeInset: CGFloat = 34
    @State private var todoDragDelete: TodoDragDeleteSession?
    @State private var scheduleRootSize: CGSize = .zero

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                header

                if contentMode == .todo {
                    todoDateStrip
                }

                Group {
                    if contentMode == .stickyNote {
                        StickyNoteView(
                            session: session,
                            draft: stickyDraft,
                            isEditorPresented: $isStickyNoteEditorPresented,
                            onTaskCreated: { _ in
                                ScreenNotificationManager.shared.scheduleDidChange(api: session.api)
                                Task { await loadVisibleContent(force: true) }
                            }
                        )
                        .onChange(of: stickyDraft.voiceInputCompleted) { _, completed in
                            if completed {
                                isStickyNoteEditorPresented = true
                                stickyDraft.voiceInputCompleted = false
                            }
                        }
                    } else if contentMode == .map {
                        ScheduleMapView(
                            refreshNonce: mapRefreshNonce,
                            onTaskTap: { selectedTask = $0 }
                        )
                    } else if contentMode == .todo {
                        TodoScheduleView(
                            selectedDate: selectedDate,
                            currentUserId: user.id,
                            peopleFilter: todoPeopleFilter,
                            onPeopleFilterChange: { filter in
                                todoPeopleFilterRaw = filter.rawValue
                            },
                            columns: todoColumns,
                            totals: todoTotals,
                            hasMore: todoHasMore,
                            overdueTasks: overdueTasks,
                            overdueHasMore: overdueHasMore,
                            futureTasks: futureTasks,
                            futureHasMore: futureHasMore,
                            undatedTasks: undatedTasks,
                            loadingStatuses: loadingTodoStatuses,
                            onLoadMore: { status in
                                Task { await loadMoreTodo(status) }
                            },
                            onLoadMoreOverdue: {
                                Task { await loadMoreOverdue() }
                            },
                            onLoadMoreFuture: {
                                Task { await loadMoreFuture() }
                            },
                            onSelectDate: selectDate,
                            updatingTaskIds: updatingTodoTaskIds,
                            liftEnabled: !voiceDock.isActive,
                            liftedTaskId: todoDragDelete?.task.id,
                            onLiftBegan: beginTodoDragDelete,
                            onLiftMoved: moveTodoDragDelete,
                            onLiftEnded: endTodoDragDelete,
                            onLiftCancelled: cancelTodoDragDelete,
                            onToggleCompletion: { task in
                                let nextStatus = task.status == "todo" || task.status == "doing" ? "done" : "todo"
                                Task { await updateTodoTaskStatus(task, status: nextStatus) }
                            },
                            onStatusChange: { task, status in
                                Task { await updateTodoTaskStatus(task, status: status) }
                            },
                            onPriorityChange: { task, priority in
                                Task { await updateTodoTaskPriority(task, priority: priority) }
                            },
                            onTaskTap: { selectedTask = $0 }
                        )
                    } else {
                        calendarContent
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Fixed clearance, not a measured safeAreaInset. Inset plus the
                // range-picker / voice overlays can leave the bar mid-screen.
                .safeAreaPadding(
                    .bottom,
                    ScheduleDockMetrics.idleContentClearance(safeAreaBottom: bottomSafeInset)
                )
                .contentShape(Rectangle())
                // Capsules float over the page. The full-width material used to
                // mask this band; the gap between modules stays empty so the
                // calendar can show through.
                .overlay(alignment: .bottom) {
                    bottomControls
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            if let errorTip {
                Text(errorTip)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(.black.opacity(0.78), in: Capsule())
                    .padding(.horizontal, 28)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .zIndex(10)
            }
        }
        // Overlay modifier (not a ZStack child) so the drag scrim cannot expand layout.
        .overlay {
            if let todoDragDelete, scheduleRootSize != .zero {
                TodoDragDeleteOverlay(
                    session: todoDragDelete,
                    colorScheme: colorScheme,
                    containerSize: scheduleRootSize
                )
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .coordinateSpace(name: "scheduleRoot")
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: ScheduleRootSizePreferenceKey.self,
                    value: proxy.size
                )
            }
        }
        .onPreferenceChange(ScheduleRootSizePreferenceKey.self) { scheduleRootSize = $0 }
        // Background stays a modifier so its ignoresSafeArea does not become a
        // ZStack child and stretch the layout on its own.
        .background(TimiaTheme.surface.ignoresSafeArea())
        // The dock itself draws into the home-indicator band so the tools sit
        // lower. safeAreaInset is avoided: that inset plus the range-picker /
        // voice overlays can float the bar mid-screen.
        .ignoresSafeArea(.container, edges: .bottom)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { refreshBottomSafeInset() }
                    .onChange(of: proxy.size) { _, _ in
                        refreshBottomSafeInset()
                    }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { refreshBottomSafeInset() }
        .task { await loadVisibleContent() }
        .onAppear { applyPendingHomeWidgetLink() }
        .onChange(of: session.pendingHomeWidgetLink) { _, _ in
            applyPendingHomeWidgetLink()
        }
        .task { await refreshNotificationUnread() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await refreshNotificationUnread() }
        }
        .navigationDestination(isPresented: $showNotifications) {
            NotificationInboxView(unreadCount: $notificationUnread)
        }
        .onChange(of: user.weekStartsOn) { _, _ in
            TimiaWeekCalendar.adopt(user.weekStartsOn)
            dateStripStart = weekDaysContaining(selectedDate).first ?? selectedDate
        }
        .onChange(of: range) { _, _ in
            calendarData = cachedCalendar(for: selectedDate, range: range)
            Task { await loadCalendar() }
        }
        .onChange(of: todoPeopleFilterRaw) { _, _ in
            homeWidgetFutureHeadIDs = []
            homeWidgetOverdueHeadIDs = []
            homeWidgetLoadedFutureIDs = []
            homeWidgetLoadedOverdueIDs = []
            homeWidgetDroppedFutureIDs = []
            homeWidgetDroppedOverdueIDs = []
            homeWidgetBucketFilter = ""
            guard contentMode == .todo else { return }
            Task { await loadTodo(force: true) }
        }
        .onChange(of: dateStripStart) { _, _ in
            guard contentMode == .todo else { return }
            Task { await loadTodoDateStripMarks() }
        }
        .onChange(of: contentMode) { _, newValue in
            if voiceDock.isActive {
                voiceDock.cancel()
            }
            if newValue != .todo {
                cancelTodoDragDelete()
            }
            if newValue != .stickyNote {
                isStickyNoteEditorPresented = false
            }
            Task {
                switch newValue {
                case .todo:
                    async let todo: Void = loadTodo()
                    async let marks: Void = loadTodoDateStripMarks()
                    _ = await (todo, marks)
                case .calendar:
                    await loadCalendar()
                case .map:
                    mapPlaceTitle.refresh()
                    mapRefreshNonce += 1
                case .stickyNote:
                    break  // StickyNoteView fetches its own data
                }
            }
        }
        .onChange(of: voiceDock.isActive) { _, active in
            if active {
                cancelTodoDragDelete()
            }
        }
        .sheet(item: $selectedTask) { task in
            NavigationStack {
                TaskEditorView(mode: .edit(task), onItemChanged: applyHomeWidgetEditorChange) {
                    Task {
                        if contentMode == .map {
                            mapRefreshNonce += 1
                        }
                        await loadVisibleContent(force: true)
                    }
                }
            }
        }
        .sheet(item: $createSelection) { selection in
            NavigationStack {
                TaskEditorView(
                    mode: selection.hasExactTime ? .createAt(selection.date) : .createOn(selection.date),
                    onItemChanged: applyHomeWidgetEditorChange
                ) {
                    Task { await loadVisibleContent(force: true) }
                }
            }
        }
        .sheet(item: $voiceParsedTask) { task in
            NavigationStack {
                TaskEditorView(
                    mode: .naturalLanguage(task.response, spokenText: task.spokenText),
                    onItemChanged: applyHomeWidgetEditorChange
                ) {
                    voiceParsedTask = nil
                    Task { await loadVisibleContent(force: true) }
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            Group {
            if contentMode == .calendar, range == .month || range == .year {
                    ZStack(alignment: .leading) {
                        Text(headerTitle)
                            .id(headerTitle)
                            .transition(periodHeaderTransition)
                    }
                    .animation(.easeInOut(duration: reduceMotion ? 0.18 : 0.3), value: headerTitle)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("calendar-header-title")
                    .accessibilityValue(headerTitle)
                } else if contentMode == .map {
                    Button {
                        mapPlaceTitle.refresh(force: true)
                    } label: {
                        Text(headerTitle)
                            .contentTransition(.numericText())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("calendar-header-title")
                    .accessibilityValue(headerTitle)
                    .accessibilityHint("轻触重新获取位置")
                } else {
                    Text(headerTitle)
                        .contentTransition(.numericText())
                        .accessibilityIdentifier("calendar-header-title")
                        .accessibilityValue(headerTitle)
                }
            }
            .font(.system(size: 29, weight: .bold, design: .rounded))

            if showsJumpToToday {
                jumpToTodayButton
                    .transition(.opacity.combined(with: .scale(scale: 0.86)))
            }

            Spacer()

            Button {
                onOpenWorkspaces()
            } label: {
                Image(systemName: "square.grid.2x2")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 32, height: 32)
                    .background(TimiaTheme.field, in: Circle())
                    .overlay(Circle().stroke(TimiaTheme.border.opacity(0.5)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开空间页面")

            Button {
                showNotifications = true
            } label: {
                notificationBellLabel
            }
            .buttonStyle(.plain)
            .accessibilityLabel(notificationUnread > 0 ? "通知，\(notificationUnread) 条未读" : "通知")
            .accessibilityIdentifier("schedule-notifications")

            Button {
                onOpenAccount()
            } label: {
                Text(user.initials)
                    .font(.caption.bold())
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(TimiaTheme.primary.gradient, in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.9), lineWidth: 1.5))
                    .shadow(color: TimiaTheme.shadow, radius: 4, y: 2)
            }
            .accessibilityLabel("打开我的页面")
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, 6)
        .background(TimiaTheme.surface)
        .contentShape(Rectangle())
        .animation(
            reduceMotion ? .easeInOut(duration: 0.18) : .snappy(duration: 0.22),
            value: showsJumpToToday
        )
    }

    private var notificationBellLabel: some View {
        Image(systemName: "bell")
            .font(.subheadline.weight(.semibold))
            .frame(width: 32, height: 32)
            .background(TimiaTheme.field, in: Circle())
            .overlay(Circle().stroke(TimiaTheme.border.opacity(0.5)))
            .overlay(alignment: .topTrailing) {
                if notificationUnread > 0 {
                    Text(notificationUnread > 99 ? "99+" : "\(notificationUnread)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(Color.red, in: Capsule())
                        .offset(x: 8, y: -4)
                        .accessibilityHidden(true)
                }
            }
    }

    private func refreshNotificationUnread() async {
        do {
            notificationUnread = try await NotificationAPI(client: session.notificationApi).unreadCount()
        } catch {
            // The inbox page reports load failures. Keep the last badge.
        }
    }

    /// Todo and calendar only. Hidden while the visible period already contains today.
    private var showsJumpToToday: Bool {
        switch contentMode {
        case .todo:
            return !Calendar.current.isDateInToday(selectedDate)
        case .calendar:
            switch range {
            case .day, .week:
                return !Calendar.current.isDateInToday(selectedDate)
            case .month:
                return !Calendar.current.isDate(selectedDate, equalTo: Date(), toGranularity: .month)
            case .year:
                return !Calendar.current.isDate(selectedDate, equalTo: Date(), toGranularity: .year)
            }
        case .map, .stickyNote:
            return false
        }
    }

    private var jumpToTodayButton: some View {
        Button {
            jumpToToday()
        } label: {
            Text("今天")
                .font(.caption.weight(.semibold))
                .minimumScaleFactor(0.75)
                .lineLimit(1)
                .foregroundStyle(.primary)
                .frame(width: 32, height: 32)
                .background(TimiaTheme.field, in: Circle())
                .overlay(Circle().stroke(TimiaTheme.border.opacity(0.5)))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("回到今天")
        .accessibilityIdentifier("schedule-return-to-today")
    }

    private func jumpToToday() {
        let today = Date()
        switch contentMode {
        case .todo:
            selectDate(today)
        case .calendar:
            switch range {
            case .day:
                selectDate(today)
            case .week:
                // Week paging applies `selectedDate` through scrollPosition.
                // Animating that write repeats the same week a second time.
                jumpCalendarWeek(to: today)
            case .month, .year:
                jumpCalendarPeriod(to: today)
            }
        case .map, .stickyNote:
            break
        }
    }

    private func jumpCalendarWeek(to today: Date) {
        let calendar = TimiaWeekCalendar.calendar()
        guard !calendar.isDate(today, inSameDayAs: selectedDate) else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            dateStripStart = dateStripStartForWeek(containing: today, calendar: calendar)
            selectedDate = today
            if let cached = cachedCalendar(for: today, range: .week) {
                calendarData = cached
            }
        }
        Task { await loadCalendar() }
    }

    /// Keep the date write unanimated so month/year scroll once, instead of
    /// stepping through every page between here and today.
    private func jumpCalendarPeriod(to today: Date) {
        guard !Calendar.current.isDate(today, inSameDayAs: selectedDate) else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            selectedDate = today
            if let cached = cachedCalendar(for: today, range: range) {
                calendarData = cached
            }
        }
        revealDateOnStrip(today)
        Task { await loadCalendar() }
    }

    private func resetMonthAnchor() {
        suppressMonthAnchorEcho = true
        monthFocusToken += 1
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            suppressMonthAnchorEcho = false
        }
    }

    private var periodHeaderTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .asymmetric(
            insertion: .move(edge: .bottom).combined(with: .opacity),
            removal: .opacity
        )
    }

    @ViewBuilder
    private var calendarContent: some View {
        if isLoading, calendarData == nil {
            ProgressView("正在加载日程…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Group {
                switch range {
                case .day:
                    DayScheduleView(
                        selectedDate: selectedDate,
                        daysByAnchor: cachedDaysByAnchor,
                        stripStart: dateStripStart,
                        onSelectDate: selectDate,
                        onVisibleDate: selectVisibleDay,
                        onStripStartChange: { dateStripStart = $0 },
                        onCreateTime: { createSelection = ScheduleCreateSelection(date: $0, hasExactTime: true) },
                        onTaskTap: { selectedTask = $0 },
                        onReschedule: { task, newStart, newEnd in
                            Task { await rescheduleCalendarTask(task, newStart: newStart, newEnd: newEnd) }
                        },
                        idleCollapseEnabled: $idleCollapseEnabled
                    )
                case .week:
                    WeekScheduleView(
                        selectedDate: selectedDate,
                        weeksByAnchor: cachedWeeksByAnchor,
                        stripStart: dateStripStart,
                        onVisibleWeek: selectVisibleWeek,
                        onStripStartChange: { dateStripStart = $0 },
                        onCreateTime: { createSelection = ScheduleCreateSelection(date: $0, hasExactTime: true) },
                        onTaskTap: { selectedTask = $0 },
                        onReschedule: { task, newStart, newEnd in
                            Task { await rescheduleCalendarTask(task, newStart: newStart, newEnd: newEnd) }
                        },
                        idleCollapseEnabled: $idleCollapseEnabled
                    )
                case .month:
                    MonthScheduleView(
                        selectedDate: selectedDate,
                        weeksByMonth: cachedMonthWeeks,
                        onSelectDate: { date in
                            selectedDate = date
                            revealDateOnStrip(date)
                            range = .day
                        },
                        onVisibleMonth: selectVisibleMonth,
                        onCreateDate: { createSelection = ScheduleCreateSelection(date: $0, hasExactTime: false) },
                        onTaskTap: { selectedTask = $0 },
                        onAnchorReset: resetMonthAnchor
                    )
                    .id(monthFocusToken)
                case .year:
                    YearScheduleView(
                        year: Calendar.current.component(.year, from: selectedDate),
                        monthsByYear: cachedYearMonths,
                        onSelectMonth: { year, month in
                            var values = DateComponents()
                            values.year = year
                            values.month = month
                            values.day = 1
                            selectedDate = Calendar.current.date(from: values) ?? selectedDate
                            range = .month
                        },
                        onVisibleYear: selectVisibleYear
                    )
                }
            }
            .environment(\.showLunarCalendar, user.showLunarCalendar)
        }
    }

    private var cachedYearMonths: [Int: [CalendarMonthSummary]] {
        var result: [Int: [CalendarMonthSummary]] = [:]
        for (key, value) in calendarCache where key.hasPrefix("\(CalendarRange.year.apiValue):") {
            guard let year = value.year, let months = value.months else { continue }
            result[year] = months
        }
        if let year = calendarData?.year, let months = calendarData?.months {
            result[year] = months
        }
        return result
    }

    /// Per-day priority mix for the Todo date strip, from cached month calendars.
    private var todoDateStripPriorityCounts: [String: DateStripDayPriorityCounts] {
        let weeks = calendarCache.compactMap { key, value -> [CalendarWeek]? in
            guard key.hasPrefix("\(CalendarRange.month.apiValue):") else { return nil }
            return value.weeks
        }.flatMap { $0 }
        return dateStripPriorityCounts(from: weeks)
    }

    private var cachedMonthWeeks: [String: [CalendarWeek]] {
        var result: [String: [CalendarWeek]] = [:]
        for (key, value) in calendarCache where key.hasPrefix("\(CalendarRange.month.apiValue):") {
            let anchorKey = String(key.dropFirst("\(CalendarRange.month.apiValue):".count))
            guard let anchor = ScheduleFormat.date(anchorKey), let weeks = value.weeks else { continue }
            result[ScheduleFormat.monthKey(anchor)] = weeks
        }
        if let weeks = calendarData?.weeks {
            result[ScheduleFormat.monthKey(selectedDate)] = weeks
        }
        return result
    }

    private var cachedWeeksByAnchor: [String: CalendarWeek] {
        var result: [String: CalendarWeek] = [:]
        for (key, value) in calendarCache where key.hasPrefix("\(CalendarRange.week.apiValue):") {
            guard let week = value.weeks?.first,
                  let firstDayKey = week.days.first?.key,
                  let firstDay = ScheduleFormat.date(firstDayKey) else {
                continue
            }
            result[ScheduleFormat.weekKey(firstDay)] = week
        }
        if let week = calendarData?.weeks?.first,
           let firstDayKey = week.days.first?.key,
           let firstDay = ScheduleFormat.date(firstDayKey) {
            result[ScheduleFormat.weekKey(firstDay)] = week
        }
        return result
    }

    private var cachedDaysByAnchor: [String: CalendarDayDetail] {
        var result: [String: CalendarDayDetail] = [:]
        for (key, value) in calendarCache where key.hasPrefix("\(CalendarRange.day.apiValue):") {
            guard let day = value.day else { continue }
            result[day.key] = day
        }
        if let day = calendarData?.day {
            result[day.key] = day
        }
        return result
    }

    private var bottomControls: some View {
        Group {
            if voiceDock.isActive {
                VoiceRecordingDock(
                    dock: voiceDock,
                    bottomPadding: ScheduleDockMetrics.barBottomPadding(safeAreaBottom: bottomSafeInset)
                )
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            } else {
                idleBottomControls
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        // Lock vertical intrinsic size so dock swaps / range picker overlays
        // cannot stretch or shift the bar.
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("schedule-bottom-controls")
        .animation(.snappy(duration: 0.28), value: voiceDock.isActive)
        .animation(.snappy(duration: 0.28), value: isRangePickerExpanded)
    }

    private var idleBottomControls: some View {
        HStack(alignment: .center, spacing: 0) {
            modeCluster
                .padding(.leading, ScheduleDockMetrics.barHorizontalPadding)
                .padding(.top, ScheduleDockMetrics.barTopPadding)
                .padding(.bottom, ScheduleDockMetrics.barBottomPadding(safeAreaBottom: bottomSafeInset))

            // The gap is not a bar. Leave it out of hit testing so scrolls and
            // day cells under the dock still receive touches.
            Color.clear
                .frame(maxWidth: .infinity)
                .allowsHitTesting(false)

            toolCluster
                .padding(.trailing, ScheduleDockMetrics.barHorizontalPadding)
                .padding(.top, ScheduleDockMetrics.barTopPadding)
                .padding(.bottom, ScheduleDockMetrics.barBottomPadding(safeAreaBottom: bottomSafeInset))
        }
    }

    private var modeCluster: some View {
        HStack(spacing: 2) {
            modeButton(.todo, symbol: "checklist")
            modeButton(.calendar, symbol: "calendar")
            modeButton(.map, symbol: "map")
            modeButton(.stickyNote, symbol: "highlighter")
        }
        .padding(ScheduleDockMetrics.clusterPadding)
        .scheduleDockCapsule()
        .fixedSize()
        .overlay(alignment: .topLeading) {
            if contentMode == .calendar, isRangePickerExpanded {
                calendarRangePicker
                    // Keep both axes intrinsic so the popover never feeds
                    // flexible height back into the docked bar.
                    .fixedSize()
                    .offset(y: ScheduleDockMetrics.rangePickerOffsetY)
                    .transition(
                        .asymmetric(
                            insertion: .move(edge: .bottom).combined(with: .opacity),
                            removal: .move(edge: .bottom).combined(with: .opacity)
                        )
                    )
                    .zIndex(2)
            }
        }
        .zIndex(2)
    }

    private var toolCluster: some View {
        HStack(spacing: 2) {
            if contentMode == .stickyNote {
                dockPlusButton(accessibilityLabel: "添加便利贴") {
                    isStickyNoteEditorPresented = true
                }
                StickyNoteVoiceLauncher(draft: stickyDraft, dock: voiceDock)
            } else {
                dockPlusButton(accessibilityLabel: "新建任务") {
                    withAnimation(.snappy(duration: 0.2)) {
                        isRangePickerExpanded = false
                    }
                    createSelection = ScheduleCreateSelection(
                        date: selectedDate,
                        hasExactTime: false
                    )
                }
                ScheduleVoiceLauncher(
                    dock: voiceDock,
                    isParsing: isParsing,
                    onRecognized: { text in
                        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else {
                            showTip("未识别到有效内容")
                            return
                        }
                        Task { await parseNaturalLanguage(from: trimmed) }
                    },
                    onFailed: { message in
                        showTip(message)
                    }
                )
            }
        }
        .padding(ScheduleDockMetrics.clusterPadding)
        .scheduleDockCapsule()
        .fixedSize()
    }

    private func refreshBottomSafeInset() {
        guard let measured = WindowSafeArea.bottom else { return }
        bottomSafeInset = measured
    }

    private var calendarRangePicker: some View {
        HStack(spacing: 2) {
            ForEach(CalendarRange.allCases, id: \.self) { value in
                Button {
                    selectRange(value)
                } label: {
                    Text(value.rawValue)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(range == value ? .white : .secondary)
                        .frame(
                            width: ScheduleDockMetrics.controlDiameter + 4,
                            height: ScheduleDockMetrics.controlDiameter
                        )
                        .background(range == value ? Color.primary.opacity(0.78) : .clear, in: Capsule())
                }
                .accessibilityLabel("\(value.rawValue) 视图")
                .accessibilityIdentifier(value.rawValue)
            }
        }
        .padding(ScheduleDockMetrics.clusterPadding)
        .scheduleDockCapsule()
    }

    private func dockPlusButton(
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(ScheduleDockMetrics.toolIconFont)
                .foregroundStyle(.primary)
                .frame(
                    width: ScheduleDockMetrics.controlDiameter,
                    height: ScheduleDockMetrics.controlDiameter
                )
                .background(TimiaTheme.primary.opacity(0.22), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }

    private func modeButton(_ value: ContentMode, symbol: String) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.25)) {
                if value == .calendar {
                    if contentMode == .calendar {
                        isRangePickerExpanded.toggle()
                    } else {
                        contentMode = .calendar
                        isRangePickerExpanded = true
                        revealDateOnStrip(selectedDate)
                    }
                } else {
                    contentMode = value
                    isRangePickerExpanded = false
                }
            }
        } label: {
            Image(systemName: symbol)
                .font(ScheduleDockMetrics.toolIconFont)
                .foregroundStyle(contentMode == value ? .white : .secondary)
                .frame(
                    width: ScheduleDockMetrics.controlDiameter,
                    height: ScheduleDockMetrics.controlDiameter
                )
                .background(contentMode == value ? Color.primary.opacity(0.78) : .clear, in: Capsule())
        }
        .accessibilityLabel(accessibilityLabel(for: value))
    }

    private func accessibilityLabel(for value: ContentMode) -> String {
        switch value {
        case .todo: return "Todo 模式"
        case .calendar: return "日历模式"
        case .map: return "地图模式"
        case .stickyNote: return "便利贴模式"
        }
    }

    private var headerTitle: String {
        if contentMode == .map {
            return mapPlaceTitle.title
        }
        if contentMode == .stickyNote {
            // Sticky-note mode: always show today's full date, in the same
            // 29pt rounded-bold style as the other modes.
            return ScheduleFormat.fullDateLabel(Date())
        }
        if contentMode == .calendar, range == .year {
            return "\(Calendar.current.component(.year, from: selectedDate))年"
        }
        if contentMode == .todo || (contentMode == .calendar && (range == .day || range == .week)) {
            return dominantMonthTitle(for: dateStripDays(starting: dateStripStart))
        }
        return ScheduleFormat.monthTitle(selectedDate)
    }

    /// Week strip plus the control that opens the selected date's month.
    /// The chevron stays in this block, above the people-filter row.
    private var todoDateStrip: some View {
        VStack(spacing: 0) {
            DateStrip(
                selectedDate: selectedDate,
                onSelect: selectDate,
                visibleStart: dateStripStart,
                onVisibleStartChange: { dateStripStart = $0 },
                dayPriorityCounts: todoDateStripPriorityCounts
            )
            .padding(.horizontal, 12)

            Button(action: openSelectedDateInCalendarMonth) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    // Short row so the glyph sits close to the week cards and the filter.
                    .frame(height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开月视图")
            .accessibilityIdentifier("todo-date-strip-expand-month")
        }
    }

    /// Calendar month for the Todo strip's selected date.
    /// `selectRange(.month)` jumps to today; this keeps `selectedDate` and anchors the grid there.
    private func openSelectedDateInCalendarMonth() {
        let date = selectedDate
        resetMonthAnchor()
        withAnimation(.snappy(duration: 0.25)) {
            isRangePickerExpanded = false
            calendarData = cachedCalendar(for: date, range: .month)
            range = .month
            contentMode = .calendar
        }
        Task { await loadCalendar() }
    }

    private func selectRange(_ newRange: CalendarRange) {
        withAnimation(.snappy(duration: 0.22)) {
            isRangePickerExpanded = false
        }
        guard newRange != range else { return }
        let targetDate = newRange == .month || newRange == .year ? Date() : selectedDate
        withAnimation(.snappy(duration: 0.25)) {
            selectedDate = targetDate
            calendarData = cachedCalendar(for: targetDate, range: newRange)
            range = newRange
        }
        if newRange == .day {
            revealDateOnStrip(targetDate)
        } else if newRange == .week {
            dateStripStart = dateStripStartForWeek(
                containing: targetDate,
                calendar: TimiaWeekCalendar.calendar()
            )
        }
    }

    private func applyPendingHomeWidgetLink() {
        guard let link = session.pendingHomeWidgetLink else { return }
        session.pendingHomeWidgetLink = nil
        switch link {
        case .calendar(let dayKey):
            resetMonthAnchor()
            contentMode = .calendar
            range = .month
            if let dayKey, let date = ScheduleFormat.date(dayKey) {
                selectedDate = date
            }
            Task { await loadCalendar() }
        case .todo(let itemID):
            contentMode = .todo
            Task {
                await loadTodo(force: true)
                if let itemID {
                    selectedTask = await scheduleTaskForHomeWidgetLink(itemID)
                }
            }
        }
    }

    private func publishHomeWidgetTodos() {
        // The in-app swimlane is keyed by `selectedDate` and pages 5 rows at a time.
        // Today's full list is filled by the widget refresh, which always queries today.
        var snapshot = HomeWidgetSnapshotStore.load() ?? HomeWidgetSnapshotBuilder.make(
            columns: [:],
            future: futureTasks,
            overdue: overdueTasks,
            weeks: [],
            weekStartsOn: user.weekStartsOn,
            involvement: todoPeopleFilter.involvementQueryValue,
            undated: undatedTasks,
            futureTotal: futureTotal,
            overdueTotal: overdueTotal
        )
        let built = HomeWidgetSnapshotBuilder.make(
            columns: [:],
            future: futureTasks,
            overdue: overdueTasks,
            weeks: [],
            weekStartsOn: user.weekStartsOn,
            involvement: todoPeopleFilter.involvementQueryValue,
            undated: undatedTasks,
            futureTotal: futureTotal,
            overdueTotal: overdueTotal
        )
        snapshot.signedIn = true
        snapshot.updatedAt = built.updatedAt
        snapshot.weekStartsOn = built.weekStartsOn
        let sameFilter = snapshot.involvement == built.involvement
        snapshot.involvement = built.involvement
        snapshot.future = homeWidgetMergedBucket(
            existing: snapshot.future,
            loaded: built.future,
            loadedIsComplete: !futureHasMore,
            knownIDs: homeWidgetLoadedFutureIDs,
            droppedIDs: homeWidgetDroppedFutureIDs,
            sameFilter: sameFilter
        )
        snapshot.overdue = homeWidgetMergedBucket(
            existing: snapshot.overdue,
            loaded: built.overdue,
            loadedIsComplete: !overdueHasMore,
            knownIDs: homeWidgetLoadedOverdueIDs,
            droppedIDs: homeWidgetDroppedOverdueIDs,
            sameFilter: sameFilter
        )
        snapshot.undated = built.undated
        snapshot.futureOverflow = max(futureTotal - snapshot.future.count, 0)
        snapshot.overdueOverflow = max(overdueTotal - snapshot.overdue.count, 0)
        snapshot.undatedOverflow = built.undatedOverflow
        snapshot.lastError = nil
        saveAndReloadHomeWidgets(snapshot)
    }

    private func patchHomeWidgetTask(_ task: ScheduleTask) {
        guard var snapshot = HomeWidgetSnapshotStore.load() else { return }
        func update(_ rows: inout [HomeWidgetTodo]) {
            guard let index = rows.firstIndex(where: { $0.id == task.id }) else { return }
            rows[index].status = task.status
            rows[index].completedAt = task.completedAt
            rows[index].version = task.version
            rows[index].title = task.title
        }
        update(&snapshot.today)
        let matchesFilter = taskMatchesCurrentPeopleFilter(task)
        syncHomeWidgetBucket(
            &snapshot.future,
            task: task,
            keep: matchesFilter && isTodoTaskFuture(task),
            includeDate: true,
            update: update
        )
        syncHomeWidgetBucket(
            &snapshot.overdue,
            task: task,
            keep: matchesFilter && isTodoTaskOverdue(task),
            includeDate: true,
            update: update
        )
        var undatedRows = snapshot.undatedTasks
        let keepUndated = matchesFilter
            && isTodoTaskUndated(task)
            && (task.status == "todo" || task.status == "doing")
        syncHomeWidgetBucket(
            &undatedRows,
            task: task,
            keep: keepUndated,
            includeDate: false,
            update: update
        )
        snapshot.undated = undatedRows
        for key in snapshot.monthTasksByDay.keys {
            guard var tasks = snapshot.monthTasksByDay[key],
                  let index = tasks.firstIndex(where: { $0.id == task.id }) else { continue }
            tasks[index].status = task.status
            tasks[index].title = task.title
            snapshot.monthTasksByDay[key] = tasks
        }
        snapshot.updatedAt = Date()
        HomeWidgetSnapshotStore.save(snapshot)
    }

    private func syncHomeWidgetBucket(
        _ rows: inout [HomeWidgetTodo],
        task: ScheduleTask,
        keep: Bool,
        includeDate: Bool,
        update: (inout [HomeWidgetTodo]) -> Void
    ) {
        if keep {
            if rows.contains(where: { $0.id == task.id }) {
                update(&rows)
            } else {
                rows.append(HomeWidgetSnapshotBuilder.todoRow(task, includeDate: includeDate))
            }
        } else {
            rows.removeAll { $0.id == task.id }
        }
    }

    private func rememberHomeWidgetFirstPage(futureIDs: [String], overdueIDs: [String], filter: String) {
        let sameFilter = homeWidgetBucketFilter == filter
        if !sameFilter {
            homeWidgetDroppedFutureIDs = []
            homeWidgetDroppedOverdueIDs = []
            homeWidgetFutureHeadIDs = []
            homeWidgetOverdueHeadIDs = []
        }
        homeWidgetBucketFilter = filter
        reconcileHomeWidgetHead(
            head: &homeWidgetFutureHeadIDs,
            loaded: &homeWidgetLoadedFutureIDs,
            dropped: &homeWidgetDroppedFutureIDs,
            page: futureIDs,
            sameFilter: sameFilter
        )
        reconcileHomeWidgetHead(
            head: &homeWidgetOverdueHeadIDs,
            loaded: &homeWidgetLoadedOverdueIDs,
            dropped: &homeWidgetDroppedOverdueIDs,
            page: overdueIDs,
            sameFilter: sameFilter
        )
    }

    private func reconcileHomeWidgetHead(
        head: inout Set<String>,
        loaded: inout Set<String>,
        dropped: inout Set<String>,
        page: [String],
        sameFilter: Bool
    ) {
        let reconciled = homeWidgetIDsAfterFirstPageReload(
            dropped: dropped,
            pageIDs: page,
            sameFilter: sameFilter
        )
        head = reconciled.head
        loaded = reconciled.loaded
        dropped = reconciled.dropped
    }

    /// Record the editor result before the following reload. The reload only
    /// fetches the first page, so a row that left the bucket would otherwise
    /// be kept as an unloaded tail item.
    private func applyHomeWidgetEditorChange(_ change: TaskEditorChange) {
        switch change {
        case .deleted(let taskID):
            removeHomeWidgetTodo(taskID)
        case let .saved(response, workspaceId, projectId, assigneeUserId, participantUserIds, createdBy):
            let task = scheduleTaskFromEditor(
                response,
                workspaceId: workspaceId,
                projectId: projectId,
                assigneeUserId: assigneeUserId,
                participantUserIds: participantUserIds,
                createdBy: createdBy
            )
            noteHomeWidgetBucketMembership(task)
            patchHomeWidgetTask(task)
            WidgetCenter.shared.reloadTimelines(ofKind: HomeWidgetSnapshotStore.calendarKind)
            WidgetCenter.shared.reloadTimelines(ofKind: HomeWidgetSnapshotStore.todoKind)
        }
    }

    private func scheduleTaskFromEditor(
        _ response: ItemResponse,
        workspaceId: String,
        projectId: String,
        assigneeUserId: String?,
        participantUserIds: [String],
        createdBy: UserBrief?
    ) -> ScheduleTask {
        let fallback = selectedTask?.id == response.id ? selectedTask : nil
        // A create has no opened task, so the current user is the creator.
        // An edit must keep the loaded creator. Inventing the current user
        // would make the default 全部 filter match after a reassignment.
        let creator = createdBy
            ?? fallback?.createdBy
            ?? (fallback == nil ? UserBrief(id: user.id, displayName: user.displayName) : nil)
        return ScheduleTask(
            id: response.id,
            title: response.title,
            body: response.body,
            color: response.color,
            status: response.status,
            priority: response.priority,
            startAt: response.startAt,
            endAt: response.endAt,
            completedAt: response.completedAt,
            details: response.details,
            version: response.version,
            createdBy: creator,
            assignee: assigneeUserId.map { userBrief($0, fallback: fallback?.assignee) },
            participants: participantUserIds.map { id in
                userBrief(id, fallback: fallback?.participants?.first { $0.id == id })
            },
            location: response.location,
            workspaceId: workspaceId,
            workspaceName: fallback?.workspaceName ?? "",
            projectId: projectId,
            projectName: fallback?.projectName ?? ""
        )
    }

    private func userBrief(_ id: String, fallback: UserBrief?) -> UserBrief {
        if let fallback, fallback.id == id { return fallback }
        if id == user.id { return UserBrief(id: user.id, displayName: user.displayName) }
        return UserBrief(id: id, displayName: id)
    }

    private func taskMatchesCurrentPeopleFilter(_ task: ScheduleTask) -> Bool {
        taskMatchesTodoPeopleFilter(task, userId: user.id, filter: todoPeopleFilter)
    }

    private func noteHomeWidgetBucketMembership(_ task: ScheduleTask) {
        let snapshot = HomeWidgetSnapshotStore.load()
        let matchesFilter = taskMatchesCurrentPeopleFilter(task)
        let wasFuture = homeWidgetLoadedFutureIDs.contains(task.id)
            || futureTasks.contains(where: { $0.id == task.id })
            || (snapshot?.future.contains(where: { $0.id == task.id }) ?? false)
        let wasOverdue = homeWidgetLoadedOverdueIDs.contains(task.id)
            || overdueTasks.contains(where: { $0.id == task.id })
            || (snapshot?.overdue.contains(where: { $0.id == task.id }) ?? false)
        homeWidgetDroppedFutureIDs = homeWidgetDroppedIDs(
            homeWidgetDroppedFutureIDs,
            taskID: task.id,
            wasInBucket: wasFuture,
            stillInBucket: matchesFilter && isTodoTaskFuture(task)
        )
        homeWidgetDroppedOverdueIDs = homeWidgetDroppedIDs(
            homeWidgetDroppedOverdueIDs,
            taskID: task.id,
            wasInBucket: wasOverdue,
            stillInBucket: matchesFilter && isTodoTaskOverdue(task)
        )
    }

    private func removeHomeWidgetTodo(_ taskID: String) {
        homeWidgetDroppedFutureIDs.insert(taskID)
        homeWidgetDroppedOverdueIDs.insert(taskID)
        homeWidgetLoadedFutureIDs.remove(taskID)
        homeWidgetLoadedOverdueIDs.remove(taskID)
        guard var snapshot = HomeWidgetSnapshotStore.load() else { return }
        snapshot.today.removeAll { $0.id == taskID }
        snapshot.future.removeAll { $0.id == taskID }
        snapshot.overdue.removeAll { $0.id == taskID }
        snapshot.undated = snapshot.undatedTasks.filter { $0.id != taskID }
        for key in Array(snapshot.monthTasksByDay.keys) {
            snapshot.monthTasksByDay[key]?.removeAll { $0.id == taskID }
        }
        snapshot.updatedAt = Date()
        saveAndReloadHomeWidgets(snapshot)
    }

    private func publishHomeWidgetCalendar() {
        let weeks = cachedMonthWeeks[ScheduleFormat.monthKey(Date())] ?? []
        guard !weeks.isEmpty else { return }
        var snapshot = HomeWidgetSnapshotStore.load() ?? HomeWidgetSnapshotBuilder.make(
            columns: [:],
            future: [],
            overdue: [],
            weeks: weeks,
            weekStartsOn: user.weekStartsOn,
            involvement: todoPeopleFilter.involvementQueryValue
        )
        let built = HomeWidgetSnapshotBuilder.make(
            columns: [:],
            future: [],
            overdue: [],
            weeks: weeks,
            weekStartsOn: user.weekStartsOn,
            involvement: todoPeopleFilter.involvementQueryValue
        )
        snapshot.signedIn = true
        snapshot.updatedAt = built.updatedAt
        snapshot.weekStartsOn = user.weekStartsOn
        snapshot.year = built.year
        snapshot.month = built.month
        snapshot.monthTasksByDay = built.monthTasksByDay
        snapshot.lastError = nil
        saveAndReloadHomeWidgets(snapshot)
    }

    private func saveAndReloadHomeWidgets(_ snapshot: HomeWidgetSnapshot) {
        HomeWidgetSnapshotStore.save(snapshot)
        WidgetCenter.shared.reloadTimelines(ofKind: HomeWidgetSnapshotStore.calendarKind)
        WidgetCenter.shared.reloadTimelines(ofKind: HomeWidgetSnapshotStore.todoKind)
    }

    private func selectDate(_ date: Date) {
        guard !Calendar.current.isDate(date, inSameDayAs: selectedDate) else { return }
        withAnimation(.snappy(duration: 0.28)) {
            selectedDate = date
            if contentMode == .calendar, let cached = cachedCalendar(for: date, range: range) {
                calendarData = cached
            }
        }
        revealDateOnStrip(date)
        if contentMode == .calendar {
            Task { await loadCalendar() }
        } else if contentMode == .todo {
            Task { await loadTodo() }
        }
    }

    private func shiftRange(_ direction: Int) {
        let nextDate = adjacentDate(from: selectedDate, direction: direction, range: range)
        withAnimation(.snappy(duration: 0.32)) {
            selectedDate = nextDate
            if let cached = cachedCalendar(for: nextDate, range: range) {
                calendarData = cached
            }
        }
        Task { await loadCalendar() }
    }

    private func selectVisibleYear(_ year: Int) {
        guard range == .year,
              Calendar.current.component(.year, from: selectedDate) != year,
              let nextDate = Calendar.current.date(from: DateComponents(year: year, month: 1, day: 1)) else {
            return
        }

        selectedDate = nextDate
        if let cached = cachedCalendar(for: nextDate, range: .year) {
            calendarData = cached
        }
        Task { await loadCalendar() }
    }

    private func selectVisibleMonth(_ date: Date) {
        guard !suppressMonthAnchorEcho else { return }
        guard range == .month,
              ScheduleFormat.monthKey(selectedDate) != ScheduleFormat.monthKey(date) else {
            return
        }

        selectedDate = date
        if let cached = cachedCalendar(for: date, range: .month) {
            calendarData = cached
        }
        Task { await loadCalendar() }
    }

    private func selectVisibleWeek(_ date: Date) {
        guard range == .week,
              ScheduleFormat.weekKey(selectedDate) != ScheduleFormat.weekKey(date) else {
            return
        }

        let calendar = TimiaWeekCalendar.calendar()
        let nextDate = dateByPreservingWeekday(
            from: selectedDate,
            intoWeekContaining: date,
            calendar: calendar
        )
        // Don't animate this write. The week pager and header each already move
        // one page; animating `selectedDate` makes `scrollPosition` apply that
        // same week a second time.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            dateStripStart = dateStripStartForWeek(containing: nextDate, calendar: calendar)
            selectedDate = nextDate
            if let cached = cachedCalendar(for: nextDate, range: .week) {
                calendarData = cached
            }
        }
        Task { await loadCalendar() }
    }

    private func selectVisibleDay(_ date: Date) {
        guard range == .day,
              ScheduleFormat.dayKey(selectedDate) != ScheduleFormat.dayKey(date) else {
            return
        }

        selectedDate = date
        revealDateOnStrip(date)
        if let cached = cachedCalendar(for: date, range: .day) {
            calendarData = cached
        }
        Task { await loadCalendar() }
    }

    private func revealDateOnStrip(_ date: Date) {
        let nextStart = dateStripStartByRevealing(date, currentStart: dateStripStart)
        guard !Calendar.current.isDate(nextStart, inSameDayAs: dateStripStart) else { return }
        withAnimation(.snappy(duration: 0.32)) {
            dateStripStart = nextStart
        }
    }

    private func loadVisibleContent(force: Bool = false) async {
        switch contentMode {
        case .todo:
            async let todo: Void = loadTodo(force: force)
            async let marks: Void = loadTodoDateStripMarks(force: force)
            _ = await (todo, marks)
        case .calendar:
            await loadCalendar(force: force)
        case .map:
            if force {
                mapRefreshNonce += 1
            }
            mapPlaceTitle.refresh(force: force)
        case .stickyNote:
            break
        }
    }

    /// Prefetch year heatmaps and the months covering the visible strip.
    /// Month payloads carry each task's priority so the strip can paint share bands.
    private func loadTodoDateStripMarks(force: Bool = false) async {
        let years = todoDateStripYearsToPrefetch(around: dateStripStart, selectedDate: selectedDate)
        for year in years {
            let anchor = Calendar.current.date(from: DateComponents(year: year, month: 1, day: 1)) ?? selectedDate
            await cacheCalendarIfNeeded(anchor: anchor, range: .year, force: force)
        }
        let months = todoDateStripMonthAnchorsToPrefetch(around: dateStripStart, selectedDate: selectedDate)
        for anchor in months {
            await cacheCalendarIfNeeded(anchor: anchor, range: .month, force: force)
        }
    }

    private func cacheCalendarIfNeeded(anchor: Date, range: CalendarRange, force: Bool) async {
        let key = calendarCacheKey(for: anchor, range: range)
        if !force, calendarCache[key] != nil { return }
        guard force || !loadingCalendarKeys.contains(key) else { return }
        loadingCalendarKeys.insert(key)
        defer { loadingCalendarKeys.remove(key) }
        do {
            calendarCache[key] = try await requestCalendar(for: anchor, range: range)
        } catch {
            // Markers are decorative; keep the strip usable if the calendar request fails.
        }
    }

    private func loadCalendar(force: Bool = false) async {
        let requestedDate = selectedDate
        let requestedRange = range
        let key = calendarCacheKey(for: requestedDate, range: requestedRange)

        if !force, let cached = calendarCache[key] {
            calendarData = cached
        }
        guard force || !loadingCalendarKeys.contains(key) else { return }

        loadingCalendarKeys.insert(key)
        if calendarData == nil { isLoading = true }
        defer {
            loadingCalendarKeys.remove(key)
            if calendarCacheKey(for: selectedDate, range: range) == key {
                isLoading = false
            }
        }

        do {
            let response = try await requestCalendar(for: requestedDate, range: requestedRange)
            calendarCache[key] = response
            if calendarCacheKey(for: selectedDate, range: range) == key {
                calendarData = response
            }
            await prefetchAdjacentCalendars(around: requestedDate, range: requestedRange)
            publishHomeWidgetCalendar()
        } catch {
            showTip(error.localizedDescription)
        }
    }

    private func requestCalendar(for date: Date, range: CalendarRange) async throws -> ScheduleCalendar {
        try await session.api.request(
            "/views/schedule/calendar",
            query: [
                URLQueryItem(name: "scope", value: "me"),
                URLQueryItem(name: "view", value: range.apiValue),
                URLQueryItem(name: "anchor", value: ScheduleFormat.dayKey(date))
            ],
            response: ScheduleCalendar.self
        )
    }

    private func prefetchAdjacentCalendars(around date: Date, range: CalendarRange) async {
        let adjacentDates = (-3...3)
            .filter { $0 != 0 }
            .map { adjacentDate(from: date, direction: $0, range: range) }

        for candidate in adjacentDates {
            let key = calendarCacheKey(for: candidate, range: range)
            guard calendarCache[key] == nil, !loadingCalendarKeys.contains(key) else { continue }
            loadingCalendarKeys.insert(key)
            defer { loadingCalendarKeys.remove(key) }
            if let response = try? await requestCalendar(for: candidate, range: range) {
                calendarCache[key] = response
            }
        }
        trimCalendarCache(keeping: date, range: range)
    }

    private func cachedCalendar(for date: Date, range: CalendarRange) -> ScheduleCalendar? {
        calendarCache[calendarCacheKey(for: date, range: range)]
    }

    private func calendarCacheKey(for date: Date, range: CalendarRange) -> String {
        let anchor: Date
        switch range {
        case .day:
            anchor = Calendar.current.startOfDay(for: date)
        case .week:
            anchor = ScheduleFormat.week(containing: date).first ?? date
        case .month:
            anchor = Calendar.current.date(
                from: Calendar.current.dateComponents([.year, .month], from: date)
            ) ?? date
        case .year:
            anchor = Calendar.current.date(
                from: Calendar.current.dateComponents([.year], from: date)
            ) ?? date
        }
        return "\(range.apiValue):\(ScheduleFormat.dayKey(anchor))"
    }

    private func adjacentDate(from date: Date, direction: Int, range: CalendarRange) -> Date {
        switch range {
        case .day:
            return Calendar.current.date(byAdding: .day, value: direction, to: date) ?? date
        case .week:
            return dateByAddingDays(direction * 7, to: date, calendar: TimiaWeekCalendar.calendar())
        case .month:
            return Calendar.current.date(byAdding: .month, value: direction, to: date) ?? date
        case .year:
            return Calendar.current.date(byAdding: .year, value: direction, to: date) ?? date
        }
    }

    private func trimCalendarCache(keeping date: Date, range: CalendarRange) {
        let keepKeys = Set((-3...3).map {
            calendarCacheKey(for: adjacentDate(from: date, direction: $0, range: range), range: range)
        })
        calendarCache = calendarCache.filter { key, _ in
            !key.hasPrefix("\(range.apiValue):") || keepKeys.contains(key)
        }
    }

    private var todoPeopleFilter: TodoPeopleFilter {
        TodoPeopleFilter(rawValue: todoPeopleFilterRaw) ?? .all
    }

    private func todoInvolvementQuery() -> URLQueryItem {
        URLQueryItem(name: "involvement", value: todoPeopleFilter.involvementQueryValue)
    }

    private func swimlaneQuery(
        for date: Date,
        status: String? = nil,
        offset: Int? = nil,
        limit: Int? = nil,
        activeLimit: Int? = nil,
        completedLimit: Int? = nil
    ) -> [URLQueryItem] {
        var items = [
            URLQueryItem(name: "scope", value: "me"),
            URLQueryItem(name: "anchor", value: ScheduleFormat.dayKey(date)),
            URLQueryItem(name: "timezone", value: TimeZone.current.identifier),
            todoInvolvementQuery()
        ]
        if let status {
            items.append(URLQueryItem(name: "status", value: status))
        }
        if let offset {
            items.append(URLQueryItem(name: "offset", value: String(offset)))
        }
        if let limit {
            items.append(URLQueryItem(name: "limit", value: String(limit)))
        }
        if let activeLimit {
            items.append(URLQueryItem(name: "active_limit", value: String(activeLimit)))
        }
        if let completedLimit {
            items.append(URLQueryItem(name: "completed_limit", value: String(completedLimit)))
        }
        return items
    }

    private func todoBucketQuery(limit: Int, offset: Int) -> [URLQueryItem] {
        [
            URLQueryItem(name: "scope", value: "me"),
            URLQueryItem(name: "timezone", value: TimeZone.current.identifier),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset)),
            todoInvolvementQuery()
        ]
    }

    private func undatedQuery() -> [URLQueryItem] {
        [
            URLQueryItem(name: "scope", value: "me"),
            todoInvolvementQuery()
        ]
    }

    private func loadTodo(force _: Bool = false) async {
        let requestedDate = selectedDate
        let requestedFilter = todoPeopleFilterRaw
        isLoading = true
        defer { isLoading = false }
        do {
            async let swimlaneResponse = session.api.request(
                "/views/schedule/swimlane",
                query: swimlaneQuery(for: requestedDate, activeLimit: 5, completedLimit: 5),
                response: ScheduleColumns.self
            )
            async let overdueResponse = session.api.request(
                "/views/schedule/overdue",
                query: todoBucketQuery(limit: 5, offset: 0),
                response: ScheduleOverdue.self
            )
            async let futureResponse = session.api.request(
                "/views/schedule/future",
                query: todoBucketQuery(limit: 5, offset: 0),
                response: ScheduleOverdue.self
            )
            async let undatedResponse = session.api.request(
                "/views/schedule/undated",
                query: undatedQuery(),
                response: ScheduleUndated.self
            )
            let response = try await swimlaneResponse
            let overdue = try await overdueResponse
            let future = try await futureResponse
            let undated = try await undatedResponse
            guard Calendar.current.isDate(requestedDate, inSameDayAs: selectedDate),
                  requestedFilter == todoPeopleFilterRaw else { return }
            todoColumns = response.columns
            todoTotals = response.totals
            todoHasMore = response.hasMore
            overdueTasks = overdue.items
            overdueHasMore = overdue.hasMore
            overdueTotal = overdue.total
            futureTasks = future.items
            futureHasMore = future.hasMore
            futureTotal = future.total
            undatedTasks = undated.items
            rememberHomeWidgetFirstPage(
                futureIDs: future.items.map(\.id),
                overdueIDs: overdue.items.map(\.id),
                filter: requestedFilter
            )
            publishHomeWidgetTodos()
        } catch {
            showTip(error.localizedDescription)
        }
    }

    private func scheduleTaskForHomeWidgetLink(_ itemID: String) async -> ScheduleTask? {
        let pool = (todoColumns.values.flatMap { $0 }) + futureTasks + overdueTasks + undatedTasks
        if let found = pool.first(where: { $0.id == itemID }) {
            return found
        }
        guard let snapshot = HomeWidgetSnapshotStore.load(),
              let row = (snapshot.today + snapshot.future + snapshot.overdue + snapshot.undatedTasks)
                .first(where: { $0.id == itemID }) else {
            return nil
        }
        do {
            let detail: ItemDetail = try await session.api.request(
                "/views/workspace/\(row.workspaceId)/projects/\(row.projectId)/items/\(row.id)/detail",
                response: ItemDetail.self
            )
            return ScheduleTask(
                id: detail.id,
                title: detail.title,
                body: detail.body,
                color: detail.color,
                status: detail.status,
                priority: detail.priority,
                startAt: detail.startAt,
                endAt: detail.endAt,
                completedAt: detail.completedAt,
                details: detail.details,
                version: detail.version,
                createdBy: detail.createdBy,
                assignee: detail.assignee,
                participants: detail.participants,
                location: detail.location,
                workspaceId: row.workspaceId,
                workspaceName: "",
                projectId: row.projectId,
                projectName: ""
            )
        } catch {
            return nil
        }
    }

    private func loadMoreTodo(_ status: String) async {
        guard ["todo", "doing", "done", "archived"].contains(status),
              todoHasMore[status] == true,
              !loadingTodoStatuses.contains(status) else {
            return
        }

        let requestedDate = selectedDate
        loadingTodoStatuses.insert(status)
        defer { loadingTodoStatuses.remove(status) }
        do {
            let offset = todoColumns[status]?.count ?? 0
            let response = try await session.api.request(
                "/views/schedule/swimlane",
                query: swimlaneQuery(
                    for: requestedDate,
                    status: status,
                    offset: offset,
                    limit: 5
                ),
                response: ScheduleColumns.self
            )
            guard Calendar.current.isDate(requestedDate, inSameDayAs: selectedDate) else { return }
            let nextTasks = response.columns[status] ?? []
            var existing = todoColumns[status] ?? []
            let existingIds = Set(existing.map(\.id))
            existing.append(contentsOf: nextTasks.filter { !existingIds.contains($0.id) })
            todoColumns[status] = existing
            todoTotals[status] = response.totals[status]
            todoHasMore[status] = response.hasMore[status]
        } catch {
            showTip(error.localizedDescription)
        }
    }

    private func loadMoreOverdue() async {
        guard overdueHasMore, !loadingTodoStatuses.contains("overdue") else { return }

        loadingTodoStatuses.insert("overdue")
        defer { loadingTodoStatuses.remove("overdue") }
        do {
            let response = try await session.api.request(
                "/views/schedule/overdue",
                query: todoBucketQuery(limit: 10, offset: overdueTasks.count),
                response: ScheduleOverdue.self
            )
            let existingIds = Set(overdueTasks.map(\.id))
            overdueTasks.append(contentsOf: response.items.filter { !existingIds.contains($0.id) })
            homeWidgetLoadedOverdueIDs.formUnion(response.items.map(\.id))
            homeWidgetDroppedOverdueIDs.subtract(response.items.map(\.id))
            overdueHasMore = response.hasMore
            overdueTotal = response.total
        } catch {
            showTip(error.localizedDescription)
        }
    }

    private func loadMoreFuture() async {
        guard futureHasMore, !loadingTodoStatuses.contains("future") else { return }

        loadingTodoStatuses.insert("future")
        defer { loadingTodoStatuses.remove("future") }
        do {
            let response = try await session.api.request(
                "/views/schedule/future",
                query: todoBucketQuery(limit: 10, offset: futureTasks.count),
                response: ScheduleOverdue.self
            )
            let existingIds = Set(futureTasks.map(\.id))
            futureTasks.append(contentsOf: response.items.filter { !existingIds.contains($0.id) })
            homeWidgetLoadedFutureIDs.formUnion(response.items.map(\.id))
            homeWidgetDroppedFutureIDs.subtract(response.items.map(\.id))
            futureHasMore = response.hasMore
            futureTotal = response.total
        } catch {
            showTip(error.localizedDescription)
        }
    }

    @MainActor
    private func updateTodoTaskStatus(_ task: ScheduleTask, status: String) async {
        guard task.status != status, !updatingTodoTaskIds.contains(task.id) else { return }
        updatingTodoTaskIds.insert(task.id)

        var optimisticTask = task
        optimisticTask.status = status
        optimisticTask.completedAt = status == "done" ? ISO8601DateFormatter().string(from: Date()) : nil
        withAnimation(.easeInOut(duration: reduceMotion ? 0.12 : 0.24)) {
            moveTodoTask(optimisticTask, from: task.status, to: status)
        }

        do {
            let response = try await session.api.request(
                "/workspaces/\(task.workspaceId)/projects/\(task.projectId)/items/\(task.id)",
                method: "PATCH",
                body: TodoTaskStatusUpdatePayload(
                    version: task.version,
                    status: status,
                    completedAt: optimisticTask.completedAt
                ),
                response: ItemResponse.self
            )
            applyTodoResponse(response, fallback: optimisticTask)
        } catch {
            withAnimation(.easeInOut(duration: reduceMotion ? 0.12 : 0.24)) {
                moveTodoTask(task, from: status, to: task.status)
            }
            showTip(error.localizedDescription)
        }
        updatingTodoTaskIds.remove(task.id)
    }

    @MainActor
    private func updateTodoTaskPriority(_ task: ScheduleTask, priority: String) async {
        guard task.priority != priority, !updatingTodoTaskIds.contains(task.id) else { return }
        updatingTodoTaskIds.insert(task.id)

        var optimisticTask = task
        optimisticTask.priority = priority
        replaceTodoTask(optimisticTask)

        do {
            let response = try await session.api.request(
                "/workspaces/\(task.workspaceId)/projects/\(task.projectId)/items/\(task.id)",
                method: "PATCH",
                body: TodoTaskPriorityUpdatePayload(version: task.version, priority: priority),
                response: ItemResponse.self
            )
            applyTodoResponse(response, fallback: optimisticTask)
        } catch {
            replaceTodoTask(task)
            showTip(error.localizedDescription)
        }
        updatingTodoTaskIds.remove(task.id)
    }

    private func beginTodoDragDelete(task: ScheduleTask, frame: CGRect) {
        guard !voiceDock.isActive else { return }
        let trashFrame = TodoDragDeleteMath.trashFrame(
            containerSize: scheduleRootSize,
            safeAreaBottom: bottomSafeInset
        )
        // Appear without a spring — animated scale made the first frames hitch.
        // Assigning the optional refreshes the parent once; later moves mutate
        // @Published fields so only TodoDragDeleteOverlay re-renders.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            todoDragDelete = TodoDragDeleteSession(
                task: task,
                subtitle: ScheduleFormat.todoTimeRange(task),
                originFrame: frame,
                trashFrame: trashFrame
            )
        }
    }

    private func moveTodoDragDelete(translation: CGSize, location: CGPoint) {
        guard let session = todoDragDelete, session.isFingerTracking else { return }
        let wasHot = session.isOverTrash
        let overTrash = TodoDragDeleteMath.isOverTrash(point: location, trashFrame: session.trashFrame)
            || TodoDragDeleteMath.isOverTrash(
                point: TodoDragDeleteMath.cardCenter(originFrame: session.originFrame, translation: translation),
                trashFrame: session.trashFrame
            )
        // One @Published write — do not replace @State or the schedule re-diffs.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            session.applyFingerMove(translation: translation, isOverTrash: overTrash)
        }
        if overTrash, !wasHot {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    private func endTodoDragDelete(translation: CGSize, location: CGPoint) {
        guard let session = todoDragDelete else { return }
        let trash = session.trashFrame
        let overTrash = TodoDragDeleteMath.isOverTrash(point: location, trashFrame: trash)
            || TodoDragDeleteMath.isOverTrash(
                point: TodoDragDeleteMath.cardCenter(originFrame: session.originFrame, translation: translation),
                trashFrame: trash
            )
        if overTrash {
            let target = CGSize(
                width: trash.midX - session.originFrame.midX,
                height: trash.midY - session.originFrame.midY
            )
            let task = session.task
            // Remove the row before clearing the overlay so the source card
            // never flashes back at full size between drop and list update.
            withAnimation(.easeInOut(duration: reduceMotion ? 0.12 : 0.2)) {
                removeTodoTask(task)
            }
            let duration = reduceMotion ? 0.12 : TodoDragDeleteMath.dropAnimationDuration
            var dropping = session.visual
            dropping.phase = .dropping
            dropping.isOverTrash = true
            dropping.translation = target
            dropping.scale = TodoDragDeleteMath.dropScale
            dropping.opacity = 0
            withAnimation(.easeIn(duration: duration)) {
                session.visual = dropping
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
                if todoDragDelete === session {
                    todoDragDelete = nil
                }
                await confirmDeleteTodoTask(task)
            }
        } else {
            cancelTodoDragDeleteAnimated(from: translation)
        }
    }

    private func cancelTodoDragDelete() {
        guard let session = todoDragDelete, session.phase != .dropping else { return }
        cancelTodoDragDeleteAnimated(from: session.translation)
    }

    private func cancelTodoDragDeleteAnimated(from translation: CGSize) {
        guard let session = todoDragDelete, session.phase != .dropping else { return }
        let duration = reduceMotion ? 0.12 : TodoDragDeleteMath.cancelAnimationDuration
        let taskId = session.task.id
        // Pin the release pose first (phase leaves finger-tracking so overlay
        // allows animation). Defer the spring so @Published does not coalesce
        // the pin + reset into one non-animated jump home.
        var pinned = session.visual
        pinned.phase = .cancelling
        pinned.translation = translation
        var pinTransaction = Transaction()
        pinTransaction.disablesAnimations = true
        withTransaction(pinTransaction) {
            session.visual = pinned
        }
        var reset = pinned
        reset.translation = .zero
        reset.scale = 1
        reset.opacity = 1
        reset.isOverTrash = false
        DispatchQueue.main.async {
            guard self.todoDragDelete === session else { return }
            withAnimation(.snappy(duration: duration)) {
                session.visual = reset
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
                if self.todoDragDelete === session,
                   self.todoDragDelete?.task.id == taskId,
                   self.todoDragDelete?.phase == .cancelling {
                    self.todoDragDelete = nil
                }
            }
        }
    }

    @MainActor
    private func confirmDeleteTodoTask(_ task: ScheduleTask) async {
        guard !updatingTodoTaskIds.contains(task.id) else { return }
        updatingTodoTaskIds.insert(task.id)
        do {
            _ = try await session.api.request(
                "/workspaces/\(task.workspaceId)/projects/\(task.projectId)/items/\(task.id)",
                method: "DELETE",
                response: EmptyResponse.self
            )
            ScreenNotificationManager.shared.scheduleDidChange(api: session.api)
            removeHomeWidgetTodo(task.id)
            publishHomeWidgetTodos()
        } catch {
            // Reload instead of guessing column/bucket membership — a task may
            // live only in overdue/future/undated, and re-inserting into
            // todoColumns would inflate totals and break load-more offsets.
            showTip(error.localizedDescription)
            await loadTodo(force: true)
        }
        updatingTodoTaskIds.remove(task.id)
    }

    private func removeTodoTask(_ task: ScheduleTask) {
        if todoColumns[task.status]?.contains(where: { $0.id == task.id }) == true {
            todoColumns[task.status]?.removeAll { $0.id == task.id }
            todoTotals[task.status] = max((todoTotals[task.status] ?? 1) - 1, 0)
        } else {
            for status in ["todo", "doing", "done", "archived"] {
                guard todoColumns[status]?.contains(where: { $0.id == task.id }) == true else { continue }
                todoColumns[status]?.removeAll { $0.id == task.id }
                todoTotals[status] = max((todoTotals[status] ?? 1) - 1, 0)
                break
            }
        }
        if overdueTasks.contains(where: { $0.id == task.id }) {
            overdueTasks.removeAll { $0.id == task.id }
            overdueTotal = max(overdueTotal - 1, overdueTasks.count)
        }
        if futureTasks.contains(where: { $0.id == task.id }) {
            futureTasks.removeAll { $0.id == task.id }
            futureTotal = max(futureTotal - 1, futureTasks.count)
        }
        undatedTasks.removeAll { $0.id == task.id }
        if selectedTask?.id == task.id {
            selectedTask = nil
        }
    }

    private func moveTodoTask(_ task: ScheduleTask, from oldStatus: String, to newStatus: String) {
        todoColumns[oldStatus]?.removeAll { $0.id == task.id }
        todoColumns[newStatus, default: []].insert(task, at: 0)
        todoTotals[oldStatus] = max((todoTotals[oldStatus] ?? 1) - 1, 0)
        todoTotals[newStatus] = (todoTotals[newStatus] ?? 0) + 1
        syncOverdueTask(task)
        syncFutureTask(task)
        syncUndatedTask(task)
    }

    private func replaceTodoTask(_ task: ScheduleTask) {
        for status in ["todo", "doing", "done", "archived"] {
            guard let index = todoColumns[status]?.firstIndex(where: { $0.id == task.id }) else { continue }
            todoColumns[status]?[index] = task
            syncOverdueTask(task)
            syncFutureTask(task)
            syncUndatedTask(task)
            return
        }
        syncOverdueTask(task)
        syncFutureTask(task)
        syncUndatedTask(task)
    }

    private func syncOverdueTask(_ task: ScheduleTask) {
        let index = overdueTasks.firstIndex(where: { $0.id == task.id })
        if isTodoTaskOverdue(task) {
            if let index {
                overdueTasks[index] = task
            } else if homeWidgetLoadedOverdueIDs.contains(task.id) {
                overdueTasks.append(task)
                overdueTasks.sort { lhs, rhs in
                    let left = homeWidgetParseISO(lhs.endAt) ?? homeWidgetParseISO(lhs.startAt) ?? .distantFuture
                    let right = homeWidgetParseISO(rhs.endAt) ?? homeWidgetParseISO(rhs.startAt) ?? .distantFuture
                    if left != right { return left < right }
                    return lhs.id < rhs.id
                }
                overdueTotal += 1
            }
            return
        }
        guard index != nil else { return }
        overdueTasks.removeAll { $0.id == task.id }
        overdueTotal = max(overdueTotal - 1, overdueTasks.count)
    }

    private func syncFutureTask(_ task: ScheduleTask) {
        let index = futureTasks.firstIndex(where: { $0.id == task.id })
        if isTodoTaskFuture(task) {
            if let index {
                futureTasks[index] = task
            } else if homeWidgetLoadedFutureIDs.contains(task.id) {
                futureTasks.append(task)
                futureTasks.sort { lhs, rhs in
                    let left = homeWidgetParseISO(lhs.startAt) ?? homeWidgetParseISO(lhs.endAt) ?? .distantFuture
                    let right = homeWidgetParseISO(rhs.startAt) ?? homeWidgetParseISO(rhs.endAt) ?? .distantFuture
                    if left != right { return left < right }
                    return lhs.id < rhs.id
                }
                futureTotal += 1
            }
            return
        }
        guard index != nil else { return }
        futureTasks.removeAll { $0.id == task.id }
        futureTotal = max(futureTotal - 1, futureTasks.count)
    }

    private func syncUndatedTask(_ task: ScheduleTask) {
        let index = undatedTasks.firstIndex(where: { $0.id == task.id })
        if isTodoTaskUndated(task), task.status == "todo" || task.status == "doing" {
            if let index {
                undatedTasks[index] = task
            }
            return
        }
        guard index != nil else { return }
        undatedTasks.removeAll { $0.id == task.id }
    }

    private func applyTodoResponse(_ response: ItemResponse, fallback: ScheduleTask) {
        var updated = fallback
        updated.title = response.title
        updated.body = response.body
        updated.color = response.color
        updated.status = response.status
        updated.priority = response.priority
        updated.startAt = response.startAt
        updated.endAt = response.endAt
        updated.completedAt = response.completedAt
        updated.details = response.details
        updated.version = response.version
        updated.location = response.location
        replaceTodoTask(updated)
        ScreenNotificationManager.shared.scheduleDidChange(api: session.api)
        noteHomeWidgetBucketMembership(updated)
        patchHomeWidgetTask(updated)
        publishHomeWidgetTodos()
    }

    @MainActor
    private func rescheduleCalendarTask(_ task: ScheduleTask, newStart: Date, newEnd: Date) async {
        guard !updatingCalendarTaskIds.contains(task.id) else { return }
        guard let originalStart = ScheduleFormat.parseISO(task.startAt) else { return }
        let originalEnd = ScheduleFormat.parseISO(task.endAt) ?? originalStart.addingTimeInterval(3600)
        let newStartAt = RescheduleMath.iso8601(newStart)
        let newEndAt = RescheduleMath.iso8601(newEnd)
        if Calendar.current.isDate(newStart, equalTo: originalStart, toGranularity: .minute),
           Calendar.current.isDate(newEnd, equalTo: originalEnd, toGranularity: .minute) {
            return
        }

        updatingCalendarTaskIds.insert(task.id)
        let snapshot = task

        var optimisticTask = task
        optimisticTask.startAt = newStartAt
        optimisticTask.endAt = newEndAt
        replaceCalendarTask(optimisticTask)

        do {
            let response = try await session.api.request(
                "/workspaces/\(task.workspaceId)/projects/\(task.projectId)/items/\(task.id)",
                method: "PATCH",
                body: ItemUpdatePayload(
                    version: task.version,
                    title: task.title,
                    body: task.body,
                    color: task.color,
                    status: task.status,
                    priority: task.priority ?? "1",
                    startAt: newStartAt,
                    endAt: newEndAt,
                    completedAt: task.completedAt,
                    details: task.details,
                    assigneeUserId: task.assignee?.id,
                    participantUserIds: task.participants?.map(\.id) ?? [],
                    location: task.location,
                    locationLat: task.locationLat,
                    locationLng: task.locationLng,
                    targetWorkspaceId: nil,
                    targetProjectId: nil,
                    repeatKind: nil
                ),
                response: ItemResponse.self
            )
            applyCalendarResponse(response, fallback: optimisticTask)
        } catch {
            replaceCalendarTask(snapshot)
            showTip(error.localizedDescription)
        }
        updatingCalendarTaskIds.remove(task.id)
    }

    private func replaceCalendarTask(_ task: ScheduleTask) {
        for key in calendarCache.keys {
            guard let calendar = calendarCache[key] else { continue }
            let patched = patchTaskInCalendar(calendar, task: task)
            if patched.changed {
                calendarCache[key] = patched.calendar
            }
        }
        if let data = calendarData {
            let patched = patchTaskInCalendar(data, task: task)
            if patched.changed {
                calendarData = patched.calendar
            }
        }
    }

    private func patchTaskInCalendar(_ calendar: ScheduleCalendar, task: ScheduleTask) -> (calendar: ScheduleCalendar, changed: Bool) {
        var changed = false
        var dayDetail = calendar.day
        if let day = dayDetail, let index = day.items.firstIndex(where: { $0.id == task.id }) {
            var items = day.items
            items[index] = task
            dayDetail = CalendarDayDetail(key: day.key, weekday: day.weekday, items: items)
            changed = true
        }

        var weeks = calendar.weeks
        if let existingWeeks = weeks {
            weeks = existingWeeks.map { week in
                let segments = week.segments.map { segment in
                    guard segment.item.id == task.id else { return segment }
                    changed = true
                    return CalendarSegment(
                        item: task,
                        colStart: segment.colStart,
                        colSpan: segment.colSpan,
                        lane: segment.lane,
                        roundLeft: segment.roundLeft,
                        roundRight: segment.roundRight
                    )
                }
                return CalendarWeek(days: week.days, segments: segments)
            }
        }

        guard changed else { return (calendar, false) }
        return (
            ScheduleCalendar(
                view: calendar.view,
                anchor: calendar.anchor,
                month: calendar.month,
                year: calendar.year,
                weeks: weeks,
                months: calendar.months,
                day: dayDetail
            ),
            true
        )
    }

    private func applyCalendarResponse(_ response: ItemResponse, fallback: ScheduleTask) {
        var updated = fallback
        updated.title = response.title
        updated.body = response.body
        updated.color = response.color
        updated.status = response.status
        updated.priority = response.priority
        updated.startAt = response.startAt
        updated.endAt = response.endAt
        updated.completedAt = response.completedAt
        updated.details = response.details
        updated.version = response.version
        updated.location = response.location
        replaceCalendarTask(updated)
        ScreenNotificationManager.shared.scheduleDidChange(api: session.api)
    }

    private func parseNaturalLanguage(from text: String) async {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        isParsing = true
        defer { isParsing = false }
        do {
            let response = try await session.api.request(
                "/views/schedule/natural-language/parse",
                method: "POST",
                body: NaturalLanguageParsePayload(
                    text: value,
                    timezone: TimeZone.current.identifier,
                    referenceTime: ISO8601DateFormatter().string(from: Date()),
                    selectedDate: ScheduleFormat.dayKey(selectedDate)
                ),
                response: NaturalLanguageParseResponse.self
            )
            voiceParsedTask = VoiceParsedTask(response: response, spokenText: value)
        } catch {
            showTip(error.localizedDescription)
        }
    }

    private func showTip(_ message: String) {
        withAnimation(.easeOut(duration: 0.2)) { errorTip = message }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.4))
            guard errorTip == message else { return }
            withAnimation(.easeIn(duration: 0.2)) { errorTip = nil }
        }
    }
}

private struct VoiceParsedTask: Identifiable, Equatable {
    let response: NaturalLanguageParseResponse
    let spokenText: String
    var id: String { "\(response.id)|\(spokenText)" }
}

private struct ScheduleCreateSelection: Identifiable {
    let date: Date
    let hasExactTime: Bool
    var id: String { "\(date.timeIntervalSinceReferenceDate)-\(hasExactTime)" }
}

private struct DayScheduleView: View {
    let selectedDate: Date
    let daysByAnchor: [String: CalendarDayDetail]
    let stripStart: Date
    let onSelectDate: (Date) -> Void
    let onVisibleDate: (Date) -> Void
    let onStripStartChange: (Date) -> Void
    let onCreateTime: (Date) -> Void
    let onTaskTap: (ScheduleTask) -> Void
    let onReschedule: (ScheduleTask, Date, Date) -> Void
    @Binding var idleCollapseEnabled: Bool

    @State private var interaction: TimelineInteractionState
    @State private var pageOrigin: Date
    @State private var collapsePinToken = 0

    init(
        selectedDate: Date,
        daysByAnchor: [String: CalendarDayDetail],
        stripStart: Date,
        onSelectDate: @escaping (Date) -> Void,
        onVisibleDate: @escaping (Date) -> Void,
        onStripStartChange: @escaping (Date) -> Void,
        onCreateTime: @escaping (Date) -> Void,
        onTaskTap: @escaping (ScheduleTask) -> Void,
        onReschedule: @escaping (ScheduleTask, Date, Date) -> Void,
        idleCollapseEnabled: Binding<Bool>
    ) {
        let startOfDay = Calendar.current.startOfDay(for: selectedDate)
        self.selectedDate = selectedDate
        self.daysByAnchor = daysByAnchor
        self.stripStart = stripStart
        self.onSelectDate = onSelectDate
        self.onVisibleDate = onVisibleDate
        self.onStripStartChange = onStripStartChange
        self.onCreateTime = onCreateTime
        self.onTaskTap = onTaskTap
        self.onReschedule = onReschedule
        _idleCollapseEnabled = idleCollapseEnabled
        _interaction = State(initialValue: TimelineInteractionState(idleCollapseEnabled: idleCollapseEnabled.wrappedValue))
        _pageOrigin = State(initialValue: startOfDay)
    }

    private var selectedDayKey: String {
        ScheduleFormat.dayKey(selectedDate)
    }

    private var selectedDayTasks: [ScheduleTask] {
        daysByAnchor[selectedDayKey]?.items ?? []
    }

    private var pageKeys: [String] {
        timelinePageDayKeys(origin: pageOrigin)
    }

    var body: some View {
        VStack(spacing: 0) {
            DateStrip(
                selectedDate: selectedDate,
                onSelect: onSelectDate,
                visibleStart: stripStart,
                onVisibleStartChange: onStripStartChange
            )
                .padding(.horizontal, 12)
                .padding(.bottom, 4)

            AllDayRow(
                tasks: selectedDayTasks.filter(ScheduleFormat.isAllDay),
                onTaskTap: onTaskTap
            )
            .accessibilityIdentifier("calendar-day-all-day")

            IdleCollapseToggleBar(
                idleCollapseEnabled: interaction.idleCollapseEnabled,
                onToggle: toggleIdleCollapse
            )

            PagedTimelinePager(selectedKey: selectedDayKey, pageKeys: pageKeys, onSelectKey: selectPage) { dayKey in
                let date = ScheduleFormat.date(dayKey) ?? selectedDate
                HourPinnedTimelinePage(
                    isSelected: dayKey == selectedDayKey,
                    pinToken: collapsePinToken,
                    scrollDisabled: interaction.scrollDisabled,
                    targetId: pinHourTargetId(date: date, prefix: dayKey)
                ) {
                    DayTimelineSection(
                        date: date,
                        detail: daysByAnchor[dayKey],
                        onCreateTime: onCreateTime,
                        onTaskTap: onTaskTap,
                        onReschedule: onReschedule,
                        interaction: $interaction
                    )
                    .animation(nil, value: interaction.effectiveCollapse)
                }
            }
            .scrollDisabled(interaction.scrollDisabled)
            .onAppear {
                prepareTimelineInteraction()
            }
            .onDisappear {
                interaction.resetTransient()
            }
            .onChange(of: idleCollapseEnabled) { _, newValue in
                interaction.idleCollapseEnabled = newValue
            }
            .onChange(of: selectedDayKey) { _, _ in
                recenterOriginIfNeeded()
            }
            .accessibilityIdentifier("calendar-day-timeline")
            .accessibilityValue(selectedDayKey)
        }
    }

    private func selectPage(_ dayKey: String) -> String {
        guard let date = ScheduleFormat.date(dayKey) else { return dayKey }
        onVisibleDate(date)
        return dayKey
    }

    private func pinHourTargetId(date: Date, prefix: String) -> String {
        hourPinTargetId(isToday: Calendar.current.isDateInToday(date), prefix: prefix)
    }

    private func toggleIdleCollapse() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            interaction.toggleCollapse()
            idleCollapseEnabled = interaction.idleCollapseEnabled
            collapsePinToken += 1
        }
    }

    private func recenterOriginIfNeeded() {
        let start = Calendar.current.startOfDay(for: selectedDate)
        if CalendarInfiniteWindow.shouldRecenterDayAnchor(from: pageOrigin, to: start) {
            pageOrigin = start
        }
    }

    private func prepareTimelineInteraction() {
        interaction.idleCollapseEnabled = idleCollapseEnabled
        interaction.resetTransient()
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            interaction.armInteractions()
        }
    }
}

private struct DayTimelineSection: View {
    let date: Date
    let detail: CalendarDayDetail?
    let onCreateTime: (Date) -> Void
    let onTaskTap: (ScheduleTask) -> Void
    let onReschedule: (ScheduleTask, Date, Date) -> Void
    @Binding var interaction: TimelineInteractionState

    private var tasks: [ScheduleTask] { detail?.items ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 20)

            Text(ScheduleFormat.fullDateLabel(date))
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 40)
                .padding(.leading, 8)
                .accessibilityIdentifier("calendar-day-label-\(ScheduleFormat.dayKey(date))")

            Color.clear.frame(height: 20)

            TimelineGrid(
                days: [date],
                tasks: tasks.filter { !ScheduleFormat.isAllDay($0) },
                anchorPrefix: ScheduleFormat.dayKey(date),
                onCreateTime: onCreateTime,
                onTaskTap: onTaskTap,
                onReschedule: onReschedule,
                interaction: $interaction
            )
        }
    }
}

private struct WeekScheduleView: View {
    let selectedDate: Date
    let weeksByAnchor: [String: CalendarWeek]
    let stripStart: Date
    let onVisibleWeek: (Date) -> Void
    let onStripStartChange: (Date) -> Void
    let onCreateTime: (Date) -> Void
    let onTaskTap: (ScheduleTask) -> Void
    let onReschedule: (ScheduleTask, Date, Date) -> Void
    @Binding var idleCollapseEnabled: Bool

    @State private var interaction: TimelineInteractionState
    @State private var pagingAnchor: WeekPagingAnchor
    @State private var pagingReanchorToken = 0
    @State private var pageCorrectionKey: String?
    @State private var pageCorrectionToken = 0
    @State private var suppressPageSelection = false
    @State private var suppressToken = 0
    @State private var collapsePinToken = 0

    init(
        selectedDate: Date,
        weeksByAnchor: [String: CalendarWeek],
        stripStart: Date,
        onVisibleWeek: @escaping (Date) -> Void,
        onStripStartChange: @escaping (Date) -> Void,
        onCreateTime: @escaping (Date) -> Void,
        onTaskTap: @escaping (ScheduleTask) -> Void,
        onReschedule: @escaping (ScheduleTask, Date, Date) -> Void,
        idleCollapseEnabled: Binding<Bool>
    ) {
        self.selectedDate = selectedDate
        self.weeksByAnchor = weeksByAnchor
        self.stripStart = stripStart
        self.onVisibleWeek = onVisibleWeek
        self.onStripStartChange = onStripStartChange
        self.onCreateTime = onCreateTime
        self.onTaskTap = onTaskTap
        self.onReschedule = onReschedule
        _idleCollapseEnabled = idleCollapseEnabled
        _interaction = State(initialValue: TimelineInteractionState(idleCollapseEnabled: idleCollapseEnabled.wrappedValue))
        _pagingAnchor = State(
            initialValue: WeekPagingAnchor(
                weekContaining: selectedDate,
                calendar: TimiaWeekCalendar.calendar()
            )
        )
    }

    private var visibleWeekStart: Date {
        ScheduleFormat.week(containing: selectedDate).first ?? selectedDate
    }

    private var visibleWeek: CalendarWeek? {
        weeksByAnchor[ScheduleFormat.weekKey(visibleWeekStart)]
    }

    private var visibleWeekDays: [Date] {
        if let values = visibleWeek?.days.compactMap({ ScheduleFormat.date($0.key) }), values.count == 7 {
            return values
        }
        return ScheduleFormat.week(containing: visibleWeekStart)
    }

    private var selectedWeekKey: String {
        ScheduleFormat.weekKey(visibleWeekStart)
    }

    private var pageKeys: [String] {
        pagingAnchor.pageKeys(calendar: TimiaWeekCalendar.calendar())
    }

    var body: some View {
        VStack(spacing: 0) {
            PagedWeekHeader(
                selectedDate: selectedDate,
                visibleStart: stripStart,
                onVisibleStartChange: onStripStartChange
            )

            WeekAllDayRow(
                days: visibleWeekDays,
                segments: visibleWeek?.segments ?? [],
                onTaskTap: onTaskTap
            )
            .accessibilityIdentifier("calendar-week-all-day")

            IdleCollapseToggleBar(
                idleCollapseEnabled: interaction.idleCollapseEnabled,
                onToggle: toggleIdleCollapse
            )

            PagedTimelinePager(
                selectedKey: selectedWeekKey,
                pageKeys: pageKeys,
                suppressSelection: suppressPageSelection,
                onSelectKey: selectPage
            ) { weekKey in
                let weekStart = ScheduleFormat.date(weekKey) ?? visibleWeekStart
                HourPinnedTimelinePage(
                    isSelected: weekKey == selectedWeekKey,
                    pinToken: collapsePinToken,
                    scrollDisabled: interaction.scrollDisabled,
                    targetId: pinHourTargetId(weekStart: weekStart, prefix: weekKey)
                ) {
                    WeekTimelineSection(
                        weekStart: weekStart,
                        week: weeksByAnchor[weekKey],
                        onCreateTime: onCreateTime,
                        onTaskTap: onTaskTap,
                        onReschedule: onReschedule,
                        interaction: $interaction
                    )
                    .animation(nil, value: interaction.effectiveCollapse)
                }
            }
            .scrollDisabled(interaction.scrollDisabled)
            .onAppear {
                prepareTimelineInteraction()
            }
            .onDisappear {
                interaction.resetTransient()
            }
            .onChange(of: idleCollapseEnabled) { _, newValue in
                interaction.idleCollapseEnabled = newValue
            }
            .onChange(of: selectedWeekKey) { _, newKey in
                if pageCorrectionKey != newKey {
                    pageCorrectionKey = nil
                }
                schedulePagingReanchor(for: newKey)
            }
            .onChange(of: ScheduleFormat.weekKey(stripStart)) { _, newWeekKey in
                guard let target = weekTimelineTarget(
                    stripStart: ScheduleFormat.date(newWeekKey) ?? stripStart,
                    displayedDate: selectedDate,
                    calendar: TimiaWeekCalendar.calendar()
                ) else {
                    return
                }
                onVisibleWeek(target)
            }
            .accessibilityIdentifier("calendar-week-timeline")
        }
    }

    private func selectPage(_ reportedKey: String) -> String {
        if let pageCorrectionKey {
            return pageCorrectionKey
        }
        let calendar = TimiaWeekCalendar.calendar()
        switch classifyWeekPageReport(
            currentKey: selectedWeekKey,
            reportedKey: reportedKey,
            calendar: calendar
        ) {
        case .unchanged:
            return selectedWeekKey
        case .step(let key):
            // A two-week report collapses to one step. Hold that week as the
            // base so the extra page cannot immediately become the next swipe.
            if key != reportedKey {
                armPageCorrection(key)
            }
            if let date = ScheduleFormat.date(key) {
                onVisibleWeek(date)
            }
            return key
        case .resetTo(let key):
            return key
        }
    }

    private func armPageCorrection(_ key: String) {
        pageCorrectionKey = key
        pageCorrectionToken += 1
        let token = pageCorrectionToken
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            guard token == pageCorrectionToken, pageCorrectionKey == key else { return }
            pageCorrectionKey = nil
        }
    }

    private func pinHourTargetId(weekStart: Date, prefix: String) -> String {
        let includesToday = ScheduleFormat.week(containing: weekStart)
            .contains(where: Calendar.current.isDateInToday)
        return hourPinTargetId(isToday: includesToday, prefix: prefix)
    }

    private func toggleIdleCollapse() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            interaction.toggleCollapse()
            idleCollapseEnabled = interaction.idleCollapseEnabled
            collapsePinToken += 1
        }
    }

    private func prepareTimelineInteraction() {
        interaction.idleCollapseEnabled = idleCollapseEnabled
        interaction.resetTransient()
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            interaction.armInteractions()
        }
    }

    /// Wait until the paging animation finishes, then make the visible week the
    /// origin of the next swipe. Shifting the page window mid-gesture applies
    /// the same one-week delta a second time.
    private func schedulePagingReanchor(for weekKey: String) {
        pagingReanchorToken += 1
        let token = pagingReanchorToken
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(380))
            guard token == pagingReanchorToken, selectedWeekKey == weekKey else { return }
            recenterOriginIfNeeded()
        }
    }

    private func recenterOriginIfNeeded() {
        let calendar = TimiaWeekCalendar.calendar()
        var anchor = pagingAnchor
        anchor.settle(on: selectedDate, calendar: calendar)
        guard !calendar.isDate(anchor.origin, inSameDayAs: pagingAnchor.origin) else { return }
        suppressToken += 1
        let token = suppressToken
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            pagingAnchor = anchor
            // The visible week is now the center page. Ignore the index shift
            // the scroll view may report while it catches up to that id.
            suppressPageSelection = true
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard token == suppressToken else { return }
            suppressPageSelection = false
        }
    }
}

private struct WeekTimelineSection: View {
    let weekStart: Date
    let week: CalendarWeek?
    let onCreateTime: (Date) -> Void
    let onTaskTap: (ScheduleTask) -> Void
    let onReschedule: (ScheduleTask, Date, Date) -> Void
    @Binding var interaction: TimelineInteractionState

    private var days: [Date] {
        if let values = week?.days.compactMap({ ScheduleFormat.date($0.key) }), values.count == 7 {
            return values
        }
        return ScheduleFormat.week(containing: weekStart)
    }

    private var tasks: [ScheduleTask] {
        var seen = Set<String>()
        return (week?.segments ?? []).compactMap { segment in
            seen.insert(segment.item.id).inserted ? segment.item : nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 20)

            Text(ScheduleFormat.weekLabel(weekStart))
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 40)
                .padding(.leading, 8)
                .accessibilityIdentifier("calendar-week-label-\(ScheduleFormat.weekKey(weekStart))")

            Color.clear.frame(height: 20)

            TimelineGrid(
                days: days,
                tasks: tasks.filter { !ScheduleFormat.isAllDay($0) },
                anchorPrefix: ScheduleFormat.weekKey(weekStart),
                onCreateTime: onCreateTime,
                onTaskTap: onTaskTap,
                onReschedule: onReschedule,
                interaction: $interaction
            )
        }
    }
}

private struct PagedTimelinePager<Page: View>: View {
    let selectedKey: String
    let pageKeys: [String]
    var suppressSelection = false
    let onSelectKey: (String) -> String
    @ViewBuilder let page: (String) -> Page

    /// Owned by the scroll view. Parent `selectedKey` must not be written back
    /// into this binding during a finger swipe, or the same page delta is applied twice.
    @State private var positionedKey: String?
    @State private var ignorePagingUntil = Date.distantPast
    @State private var didSettleInitialPosition = false

    init(
        selectedKey: String,
        pageKeys: [String],
        suppressSelection: Bool = false,
        onSelectKey: @escaping (String) -> String,
        @ViewBuilder page: @escaping (String) -> Page
    ) {
        self.selectedKey = selectedKey
        self.pageKeys = pageKeys
        self.suppressSelection = suppressSelection
        self.onSelectKey = onSelectKey
        self.page = page
        _positionedKey = State(initialValue: selectedKey)
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(pageKeys, id: \.self) { key in
                        page(key)
                            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                            .clipped()
                            .id(key)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $positionedKey)
            .scrollIndicators(.hidden)
            .onAppear {
                pin(selectedKey)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(200))
                    if positionedKey != selectedKey {
                        pin(selectedKey)
                    }
                    didSettleInitialPosition = true
                }
            }
            .onChange(of: positionedKey) { _, newKey in
                guard let newKey else { return }
                guard didSettleInitialPosition else {
                    pin(selectedKey)
                    return
                }
                if suppressSelection || Date() < ignorePagingUntil {
                    pin(selectedKey)
                    return
                }
                guard newKey != selectedKey else { return }
                let resolved = onSelectKey(newKey)
                guard resolved != newKey else { return }
                pin(resolved)
            }
            .onChange(of: selectedKey) { _, newKey in
                guard positionedKey != newKey else { return }
                pin(newKey)
            }
            .onChange(of: pageKeys) { _, keys in
                ignorePagingUntil = Date().addingTimeInterval(0.35)
                guard keys.contains(selectedKey) else { return }
                pin(selectedKey)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func pin(_ key: String) {
        guard positionedKey != key else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            positionedKey = key
        }
    }
}

private func hourPinTargetId(isToday: Bool, prefix: String) -> String {
    let targetHour = isToday
        ? max(Calendar.current.component(.hour, from: Date()) - 1, 0)
        : 8
    return "\(prefix)-hour-\(targetHour)"
}

private struct HourPinnedTimelinePage<Content: View>: View {
    let isSelected: Bool
    let pinToken: Int
    let scrollDisabled: Bool
    let targetId: String
    @ViewBuilder let content: () -> Content

    @State private var didInitialPin = false
    @State private var applyPinToken = 0

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                content()
            }
            .scrollIndicators(.hidden)
            .scrollDisabled(scrollDisabled)
            .onChange(of: applyPinToken) { _, token in
                guard token > 0 else { return }
                proxy.scrollTo(targetId, anchor: .top)
            }
            .task {
                guard isSelected, !didInitialPin else { return }
                didInitialPin = true
                await schedulePin()
            }
            .onChange(of: isSelected) { _, selected in
                guard selected, !didInitialPin else { return }
                didInitialPin = true
                Task { await schedulePin() }
            }
            .onChange(of: pinToken) { _, token in
                guard token > 0, isSelected else { return }
                Task { await schedulePin() }
            }
        }
    }

    @MainActor
    private func schedulePin() async {
        try? await Task.sleep(for: .milliseconds(80))
        applyPinToken += 1
        try? await Task.sleep(for: .milliseconds(120))
    }
}

private struct DateStrip: View {
    let selectedDate: Date
    let onSelect: (Date) -> Void
    var visibleStart: Date? = nil
    var onVisibleStartChange: ((Date) -> Void)? = nil
    var dayPriorityCounts: [String: DateStripDayPriorityCounts] = [:]

    var body: some View {
        if let visibleStart, let onVisibleStartChange {
            SlidingDateStrip(
                selectedDate: selectedDate,
                visibleStart: visibleStart,
                onSelect: onSelect,
                onVisibleStartChange: onVisibleStartChange,
                dayPriorityCounts: dayPriorityCounts
            )
        } else {
            DateStripRow(
                days: weekDaysContaining(selectedDate),
                selectedDate: selectedDate,
                onSelect: onSelect,
                dayPriorityCounts: dayPriorityCounts
            )
        }
    }
}

private struct SlidingDateStrip: View {
    let selectedDate: Date
    let visibleStart: Date
    let onSelect: (Date) -> Void
    let onVisibleStartChange: (Date) -> Void
    var dayPriorityCounts: [String: DateStripDayPriorityCounts] = [:]

    private let radius = 180

    @State private var origin: Date
    @State private var settledStart: Date
    @State private var jumpTarget: Date?
    @State private var ignoreStartReportingUntil = Date.distantPast

    init(
        selectedDate: Date,
        visibleStart: Date,
        onSelect: @escaping (Date) -> Void,
        onVisibleStartChange: @escaping (Date) -> Void,
        dayPriorityCounts: [String: DateStripDayPriorityCounts] = [:]
    ) {
        self.selectedDate = selectedDate
        self.visibleStart = visibleStart
        self.onSelect = onSelect
        self.onVisibleStartChange = onVisibleStartChange
        self.dayPriorityCounts = dayPriorityCounts
        let start = Calendar.current.startOfDay(for: visibleStart)
        _origin = State(initialValue: start)
        _settledStart = State(initialValue: start)
    }

    var body: some View {
        // Continuous horizontal scroll with per-day snap. Leading day == visibleStart.
        // Whole-week jumps update `visibleStart` first; pin that id to the leading
        // edge and ignore in-flight per-day reports so the new cycle is not eaten
        // (new day stuck on the trailing edge).
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 7) {
                    ForEach(dateStripDayKeys(origin: origin, radius: radius), id: \.self) { key in
                        let date = dateFromDayKey(key) ?? origin
                        DateStripDayCell(
                            date: date,
                            selectedDate: selectedDate,
                            onSelect: onSelect,
                            priorityCounts: dayPriorityCounts[key] ?? DateStripDayPriorityCounts()
                        )
                            .containerRelativeFrame(.horizontal, count: 7, span: 1, spacing: 7)
                            .frame(height: 54)
                            .id(key)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: visibleStartBinding, anchor: .leading)
            .frame(height: 54)
            .accessibilityIdentifier("week-date-strip")
            .onChange(of: visibleStart) { oldStart, newStart in
                let start = Calendar.current.startOfDay(for: newStart)
                if dateStripShouldIgnoreScrollReporting(from: oldStart, to: start) {
                    ignoreStartReportingUntil = Date().addingTimeInterval(0.45)
                    jumpTarget = start
                    proxy.scrollTo(ScheduleFormat.dayKey(start), anchor: .leading)
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(150))
                        guard Calendar.current.isDate(start, inSameDayAs: Calendar.current.startOfDay(for: visibleStart)) else {
                            return
                        }
                        settledStart = start
                        jumpTarget = nil
                    }
                } else {
                    settledStart = start
                }
                if dateStripNeedsReanchor(visibleStart: start, origin: origin, radius: radius) {
                    origin = start
                }
            }
        }
    }

    private var visibleStartBinding: Binding<String?> {
        Binding(
            get: { ScheduleFormat.dayKey(Calendar.current.startOfDay(for: visibleStart)) },
            set: { newKey in
                guard Date() >= ignoreStartReportingUntil,
                      let newKey, let date = dateFromDayKey(newKey) else { return }
                let start = Calendar.current.startOfDay(for: date)
                let current = Calendar.current.startOfDay(for: visibleStart)
                if Calendar.current.isDate(start, inSameDayAs: current) {
                    settledStart = current
                    jumpTarget = nil
                    return
                }
                guard dateStripShouldCommitScrolledStart(
                    proposedStart: start,
                    visibleStart: current,
                    settledStart: settledStart,
                    jumpTarget: jumpTarget
                ) else { return }
                jumpTarget = nil
                settledStart = start
                onVisibleStartChange(start)
            }
        )
    }
}

private struct DateStripRow: View {
    let days: [Date]
    let selectedDate: Date
    let onSelect: (Date) -> Void
    var dayPriorityCounts: [String: DateStripDayPriorityCounts] = [:]

    var body: some View {
        HStack(spacing: 7) {
            ForEach(days, id: \.self) { date in
                DateStripDayCell(
                    date: date,
                    selectedDate: selectedDate,
                    onSelect: onSelect,
                    priorityCounts: dayPriorityCounts[ScheduleFormat.dayKey(date)] ?? DateStripDayPriorityCounts()
                )
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
            }
        }
    }
}

private struct DateStripDayCell: View {
    let date: Date
    let selectedDate: Date
    let onSelect: (Date) -> Void
    var priorityCounts: DateStripDayPriorityCounts = DateStripDayPriorityCounts()

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.showLunarCalendar) private var showLunarCalendar

    private let cornerRadius: CGFloat = 14
    private let selectedBorderWidth: CGFloat = 3.5

    private var shares: [DateStripPriorityShare] { priorityCounts.shares }

    var body: some View {
        let selected = Calendar.current.isDate(date, inSameDayAs: selectedDate)
        let secondary = CalendarCulture.secondaryLabel(
            on: ScheduleFormat.dayKey(date),
            showLunarCalendar: showLunarCalendar
        )
        Button { onSelect(date) } label: {
            VStack(spacing: 2) {
                Text(ScheduleFormat.weekdayLetter(date))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(date, format: .dateTime.day())
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                if let secondary {
                    Text(secondary)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.top, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                dateStripDayBackground(selected: selected)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(
            selected ? "calendar-selected-date" : "calendar-date-\(ScheduleFormat.dayKey(date))"
        )
        .accessibilityValue(ScheduleFormat.dayKey(date))
        .accessibilityHint(priorityCounts.total > 0 ? "有任务" : "")
    }

    private func dateStripDayBackground(selected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        return ZStack {
            shape.fill(TimiaTheme.field)
            if !shares.isEmpty {
                DateStripPriorityBands(shares: shares, colorScheme: colorScheme)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(shape)
                shape.fill(dateStripGlassSheen)
                    .allowsHitTesting(false)
            }
            if selected {
                shape.strokeBorder(selectionStroke, lineWidth: selectedBorderWidth)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Light-mode mock uses a black frame. Dark mode uses white so the ring stays visible.
    private var selectionStroke: Color {
        colorScheme == .dark ? .white : .black
    }

    private var dateStripGlassSheen: LinearGradient {
        let highlight = colorScheme == .dark ? 0.16 : 0.28
        let mid = colorScheme == .dark ? 0.05 : 0.08
        return LinearGradient(
            stops: [
                .init(color: Color.white.opacity(highlight), location: 0),
                .init(color: Color.white.opacity(mid), location: 0.34),
                .init(color: Color.white.opacity(0), location: 0.78)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

/// Full-card vertical bands. Heights are each priority's share of that day's tasks.
private struct DateStripPriorityBands: View {
    let shares: [DateStripPriorityShare]
    let colorScheme: ColorScheme

    var body: some View {
        DateStripPriorityBandLayout(fractions: shares.map(\.fraction)) {
            ForEach(shares) { share in
                Rectangle().fill(bandColor(share.band))
            }
        }
    }

    private func bandColor(_ band: SchedulePriorityBand) -> Color {
        Color(
            hex: SchedulePriorityAccent.palette(
                for: band,
                isDark: colorScheme == .dark
            ).background
        )
    }
}

private struct DateStripPriorityBandLayout: Layout {
    let fractions: [Double]

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for index in subviews.indices {
            let height: CGFloat
            if index == subviews.count - 1 {
                height = max(bounds.maxY - y, 0)
            } else {
                let fraction = index < fractions.count ? fractions[index] : 0
                height = max(bounds.height * CGFloat(fraction), 0)
            }
            subviews[index].place(
                at: CGPoint(x: bounds.minX, y: y),
                proposal: ProposedViewSize(width: bounds.width, height: height)
            )
            y += height
        }
    }
}

private struct PagedWeekHeader: View {
    let selectedDate: Date
    let visibleStart: Date
    let onVisibleStartChange: (Date) -> Void

    @State private var pagingAnchor: WeekPagingAnchor
    @State private var positionedKey: String?
    @State private var settledKey: String
    @State private var externalTargetKey: String?
    @State private var pageCorrectionKey: String?
    @State private var pageCorrectionToken = 0
    @State private var reanchorPinKey: String?
    @State private var reanchorToken = 0

    private var weekCalendar: Calendar { TimiaWeekCalendar.calendar() }

    init(
        selectedDate: Date,
        visibleStart: Date,
        onVisibleStartChange: @escaping (Date) -> Void
    ) {
        self.selectedDate = selectedDate
        self.visibleStart = visibleStart
        self.onVisibleStartChange = onVisibleStartChange
        let calendar = TimiaWeekCalendar.calendar()
        let anchor = WeekPagingAnchor(weekContaining: visibleStart, calendar: calendar)
        let key = calendarDayKey(anchor.origin, calendar: calendar)
        _pagingAnchor = State(initialValue: anchor)
        _positionedKey = State(initialValue: key)
        _settledKey = State(initialValue: key)
    }

    var body: some View {
        // Finger swipes update `positionedKey` only. A second scroll — the old
        // 7-day `scrollTo` — pushed the strip one extra week and left the next
        // gesture based on the week paging started from.
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 0) {
                ForEach(weekKeys, id: \.self) { key in
                    WeekHeader(
                        days: dateStripDays(
                            starting: dateFromDayKey(key, calendar: weekCalendar) ?? visibleStart,
                            calendar: weekCalendar
                        ),
                        selectedDate: selectedDate
                    )
                        .containerRelativeFrame(.horizontal)
                        .id(key)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $positionedKey, anchor: .leading)
        .frame(height: 50)
        .accessibilityIdentifier("calendar-week-date-strip")
        .onChange(of: positionedKey) { _, newKey in
            handlePositionedKey(newKey)
        }
        .onChange(of: visibleWeekKey) { _, newKey in
            followVisibleWeek(newKey)
        }
    }

    private var weekKeys: [String] {
        pagingAnchor.pageKeys(offsets: -52...52, calendar: weekCalendar)
    }

    private var visibleWeekKey: String {
        calendarDayKey(
            dateStripStartForWeek(containing: visibleStart, calendar: weekCalendar),
            calendar: weekCalendar
        )
    }

    private func handlePositionedKey(_ newKey: String?) {
        guard let newKey else { return }
        if let reanchorPinKey {
            if newKey != reanchorPinKey {
                pin(reanchorPinKey)
            }
            return
        }
        if let pageCorrectionKey {
            if newKey != pageCorrectionKey {
                pin(pageCorrectionKey)
            }
            return
        }
        if let externalTargetKey {
            if newKey != externalTargetKey {
                pin(externalTargetKey)
                return
            }
            settledKey = externalTargetKey
            if let weekStart = dateFromDayKey(externalTargetKey, calendar: weekCalendar) {
                scheduleReanchor(to: weekStart, key: externalTargetKey, clearExternalTarget: true)
            }
            return
        }

        switch classifyWeekPageReport(
            currentKey: settledKey,
            reportedKey: newKey,
            calendar: weekCalendar
        ) {
        case .unchanged:
            if let weekStart = dateFromDayKey(settledKey, calendar: weekCalendar) {
                scheduleReanchor(to: weekStart, key: settledKey, clearExternalTarget: false)
            }
        case .step(let key):
            if key != newKey {
                armPageCorrection(key)
                pin(key)
            }
            guard let weekStart = dateFromDayKey(key, calendar: weekCalendar) else { return }
            settledKey = key
            scheduleReanchor(to: weekStart, key: key, clearExternalTarget: false)
            guard key != visibleWeekKey else { return }
            onVisibleStartChange(weekStart)
        case .resetTo(let key):
            pin(key)
        }
    }

    private func armPageCorrection(_ key: String) {
        pageCorrectionKey = key
        pageCorrectionToken += 1
        let token = pageCorrectionToken
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            guard token == pageCorrectionToken, pageCorrectionKey == key else { return }
            pageCorrectionKey = nil
        }
    }

    private func pin(_ key: String) {
        guard positionedKey != key else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            positionedKey = key
        }
    }

    private func followVisibleWeek(_ newKey: String) {
        let visible = dateFromDayKey(newKey, calendar: weekCalendar) ?? visibleStart
        let positioned = positionedKey.flatMap { dateFromDayKey($0, calendar: weekCalendar) }
        guard weekHeaderNeedsProgrammaticScroll(
            visibleStart: visible,
            positionedStart: positioned,
            calendar: weekCalendar
        ) else {
            externalTargetKey = nil
            if pageCorrectionKey != newKey {
                pageCorrectionKey = nil
            }
            settledKey = newKey
            if let weekStart = dateFromDayKey(newKey, calendar: weekCalendar) {
                scheduleReanchor(to: weekStart, key: newKey, clearExternalTarget: false)
            }
            return
        }
        if pageCorrectionKey != newKey {
            pageCorrectionKey = nil
        }
        externalTargetKey = newKey
        settledKey = newKey
        pin(newKey)
    }

    private func scheduleReanchor(to weekStart: Date, key: String, clearExternalTarget: Bool) {
        reanchorToken += 1
        let token = reanchorToken
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(380))
            guard token == reanchorToken, positionedKey == key else { return }
            if clearExternalTarget {
                externalTargetKey = nil
            }
            reanchor(to: weekStart, key: key)
        }
    }

    private func reanchor(to weekStart: Date, key: String) {
        var anchor = pagingAnchor
        anchor.settle(on: weekStart, calendar: weekCalendar)
        guard !weekCalendar.isDate(anchor.origin, inSameDayAs: pagingAnchor.origin) else { return }
        reanchorPinKey = key
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            pagingAnchor = anchor
            positionedKey = key
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard reanchorPinKey == key else { return }
            reanchorPinKey = nil
        }
    }
}

private struct WeekHeader: View {
    @Environment(\.showLunarCalendar) private var showLunarCalendar

    let days: [Date]
    let selectedDate: Date

    var body: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: 48, height: 48)
            ForEach(days, id: \.self) { date in
                let isToday = Calendar.current.isDateInToday(date)
                let selected = Calendar.current.isDate(date, inSameDayAs: selectedDate)
                let key = ScheduleFormat.dayKey(date)
                let secondary = CalendarCulture.secondaryLabel(on: key, showLunarCalendar: showLunarCalendar)
                VStack(spacing: 1) {
                    Text(ScheduleFormat.weekdayLetter(date))
                        .font(.system(size: 10, weight: .semibold))
                    Text(date, format: .dateTime.day())
                        .font(.subheadline.bold())
                    if let secondary {
                        Text(secondary)
                            .font(.system(size: 9))
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(selected ? .white : .primary)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(selected ? Color.primary.opacity(0.76) : .clear, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("calendar-week-date-\(key)")
                .accessibilityValue(isToday ? "今天" : key)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .frame(height: 48)
        .padding(.trailing, 6)
        .padding(.bottom, 2)
        .background(TimiaTheme.surface)
    }
}

private struct AllDayRow: View {
    @Environment(\.colorScheme) private var colorScheme

    let tasks: [ScheduleTask]
    let onTaskTap: (ScheduleTask) -> Void

    private let taskHeight: CGFloat = 30
    private let taskSpacing: CGFloat = 4

    private var rowHeight: CGFloat {
        guard !tasks.isEmpty else { return 40 }
        return max(
            40,
            CGFloat(tasks.count) * taskHeight
                + CGFloat(max(tasks.count - 1, 0)) * taskSpacing
                + 10
        )
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Text("全天")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.leading, 8)
                .padding(.top, 12)
                .frame(width: 48, alignment: .leading)

            VStack(spacing: taskSpacing) {
                if tasks.isEmpty {
                    Text("暂无全天任务")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, minHeight: taskHeight, alignment: .leading)
                } else {
                    ForEach(tasks) { task in
                        let style = SchedulePriorityStyle(task: task, colorScheme: colorScheme)
                        let isCompleted = isCalendarTaskCompleted(task.status)
                        Button { onTaskTap(task) } label: {
                            Text(task.title)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .thickStrikethrough(isCompleted)
                                .opacity(isCompleted ? 0.7 : 1)
                                .foregroundStyle(style.foreground)
                                .padding(.horizontal, 9)
                                .frame(maxWidth: .infinity, minHeight: taskHeight, alignment: .leading)
                                .background {
                                    CalendarCompletedCardFill(
                                        color: style.background,
                                        isCompleted: isCompleted,
                                        cornerRadius: 8
                                    )
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.vertical, 5)
            .padding(.trailing, 6)
        }
        .frame(height: rowHeight, alignment: .top)
    }
}

private struct WeekAllDayRow: View {
    @Environment(\.colorScheme) private var colorScheme

    let days: [Date]
    let segments: [CalendarSegment]
    let onTaskTap: (ScheduleTask) -> Void

    private let taskHeight: CGFloat = 30
    private let taskSpacing: CGFloat = 4

    private var tasksByDay: [[ScheduleTask]] {
        days.indices.map(tasks(for:))
    }

    private var rowHeight: CGFloat {
        let maximumTaskCount = tasksByDay.map(\.count).max() ?? 0
        guard maximumTaskCount > 0 else { return 40 }
        return max(
            40,
            CGFloat(maximumTaskCount) * taskHeight
                + CGFloat(max(maximumTaskCount - 1, 0)) * taskSpacing
                + 10
        )
    }

    var body: some View {
        let tasksByDay = tasksByDay

        HStack(alignment: .top, spacing: 0) {
            Text("全天")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.leading, 8)
                .padding(.top, 12)
                .frame(width: 48, alignment: .leading)

            HStack(alignment: .top, spacing: 0) {
                ForEach(days.indices, id: \.self) { dayIndex in
                    let dayTasks = tasksByDay[dayIndex]

                    VStack(spacing: taskSpacing) {
                        ForEach(dayTasks) { task in
                            let style = SchedulePriorityStyle(task: task, colorScheme: colorScheme)
                            let isCompleted = isCalendarTaskCompleted(task.status)
                            Button { onTaskTap(task) } label: {
                                Text(task.title)
                                    .lineLimit(1)
                                    .font(.system(size: 9, weight: .medium))
                                    .thickStrikethrough(isCompleted)
                                    .opacity(isCompleted ? 0.7 : 1)
                                    .foregroundStyle(style.foreground)
                                    .padding(.horizontal, 3)
                                    .frame(maxWidth: .infinity, minHeight: taskHeight, alignment: .leading)
                                    .background {
                                        CalendarCompletedCardFill(
                                            color: style.background,
                                            isCompleted: isCompleted,
                                            cornerRadius: 5
                                        )
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 2)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier(
                        "calendar-week-all-day-\(ScheduleFormat.dayKey(days[dayIndex]))"
                    )
                    .accessibilityValue(
                        dayTasks.isEmpty ? "无全天任务" : dayTasks.map(\.title).joined(separator: "，")
                    )
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.trailing, 6)
        }
        .frame(height: rowHeight, alignment: .top)
    }

    private func tasks(for dayIndex: Int) -> [ScheduleTask] {
        var seen = Set<String>()
        return segments.compactMap { segment in
            let column = dayIndex + 1
            guard ScheduleFormat.isAllDay(segment.item),
                  column >= segment.colStart,
                  column < segment.colStart + segment.colSpan,
                  seen.insert(segment.item.id).inserted else {
                return nil
            }
            return segment.item
        }
    }
}

enum TimelineOverlapLayout {
    struct Item: Equatable {
        let id: String
        let dayIndex: Int
        let startMinutes: Int
        let durationMinutes: Int

        var endMinutes: Int { startMinutes + durationMinutes }
    }

    struct Lane: Equatable {
        let index: Int
        let count: Int
    }

    static func lanes(for items: [Item]) -> [String: Lane] {
        var result: [String: Lane] = [:]
        let itemsByDay = Dictionary(grouping: items, by: \.dayIndex)

        for dayItems in itemsByDay.values {
            let sortedItems = dayItems.sorted {
                if $0.startMinutes != $1.startMinutes {
                    return $0.startMinutes < $1.startMinutes
                }
                if $0.durationMinutes != $1.durationMinutes {
                    return $0.durationMinutes > $1.durationMinutes
                }
                return $0.id < $1.id
            }

            var group: [(item: Item, laneIndex: Int)] = []
            var laneEndMinutes: [Int] = []
            var groupEndMinutes = 0

            func commitGroup() {
                let laneCount = max(laneEndMinutes.count, 1)
                for entry in group {
                    result[entry.item.id] = Lane(index: entry.laneIndex, count: laneCount)
                }
            }

            for item in sortedItems {
                if !group.isEmpty, item.startMinutes >= groupEndMinutes {
                    commitGroup()
                    group.removeAll(keepingCapacity: true)
                    laneEndMinutes.removeAll(keepingCapacity: true)
                }

                let availableLane = laneEndMinutes.firstIndex { $0 <= item.startMinutes }
                let laneIndex: Int
                if let availableLane {
                    laneIndex = availableLane
                    laneEndMinutes[availableLane] = item.endMinutes
                } else {
                    laneIndex = laneEndMinutes.count
                    laneEndMinutes.append(item.endMinutes)
                }

                group.append((item, laneIndex))
                groupEndMinutes = max(groupEndMinutes, item.endMinutes)
            }

            if !group.isEmpty {
                commitGroup()
            }
        }

        return result
    }
}

private struct IdleCollapseToggleBar: View {
    let idleCollapseEnabled: Bool
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onToggle) {
                IdleCollapseIcon()
                    .frame(width: 16, height: 20)
                    .foregroundStyle(.secondary)
                    .frame(width: 48, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("calendar-idle-collapse-toggle")
            .accessibilityLabel(IdleCollapseToggleStyle.accessibilityLabel(collapseEnabled: idleCollapseEnabled))
            .accessibilityValue(IdleCollapseToggleStyle.accessibilityValue(collapseEnabled: idleCollapseEnabled))
            Spacer(minLength: 0)
        }
        .padding(.bottom, 2)
    }
}

private struct IdleGapBar: View {
    var topRadius: CGFloat = TimelineIdleChrome.gapCornerRadius
    var bottomRadius: CGFloat = TimelineIdleChrome.gapCornerRadius

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: topRadius,
            bottomLeadingRadius: bottomRadius,
            bottomTrailingRadius: bottomRadius,
            topTrailingRadius: topRadius,
            style: .continuous
        )
    }

    var body: some View {
        shape
            .fill(Color.secondary.opacity(0.08))
            .overlay {
                shape.stroke(TimiaTheme.border.opacity(0.35), lineWidth: 0.7)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct TimelineGrid: View {
    @Environment(\.colorScheme) private var colorScheme

    let days: [Date]
    let tasks: [ScheduleTask]
    var anchorPrefix: String? = nil
    let onCreateTime: (Date) -> Void
    let onTaskTap: (ScheduleTask) -> Void
    var onReschedule: ((ScheduleTask, Date, Date) -> Void)? = nil
    @Binding var interaction: TimelineInteractionState

    @State private var draggingTaskID: String?
    @State private var dragSnapMinutes: Int?
    @State private var dragDayIndex = 0
    @State private var dragDidMove = false

    private let hourHeight: CGFloat = 74
    private let collapsedHeight = TimelineIdleChrome.collapsedHeight
    private let startHour = 0
    private let endHour = 24

    private var chromeInset: CGFloat {
        TimelineIdleChrome.horizontalInset(isDayMode: isDayMode)
    }

    private var chromeTaskRadius: CGFloat {
        TimelineIdleChrome.taskCornerRadius(isDayMode: isDayMode)
    }

    private var isDayMode: Bool { days.count == 1 }

    private var effectiveCollapse: Bool {
        interaction.effectiveCollapse
    }

    var body: some View {
        if isDayMode {
            dayModeBody
        } else {
            weekModeBody
        }
    }

    private var dayModeBody: some View {
        let geometry = makeTimelineGeometry()
        let taskPlacements = taskPlacementMap
        let overlapLanes = overlapLaneMap(taskPlacements: taskPlacements)

        return GeometryReader { container in
            let labelWidth = TimelineIdleChrome.labelWidth
            let contentWidth = TimelineIdleChrome.contentWidth(in: container.size.width)
            let taskBoundaries = taskBoundaryMinutes(taskPlacements)

            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .simultaneousGesture(
                        SpatialTapGesture()
                            .onEnded { value in
                                guard draggingTaskID == nil else { return }
                                guard value.location.x >= labelWidth else { return }
                                guard !isCollapsed(atY: value.location.y, geometry: geometry) else { return }
                                let rawMinutes = geometry.minutes(atY: value.location.y)
                                let roundedMinutes = min(
                                    1_425,
                                    max(0, Int((Double(rawMinutes) / 15).rounded()) * 15)
                                )
                                let startOfDay = Calendar.current.startOfDay(for: days[0])
                                let date = Calendar.current.date(
                                    byAdding: .minute,
                                    value: roundedMinutes,
                                    to: startOfDay
                                ) ?? startOfDay
                                onCreateTime(date)
                            }
                    )

                ForEach(startHour..<endHour, id: \.self) { hour in
                    Color.clear
                        .frame(height: 1)
                        .offset(y: geometry.y(forMinutes: hour * 60))
                        .id(
                            anchorPrefix.map { "\($0)-hour-\(hour)" }
                                ?? "timeline-hour-\(hour)"
                        )
                }

                ForEach(startHour...endHour, id: \.self) { hour in
                    let minutes = hour * 60
                    if geometry.shouldShowHourLabel(at: minutes) {
                        Text(String(format: "%02d:00", hour))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: labelWidth - 7, alignment: .trailing)
                            .offset(y: geometry.y(forMinutes: minutes) - 7)

                        DashedDivider()
                            .frame(width: contentWidth)
                            .offset(x: labelWidth, y: geometry.y(forMinutes: minutes))
                    }
                }

                idleGapViews(
                    geometry: geometry,
                    contentWidth: contentWidth,
                    horizontalInset: chromeInset,
                    taskStarts: taskBoundaries.starts,
                    taskEnds: taskBoundaries.ends
                )

                if Calendar.current.isDateInToday(days[0]) {
                    CurrentTimeLine(
                        labelWidth: labelWidth,
                        contentWidth: contentWidth,
                        yPosition: currentTimeY(geometry: geometry)
                    )
                }

                if let snappedMinutes = dragSnapMinutes {
                    DragTargetGuide(
                        minutes: snappedMinutes,
                        labelWidth: labelWidth,
                        lineWidth: contentWidth,
                        lineX: labelWidth,
                        y: geometry.y(forMinutes: snappedMinutes)
                    )
                }

                ForEach(tasks) { task in
                    if let placement = taskPlacements[task.id] {
                        taskBlock(
                            task: task,
                            placement: placement,
                            lane: overlapLanes[task.id] ?? TimelineOverlapLayout.Lane(index: 0, count: 1),
                            geometry: geometry,
                            labelWidth: labelWidth,
                            dayWidth: contentWidth,
                            horizontalInset: chromeInset,
                            cornerRadius: chromeTaskRadius
                        )
                    }
                }

                if let draggingID = draggingTaskID,
                   let task = tasks.first(where: { $0.id == draggingID }) {
                    dragGhostBlock(
                        task: task,
                        geometry: geometry,
                        labelWidth: labelWidth,
                        dayWidth: contentWidth,
                        horizontalInset: chromeInset,
                        cornerRadius: chromeTaskRadius
                    )
                }
            }
            .coordinateSpace(name: "timeline")
        }
        .frame(height: geometry.contentHeight)
        .transaction { transaction in
            if TimelineCollapseLayout.disablesHeightAnimation {
                transaction.animation = nil
            }
        }
        .padding(.top, 7)
        .accessibilityIdentifier("calendar-timeline-grid")
    }

    private var weekModeBody: some View {
        let geometry = makeTimelineGeometry()
        let taskPlacements = taskPlacementMap
        let overlapLanes = overlapLaneMap(taskPlacements: taskPlacements)

        return GeometryReader { container in
            let labelWidth = TimelineIdleChrome.labelWidth
            let contentWidth = TimelineIdleChrome.contentWidth(in: container.size.width)
            let dayWidth = contentWidth / CGFloat(max(days.count, 1))
            let taskBoundaries = taskBoundaryMinutes(taskPlacements)

            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .simultaneousGesture(
                        SpatialTapGesture()
                            .onEnded { value in
                                guard draggingTaskID == nil else { return }
                                guard value.location.x >= labelWidth else { return }
                                guard !isCollapsed(atY: value.location.y, geometry: geometry) else { return }
                                let rawIndex = Int((value.location.x - labelWidth) / dayWidth)
                                let dayIndex = min(max(rawIndex, 0), days.count - 1)
                                let rawMinutes = geometry.minutes(atY: value.location.y)
                                let roundedMinutes = min(
                                    1_425,
                                    max(0, Int((Double(rawMinutes) / 15).rounded()) * 15)
                                )
                                let startOfDay = Calendar.current.startOfDay(for: days[dayIndex])
                                let date = Calendar.current.date(
                                    byAdding: .minute,
                                    value: roundedMinutes,
                                    to: startOfDay
                                ) ?? startOfDay
                                onCreateTime(date)
                            }
                    )

                ForEach(startHour..<endHour, id: \.self) { hour in
                    Color.clear
                        .frame(height: 1)
                        .offset(y: geometry.y(forMinutes: hour * 60))
                        .id(
                            anchorPrefix.map { "\($0)-hour-\(hour)" }
                                ?? "timeline-hour-\(hour)"
                        )
                }

                ForEach(startHour...endHour, id: \.self) { hour in
                    let minutes = hour * 60
                    if geometry.shouldShowHourLabel(at: minutes) {
                        Text(String(format: "%02d:00", hour))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: labelWidth - 7, alignment: .trailing)
                            .offset(y: geometry.y(forMinutes: minutes) - 7)

                        DashedDivider()
                            .frame(width: contentWidth)
                            .offset(x: labelWidth, y: geometry.y(forMinutes: minutes))
                    }
                }

                ForEach(1..<days.count, id: \.self) { column in
                    Rectangle()
                        .fill(TimiaTheme.border.opacity(0.3))
                        .frame(width: 0.5, height: geometry.contentHeight)
                        .offset(x: labelWidth + CGFloat(column) * dayWidth)
                }

                idleGapViews(
                    geometry: geometry,
                    contentWidth: contentWidth,
                    horizontalInset: chromeInset,
                    taskStarts: taskBoundaries.starts,
                    taskEnds: taskBoundaries.ends
                )

                if let snappedMinutes = dragSnapMinutes {
                    DragTargetGuide(
                        minutes: snappedMinutes,
                        labelWidth: labelWidth,
                        lineWidth: dayWidth,
                        lineX: labelWidth + CGFloat(dragDayIndex) * dayWidth,
                        y: geometry.y(forMinutes: snappedMinutes)
                    )
                }

                ForEach(tasks) { task in
                    if let placement = taskPlacements[task.id] {
                        taskBlock(
                            task: task,
                            placement: placement,
                            lane: overlapLanes[task.id] ?? TimelineOverlapLayout.Lane(index: 0, count: 1),
                            geometry: geometry,
                            labelWidth: labelWidth,
                            dayWidth: dayWidth,
                            horizontalInset: chromeInset,
                            cornerRadius: chromeTaskRadius
                        )
                    }
                }

                if let draggingID = draggingTaskID,
                   let task = tasks.first(where: { $0.id == draggingID }) {
                    dragGhostBlock(
                        task: task,
                        geometry: geometry,
                        labelWidth: labelWidth,
                        dayWidth: dayWidth,
                        horizontalInset: chromeInset,
                        cornerRadius: chromeTaskRadius
                    )
                }
            }
            .coordinateSpace(name: "timeline")
        }
        .frame(height: geometry.contentHeight)
        .transaction { transaction in
            if TimelineCollapseLayout.disablesHeightAnimation {
                transaction.animation = nil
            }
        }
        .padding(.top, 7)
        .accessibilityIdentifier("calendar-timeline-grid")
    }

    private var taskPlacementMap: [String: ScheduleFormat.Placement] {
        Dictionary(uniqueKeysWithValues: tasks.compactMap { task in
            ScheduleFormat.placement(for: task, days: days).map { (task.id, $0) }
        })
    }

    private func overlapLaneMap(
        taskPlacements: [String: ScheduleFormat.Placement]
    ) -> [String: TimelineOverlapLayout.Lane] {
        TimelineOverlapLayout.lanes(
            for: tasks.compactMap { task in
                guard let placement = taskPlacements[task.id] else { return nil }
                return TimelineOverlapLayout.Item(
                    id: task.id,
                    dayIndex: placement.dayIndex,
                    startMinutes: placement.startMinutes,
                    durationMinutes: placement.durationMinutes
                )
            }
        )
    }

    private func taskBoundaryMinutes(
        _ placements: [String: ScheduleFormat.Placement]
    ) -> (starts: Set<Int>, ends: Set<Int>) {
        var starts = Set<Int>()
        var ends = Set<Int>()
        for placement in placements.values {
            starts.insert(placement.startMinutes)
            ends.insert(placement.startMinutes + placement.durationMinutes)
        }
        return (starts, ends)
    }

    @ViewBuilder
    private func idleGapViews(
        geometry: TimelineGeometry,
        contentWidth: CGFloat,
        horizontalInset: CGFloat,
        taskStarts: Set<Int>,
        taskEnds: Set<Int>
    ) -> some View {
        ForEach(Array(geometry.segments.enumerated()), id: \.offset) { _, segment in
            if case .collapsed(let range) = segment {
                let layout = TimelineIdleChrome.gapLayout(
                    range: range,
                    geometry: geometry,
                    contentWidth: contentWidth,
                    horizontalInset: horizontalInset,
                    taskStarts: taskStarts,
                    taskEnds: taskEnds
                )
                IdleGapBar(topRadius: layout.topRadius, bottomRadius: layout.bottomRadius)
                    .frame(width: layout.width, height: layout.height)
                    .offset(x: layout.x, y: layout.y)
            }
        }
    }

    private func makeTimelineGeometry() -> TimelineGeometry {
        let placements = tasks.compactMap { ScheduleFormat.placement(for: $0, days: days) }
        let busy: [MinuteRange]
        if isDayMode {
            busy = IdleCollapsePlanner.busyRanges(
                from: placements.map {
                    (startMinutes: $0.startMinutes, durationMinutes: $0.durationMinutes)
                }
            )
        } else {
            var busyByDay = Array(repeating: [MinuteRange](), count: days.count)
            for placement in placements {
                guard placement.dayIndex >= 0, placement.dayIndex < days.count else { continue }
                let dayBusy = IdleCollapsePlanner.busyRanges(
                    from: [(
                        startMinutes: placement.startMinutes,
                        durationMinutes: placement.durationMinutes
                    )]
                )
                busyByDay[placement.dayIndex].append(contentsOf: dayBusy)
            }
            let mergedByDay = busyByDay.map { dayRanges in
                IdleCollapsePlanner.busyRanges(
                    from: dayRanges.map {
                        (startMinutes: $0.start, durationMinutes: $0.duration)
                    }
                )
            }
            busy = IdleCollapsePlanner.unionBusy(mergedByDay)
        }
        let idle = IdleCollapsePlanner.idleRanges(busy: busy)
        var collapsible = IdleCollapsePlanner.collapsibleIdles(idle: idle)
        let includesToday = isDayMode
            ? Calendar.current.isDateInToday(days[0])
            : days.contains(where: Calendar.current.isDateInToday)
        if includesToday {
            let components = Calendar.current.dateComponents([.hour, .minute], from: Date())
            let nowMinutes = (components.hour ?? 0) * 60 + (components.minute ?? 0)
            collapsible = IdleCollapsePlanner.protectNow(idles: collapsible, nowMinutes: nowMinutes)
        }
        return TimelineGeometry(
            collapsibleIdles: collapsible,
            hourHeight: hourHeight,
            collapsedHeight: collapsedHeight,
            collapseEnabled: effectiveCollapse
        )
    }

    private func currentTimeY(geometry: TimelineGeometry?) -> CGFloat {
        let components = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let minutes = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        if let geometry {
            return geometry.y(forMinutes: minutes)
        }
        return CGFloat(minutes) / 60 * hourHeight
    }

    private func isCollapsed(atY y: CGFloat, geometry: TimelineGeometry) -> Bool {
        let clampedY = min(max(y, 0), geometry.contentHeight)
        var accumulated: CGFloat = 0
        for segment in geometry.segments {
            let height: CGFloat
            switch segment {
            case .visible(let range):
                height = CGFloat(range.duration) / 60 * hourHeight
            case .collapsed:
                height = collapsedHeight
            }
            if clampedY <= accumulated + height {
                if case .collapsed = segment { return true }
                return false
            }
            accumulated += height
        }
        return false
    }

    @ViewBuilder
    private func taskBlock(
        task: ScheduleTask,
        placement: ScheduleFormat.Placement,
        lane: TimelineOverlapLayout.Lane,
        geometry: TimelineGeometry?,
        labelWidth: CGFloat,
        dayWidth: CGFloat,
        horizontalInset: CGFloat,
        cornerRadius: CGFloat
    ) -> some View {
        let style = SchedulePriorityStyle(task: task, colorScheme: colorScheme)
        let isCompleted = isCalendarTaskCompleted(task.status)
        let availableWidth = max(dayWidth - horizontalInset * 2, 1)
        let laneGap: CGFloat = lane.count > 1 ? 3 : 0
        let laneWidth = max(
            (availableWidth - CGFloat(lane.count - 1) * laneGap) / CGFloat(lane.count),
            1
        )
        let vertical: TimelineIdleChrome.VerticalLayout = {
            if let geometry {
                return TimelineIdleChrome.taskVerticalLayout(
                    startMinutes: placement.startMinutes,
                    durationMinutes: placement.durationMinutes,
                    geometry: geometry,
                    cornerRadius: cornerRadius,
                    minimumHeight: isDayMode ? 48 : 28
                )
            }
            return TimelineIdleChrome.VerticalLayout(
                y: CGFloat(placement.startMinutes) / 60 * hourHeight + TimelineIdleChrome.blockYOffset,
                height: max(CGFloat(placement.durationMinutes) / 60 * hourHeight, 28),
                topRadius: cornerRadius,
                bottomRadius: cornerRadius
            )
        }()
        let blockHeight = vertical.height
        let blockY = vertical.y
        let blockX = labelWidth
            + CGFloat(placement.dayIndex) * dayWidth
            + horizontalInset
            + CGFloat(lane.index) * (laneWidth + laneGap)

        let content = taskBlockLabel(
            task: task,
            style: style,
            isCompleted: isCompleted,
            cornerRadius: cornerRadius,
            topRadius: vertical.topRadius,
            bottomRadius: vertical.bottomRadius
        )
        .frame(width: laneWidth, height: blockHeight)
        .offset(x: blockX, y: blockY)
        .accessibilityIdentifier("calendar-timeline-task-\(task.id)")

        if isDraggable(task), let geometry {
            content
                .opacity(draggingTaskID == task.id ? 0.35 : 1)
                .gesture(
                    taskDragGesture(
                        task: task,
                        placement: placement,
                        geometry: geometry,
                        labelWidth: labelWidth,
                        dayWidth: dayWidth
                    )
                )
                .simultaneousGesture(
                    TapGesture().onEnded {
                        guard draggingTaskID == nil else { return }
                        onTaskTap(task)
                    }
                )
        } else {
            Button { onTaskTap(task) } label: {
                taskBlockLabel(
                    task: task,
                    style: style,
                    isCompleted: isCompleted,
                    cornerRadius: cornerRadius,
                    topRadius: vertical.topRadius,
                    bottomRadius: vertical.bottomRadius
                )
            }
            .buttonStyle(.plain)
            .frame(width: laneWidth, height: blockHeight)
            .offset(x: blockX, y: blockY)
            .accessibilityIdentifier("calendar-timeline-task-\(task.id)")
        }
    }

    private func taskBlockLabel(
        task: ScheduleTask,
        style: SchedulePriorityStyle,
        isCompleted: Bool,
        cornerRadius: CGFloat,
        topRadius: CGFloat? = nil,
        bottomRadius: CGFloat? = nil
    ) -> some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: topRadius ?? cornerRadius,
            bottomLeadingRadius: bottomRadius ?? cornerRadius,
            bottomTrailingRadius: bottomRadius ?? cornerRadius,
            topTrailingRadius: topRadius ?? cornerRadius,
            style: .continuous
        )
        return VStack(alignment: .leading, spacing: 3) {
            Text(task.title)
                .font(isDayMode ? .subheadline.weight(.semibold) : .caption2.weight(.semibold))
                .lineLimit(isDayMode ? 2 : 3)
                .thickStrikethrough(isCompleted)
                .opacity(isCompleted ? 0.7 : 1)
            if isDayMode {
                Text(ScheduleFormat.timeRange(task))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(style.foreground)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(isDayMode ? 10 : 4)
        .background {
            CalendarCompletedCardFill(
                color: style.background,
                isCompleted: isCompleted,
                cornerRadius: cornerRadius,
                topRadius: topRadius,
                bottomRadius: bottomRadius
            )
        }
        .overlay(alignment: .leading) {
            Capsule().fill(style.accent).frame(width: 3).padding(.vertical, 5)
        }
        .clipShape(shape)
    }

    @ViewBuilder
    private func dragGhostBlock(
        task: ScheduleTask,
        geometry: TimelineGeometry,
        labelWidth: CGFloat,
        dayWidth: CGFloat,
        horizontalInset: CGFloat,
        cornerRadius: CGFloat
    ) -> some View {
        if let snappedMinutes = dragSnapMinutes {
            let style = SchedulePriorityStyle(task: task, colorScheme: colorScheme)
            let isCompleted = isCalendarTaskCompleted(task.status)
            let targetDayIndex = dragDayIndex
            let previewRange = previewRange(
                for: task,
                dropDayIndex: targetDayIndex,
                dropMinutes: snappedMinutes
            )
            let durationMinutes = max(
                30,
                Int(previewRange.end.timeIntervalSince(previewRange.start) / 60)
            )
            let vertical = TimelineIdleChrome.taskVerticalLayout(
                startMinutes: snappedMinutes,
                durationMinutes: durationMinutes,
                geometry: geometry,
                cornerRadius: cornerRadius,
                minimumHeight: isDayMode ? 48 : 28
            )
            let ghostWidth = max(dayWidth - horizontalInset * 2, 1)

            taskBlockLabel(
                task: task,
                style: style,
                isCompleted: isCompleted,
                cornerRadius: cornerRadius,
                topRadius: vertical.topRadius,
                bottomRadius: vertical.bottomRadius
            )
            .frame(width: ghostWidth, height: vertical.height)
            .offset(
                x: labelWidth + CGFloat(targetDayIndex) * dayWidth + horizontalInset,
                y: vertical.y
            )
            .shadow(color: TimiaTheme.shadow.opacity(0.35), radius: 8, y: 4)
            .allowsHitTesting(false)
        }
    }

    private func isDraggable(_ task: ScheduleTask) -> Bool {
        interaction.allowsTaskDrag
            && task.status != "archived"
            && ScheduleFormat.parseISO(task.startAt) != nil
    }

    private func dropDayIndex(atX x: CGFloat, labelWidth: CGFloat, dayWidth: CGFloat) -> Int {
        let rawIndex = Int((x - labelWidth) / dayWidth)
        return min(max(rawIndex, 0), days.count - 1)
    }

    private func snappedDropMinutes(atY y: CGFloat, geometry: TimelineGeometry) -> Int {
        RescheduleMath.snapToDropTarget(geometry.minutes(atY: y))
    }

    private func previewRange(
        for task: ScheduleTask,
        dropDayIndex: Int,
        dropMinutes: Int
    ) -> (start: Date, end: Date) {
        let originalStart = ScheduleFormat.parseISO(task.startAt) ?? Date()
        let originalEnd = ScheduleFormat.parseISO(task.endAt)
        return RescheduleMath.computeNewRange(
            originalStart: originalStart,
            originalEnd: originalEnd,
            dropDay: days[dropDayIndex],
            dropMinutes: dropMinutes,
            calendar: .current
        )
    }

    private func seedDragTarget(placement: ScheduleFormat.Placement) {
        dragSnapMinutes = RescheduleMath.snapToDropTarget(placement.startMinutes)
        dragDayIndex = placement.dayIndex
    }

    private func updateDragTarget(
        at location: CGPoint,
        geometry: TimelineGeometry,
        labelWidth: CGFloat,
        dayWidth: CGFloat
    ) {
        let minutes = snappedDropMinutes(atY: location.y, geometry: geometry)
        let dayIndex = dropDayIndex(atX: location.x, labelWidth: labelWidth, dayWidth: dayWidth)
        guard minutes != dragSnapMinutes || dayIndex != dragDayIndex else { return }
        dragSnapMinutes = minutes
        dragDayIndex = dayIndex
    }

    private func taskDragGesture(
        task: ScheduleTask,
        placement: ScheduleFormat.Placement,
        geometry: TimelineGeometry,
        labelWidth: CGFloat,
        dayWidth: CGFloat
    ) -> some Gesture {
        LongPressGesture(minimumDuration: 0.35)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline")))
            .onChanged { value in
                switch value {
                case .first(true):
                    if draggingTaskID == nil {
                        guard interaction.interactionsArmed else { return }
                        draggingTaskID = task.id
                        interaction.beginDrag()
                        seedDragTarget(placement: placement)
                    }
                case .second(true, let drag?):
                    if draggingTaskID == nil {
                        guard interaction.interactionsArmed else { return }
                        draggingTaskID = task.id
                        interaction.beginDrag()
                        seedDragTarget(placement: placement)
                    }
                    updateDragTarget(
                        at: drag.location,
                        geometry: geometry,
                        labelWidth: labelWidth,
                        dayWidth: dayWidth
                    )
                    let distance = hypot(drag.translation.width, drag.translation.height)
                    if !dragDidMove, distance > 6 {
                        dragDidMove = true
                    }
                default:
                    break
                }
            }
            .onEnded { value in
                defer { resetDragState() }
                switch value {
                case .second(true, let drag?):
                    let distance = hypot(drag.translation.width, drag.translation.height)
                    if distance <= 6 {
                        onTaskTap(task)
                    } else {
                        finishDrag(
                            task: task,
                            at: drag.location,
                            geometry: geometry,
                            labelWidth: labelWidth,
                            dayWidth: dayWidth
                        )
                    }
                case .first(true):
                    onTaskTap(task)
                default:
                    if !dragDidMove {
                        onTaskTap(task)
                    }
                }
            }
    }

    private func finishDrag(
        task: ScheduleTask,
        at location: CGPoint,
        geometry: TimelineGeometry,
        labelWidth: CGFloat,
        dayWidth: CGFloat
    ) {
        let snappedMinutes = snappedDropMinutes(atY: location.y, geometry: geometry)
        let dayIndex = dropDayIndex(atX: location.x, labelWidth: labelWidth, dayWidth: dayWidth)
        let range = previewRange(for: task, dropDayIndex: dayIndex, dropMinutes: snappedMinutes)
        guard let originalStart = ScheduleFormat.parseISO(task.startAt) else { return }
        let originalEnd = ScheduleFormat.parseISO(task.endAt) ?? originalStart.addingTimeInterval(3600)
        if Calendar.current.isDate(range.start, equalTo: originalStart, toGranularity: .minute),
           Calendar.current.isDate(range.end, equalTo: originalEnd, toGranularity: .minute) {
            return
        }
        onReschedule?(task, range.start, range.end)
    }

    private func resetDragState() {
        draggingTaskID = nil
        dragSnapMinutes = nil
        dragDayIndex = 0
        dragDidMove = false
        interaction.endDrag()
    }
}

private struct DragTargetGuide: View {
    let minutes: Int
    let labelWidth: CGFloat
    let lineWidth: CGFloat
    let lineX: CGFloat
    let y: CGFloat

    var body: some View {
        let label = RescheduleMath.minuteLabel(minutes)
        ZStack(alignment: .topLeading) {
            Text(label)
                .font(.caption2.monospacedDigit().weight(.bold))
                .foregroundStyle(Color.red)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(TimiaTheme.surface.opacity(0.94), in: Capsule())
                .frame(width: labelWidth - 2, alignment: .trailing)
                .offset(y: y - 9)

            Rectangle()
                .fill(Color.red)
                .frame(width: lineWidth, height: 1.5)
                .offset(x: lineX, y: y)
        }
        .allowsHitTesting(false)
        .accessibilityIdentifier("calendar-drag-target-guide")
        .accessibilityValue(label)
    }
}

private struct CurrentTimeLine: View {
    let labelWidth: CGFloat
    let contentWidth: CGFloat
    let yPosition: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            Circle().fill(Color.red).frame(width: 7, height: 7)
            Rectangle().fill(Color.red).frame(height: 1)
        }
        .frame(width: contentWidth + 4)
        .offset(x: labelWidth - 4, y: yPosition)
    }
}

private struct MonthScheduleView: View {
    let selectedDate: Date
    let weeksByMonth: [String: [CalendarWeek]]
    let onSelectDate: (Date) -> Void
    let onVisibleMonth: (Date) -> Void
    let onCreateDate: (Date) -> Void
    let onTaskTap: (ScheduleTask) -> Void
    let onAnchorReset: () -> Void

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: MonthDayMetrics.columnSpacing),
        count: 7
    )
    @State private var anchorMonth: Date
    @State private var reportedMonthKey: String
    @State private var hasPositionedInitialMonth = false
    @State private var isTrackingVisibleMonth = false
    @State private var suppressVisibleMonthReporting = false
    @State private var monthRevealToken = 0

    init(
        selectedDate: Date,
        weeksByMonth: [String: [CalendarWeek]],
        onSelectDate: @escaping (Date) -> Void,
        onVisibleMonth: @escaping (Date) -> Void,
        onCreateDate: @escaping (Date) -> Void,
        onTaskTap: @escaping (ScheduleTask) -> Void,
        onAnchorReset: @escaping () -> Void
    ) {
        let month = Calendar.current.date(
            from: Calendar.current.dateComponents([.year, .month], from: selectedDate)
        ) ?? selectedDate
        self.selectedDate = selectedDate
        self.weeksByMonth = weeksByMonth
        self.onSelectDate = onSelectDate
        self.onVisibleMonth = onVisibleMonth
        self.onCreateDate = onCreateDate
        self.onTaskTap = onTaskTap
        self.onAnchorReset = onAnchorReset
        _anchorMonth = State(initialValue: month)
        _reportedMonthKey = State(initialValue: ScheduleFormat.monthKey(month))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: MonthDayMetrics.columnSpacing) {
                ForEach(Array(weekdayHeaderLabels().enumerated()), id: \.offset) { _, label in
                    Text(label).font(.caption.weight(.medium)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, MonthDayMetrics.horizontalInset)
            .padding(.bottom, 8)

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(spacing: 24) {
                        ForEach(-60...60, id: \.self) { offset in
                            if let month = Calendar.current.date(byAdding: .month, value: offset, to: anchorMonth) {
                                monthSection(month)
                            }
                        }
                    }
                    .padding(.horizontal, MonthDayMetrics.horizontalInset)
                    .padding(.vertical, 8)
                }
                .coordinateSpace(name: "calendar-month-scroll")
                .scrollIndicators(.hidden)
                .task {
                    guard !hasPositionedInitialMonth else { return }
                    hasPositionedInitialMonth = true
                    await Task.yield()
                    proxy.scrollTo(ScheduleFormat.monthKey(anchorMonth), anchor: .top)
                    try? await Task.sleep(for: .milliseconds(180))
                    reportedMonthKey = ScheduleFormat.monthKey(anchorMonth)
                    isTrackingVisibleMonth = true
                }
                .onChange(of: ScheduleFormat.monthKey(selectedDate)) { _, newKey in
                    revealMonth(newKey, proxy: proxy)
                }
                .onPreferenceChange(MonthSectionOffsetPreferenceKey.self) { offsets in
                    guard isTrackingVisibleMonth,
                          !suppressVisibleMonthReporting,
                          let topMonthKey = offsets
                        .filter({ $0.value <= 12 })
                        .max(by: { $0.value < $1.value })?
                        .key,
                          topMonthKey != reportedMonthKey,
                          let month = ScheduleFormat.monthDate(topMonthKey) else {
                        return
                    }
                    reportedMonthKey = topMonthKey
                    onVisibleMonth(month)
                }
                .accessibilityIdentifier("calendar-month-grid")
            }
        }
    }

    /// Finger scrolls update `reportedMonthKey` before `selectedDate`, so this
    /// only runs when the selection moves from outside the grid (Today).
    private func revealMonth(_ key: String, proxy: ScrollViewProxy) {
        guard key != reportedMonthKey else { return }
        guard monthCanReveal(key) else {
            onAnchorReset()
            return
        }
        monthRevealToken += 1
        let token = monthRevealToken
        suppressVisibleMonthReporting = true
        reportedMonthKey = key
        Task { @MainActor in
            await Task.yield()
            guard token == monthRevealToken else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                proxy.scrollTo(key, anchor: .top)
            }
            try? await Task.sleep(for: .milliseconds(450))
            guard token == monthRevealToken else { return }
            suppressVisibleMonthReporting = false
        }
    }

    /// The grid only builds `anchorMonth ± 60`. A year-view jump further away
    /// has to rebuild around today instead of scrolling to a missing id.
    private func monthCanReveal(_ key: String) -> Bool {
        guard let target = ScheduleFormat.monthDate(key) else { return false }
        let months = Calendar.current.dateComponents([.month], from: anchorMonth, to: target).month ?? 0
        return abs(months) <= 60
    }

    private func monthSection(_ month: Date) -> some View {
        let key = ScheduleFormat.monthKey(month)
        let entries = monthEntries(for: month)
        let leadingBlanks = leadingWeekdayBlanks(for: month, calendar: TimiaWeekCalendar.calendar())

        return VStack(alignment: .leading, spacing: 10) {
            Text(ScheduleFormat.monthTitle(month))
                .font(.title2.weight(.bold))
                .foregroundStyle(.primary)
                .padding(.leading, 4)
                .accessibilityIdentifier("calendar-month-label-\(key)")

            LazyVGrid(columns: columns, spacing: MonthDayMetrics.rowSpacing) {
                ForEach(0..<leadingBlanks, id: \.self) { index in
                    Color.clear
                        .frame(height: MonthDayMetrics.rowHeight)
                        .accessibilityHidden(true)
                        .id("\(key)-leading-\(index)")
                }

                ForEach(entries, id: \.day.key) { entry in
                                MonthDayCell(
                                    day: entry.day,
                                    tasks: entry.tasks,
                                    onSelectDate: onSelectDate,
                                    onCreateDate: onCreateDate,
                                    onTaskTap: onTaskTap
                                )
                    .frame(height: MonthDayMetrics.rowHeight)
                }
            }
        }
        .id(key)
        .background {
            GeometryReader { geometry in
                Color.clear.preference(
                    key: MonthSectionOffsetPreferenceKey.self,
                    value: [key: geometry.frame(in: .named("calendar-month-scroll")).minY]
                )
            }
        }
    }

    private func monthEntries(for month: Date) -> [MonthDayEntry] {
        let key = ScheduleFormat.monthKey(month)
        let taskMap = taskMap(for: weeksByMonth[key] ?? [])
        let components = Calendar.current.dateComponents([.year, .month], from: month)
        guard let year = components.year,
              let monthNumber = components.month,
              let dayRange = Calendar.current.range(of: .day, in: .month, for: month) else {
            return []
        }

        return dayRange.map { dayNumber in
            let dayKey = String(format: "%04d-%02d-%02d", year, monthNumber, dayNumber)
            return MonthDayEntry(
                day: CalendarDay(key: dayKey, day: dayNumber, inMonth: true),
                tasks: taskMap[dayKey] ?? []
            )
        }
    }

    private func taskMap(for weeks: [CalendarWeek]) -> [String: [ScheduleTask]] {
        var result: [String: [ScheduleTask]] = [:]
        for week in weeks {
            for (index, day) in week.days.enumerated() where day.inMonth {
                result[day.key] = week.segments
                    .filter { index + 1 >= $0.colStart && index + 1 < $0.colStart + $0.colSpan }
                    .sorted { $0.lane < $1.lane }
                    .map(\.item)
            }
        }
        return result
    }
}

private struct MonthDayEntry {
    let day: CalendarDay
    let tasks: [ScheduleTask]
}

private struct MonthSectionOffsetPreferenceKey: PreferenceKey {
    static let defaultValue: [String: CGFloat] = [:]

    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, newValue in newValue })
    }
}

private struct MonthDayCell: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.showLunarCalendar) private var showLunarCalendar

    let day: CalendarDay
    let tasks: [ScheduleTask]
    let onSelectDate: (Date) -> Void
    let onCreateDate: (Date) -> Void
    let onTaskTap: (ScheduleTask) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: MonthDayMetrics.spacing) {
            Button {
                if let date = ScheduleFormat.date(day.key) { onSelectDate(date) }
            } label: {
                VStack(spacing: MonthDayMetrics.secondaryLabelSpacing) {
                    Text("\(day.day)")
                        .font(.system(size: MonthDayMetrics.dateFontSize, weight: .semibold))
                        .foregroundStyle(
                            isToday
                                ? Color.white
                                : day.inMonth ? Color.primary : Color.secondary.opacity(0.45)
                        )
                        .frame(width: MonthDayMetrics.dateSize, height: MonthDayMetrics.dateSize)
                        .background(isToday ? Color.primary.opacity(0.8) : .clear, in: Circle())
                    Text(secondaryCaption)
                        .font(.system(size: MonthDayMetrics.secondaryFontSize))
                        .foregroundStyle(day.inMonth ? Color.secondary : Color.secondary.opacity(0.45))
                        .lineLimit(1)
                        .frame(height: MonthDayMetrics.secondaryLabelHeight)
                        .opacity(secondaryCaption.isEmpty ? 0 : 1)
                }
            }
            .accessibilityIdentifier("calendar-month-date-\(day.key)")
            .accessibilityValue(isToday ? "今天" : day.key)

            ForEach(tasks.prefix(MonthDayMetrics.visibleTaskCount)) { task in
                let style = SchedulePriorityStyle(task: task, colorScheme: colorScheme)
                let isCompleted = isCalendarTaskCompleted(task.status)
                Button { onTaskTap(task) } label: {
                    Text(monthTaskTitle(task.title))
                        .font(.system(size: 9, weight: .medium))
                        .lineLimit(1)
                        .thickStrikethrough(isCompleted)
                        .opacity(isCompleted ? 0.7 : 1)
                        .foregroundStyle(style.foreground)
                        .padding(.horizontal, 3)
                        .frame(maxWidth: .infinity, minHeight: MonthDayMetrics.taskHeight, alignment: .leading)
                        .background {
                            CalendarCompletedCardFill(
                                color: style.background,
                                isCompleted: isCompleted,
                                cornerRadius: 4
                            )
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(task.title)
            }

            if tasks.count > MonthDayMetrics.visibleTaskCount {
                Text("+\(tasks.count - MonthDayMetrics.visibleTaskCount)")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.leading, 3)
                    .frame(
                        maxWidth: .infinity,
                        minHeight: MonthDayMetrics.overflowHeight,
                        maxHeight: MonthDayMetrics.overflowHeight,
                        alignment: .leading
                    )
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, MonthDayMetrics.cellHorizontalPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(day.inMonth ? 1 : 0.42)
        .background {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    if let date = ScheduleFormat.date(day.key) {
                        onCreateDate(date)
                    }
                }
        }
        .overlay(alignment: .bottom) {
            Button {
                if let date = ScheduleFormat.date(day.key) {
                    onCreateDate(date)
                }
            } label: {
                Color.clear
                    .contentShape(Rectangle())
                    .frame(maxWidth: .infinity)
                    .frame(height: monthBlankTapHeight)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("在\(day.day)日添加任务")
            .accessibilityIdentifier("calendar-month-create-\(day.key)")
        }
    }

    private var isToday: Bool {
        guard let date = ScheduleFormat.date(day.key) else { return false }
        return Calendar.current.isDateInToday(date)
    }

    private var secondaryCaption: String {
        CalendarCulture.secondaryLabel(on: day.key, showLunarCalendar: showLunarCalendar) ?? ""
    }

    private var monthBlankTapHeight: CGFloat {
        switch tasks.count {
        case 0:
            MonthDayMetrics.rowHeight - MonthDayMetrics.dateClusterHeight - MonthDayMetrics.tapBuffer
        case 1:
            MonthDayMetrics.rowHeight
                - MonthDayMetrics.dateClusterHeight
                - MonthDayMetrics.spacing
                - MonthDayMetrics.taskHeight
                - MonthDayMetrics.tapBuffer
        default:
            10
        }
    }
}

private struct YearScheduleView: View {
    let year: Int
    let monthsByYear: [Int: [CalendarMonthSummary]]
    let onSelectMonth: (Int, Int) -> Void
    let onVisibleYear: (Int) -> Void

    private let columns = Array(
        repeating: GridItem(.flexible(minimum: 0), spacing: 10, alignment: .top),
        count: 3
    )
    @State private var reportedYear: Int
    @State private var hasPositionedInitialYear = false
    @State private var isTrackingVisibleYear = false
    @State private var hasUserInitiatedScroll = false
    @State private var suppressVisibleYearReporting = false
    @State private var yearRevealToken = 0
    @State private var firstYear: Int
    @State private var lastYear: Int

    init(
        year: Int,
        monthsByYear: [Int: [CalendarMonthSummary]],
        onSelectMonth: @escaping (Int, Int) -> Void,
        onVisibleYear: @escaping (Int) -> Void
    ) {
        self.year = year
        self.monthsByYear = monthsByYear
        self.onSelectMonth = onSelectMonth
        self.onVisibleYear = onVisibleYear
        _reportedYear = State(initialValue: year)
        _firstYear = State(initialValue: year - 100)
        _lastYear = State(initialValue: year + 100)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 22) {
                    ForEach(firstYear...lastYear, id: \.self) { displayedYear in
                        VStack(alignment: .leading, spacing: 12) {
                            Text("\(displayedYear)年")
                                .font(.title2.weight(.bold))
                                .foregroundStyle(.primary)
                                .padding(.leading, 4)
                                .accessibilityIdentifier("calendar-year-label-\(displayedYear)")

                            LazyVGrid(columns: columns, spacing: 12) {
                                ForEach(1...12, id: \.self) { month in
                                    YearMonthCard(
                                        year: displayedYear,
                                        month: month,
                                        summary: summary(for: month, in: displayedYear),
                                        onTap: { onSelectMonth(displayedYear, month) }
                                    )
                                    .frame(maxWidth: .infinity, alignment: .top)
                                    .accessibilityIdentifier("calendar-year-month-\(displayedYear)-\(month)")
                                }
                            }
                        }
                        .id(displayedYear)
                        .background {
                            GeometryReader { geometry in
                                Color.clear.preference(
                                    key: YearSectionOffsetPreferenceKey.self,
                                    value: [
                                        displayedYear: geometry.frame(in: .named("calendar-year-scroll")).minY
                                    ]
                                )
                            }
                        }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .coordinateSpace(name: "calendar-year-scroll")
            .scrollIndicators(.hidden)
            .simultaneousGesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { _ in hasUserInitiatedScroll = true }
            )
            .task {
                guard !hasPositionedInitialYear else { return }
                hasPositionedInitialYear = true
                await Task.yield()
                proxy.scrollTo(year, anchor: .top)
                try? await Task.sleep(for: .milliseconds(180))
                reportedYear = year
                isTrackingVisibleYear = true
            }
            .onChange(of: year) { _, newYear in
                revealYear(newYear, proxy: proxy)
            }
            .onPreferenceChange(YearSectionOffsetPreferenceKey.self) { offsets in
                guard isTrackingVisibleYear,
                      hasUserInitiatedScroll,
                      !suppressVisibleYearReporting,
                      let topYear = offsets
                    .filter({ $0.value <= 12 })
                    .max(by: { $0.value < $1.value })?
                    .key,
                      topYear != reportedYear else {
                    return
                }
                reportedYear = topYear
                onVisibleYear(topYear)
            }
            .accessibilityIdentifier("calendar-year-grid")
        }
    }

    /// Finger scrolls update `reportedYear` before the parent year, so this
    /// only runs when the selection moves from outside the grid (Today).
    private func revealYear(_ newYear: Int, proxy: ScrollViewProxy) {
        guard newYear != reportedYear else { return }
        yearRevealToken += 1
        let token = yearRevealToken
        suppressVisibleYearReporting = true
        reportedYear = newYear
        Task { @MainActor in
            await Task.yield()
            guard token == yearRevealToken else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                proxy.scrollTo(newYear, anchor: .top)
            }
            try? await Task.sleep(for: .milliseconds(450))
            guard token == yearRevealToken else { return }
            suppressVisibleYearReporting = false
        }
    }

    private func summary(for month: Int, in year: Int) -> CalendarMonthSummary? {
        monthsByYear[year]?.first(where: { $0.month == month })
    }
}

private struct YearSectionOffsetPreferenceKey: PreferenceKey {
    static let defaultValue: [Int: CGFloat] = [:]

    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, newValue in newValue })
    }
}

private struct YearMonthCard: View {
    let year: Int
    let month: Int
    let summary: CalendarMonthSummary?
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("\(month)月").font(.caption.bold())
                    Spacer()
                    if let count = summary?.taskCount, count > 0 {
                        Text("\(count)").font(.caption2).foregroundStyle(.secondary)
                    }
                }

                Color.clear
                    .aspectRatio(YearMonthGrid.heatmapAspectRatio(), contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .overlay {
                        GeometryReader { proxy in
                            let spacing = YearMonthGrid.cellSpacing
                            let cellSide = (
                                proxy.size.width
                                    - spacing * CGFloat(YearMonthGrid.columnCount - 1)
                            ) / CGFloat(YearMonthGrid.columnCount)
                            VStack(spacing: spacing) {
                                ForEach(0..<YearMonthGrid.weekCount, id: \.self) { week in
                                    HStack(spacing: spacing) {
                                        ForEach(0..<YearMonthGrid.columnCount, id: \.self) { column in
                                            heatmapSwatch(
                                                cells[week * YearMonthGrid.columnCount + column],
                                                side: cellSide
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .top)
            .background(TimiaTheme.field, in: RoundedRectangle(cornerRadius: 15))
            .overlay {
                if isCurrentMonth {
                    RoundedRectangle(cornerRadius: 15).stroke(Color.primary.opacity(0.55), lineWidth: 1.5)
                }
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .top)
    }

    private var cells: [YearMonthGridCell] {
        let counts = Dictionary(
            (summary?.days ?? []).map { ($0.key, $0.taskCount) },
            uniquingKeysWith: { _, latest in latest }
        )
        return yearMonthGridCells(
            year: year,
            month: month,
            taskCountByDayKey: counts,
            calendar: TimiaWeekCalendar.calendar()
        )
    }

    private var isCurrentMonth: Bool {
        let now = Date()
        return Calendar.current.component(.year, from: now) == year
            && Calendar.current.component(.month, from: now) == month
    }

    private func heatmapSwatch(_ cell: YearMonthGridCell, side: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(cell.inMonth ? heatColor(cell.taskCount) : Color.clear)
            .frame(width: side, height: side)
    }

    private func heatColor(_ count: Int) -> Color {
        switch count {
        case 0: TimiaTheme.border.opacity(0.28)
        case 1: TimiaTheme.primary.opacity(0.32)
        case 2: TimiaTheme.primary.opacity(0.55)
        default: TimiaTheme.primary.opacity(0.85)
        }
    }
}

private struct TodoScheduleView: View {
    private struct SectionStyle: Identifiable {
        let id: String
        let label: String
        let hint: String?
        let symbol: String
        let color: Color
    }

    @Environment(\.colorScheme) private var colorScheme
    @State private var revealedTaskId: String?
    @State private var revealedEdge: TaskCardRevealEdge?
    @State private var revealedCounts: [String: Int] = [:]
    @State private var ignoreDateSwipeUntil = Date.distantPast

    let selectedDate: Date
    let currentUserId: String
    let peopleFilter: TodoPeopleFilter
    let onPeopleFilterChange: (TodoPeopleFilter) -> Void
    let columns: [String: [ScheduleTask]]
    let totals: [String: Int]
    let hasMore: [String: Bool]
    let overdueTasks: [ScheduleTask]
    let overdueHasMore: Bool
    let futureTasks: [ScheduleTask]
    let futureHasMore: Bool
    let undatedTasks: [ScheduleTask]
    let loadingStatuses: Set<String>
    let onLoadMore: (String) -> Void
    let onLoadMoreOverdue: () -> Void
    let onLoadMoreFuture: () -> Void
    let onSelectDate: (Date) -> Void
    let updatingTaskIds: Set<String>
    let liftEnabled: Bool
    let liftedTaskId: String?
    let onLiftBegan: (ScheduleTask, CGRect) -> Void
    let onLiftMoved: (CGSize, CGPoint) -> Void
    let onLiftEnded: (CGSize, CGPoint) -> Void
    let onLiftCancelled: () -> Void
    let onToggleCompletion: (ScheduleTask) -> Void
    let onStatusChange: (ScheduleTask, String) -> Void
    let onPriorityChange: (ScheduleTask, String) -> Void
    let onTaskTap: (ScheduleTask) -> Void

    private let sections: [SectionStyle] = [
        SectionStyle(id: "todo", label: "未开始", hint: nil, symbol: "circle", color: TaskStatusPalette.todo),
        SectionStyle(id: "doing", label: "进行中", hint: nil, symbol: "clock", color: TaskStatusPalette.doing),
        SectionStyle(id: "done", label: "已完成", hint: nil, symbol: "checkmark.circle.fill", color: TaskStatusPalette.done),
        SectionStyle(
            id: "overdue",
            label: "逾期",
            hint: "（截止当天）",
            symbol: "exclamationmark.circle.fill",
            color: Color(hex: "#EF4444")
        ),
        SectionStyle(
            id: "future",
            label: "未来",
            hint: "（今天之后）",
            symbol: "arrow.right.circle",
            color: Color(hex: "#64748B")
        ),
        SectionStyle(
            id: "undated",
            label: "待启动",
            hint: "（无时间）",
            symbol: "play.circle",
            color: Color(hex: "#F59E0B")
        ),
        SectionStyle(id: "archived", label: "已归档", hint: nil, symbol: "archivebox.fill", color: TaskStatusPalette.archived)
    ]

    var body: some View {
        VStack(spacing: 0) {
            peopleFilterBar
                .padding(.horizontal, 16)
                .padding(.top, 5)
                .padding(.bottom, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(TimiaTheme.canvas)
                .zIndex(1)

            ScrollView {
                VStack(spacing: 10) {
                    ForEach(sections) { style in
                        let allTasks = tasks(for: style.id)
                        let visible = displayedTasks(allTasks, status: style.id)
                        taskSection(
                            id: style.id,
                            label: style.label,
                            hint: style.hint,
                            symbol: style.symbol,
                            color: style.color,
                            tasks: visible,
                            total: sectionTotal(style.id, visibleCount: allTasks.count),
                            visibleCount: allTasks.count,
                            loadMoreStatus: style.id
                        )
                    }

                    Color.clear
                        .frame(maxWidth: .infinity, minHeight: 140)
                        .contentShape(Rectangle())
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .scrollDisabled(liftedTaskId != nil)
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .contentShape(Rectangle())
            .simultaneousGesture(dateSwipeGesture)
        }
        .background(TimiaTheme.canvas)
        .onChange(of: ScheduleFormat.dayKey(selectedDate)) { _, _ in
            revealedCounts = [:]
        }
        .onChange(of: peopleFilter) { _, _ in
            revealedCounts = [:]
        }
    }

    private var peopleFilterBar: some View {
        HStack(spacing: 8) {
            ForEach(TodoPeopleFilter.allCases) { filter in
                Button {
                    onPeopleFilterChange(filter)
                } label: {
                    Text(filter.label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(peopleFilter == filter ? .white : .primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(
                            peopleFilter == filter ? Color.primary.opacity(0.78) : TimiaTheme.field,
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(filter.label)
                .accessibilityAddTraits(peopleFilter == filter ? [.isSelected] : [])
                .accessibilityIdentifier("todo-people-filter-\(filter.rawValue)")
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(dateSwipeGesture)
        .accessibilityIdentifier("todo-people-filter")
    }

    @ViewBuilder
    private func taskSection(
        id: String,
        label: String,
        hint: String? = nil,
        symbol: String,
        color: Color,
        tasks: [ScheduleTask],
        total: Int,
        visibleCount: Int,
        loadMoreStatus: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            TaskGroupHeader(
                title: label,
                symbol: symbol,
                count: total,
                color: color,
                hint: hint
            )
            .contentShape(Rectangle())
            .gesture(dateSwipeGesture)

            if !tasks.isEmpty {
                VStack(spacing: 6) {
                    ForEach(tasks) { task in
                        taskRow(task)
                    }
                }
            }

            let paging = paging(for: loadMoreStatus, visibleCount: visibleCount)
            if paging.showsLoadMore, let status = loadMoreStatus {
                Button {
                    revealMore(in: status, visibleCount: visibleCount)
                } label: {
                    HStack(spacing: 7) {
                        if loadingStatuses.contains(status) {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "chevron.down")
                        }
                        Text("展开更多\(paging.remainingCount > 0 ? "（剩余 \(paging.remainingCount)）" : "")")
                    }
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(TimiaTheme.field, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(loadingStatuses.contains(status))
                .accessibilityLabel("加载更多\(label)任务")
            }

            if tasks.isEmpty {
                Text("暂无任务")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .gesture(dateSwipeGesture)
            }
        }
        .padding(14)
        .background(TimiaTheme.surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(TimiaTheme.border.opacity(0.45)))
        .accessibilityIdentifier("todo-section-\(id)")
    }

    private func taskRow(_ task: ScheduleTask) -> some View {
        SwipeTaskCard(
            task: task,
            colorScheme: colorScheme,
            isUpdating: updatingTaskIds.contains(task.id),
            revealedEdge: revealedTaskId == task.id ? revealedEdge : nil,
            onReveal: { edge in
                revealedTaskId = edge == nil ? nil : task.id
                revealedEdge = edge
            },
            onToggleCompletion: {
                revealedTaskId = nil
                revealedEdge = nil
                onToggleCompletion(task)
            },
            onStatusChange: { status in
                revealedTaskId = nil
                revealedEdge = nil
                onStatusChange(task, status)
            },
            onPriorityChange: { priority in
                revealedTaskId = nil
                revealedEdge = nil
                onPriorityChange(task, priority)
            },
            onTap: {
                if revealedTaskId == task.id {
                    withAnimation(.easeOut(duration: 0.2)) {
                        revealedTaskId = nil
                        revealedEdge = nil
                    }
                } else {
                    onTaskTap(task)
                }
            },
            onHorizontalDragActive: { active in
                ignoreDateSwipeUntil = active ? .distantFuture : Date().addingTimeInterval(0.3)
            },
            liftEnabled: liftEnabled,
            isLiftPlaceholder: liftedTaskId == task.id,
            onLiftBegan: { frame in
                revealedTaskId = nil
                revealedEdge = nil
                ignoreDateSwipeUntil = .distantFuture
                onLiftBegan(task, frame)
            },
            onLiftMoved: { translation, location in
                onLiftMoved(translation, location)
            },
            onLiftEnded: { translation, location in
                ignoreDateSwipeUntil = Date().addingTimeInterval(0.3)
                onLiftEnded(translation, location)
            },
            onLiftCancelled: {
                ignoreDateSwipeUntil = Date().addingTimeInterval(0.3)
                onLiftCancelled()
            }
        )
    }

    private var dateSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 24, coordinateSpace: .local)
            .onEnded { value in
                guard Date() >= ignoreDateSwipeUntil,
                      let nextDate = todoDateByHorizontalSwipe(from: selectedDate, translation: value.translation)
                else { return }
                onSelectDate(nextDate)
            }
    }

    private func tasks(for status: String) -> [ScheduleTask] {
        let source: [ScheduleTask]
        switch status {
        case "overdue":
            source = overdueTasks
        case "future":
            source = futureTasks
        case "undated":
            source = undatedTasks
        default:
            source = (columns[status] ?? []).filter { taskCoversLocalDay($0, on: selectedDate) }
        }
        return filterTodoTasks(source, userId: currentUserId, peopleFilter: peopleFilter)
    }

    private func sectionTotal(_ status: String, visibleCount: Int) -> Int {
        switch status {
        case "overdue":
            return max(visibleCount, overdueTasks.count)
        case "future":
            return max(visibleCount, futureTasks.count)
        case "undated":
            return visibleCount
        default:
            return max(visibleCount, totals[status] ?? 0)
        }
    }

    private func displayedTasks(_ tasks: [ScheduleTask], status: String) -> [ScheduleTask] {
        let revealed = revealedCounts[status] ?? todoSectionPageSize
        return Array(tasks.prefix(todoSectionDisplayedCount(visibleDayCount: tasks.count, revealedCount: revealed)))
    }

    private func paging(for status: String?, visibleCount: Int) -> TodoDaySectionPaging {
        let apiHasMore: Bool
        switch status {
        case "overdue":
            apiHasMore = overdueHasMore
        case "future":
            apiHasMore = futureHasMore
        case "undated":
            apiHasMore = false
        default:
            apiHasMore = status.map { hasMore[$0] == true } ?? false
        }
        return todoDaySectionPaging(
            visibleDayCount: visibleCount,
            apiHasMore: apiHasMore,
            isLoading: status.map { loadingStatuses.contains($0) } ?? false,
            revealedCount: status.map { revealedCounts[$0] ?? todoSectionPageSize } ?? todoSectionPageSize
        )
    }

    private func revealMore(in status: String, visibleCount: Int) {
        let revealed = revealedCounts[status] ?? todoSectionPageSize
        revealedCounts[status] = revealed + todoSectionPageSize
        if visibleCount <= revealed {
            switch status {
            case "overdue":
                onLoadMoreOverdue()
            case "future":
                onLoadMoreFuture()
            case "undated":
                break
            default:
                onLoadMore(status)
            }
        }
    }
}

enum TaskCardRevealEdge: Equatable {
    case leading
    case trailing
}

struct SwipeTaskCard: View {
    private struct ActionOption: Identifiable {
        let id: String
        let label: String
        let color: Color
    }

    let task: ScheduleTask
    let colorScheme: ColorScheme
    let isUpdating: Bool
    let revealedEdge: TaskCardRevealEdge?
    let onReveal: (TaskCardRevealEdge?) -> Void
    let onToggleCompletion: () -> Void
    let onStatusChange: (String) -> Void
    let onPriorityChange: (String) -> Void
    let onTap: () -> Void
    var onHorizontalDragActive: (Bool) -> Void = { _ in }
    /// Todo mode only: long-press lift for drag-to-trash. Off for project lists.
    var liftEnabled: Bool = false
    /// True while this card is the lifted source (render as empty placeholder).
    var isLiftPlaceholder: Bool = false
    var onLiftBegan: ((CGRect) -> Void)? = nil
    var onLiftMoved: ((CGSize, CGPoint) -> Void)? = nil
    var onLiftEnded: ((CGSize, CGPoint) -> Void)? = nil
    var onLiftCancelled: (() -> Void)? = nil

    @State private var dragTranslation: CGFloat = 0
    @State private var touchMode: TodoCardGestureMode = .idle
    @State private var touchStartedAt: Date?
    /// Bumped to cancel a pending long-press `asyncAfter` without retaining self.
    @State private var longPressGeneration = 0
    @State private var cardFrameInRoot: CGRect = .zero
    /// Resets when the unified drag ends *or is cancelled* (unlike onEnded).
    @GestureState private var touchFingerDown = false

    private let actionWidth: CGFloat = 224
    private let cornerRadius: CGFloat = 14
    private let statusOptions = [
        ActionOption(id: "todo", label: "未开始", color: TaskStatusPalette.todo),
        ActionOption(id: "doing", label: "进行中", color: TaskStatusPalette.doing),
        ActionOption(id: "done", label: "已完成", color: TaskStatusPalette.done),
        ActionOption(id: "archived", label: "已归档", color: TaskStatusPalette.archived)
    ]
    private let priorityOptions = [
        ActionOption(id: "1", label: "低", color: Color(hex: "#3B82F6")),
        ActionOption(id: "2", label: "中", color: Color(hex: "#22C55E")),
        ActionOption(id: "3", label: "高", color: Color(hex: "#EAB308")),
        ActionOption(id: "4", label: "紧急", color: Color(hex: "#EF4444"))
    ]

    private var isLiftActive: Bool {
        touchMode == .drag || isLiftPlaceholder
    }

    var body: some View {
        ZStack {
            actionBackground
            taskContent
                .offset(x: rowOffset)
                .opacity(isLiftPlaceholder ? 0 : 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: TodoCardFramePreferenceKey.self,
                    value: proxy.frame(in: .named("scheduleRoot"))
                )
            }
        }
        .onPreferenceChange(TodoCardFramePreferenceKey.self) { cardFrameInRoot = $0 }
        .accessibilityElement(children: .contain)
        .onChange(of: revealedEdge) { _, _ in
            dragTranslation = 0
        }
        .onChange(of: isLiftPlaceholder) { _, placeholder in
            if !placeholder, touchMode == .drag {
                touchMode = .idle
            }
        }
        .onChange(of: liftEnabled) { _, enabled in
            guard !enabled else { return }
            cancelPendingLongPress()
            finishLiftIfStuck()
        }
        .onChange(of: touchFingerDown) { _, active in
            guard !active else { return }
            // Defer so a normal onEnded can clear touchMode first.
            DispatchQueue.main.async {
                handleTouchInterrupted()
            }
        }
        .onDisappear {
            cancelPendingLongPress()
            finishLiftIfStuck()
        }
    }

    /// Single recognizer: pending → (move → swipe | timer → drag | lift → tap).
    private var titleTouchGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("scheduleRoot"))
            .updating($touchFingerDown) { _, state, _ in
                state = true
            }
            .onChanged(handleTitleTouchChanged)
            .onEnded(handleTitleTouchEnded)
    }

    private func handleTitleTouchChanged(_ value: DragGesture.Value) {
        if touchMode == .idle {
            beginPendingTouch()
        }

        switch touchMode {
        case .idle, .yielded:
            break
        case .pending:
            guard TodoDragDeleteMath.exceedsMoveSlop(value.translation) else { return }
            enterDeciding()
            resolveDeciding(value.translation)
        case .deciding:
            resolveDeciding(value.translation)
        case .swipe:
            applySwipeTranslation(value.translation)
        case .drag:
            onLiftMoved?(value.translation, value.location)
        }
    }

    private func handleTitleTouchEnded(_ value: DragGesture.Value) {
        let mode = touchMode
        let startedAt = touchStartedAt
        cancelPendingLongPress()
        touchStartedAt = nil

        switch mode {
        case .idle:
            break
        case .yielded:
            touchMode = .idle
            onHorizontalDragActive(false)
        case .pending:
            touchMode = .idle
            onHorizontalDragActive(false)
            let elapsed = startedAt.map { Date.now.timeIntervalSince($0) } ?? .greatestFiniteMagnitude
            if TodoDragDeleteMath.shouldRecognizeTap(elapsed: elapsed, translation: value.translation) {
                onTap()
            }
        case .deciding:
            touchMode = .idle
            onHorizontalDragActive(false)
            resetDragTranslation()
        case .swipe:
            touchMode = .idle
            finishSwipe(with: value.translation)
        case .drag:
            touchMode = .idle
            onHorizontalDragActive(false)
            onLiftEnded?(value.translation, value.location)
        }
    }

    private func beginPendingTouch() {
        touchMode = .pending
        touchStartedAt = Date.now
        dragTranslation = 0
        guard liftEnabled else { return }
        let generation = longPressGeneration + 1
        longPressGeneration = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + TodoDragDeleteMath.longPressDuration) {
            guard generation == longPressGeneration, touchMode == .pending else { return }
            beginLift()
        }
    }

    private func enterDeciding() {
        cancelPendingLongPress()
        touchMode = .deciding
    }

    private func resolveDeciding(_ translation: CGSize) {
        if TodoDragDeleteMath.isHorizontalIntent(translation) {
            commitToSwipe()
            applySwipeTranslation(translation)
        } else if TodoDragDeleteMath.isVerticalIntent(translation) {
            yieldToScroll()
        }
    }

    private func commitToSwipe() {
        touchMode = .swipe
    }

    private func yieldToScroll() {
        touchMode = .yielded
        dragTranslation = 0
        // Keep date-swipe suppressed until finger-up (false only arms a 0.3s grace).
        onHorizontalDragActive(true)
    }

    private func applySwipeTranslation(_ translation: CGSize) {
        guard TodoDragDeleteMath.isHorizontalIntent(translation) else {
            dragTranslation = 0
            return
        }
        onHorizontalDragActive(true)
        dragTranslation = translation.width
    }

    private func finishSwipe(with translation: CGSize) {
        defer { onHorizontalDragActive(false) }
        guard TodoDragDeleteMath.isHorizontalIntent(translation) else {
            resetDragTranslation()
            return
        }

        let targetEdge: TaskCardRevealEdge?
        switch revealedEdge {
        case .leading:
            targetEdge = translation.width < 0 ? nil : .leading
        case .trailing:
            targetEdge = translation.width > 0 ? nil : .trailing
        case nil:
            targetEdge = translation.width > 0 ? .leading : .trailing
        }
        settleSwipe(to: targetEdge)
    }

    private func beginLift() {
        touchMode = .drag
        if revealedEdge != nil {
            withAnimation(.easeOut(duration: 0.15)) {
                onReveal(nil)
            }
        }
        dragTranslation = 0
        onHorizontalDragActive(true)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        onLiftBegan?(cardFrameInRoot)
    }

    private func cancelPendingLongPress() {
        longPressGeneration += 1
    }

    private func finishLiftIfStuck() {
        guard touchMode == .drag else { return }
        touchMode = .idle
        touchStartedAt = nil
        onHorizontalDragActive(false)
        onLiftCancelled?()
    }

    private func handleTouchInterrupted() {
        switch touchMode {
        case .idle:
            break
        case .pending, .deciding, .yielded:
            cancelPendingLongPress()
            touchMode = .idle
            touchStartedAt = nil
            onHorizontalDragActive(false)
        case .swipe:
            touchMode = .idle
            touchStartedAt = nil
            onHorizontalDragActive(false)
            resetDragTranslation()
        case .drag:
            finishLiftIfStuck()
        }
    }

    private var taskContent: some View {
        let style = SchedulePriorityStyle(priority: task.priority, colorScheme: colorScheme)
        return HStack(alignment: .center, spacing: 10) {
            // Completion stays a plain tap — title FSM is NOT attached here.
            Button(action: onToggleCompletion) {
                Image(systemName: statusIndicatorSymbol)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(statusIndicatorColor)
                    .frame(width: 30, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isUpdating || isLiftActive)
            .accessibilityLabel(toggleCompletionAccessibilityLabel)

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(task.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    Text(ScheduleFormat.todoTimeRange(task))
                        .font(.caption)
                        .lineLimit(1)
                        .opacity(0.78)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .trailing, spacing: 5) {
                    Text(task.workspaceName)
                    Text(task.projectName)
                }
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .frame(width: 102, alignment: .trailing)
                .opacity(0.82)
            }
            .contentShape(Rectangle())
            // simultaneous so vertical list scroll can continue; exclusive .gesture
            // with minDistance 0 would eat the title (most of the card).
            .simultaneousGesture(titleTouchGesture, including: isUpdating ? .none : .all)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(task.title)
            .accessibilityHint(
                liftEnabled
                    ? "轻点编辑，左右滑动改状态或优先级，长按拖到垃圾桶删除"
                    : "轻点编辑，左右滑动改状态或优先级"
            )
            .accessibilityAction(.default) { onTap() }

            if isUpdating {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 18)
                    .accessibilityLabel("正在更新任务")
            }
        }
        .foregroundStyle(style.foreground)
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .background(style.background)
        .overlay(alignment: .leading) {
            Capsule()
                .fill(style.accent)
                .frame(width: 4)
                .padding(.vertical, 8)
        }
    }

    private var actionBackground: some View {
        ZStack {
            if rowOffset > 0 {
                HStack(spacing: 0) {
                    actionPanel(statusOptions, selectedId: task.status, action: onStatusChange)
                        .frame(width: actionWidth)
                    Spacer(minLength: 0)
                }
            } else if rowOffset < 0 {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    actionPanel(priorityOptions, selectedId: task.priority, action: onPriorityChange)
                        .frame(width: actionWidth)
                }
            }
        }
        .background(TimiaTheme.field)
    }

    private func actionPanel(
        _ options: [ActionOption],
        selectedId: String?,
        action: @escaping (String) -> Void
    ) -> some View {
        HStack(spacing: 0) {
            ForEach(options) { option in
                Button {
                    guard option.id != selectedId else {
                        settleSwipe(to: nil)
                        return
                    }
                    action(option.id)
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: option.id == selectedId ? "checkmark.circle.fill" : "circle.fill")
                            .font(.system(size: 15, weight: .bold))
                        Text(option.label)
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(option.color.opacity(option.id == selectedId ? 1 : 0.82))
                }
                .buttonStyle(.plain)
                .disabled(isUpdating)
                .accessibilityLabel(option.label)
                .accessibilityValue(option.id == selectedId ? "已选择" : "")
            }
        }
    }

    private var isCompleted: Bool {
        task.status == "done" || task.status == "archived"
    }

    private var statusIndicatorSymbol: String {
        switch task.status {
        case "doing": "clock.fill"
        case "done": "checkmark.circle.fill"
        case "archived": "archivebox.fill"
        default: "circle"
        }
    }

    private var statusIndicatorColor: Color {
        TaskStatusPalette.color(for: task.status)
    }

    private var toggleCompletionAccessibilityLabel: String {
        isCompleted ? "将\(task.title)设为未开始" : "完成\(task.title)"
    }

    private var baseOffset: CGFloat {
        switch revealedEdge {
        case .leading: actionWidth
        case .trailing: -actionWidth
        case nil: 0
        }
    }

    private var rowOffset: CGFloat {
        let proposed = baseOffset + dragTranslation
        switch revealedEdge {
        case .leading:
            return min(max(proposed, 0), actionWidth)
        case .trailing:
            return min(max(proposed, -actionWidth), 0)
        case nil:
            return min(max(proposed, -actionWidth), actionWidth)
        }
    }

    private func settleSwipe(to edge: TaskCardRevealEdge?) {
        withAnimation(.snappy(duration: 0.22)) {
            dragTranslation = 0
            onReveal(edge)
        }
    }

    private func resetDragTranslation() {
        withAnimation(.snappy(duration: 0.22)) {
            dragTranslation = 0
        }
    }
}

private struct DashedDivider: View {
    var body: some View {
        Line()
            .stroke(TimiaTheme.border.opacity(0.52), style: StrokeStyle(lineWidth: 0.7, dash: [3, 4]))
            .frame(height: 1)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return path
        }
    }
}

private enum ScheduleFormat {
    struct Placement {
        let dayIndex: Int
        let startMinutes: Int
        let durationMinutes: Int
    }

    static func dayKey(_ date: Date) -> String {
        let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }

    static func date(_ key: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: key)
    }

    static func monthTitle(_ date: Date) -> String {
        let components = Calendar.current.dateComponents([.year, .month], from: date)
        return String(format: "%04d年%02d月", components.year ?? 0, components.month ?? 0)
    }

    static func fullDateLabel(_ date: Date) -> String {
        let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d年%02d月%02d日",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }

    static func monthKey(_ date: Date) -> String {
        let components = Calendar.current.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", components.year ?? 0, components.month ?? 0)
    }

    static func monthDate(_ key: String) -> Date? {
        let values = key.split(separator: "-")
        guard values.count == 2,
              let year = Int(values[0]),
              let month = Int(values[1]) else {
            return nil
        }
        return Calendar.current.date(from: DateComponents(year: year, month: month, day: 1))
    }

    static func weekdayLetter(_ date: Date) -> String {
        let values = ["日", "一", "二", "三", "四", "五", "六"]
        return values[Calendar.current.component(.weekday, from: date) - 1]
    }

    static func week(containing date: Date, calendar: Calendar = TimiaWeekCalendar.calendar()) -> [Date] {
        weekDaysContaining(date, calendar: calendar)
    }

    static func weekKey(_ date: Date) -> String {
        dayKey(week(containing: date).first ?? date)
    }

    static func weekLabel(_ date: Date, calendar: Calendar = TimiaWeekCalendar.calendar()) -> String {
        let weekStart = week(containing: date, calendar: calendar).first ?? calendar.startOfDay(for: date)
        var weekYear = calendar.component(.year, from: weekStart)
        var firstWeekStart = firstFullWeekStart(in: weekYear, calendar: calendar)

        if weekStart < firstWeekStart {
            weekYear -= 1
            firstWeekStart = firstFullWeekStart(in: weekYear, calendar: calendar)
        }

        let elapsedDays = calendar.dateComponents([.day], from: firstWeekStart, to: weekStart).day ?? 0
        return "\(weekYear)年第\(max(1, elapsedDays / 7 + 1))周"
    }

    private static func firstFullWeekStart(in year: Int, calendar: Calendar) -> Date {
        let januaryFirst = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) ?? Date()
        let delta = leadingWeekdayBlanks(for: januaryFirst, calendar: calendar)
        let daysUntilStart = delta == 0 ? 0 : 7 - delta
        return calendar.date(byAdding: .day, value: daysUntilStart, to: januaryFirst) ?? januaryFirst
    }

    static func parseISO(_ value: String?) -> Date? {
        guard let value else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }

    static func isAllDay(_ task: ScheduleTask) -> Bool {
        guard let start = parseISO(task.startAt), let end = parseISO(task.endAt) else {
            return task.startAt == nil
        }
        return end.timeIntervalSince(start) >= 23 * 3600
    }

    static func placement(for task: ScheduleTask, days: [Date]) -> Placement? {
        guard let start = parseISO(task.startAt),
              let dayIndex = days.firstIndex(where: { Calendar.current.isDate($0, inSameDayAs: start) }) else {
            return nil
        }
        let end = parseISO(task.endAt) ?? start.addingTimeInterval(3600)
        let components = Calendar.current.dateComponents([.hour, .minute], from: start)
        let startMinutes = max(0, (components.hour ?? 0) * 60 + (components.minute ?? 0))
        let duration = max(30, min(24 * 60 - startMinutes, Int(end.timeIntervalSince(start) / 60)))
        return Placement(dayIndex: dayIndex, startMinutes: startMinutes, durationMinutes: duration)
    }

    static func timeRange(_ task: ScheduleTask) -> String {
        guard let start = parseISO(task.startAt) else { return "" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        if let end = parseISO(task.endAt) {
            return "\(formatter.string(from: start)) – \(formatter.string(from: end))"
        }
        return formatter.string(from: start)
    }

    static func todoTimeRange(_ task: ScheduleTask) -> String {
        guard let start = parseISO(task.startAt) else { return "未设置时间" }
        let end = parseISO(task.endAt)
        let dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "zh_CN")
        dayFormatter.dateFormat = "M月d日 HH:mm"
        guard let end else { return dayFormatter.string(from: start) }

        if Calendar.current.isDate(start, inSameDayAs: end) {
            let timeFormatter = DateFormatter()
            timeFormatter.locale = Locale(identifier: "zh_CN")
            timeFormatter.dateFormat = "HH:mm"
            return "\(dayFormatter.string(from: start)) – \(timeFormatter.string(from: end))"
        }
        return "\(dayFormatter.string(from: start)) – \(dayFormatter.string(from: end))"
    }

    static func fullDateTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter.string(from: date)
    }
}

private extension CurrentUser {
    var initials: String {
        let value = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = value.first { return String(first).uppercased() }
        return String(email.prefix(1)).uppercased()
    }
}
