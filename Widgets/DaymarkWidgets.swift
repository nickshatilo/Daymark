import AppIntents
import EventKit
import SwiftUI
import WidgetKit

#if WIDGET_TEST
    @testable import Daymark
#endif

enum QuickAction: String, AppEnum {
    case event, task, search
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Action" }
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] {
        [.event: "Add Event", .task: "Add Task", .search: "Search"]
    }
    var icon: String {
        switch self {
        case .event: "calendar.badge.plus"
        case .task: "checklist"
        case .search: "magnifyingglass"
        }
    }
    var label: String {
        switch self {
        case .event: "Add Event"
        case .task: "Add Task"
        case .search: "Search"
        }
    }
    var url: URL { URL(string: "daymark://\(rawValue)")! }
}

struct Sets: DynamicOptionsProvider {
    func results() async throws -> [String] { WidgetData.read().sets.keys.sorted() }
}

struct DisplayOptions: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Calendar Display" }
    @Parameter(title: "Calendar Set", optionsProvider: Sets()) var set: String?
    @Parameter(title: "Events", default: true) var events: Bool
    @Parameter(title: "Tasks", default: true) var tasks: Bool
    @Parameter(title: "All-Day Items", default: true) var allDay: Bool
    @Parameter(title: "Weather", default: true) var weather: Bool
    @Parameter(title: "Show Quick Action", default: true) var showAction: Bool
    @Parameter(title: "Quick Action", default: .event) var action: QuickAction
    @Parameter(title: "Hide Titles", default: false) var hideTitles: Bool
    @Parameter(title: "Activity Heat Map", default: false) var heat: Bool
}

struct Moment: TimelineEntry {
    let date: Date
    let items: [WidgetItem]
    let weather: DayWeather?
    let options: DisplayOptions
    var upcoming: [WidgetItem] {
        let c = Calendar.planner
        return items.filter { $0.expiry(using: c) > date }
    }
    var next: WidgetItem? {
        let list = upcoming
        return list.first { !$0.allDay && $0.start >= date } ?? list.first
    }
    func label(_ item: WidgetItem) -> String {
        options.hideTitles ? (item.task ? "Task" : "Busy") : item.title
    }
}

typealias ModelEntry = Entry

struct ScheduleProvider: AppIntentTimelineProvider {
    var layout: Layout = .next

    func placeholder(in context: Context) -> Moment { example(DisplayOptions()) }

    func example(_ options: DisplayOptions) -> Moment {
        let now = Date()
        let examples = ["Studio review", "Lunch", "Pick up prints", "Team call", "Evening run"]
        let items = examples.enumerated().map { index, title in
            let start = now.addingTimeInterval(1800 + Double(index) * 5400)
            return WidgetItem(
                ModelEntry(title: title, start: start, end: start.addingTimeInterval(3600), task: index == 2),
                color: Source.offline[index % 4].rgb)
        }
        return Moment(date: now, items: items, weather: nil, options: options)
    }
    func snapshot(for configuration: DisplayOptions, in context: Context) async -> Moment {
        if context.isPreview { return example(configuration) }
        return await read(configuration)
    }
    func read(_ options: DisplayOptions) async -> Moment {
        let now = Date()
        if layout == .action || layout == .icon || layout == .date {
            let weather =
                layout != .action && options.weather
                ? WidgetData.read().weather[Calendar.planner.startOfDay(for: now)] : nil
            return Moment(date: now, items: [], weather: weather, options: options)
        }
        var data = WidgetData.read()
        let window = WidgetData.window(now: now)
        let events = EKEventStore.authorizationStatus(for: .event)
        let reminders = EKEventStore.authorizationStatus(for: .reminder)
        // A widget may read EventKit independently. Otherwise use the host's last projection.
        data.items.removeAll { item in
            guard item.remote, !item.calendar.hasPrefix("todoist:") else { return false }
            return (item.task ? reminders : events) != .notDetermined
        }
        if events == .fullAccess || reminders == .fullAccess {
            let loaded = await Accounts().load(window, refresh: false)
            let colors = Dictionary(loaded.sources.map { ($0.id, $0.rgb) }, uniquingKeysWith: { first, _ in first })
            data.items += loaded.entries.filter { !$0.undated && !$0.done && $0.intersects(window) }.map {
                WidgetItem($0, color: colors[$0.calendar] ?? 0x0088e8)
            }
        }
        let items = data.filtered(
            set: options.set, events: options.events, tasks: options.tasks, allDay: options.allDay)
        return Moment(
            date: now, items: items,
            weather: options.weather ? data.weather[Calendar.planner.startOfDay(for: now)] : nil, options: options)
    }
    func timeline(for configuration: DisplayOptions, in context: Context) async -> Timeline<Moment> {
        let current = await read(configuration)
        let c = Calendar.planner
        let tomorrow = c.add(1, to: c.startOfDay(for: current.date))
        let until = min(tomorrow, current.date.addingTimeInterval(1800))
        var changes = Set(current.upcoming.flatMap { [$0.start.addingTimeInterval(1), $0.expiry(using: c)] })
        changes.insert(tomorrow)
        let moments = changes.filter { $0 > current.date && $0 <= until }.sorted().prefix(12).map { time in
            Moment(
                date: time, items: current.items, weather: time < tomorrow ? current.weather : nil,
                options: configuration)
        }
        return Timeline(entries: [current] + moments, policy: .after(until))
    }
}

