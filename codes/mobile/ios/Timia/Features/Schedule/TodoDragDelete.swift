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

/// Geometry and session helpers for Todo-mode long-press → drag-to-trash delete.
enum TodoDragDeleteMath {
    static let longPressDuration: TimeInterval = 0.35
    /// Matches `SwipeTaskCard.horizontalIntentRatio` — horizontal wins over lift.
    static let horizontalIntentRatio: CGFloat = 1.25
    static let trashDiameter: CGFloat = 64
    /// Gap between the top of the idle dock capsules and the trash circle.
    static let trashGapAboveDock: CGFloat = 18
    /// Extra hit padding around the trash circle while dragging.
    static let trashHitExpansion: CGFloat = 14
    static let liftScale: CGFloat = 1.04
    static let dropScale: CGFloat = 0.12
    static let dropAnimationDuration: TimeInterval = 0.28
    static let cancelAnimationDuration: TimeInterval = 0.22

    static func isHorizontalIntent(_ translation: CGSize) -> Bool {
        abs(translation.width) > abs(translation.height) * horizontalIntentRatio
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

/// Red circular trash target shown above the bottom schedule dock while a card is lifted.
struct TodoDeleteDropZone: View {
    let isHot: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(Color(hex: "#EF4444").opacity(isHot ? 1 : 0.92))
                .shadow(color: Color(hex: "#EF4444").opacity(isHot ? 0.45 : 0.28), radius: isHot ? 16 : 10, y: 4)
            Image(systemName: "trash.fill")
                .font(.system(size: isHot ? 26 : 22, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: TodoDragDeleteMath.trashDiameter, height: TodoDragDeleteMath.trashDiameter)
        .scaleEffect(isHot ? 1.12 : 1)
        .accessibilityIdentifier("todo-delete-dropzone")
        .accessibilityLabel("删除任务")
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
        ZStack {
            Color.black.opacity(session.phase == .dropping ? 0.12 : 0.06)
                .ignoresSafeArea()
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
                .allowsHitTesting(false)
        }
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
                Text(session.task.projectName)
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
        .shadow(color: TimiaTheme.shadow.opacity(0.55), radius: 18, y: 10)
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
