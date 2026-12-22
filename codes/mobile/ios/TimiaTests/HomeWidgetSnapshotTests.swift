import XCTest
@testable import Timia

final class HomeWidgetSnapshotTests: XCTestCase {
    func testSaveLoadAndClearRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("home-widget-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        var snapshot = HomeWidgetSnapshot.signedOutPlaceholder
        snapshot.signedIn = true
        snapshot.today = [
            HomeWidgetTodo(
                id: "t1",
                title: "写方案",
                status: "todo",
                version: 2,
                workspaceId: "ws",
                projectId: "pj",
                timeLabel: "09:00",
                completedAt: nil
            )
        ]
        HomeWidgetSnapshotStore.save(snapshot, directory: directory)
        let loaded = try XCTUnwrap(HomeWidgetSnapshotStore.load(directory: directory))
        XCTAssertEqual(loaded.today.map(\.id), ["t1"])
        XCTAssertEqual(loaded.signedIn, true)

        HomeWidgetSnapshotStore.clear(directory: directory)
        XCTAssertNil(HomeWidgetSnapshotStore.load(directory: directory))
    }

    func testPreviewPlaceholderContainsCalendarAndTodos() {
        let preview = HomeWidgetSnapshot.previewPlaceholder
        XCTAssertTrue(preview.signedIn)
        XCTAssertFalse(preview.today.isEmpty)
        XCTAssertFalse(preview.monthTasksByDay.isEmpty)
        XCTAssertEqual(preview.month, Calendar.current.component(.month, from: Date()))
        XCTAssertEqual(preview.undatedTasks.map(\.id), ["preview-undated"])
    }

    func testBuilderKeepsUndatedAfterFuture() {
        let snapshot = HomeWidgetSnapshotBuilder.make(
            columns: [
                "todo": [homeWidgetTestTask("today", status: "todo")],
                "doing": [],
                "done": [],
            ],
            future: [homeWidgetTestTask("future", status: "todo")],
            overdue: [homeWidgetTestTask("overdue", status: "todo")],
            weeks: [],
            weekStartsOn: 1,
            involvement: "any",
            undated: [homeWidgetTestTask("undated", status: "todo")]
        )
        XCTAssertEqual(snapshot.undatedTasks.map(\.id), ["undated"])
        XCTAssertEqual(
            homeWidgetOrderedTodos(
                today: snapshot.today,
                overdue: snapshot.overdue,
                future: snapshot.future,
                undated: snapshot.undatedTasks
            ).map(\.id),
            ["today", "overdue", "future", "undated"]
        )
    }
}
