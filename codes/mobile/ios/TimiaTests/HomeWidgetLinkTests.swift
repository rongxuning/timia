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

    func testCalendarWidgetURLsOpenMonth() {
        XCTAssertEqual(
            HomeWidgetLink.parse(HomeWidgetLink.calendarURL()),
            .calendar(dayKey: nil)
        )
        XCTAssertEqual(
            HomeWidgetLink.parse(HomeWidgetLink.calendarURL(dayKey: "2026-12-22")),
            .calendar(dayKey: "2026-12-22")
        )
        XCTAssertEqual(
            URLComponents(url: HomeWidgetLink.calendarURL(), resolvingAgainstBaseURL: false)?
                .queryItems?
                .first(where: { $0.name == "view" })?
                .value,
            "month"
        )
    }
}
