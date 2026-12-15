import SwiftUI
import WidgetKit

struct WatchEntry: TimelineEntry {
    let date: Date
    let title: String?
    let start: Date?
}

struct WatchProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchEntry {
        WatchEntry(date: .now, title: "Morning run", start: Date.now.addingTimeInterval(1800))
    }
    func getSnapshot(in context: Context, completion: @escaping @Sendable (WatchEntry) -> Void) {
        completion(placeholder(in: context))
    }
    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<WatchEntry>) -> Void) {
        Task { @MainActor in
            let now = Date()
            let range = DateInterval(start: now, end: now.addingTimeInterval(7 * 86400))
            let snapshot = await Accounts().load(range, refresh: false)
            let next = snapshot.entries.filter { !$0.allDay && !$0.undated && $0.start >= now && $0.declined != true }
                .min { $0.start < $1.start }
            let entry = WatchEntry(date: now, title: next?.title, start: next?.start)
            let fallback = now.addingTimeInterval(900)
            completion(Timeline(entries: [entry], policy: .after(min(next?.start ?? fallback, fallback))))
        }
    }
}

struct ComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WatchEntry
    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                VStack(spacing: 0) {
                    Text(entry.date, format: .dateTime.weekday(.abbreviated)).font(.caption2).widgetAccentable()
                    Text(entry.date, format: .dateTime.day()).font(.title2.bold())
                }
            case .accessoryInline:
                if let title = entry.title, let start = entry.start {
                    Text("\(start, style: .time) \(title)").privacySensitive()
                } else {
                    Text(entry.date, format: .dateTime.weekday().month().day())
                }
            default:
                VStack(alignment: .leading, spacing: 2) {
                    if let start = entry.start {
                        Text(
                            start.formatted(
                                date: Calendar.planner.isDateInToday(start) ? .omitted : .abbreviated,
                                time: .shortened)
                        )
                        .font(.caption.bold()).widgetAccentable()
                        Text(entry.title ?? "").lineLimit(2).privacySensitive()
                    } else {
                        Label("Daymark", systemImage: "calendar")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }.containerBackground(.clear, for: .widget)
    }
}

@main
struct WatchComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DaymarkWatch", provider: WatchProvider()) { entry in ComplicationView(entry: entry)
        }
        .configurationDisplayName("Daymark")
        .description("See today’s date or the next timed item.")
        .supportedFamilies([.accessoryCircular, .accessoryInline, .accessoryRectangular])
    }
}
