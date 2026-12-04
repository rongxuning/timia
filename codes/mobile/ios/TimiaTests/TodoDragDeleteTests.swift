import XCTest
@testable import Timia

final class TodoDragDeleteTests: XCTestCase {
    func testLongPressIsLongerThanACasualTap() {
        // Must stay clearly above a normal tap so completion / open-detail still work.
        XCTAssertGreaterThanOrEqual(TodoDragDeleteMath.longPressDuration, 0.5)
    }

    func testHorizontalIntentMatchesSwipeCardRatio() {
        XCTAssertTrue(TodoDragDeleteMath.isHorizontalIntent(CGSize(width: 20, height: 10)))
        XCTAssertTrue(TodoDragDeleteMath.isHorizontalIntent(CGSize(width: -30, height: 5)))
        XCTAssertFalse(TodoDragDeleteMath.isHorizontalIntent(CGSize(width: 10, height: 20)))
        XCTAssertFalse(TodoDragDeleteMath.isHorizontalIntent(CGSize(width: 10, height: 10)))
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
}
