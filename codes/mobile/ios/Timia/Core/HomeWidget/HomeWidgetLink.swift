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
}
