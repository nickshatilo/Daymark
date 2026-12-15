import Foundation

struct DayWeather: Codable, Equatable, Sendable {
    let symbol: String
    let high: Int
    let low: Int
}

/// Only the fields shown in a widget cross the app group boundary.
struct WidgetItem: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool
    let task: Bool
    let rgb: Int
    let calendar: String
    let remote: Bool

    init(_ entry: Entry, color: Int) {
        id = entry.id
        title = String(entry.title.prefix(160))
        start = entry.start
        end = entry.end
        allDay = entry.allDay
        task = entry.task
        rgb = color
        calendar = entry.calendar
        remote = entry.remote
    }

    func expiry(using c: Calendar) -> Date {
        if task { return c.add(1, to: c.startOfDay(for: start)) }
        return max(start, end)
    }
}

struct WidgetData: Codable, Equatable, Sendable {
    var items = [WidgetItem]()
    var sets = [String: Set<String>]()
    var hidden = Set<String>()
    var focus: Set<String>?
    var weather = [Date: DayWeather]()
    var combine = false
    var excluded = Set<String>()

    static var file: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "DaymarkGroup") as? String,
            !group.isEmpty
        else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("DaymarkWidgetData.json")
    }
    static func read() -> Self {
        guard let file, let data = try? Data(contentsOf: file),
            let saved = try? JSONDecoder().decode(Self.self, from: data)
        else { return Self() }
        return saved
    }
    static func window(now: Date) -> DateInterval {
        let c = Calendar.planner
        let start = c.start(.month, now)
        return DateInterval(start: c.add(-7, to: start), end: c.add(7, to: c.add(2, .month, to: start)))
    }
    func filtered(set: String?, events: Bool, tasks: Bool, allDay: Bool) -> [WidgetItem] {
        let ids = set.flatMap { sets[$0] }
        var seen = Set<String>()
        return items.sorted { $0.start < $1.start }.filter { item in
            let visible = ids?.contains(item.calendar) ?? (focus != nil || !hidden.contains(item.calendar))
            guard visible, focus?.contains(item.calendar) ?? true,
                !excluded.contains(item.id),
                item.task ? tasks : events, allDay || !item.allDay
            else { return false }
            let key =
                combine && !item.task
                ? "\(item.start.timeIntervalSince1970)|\(item.end.timeIntervalSince1970)|\(item.title.lowercased())"
                : item.id
            return seen.insert(key).inserted
        }
    }
}

enum DaymarkRoute: Equatable {
    case today, event, task, search, calendars, tasks
    case day(Date)

    init?(_ url: URL) {
        guard url.scheme == "daymark" else { return nil }
        switch url.host {
        case "today": self = .today
        case "event": self = .event
        case "task": self = .task
        case "search": self = .search
        case "calendars": self = .calendars
        case "tasks": self = .tasks
        case "day":
            guard let seconds = Int(url.lastPathComponent), (-2_208_988_800...7_258_118_400).contains(seconds) else {
                return nil
            }
            self = .day(Date(timeIntervalSince1970: Double(seconds)))
        default: return nil
        }
    }
    static func dayURL(_ date: Date) -> URL {
        URL(string: "daymark://day/\(Int(date.timeIntervalSince1970))")!
    }
}
