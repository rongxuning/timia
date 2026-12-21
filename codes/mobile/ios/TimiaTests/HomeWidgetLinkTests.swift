import XCTest
@testable import Timia

final class HomeWidgetLinkTests: XCTestCase {
    func testParsesCalendarAndTodoLinks() {
        XCTAssertEqual(
            HomeWidgetLink.parse(URL(string: "timia://schedule/calendar?date=2026-10-14")!),
            .calendar(dayKey: "2026-10-14")
        )
        XCTAssertEqual(
            HomeWidgetLink.parse(URL(string: "timia://schedule/todo?item=abc")!),
            .todo(itemID: "abc")
        )
        XCTAssertNil(HomeWidgetLink.parse(URL(string: "timia://wechat")!))
    }
}
