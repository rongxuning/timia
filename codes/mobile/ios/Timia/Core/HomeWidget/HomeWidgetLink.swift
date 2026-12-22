import Foundation

enum HomeWidgetLink: Equatable, Sendable {
    case calendar(dayKey: String?)
    case todo(itemID: String?)

    static func parse(_ url: URL) -> HomeWidgetLink? {
        guard url.scheme == "timia", url.host == "schedule" else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch url.path {
        case "/calendar":
            return .calendar(dayKey: items.first(where: { $0.name == "date" })?.value)
        case "/todo":
            return .todo(itemID: items.first(where: { $0.name == "item" })?.value)
        default:
            return nil
        }
    }

    /// Calendar widget taps always open the in-app month grid.
    static func calendarURL(dayKey: String? = nil) -> URL {
        var components = URLComponents()
        components.scheme = "timia"
        components.host = "schedule"
        components.path = "/calendar"
        var items = [URLQueryItem(name: "view", value: "month")]
        if let dayKey, !dayKey.isEmpty {
            items.append(URLQueryItem(name: "date", value: dayKey))
        }
        components.queryItems = items
        return components.url ?? URL(string: "timia://schedule/calendar?view=month")!
    }

    static func todoURL(itemID: String? = nil) -> URL {
        var components = URLComponents()
        components.scheme = "timia"
        components.host = "schedule"
        components.path = "/todo"
        if let itemID, !itemID.isEmpty {
            components.queryItems = [URLQueryItem(name: "item", value: itemID)]
        }
        return components.url ?? URL(string: "timia://schedule/todo")!
    }
}
