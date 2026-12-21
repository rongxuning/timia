import WidgetKit

struct HomeWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: HomeWidgetSnapshot
}

struct HomeWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> HomeWidgetEntry {
        HomeWidgetEntry(date: Date(), snapshot: .signedOutPlaceholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (HomeWidgetEntry) -> Void) {
        completion(
            HomeWidgetEntry(
                date: Date(),
                snapshot: HomeWidgetSnapshotStore.load() ?? .signedOutPlaceholder
            )
        )
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HomeWidgetEntry>) -> Void) {
        Task {
            let snapshot = await HomeWidgetAPI.refreshSnapshot()
            let next = HomeWidgetReload.nextDate(after: Date())
            completion(
                Timeline(
                    entries: [HomeWidgetEntry(date: Date(), snapshot: snapshot)],
                    policy: .after(next)
                )
            )
        }
    }
}
