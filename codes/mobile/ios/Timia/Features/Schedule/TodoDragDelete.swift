import SwiftUI

/// Card frame in the `scheduleRoot` coordinate space (for lift overlay alignment).
struct TodoCardFramePreferenceKey: PreferenceKey {
    static let defaultValue: CGRect = .zero

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero {
            value = next
        }
    }
}

struct ScheduleRootSizePreferenceKey: PreferenceKey {
    static let defaultValue: CGSize = .zero

    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next != .zero {
            value = next
        }
    }
}

/// Exclusive touch outcomes for the title/meta area (status circle stays separate).
enum TodoCardGestureMode: Equatable {
    case idle
    /// Finger down; long-press timer may still be running.
    case pending
    /// Past slop; long-press/tap cancelled; waiting for clear horizontal or vertical intent.
    case deciding
    /// Clear horizontal intent — swipe owns the touch.
    case swipe
    /// Clear vertical intent — list/date scroll; card gestures done for this touch.
    case yielded
    /// Long-press fired — drag-to-delete owns the touch.
    case drag
}

/// Geometry and session helpers for Todo-mode long-press → drag-to-trash delete.
enum TodoDragDeleteMath {
    /// Hold still this long (with movement under `moveSlop`) to enter drag-delete.
    static let longPressDuration: TimeInterval = 0.5
    /// Max press duration for a tap-to-edit; between this and long-press → ignore.
    static let tapMaxDuration: TimeInterval = 0.2
    /// Finger travel that cancels long-press / tap and commits to move/swipe.
    static let moveSlop: CGFloat = 12
    /// Matches `SwipeTaskCard` horizontal bias — vertical moves past slop still cancel lift.
    static let horizontalIntentRatio: CGFloat = 1.25
    static let trashDiameter: CGFloat = 64
    /// Gap between the top of the idle dock capsules and the trash circle.
    static let trashGapAboveDock: CGFloat = 18
    /// Extra hit padding around the trash circle while dragging.
    static let trashHitExpansion: CGFloat = 14
    static let liftScale: CGFloat = 1.02
    static let dropScale: CGFloat = 0.12
    static let dropAnimationDuration: TimeInterval = 0.28
    static let cancelAnimationDuration: TimeInterval = 0.22

    static func touchDistance(_ translation: CGSize) -> CGFloat {
        hypot(translation.width, translation.height)
    }

    static func exceedsMoveSlop(_ translation: CGSize) -> Bool {
        touchDistance(translation) > moveSlop
    }

    /// After finger-up while still `.pending`: tap, or ignore (held too long / jitter).
    static func shouldRecognizeTap(
        elapsed: TimeInterval,
        translation: CGSize
    ) -> Bool {
        elapsed < tapMaxDuration && !exceedsMoveSlop(translation)
    }

    static func isHorizontalIntent(_ translation: CGSize) -> Bool {
        abs(translation.width) > abs(translation.height) * horizontalIntentRatio
    }

    static func isVerticalIntent(_ translation: CGSize) -> Bool {
        abs(translation.height) > abs(translation.width) * horizontalIntentRatio
    }

    /// Idle dock height from the physical bottom through the mode/tool capsules.
    static func dockHeight(safeAreaBottom: CGFloat) -> CGFloat {
        ScheduleDockMetrics.idleContentClearance(safeAreaBottom: safeAreaBottom)
    }

    /// Trash circle frame in the schedule container (origin top-leading).
    static func trashFrame(containerSize: CGSize, safeAreaBottom: CGFloat) -> CGRect {
        let diameter = trashDiameter
        let dock = dockHeight(safeAreaBottom: safeAreaBottom)
        let x = (containerSize.width - diameter) / 2
        let y = containerSize.height - dock - trashGapAboveDock - diameter
        return CGRect(x: x, y: y, width: diameter, height: diameter)
    }

    static func isOverTrash(point: CGPoint, trashFrame: CGRect) -> Bool {
        let expanded = trashFrame.insetBy(dx: -trashHitExpansion, dy: -trashHitExpansion)
        return expanded.contains(point)
    }

    /// Finger / card center used for drop targeting (card mid-point after translation).
    static func cardCenter(originFrame: CGRect, translation: CGSize) -> CGPoint {
        CGPoint(
            x: originFrame.midX + translation.width,
            y: originFrame.midY + translation.height
        )
    }
}

enum TodoDragDeletePhase: Equatable {
    case lifting
    case dragging
    case dropping
    case cancelling
}

struct TodoDragDeleteSession: Equatable {
    let task: ScheduleTask
    /// Matches the live row subtitle (`todoTimeRange`), not project name.
    let subtitle: String
    let originFrame: CGRect
    var translation: CGSize = .zero
    var scale: CGFloat = TodoDragDeleteMath.liftScale
    var opacity: Double = 1
    var isOverTrash: Bool = false
    var phase: TodoDragDeletePhase = .lifting

    var floatingFrame: CGRect {
        originFrame.offsetBy(dx: translation.width, dy: translation.height)
    }
}