enum Layout: String, CaseIterable {
    case icon, date, dateMonth, calendar, next, action, listDate, list, listMonth
    var title: String {
        switch self {
        case .icon: "Icon"
        case .date: "Date"
        case .dateMonth: "Date + Calendar"
        case .calendar: "Calendar"
        case .next: "Up Next"
        case .action: "Quick Action"
        case .listDate: "Event List + Date"
        case .list: "Event List"
        case .listMonth: "Event List + Calendar"
        }
    }
    var detail: String {
        switch self {
        case .icon, .date: "See the current weekday, date and month."
        case .calendar, .dateMonth: "See your month and busiest days."
        case .next: "Check your next event or task."
        case .action: "Add an event or task, or start a search."
        case .list, .listDate, .listMonth: "View upcoming events and tasks from your calendar set."
        }
    }
    var families: [WidgetFamily] {
        var result: [WidgetFamily] =
            switch self {
            case .icon, .date, .action: [.systemSmall]
            case .dateMonth, .listMonth: [.systemMedium, .systemLarge]
            case .calendar, .list: [.systemSmall, .systemMedium, .systemLarge]
            case .next: [.systemSmall, .systemMedium]
            case .listDate: [.systemMedium]
            }
        #if os(iOS)
            if self == .next { result += [.accessoryInline, .accessoryCircular, .accessoryRectangular] }
            if self == .calendar { result.append(.accessoryRectangular) }
            if self == .action { result.append(.accessoryCircular) }
        #endif
        if self == .listMonth { result.append(.systemExtraLarge) }
        return result
    }
}

protocol CalendarWidget: Widget { var layout: Layout { get } }

extension CalendarWidget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: "Daymark.\(layout.rawValue)", intent: DisplayOptions.self,
            provider: ScheduleProvider(layout: layout)
        ) { moment in
            WidgetView(layout: layout, moment: moment)
        }
        .configurationDisplayName(Text(layout.title))
        .description(Text(layout.detail))
        .supportedFamilies(layout.families)
    }
}

struct NextTile: CalendarWidget { let layout = Layout.next }
struct ListMonthTile: CalendarWidget { let layout = Layout.listMonth }
struct CalendarTile: CalendarWidget { let layout = Layout.calendar }
struct ListTile: CalendarWidget { let layout = Layout.list }
struct DateTile: CalendarWidget { let layout = Layout.date }
struct ListDateTile: CalendarWidget { let layout = Layout.listDate }
struct DateMonthTile: CalendarWidget { let layout = Layout.dateMonth }
struct ActionTile: CalendarWidget { let layout = Layout.action }
struct IconTile: CalendarWidget { let layout = Layout.icon }
#if !WIDGET_TEST
    @main
#endif
struct DaymarkWidgets: WidgetBundle {
    var body: some Widget {
        NextTile()
        ListMonthTile()
        CalendarTile()
        ListTile()
        DateTile()
        ListDateTile()
        DateMonthTile()
        ActionTile()
        IconTile()
        #if os(iOS) && !WIDGET_TEST
            LiveMeeting()
        #endif
    }
}
