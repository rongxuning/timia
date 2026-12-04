import Foundation
import SwiftUI

private struct ShowLunarCalendarKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var showLunarCalendar: Bool {
        get { self[ShowLunarCalendarKey.self] }
        set { self[ShowLunarCalendarKey.self] = newValue }
    }
}

/// Lunar / solar-term secondary labels for calendar day cells.
/// Solar terms come from the shared `solar-terms.json` (same file as Web).
/// Civil `YYYY-MM-DD` keys are interpreted in Asia/Shanghai to match that table.
enum CalendarCulture {
    private static let shanghai = TimeZone(identifier: "Asia/Shanghai") ?? TimeZone(secondsFromGMT: 8 * 3600)!

    private static let solarTerms: [String: String] = {
        guard
            let url = Bundle.main.url(forResource: "solar-terms", withExtension: "json"),
            let data = try? Data(contentsOf: url),
            let map = try? JSONDecoder().decode([String: String].self, from: data)
        else {
            return [:]
        }
        return map
    }()

    private static let chineseCalendar: Calendar = {
        var calendar = Calendar(identifier: .chinese)
        calendar.timeZone = shanghai
        return calendar
    }()

    private static let dayNames: [Int: String] = {
        let digits = ["一", "二", "三", "四", "五", "六", "七", "八", "九", "十"]
        var map: [Int: String] = [:]
        for day in 1 ... 10 {
            map[day] = "初\(digits[day - 1])"
        }
        for day in 11 ... 19 {
            map[day] = "十\(digits[day - 11])"
        }
        map[20] = "二十"
        for day in 21 ... 29 {
            map[day] = "廿\(digits[day - 21])"
        }
        map[30] = "三十"
        return map
    }()

    private static let monthNames = [
        "正月", "二月", "三月", "四月", "五月", "六月",
        "七月", "八月", "九月", "十月", "冬月", "腊月",
    ]

    static func solarTerm(on dateKey: String) -> String? {
        solarTerms[dateKey]
    }

    static func lunarLabel(on dateKey: String) -> String? {
        guard let date = gregorianDate(from: dateKey) else { return nil }
        let comps = chineseCalendar.dateComponents([.month, .day, .isLeapMonth], from: date)
        guard let month = comps.month, let day = comps.day else { return nil }
        if day == 1 {
            let index = max(1, min(month, monthNames.count)) - 1
            let name = monthNames[index]
            return (comps.isLeapMonth == true) ? "闰\(name)" : name
        }
        return dayNames[day]
    }

    private static func gregorianDate(from dateKey: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = shanghai
        formatter.calendar = gregorian
        formatter.timeZone = shanghai
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: dateKey)
    }

    /// Secondary caption under the Gregorian day. Solar term wins over lunar.
    static func secondaryLabel(on dateKey: String, showLunarCalendar: Bool) -> String? {
        guard showLunarCalendar else { return nil }
        return solarTerm(on: dateKey) ?? lunarLabel(on: dateKey)
    }
}