/// Closed `trash.fill` vs open-lid glyph when the dragged card is over the zone.
struct TodoTrashGlyph: View {
    var isOpen: Bool

    var body: some View {
        ZStack {
            Image(systemName: "trash.fill")
                .font(.system(size: 22, weight: .semibold))
                .opacity(isOpen ? 0 : 1)

            openLidTrash
                .opacity(isOpen ? 1 : 0)
        }
        .frame(width: 28, height: 28)
        .foregroundStyle(.white)
        .accessibilityHidden(true)
    }

    /// White open-lid can matching the delete-zone reference (lid tilted up-left).
    private var openLidTrash: some View {
        ZStack(alignment: .top) {
            // Lid + handle, hinged on the leading edge.
            VStack(spacing: 2) {
                Capsule()
                    .frame(width: 7, height: 2)
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .frame(width: 22, height: 3)
            }
            .rotationEffect(.degrees(-32), anchor: .leading)
            .offset(x: -1, y: -1)

            // Bucket body with two vertical ribs.
            ZStack {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .frame(width: 18, height: 15)
                HStack(spacing: 5) {
                    Capsule().frame(width: 1.6, height: 9)
                    Capsule().frame(width: 1.6, height: 9)
                }
                .foregroundStyle(Color(hex: "#EF4444"))
            }
            .padding(.top, 8)
        }
        .frame(width: 28, height: 28)
    }
}

/// Red circular trash target shown above the bottom schedule dock while a card is lifted.
struct TodoDeleteDropZone: View {
    let isHot: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(Color(hex: "#EF4444"))
                .shadow(color: Color(hex: "#EF4444").opacity(0.28), radius: 10, y: 4)
            TodoTrashGlyph(isOpen: isHot)
        }
        .frame(width: TodoDragDeleteMath.trashDiameter, height: TodoDragDeleteMath.trashDiameter)
        .overlay(alignment: .top) {
            Text("松手即可删除")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color(hex: "#EF4444"), in: Capsule())
                .opacity(isHot ? 1 : 0)
                .fixedSize()
                .offset(y: TodoDragDeleteMath.trashDiameter + 8)
                .accessibilityHidden(!isHot)
        }
        // Icon / caption swap only — no scale pulse (that felt hitchy while dragging).
        .animation(.easeOut(duration: 0.12), value: isHot)
        .accessibilityIdentifier("todo-delete-dropzone")
        .accessibilityLabel(isHot ? "松手即可删除" : "删除任务")
    }
}

/// Full-screen overlay: trash zone + floating card clone.
struct TodoDragDeleteOverlay: View {
    let session: TodoDragDeleteSession
    let safeAreaBottom: CGFloat
    let colorScheme: ColorScheme
    let containerSize: CGSize

    private var trashFrame: CGRect {
        TodoDragDeleteMath.trashFrame(containerSize: containerSize, safeAreaBottom: safeAreaBottom)
    }

    var body: some View {
        // Sized to the measured schedule root — do not use ignoresSafeArea Color
        // as a ZStack child (that expands the parent and desyncs lift geometry).
        ZStack {
            Color.black.opacity(session.phase == .dropping ? 0.1 : 0.04)
                .allowsHitTesting(false)

            TodoDeleteDropZone(isHot: session.isOverTrash)
                .position(x: trashFrame.midX, y: trashFrame.midY)
                .allowsHitTesting(false)

            floatingCard
                .frame(width: session.originFrame.width, height: session.originFrame.height)
                .scaleEffect(session.scale)
                .opacity(session.opacity)
                .position(
                    x: session.originFrame.midX + session.translation.width,
                    y: session.originFrame.midY + session.translation.height
                )
                // Follow the finger without implicit animation lag.
                .transaction { transaction in
                    if session.phase == .dragging || session.phase == .lifting {
                        transaction.animation = nil
                    }
                }
                .allowsHitTesting(false)
        }
        .frame(width: containerSize.width, height: containerSize.height)
        .allowsHitTesting(false)
    }

    private var floatingCard: some View {
        let style = SchedulePriorityStyle(priority: session.task.priority, colorScheme: colorScheme)
        return HStack(alignment: .center, spacing: 10) {
            Image(systemName: statusSymbol)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(TaskStatusPalette.color(for: session.task.status))
                .frame(width: 30, height: 36)

            VStack(alignment: .leading, spacing: 5) {
                Text(session.task.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Text(session.subtitle)
                    .font(.caption)
                    .lineLimit(1)
                    .opacity(0.78)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 5) {
                Text(session.task.workspaceName)
                Text(session.task.projectName)
            }
            .font(.caption.weight(.medium))
            .lineLimit(1)
            .frame(width: 102, alignment: .trailing)
            .opacity(0.82)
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
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .shadow(color: TimiaTheme.shadow.opacity(0.35), radius: 10, y: 6)
    }

    private var statusSymbol: String {
        switch session.task.status {
        case "doing": "clock.fill"
        case "done": "checkmark.circle.fill"
        case "archived": "archivebox.fill"
        default: "circle"
        }
    }
}
