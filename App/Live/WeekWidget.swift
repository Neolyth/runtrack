import RunTrackCore
import SwiftUI
import WidgetKit

/// The runner's week and the next session, for the home screen and the lock screen.
struct WeekWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetStore.kind, provider: WeekProvider()) { entry in
            WeekWidgetView(day: entry.day, date: entry.date)
                .containerBackground(for: .widget) { WeekWidgetView.background }
        }
        .configurationDisplayName("My running week")
        .description("Your kilometers this week, your goal and your next run.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct WeekEntry: TimelineEntry {
    let date: Date
    /// Nil until the app has been opened once.
    let day: WidgetDay?
}

struct WeekProvider: TimelineProvider {
    func placeholder(in context: Context) -> WeekEntry {
        WeekEntry(date: .now, day: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (WeekEntry) -> Void) {
        let day = WidgetStore.load()?.day(.now)
        completion(WeekEntry(date: .now, day: day ?? (context.isPreview ? .sample : nil)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WeekEntry>) -> Void) {
        let snapshot = WidgetStore.load()
        let entries = WidgetSnapshot.refreshDates(from: .now).map { WeekEntry(date: $0, day: snapshot?.day($0)) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}
