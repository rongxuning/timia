import XCTest
@testable import Timia

final class TodoDragDeleteTests: XCTestCase {
    func testGestureThresholdsAreMutuallyExclusive() {
        XCTAssertGreaterThan(TodoDragDeleteMath.longPressDuration, TodoDragDeleteMath.tapMaxDuration)
        XCTAssertGreaterThanOrEqual(TodoDragDeleteMath.moveSlop, 10)
        XCTAssertLessThanOrEqual(TodoDragDeleteMath.tapMaxDuration, 0.25)
        XCTAssertEqual(TodoDragDeleteMath.longPressDuration, 0.5, accuracy: 0.001)
    }

    func testMoveSlopCancelsTapAndLongPressWindow() {
        XCTAssertFalse(TodoDragDeleteMath.exceedsMoveSlop(.zero))
        XCTAssertFalse(TodoDragDeleteMath.exceedsMoveSlop(CGSize(width: 8, height: 0)))
        XCTAssertTrue(TodoDragDeleteMath.exceedsMoveSlop(CGSize(width: 13, height: 0)))
        XCTAssertTrue(TodoDragDeleteMath.exceedsMoveSlop(CGSize(width: 0, height: 13)))
        XCTAssertEqual(TodoDragDeleteMath.touchDistance(CGSize(width: 3, height: 4)), 5, accuracy: 0.01)
    }

    func testTapRequiresShortStillPress() {
        XCTAssertTrue(
            TodoDragDeleteMath.shouldRecognizeTap(
                elapsed: 0.12,
                translation: CGSize(width: 4, height: 2)
            )
        )
        XCTAssertFalse(
            TodoDragDeleteMath.shouldRecognizeTap(
                elapsed: 0.35,
                translation: .zero
            )
        )
        XCTAssertFalse(
            TodoDragDeleteMath.shouldRecognizeTap(
                elapsed: 0.1,
                translation: CGSize(width: 20, height: 0)
            )
        )
    }

    func testHorizontalIntentMatchesSwipeCardRatio() {
        XCTAssertTrue(TodoDragDeleteMath.isHorizontalIntent(CGSize(width: 20, height: 10)))
        XCTAssertTrue(TodoDragDeleteMath.isHorizontalIntent(CGSize(width: -30, height: 5)))
        XCTAssertFalse(TodoDragDeleteMath.isHorizontalIntent(CGSize(width: 10, height: 20)))
        XCTAssertFalse(TodoDragDeleteMath.isHorizontalIntent(CGSize(width: 10, height: 10)))
    }

    func testVerticalIntentUsesSameRatioAsHorizontal() {
        XCTAssertTrue(TodoDragDeleteMath.isVerticalIntent(CGSize(width: 10, height: 20)))
        XCTAssertTrue(TodoDragDeleteMath.isVerticalIntent(CGSize(width: 5, height: -30)))
        XCTAssertFalse(TodoDragDeleteMath.isVerticalIntent(CGSize(width: 20, height: 10)))
        XCTAssertFalse(TodoDragDeleteMath.isVerticalIntent(CGSize(width: 10, height: 10)))
        // Ambiguous samples stay undecided until one axis wins the ratio.
        XCTAssertFalse(TodoDragDeleteMath.isHorizontalIntent(CGSize(width: 12, height: 11)))
        XCTAssertFalse(TodoDragDeleteMath.isVerticalIntent(CGSize(width: 12, height: 11)))
    }

    func testTrashFrameSitsAboveDockCentered() {
        let size = CGSize(width: 390, height: 844)
        let safeBottom: CGFloat = 34
        let frame = TodoDragDeleteMath.trashFrame(containerSize: size, safeAreaBottom: safeBottom)
        let dock = TodoDragDeleteMath.dockHeight(safeAreaBottom: safeBottom)

        XCTAssertEqual(frame.width, TodoDragDeleteMath.trashDiameter)
        XCTAssertEqual(frame.height, TodoDragDeleteMath.trashDiameter)
        XCTAssertEqual(frame.midX, size.width / 2, accuracy: 0.5)
        XCTAssertEqual(
            frame.maxY,
            size.height - dock - TodoDragDeleteMath.trashGapAboveDock,
            accuracy: 0.5
        )
        XCTAssertGreaterThan(frame.minY, 0)
    }

    func testIsOverTrashUsesExpandedHitArea() {
        let trash = CGRect(x: 100, y: 200, width: 64, height: 64)
        XCTAssertTrue(TodoDragDeleteMath.isOverTrash(point: CGPoint(x: 132, y: 232), trashFrame: trash))
        XCTAssertTrue(
            TodoDragDeleteMath.isOverTrash(
                point: CGPoint(x: trash.minX - 10, y: trash.midY),
                trashFrame: trash
            )
        )
        XCTAssertFalse(
            TodoDragDeleteMath.isOverTrash(
                point: CGPoint(x: trash.minX - 40, y: trash.midY),
                trashFrame: trash
            )
        )
    }

    func testCardCenterAppliesTranslation() {
        let origin = CGRect(x: 16, y: 100, width: 200, height: 60)
        let center = TodoDragDeleteMath.cardCenter(
            originFrame: origin,
            translation: CGSize(width: 10, height: -40)
        )
        XCTAssertEqual(center.x, origin.midX + 10, accuracy: 0.01)
        XCTAssertEqual(center.y, origin.midY - 40, accuracy: 0.01)
    }

    @MainActor
    func testApplyFingerMoveUpdatesVisualInOneShot() {
        let session = TodoDragDeleteSession(
            task: ScheduleTask(
                id: "t1",
                title: "拖删",
                body: nil,
                color: "#000",
                status: "todo",
                priority: "2",
                startAt: nil,
                endAt: nil,
                completedAt: nil,
                details: nil,
                version: 1,
                createdBy: nil,
                assignee: nil,
                participants: nil,
                location: nil,
                workspaceId: "w",
                workspaceName: "W",
                projectId: "p",
                projectName: "P"
            ),
            subtitle: "全天",
            originFrame: CGRect(x: 0, y: 0, width: 100, height: 40),
            trashFrame: CGRect(x: 50, y: 400, width: 64, height: 64)
        )
        XCTAssertTrue(session.visual.isFingerTracking)
        session.applyFingerMove(
            translation: CGSize(width: 8, height: -20),
            isOverTrash: true
        )
        XCTAssertEqual(session.visual.phase, .dragging)
        XCTAssertEqual(session.visual.translation.width, 8, accuracy: 0.01)
        XCTAssertEqual(session.visual.translation.height, -20, accuracy: 0.01)
        XCTAssertTrue(session.visual.isOverTrash)
        XCTAssertTrue(session.visual.isFingerTracking)
    }
}
