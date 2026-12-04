import XCTest
@testable import Timia

final class CalendarCultureTests: XCTestCase {
    func testSolarTermAnchorsPreferTermName() {
        XCTAssertEqual(
            CalendarCulture.secondaryLabel(on: "2024-02-04", showLunarCalendar: true),
            "立春"
        )
        XCTAssertEqual(
            CalendarCulture.secondaryLabel(on: "2025-02-03", showLunarCalendar: true),
            "立春"
        )
        XCTAssertEqual(
            CalendarCulture.secondaryLabel(on: "2026-02-04", showLunarCalendar: true),
            "立春"
        )
        XCTAssertEqual(
            CalendarCulture.secondaryLabel(on: "2024-12-21", showLunarCalendar: true),
            "冬至"
        )
        XCTAssertEqual(
            CalendarCulture.secondaryLabel(on: "2026-12-22", showLunarCalendar: true),
            "冬至"
        )
    }

    func testToggleOffHidesSecondaryLabel() {
        XCTAssertNil(CalendarCulture.secondaryLabel(on: "2026-02-04", showLunarCalendar: false))
        XCTAssertNil(CalendarCulture.secondaryLabel(on: "2026-02-05", showLunarCalendar: false))
    }

    func testNonTermDayFallsBackToLunar() {
        let label = CalendarCulture.secondaryLabel(on: "2026-02-05", showLunarCalendar: true)
        XCTAssertNotNil(label)
        XCTAssertNotEqual(label, "立春")
        XCTAssertFalse(label?.isEmpty ?? true)
    }

    func testLeapMonthFirstDayPrefixedWithRun() {
        // Shared solar-term / lunar keys are Asia/Shanghai civil days;
        // 2025-07-25 is 闰六月初一 in that zone regardless of device TZ.
        let label = CalendarCulture.lunarLabel(on: "2025-07-25")
        XCTAssertEqual(label, "闰六月")
    }

    func testMissingShowLunarCalendarKeyDefaultsOn() throws {
        let json = Data("""
        {"id":"1","email":"a@b.c","display_name":"a","system_role":"user","week_starts_on":1}
        """.utf8)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let user = try decoder.decode(CurrentUser.self, from: json)
        XCTAssertTrue(user.showLunarCalendar)
        XCTAssertEqual(user.weekStartsOn, 1)
    }
}
