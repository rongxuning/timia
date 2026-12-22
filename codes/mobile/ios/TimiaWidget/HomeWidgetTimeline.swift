import WidgetKit

struct HomeWidgetEntry: TimelineEntry, Sendable {
    let date: Date
    let snapshot: HomeWidgetSnapshot
}

/// WidgetKit completion handlers are not Sendable; box them for Swift 6 Task hops.
private final class TimelineCompletionBox: @unchecked Sendable {
    private let completion: (Timeline<HomeWidgetEntry>) -> Void

    init(_ completion: @escaping (Timeline<HomeWidgetEntry>) -> Void) {
        self.completion = completion
    }

    func call(_ timeline: Timeline<HomeWidgetEntry>) {
        completion(timeline)
    }
}

struct HomeWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> HomeWidgetEntry {
        HomeWidgetEntry(date: Date(), snapshot: .previewPlaceholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (HomeWidgetEntry) -> Void) {
        if context.isPreview {
            completion(HomeWidgetEntry(date: Date(), snapshot: .previewPlaceholder))
            return
        }
        completion(
            HomeWidgetEntry(
                date: Date(),
                snapshot: HomeWidgetSnapshotStore.load() ?? .signedOutPlaceholder
            )
        )
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HomeWidgetEntry>) -> Void) {
        let finish = TimelineCompletionBox(completion)
        Task {
            let snapshot = await HomeWidgetAPI.refreshSnapshot()
            let next = HomeWidgetReload.nextDate(after: Date())
            finish.call(
                Timeline(
                    entries: [HomeWidgetEntry(date: Date(), snapshot: snapshot)],
                    policy: .after(next)
                )
            )
        }
    }
}
