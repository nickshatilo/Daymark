import Foundation

extension Calendar {
    static var planner: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.locale = .autoupdatingCurrent
        c.firstWeekday = Calendar.current.firstWeekday
        return c
    }
    func add(_ n: Int, _ unit: Component = .day, to date: Date) -> Date {
        self.date(byAdding: unit, value: n, to: date) ?? date
    }
    func start(_ unit: Component, _ date: Date) -> Date {
        dateInterval(of: unit, for: date)?.start ?? startOfDay(for: date)
    }
    func days(_ date: Date, count: Int) -> [Date] {
        let first = startOfDay(for: date)
        return (0..<count).map { add($0, to: first) }
    }
    func grid(_ date: Date, fixed: Bool = false) -> [Date] {
        let month = start(.month, date)
        let first = start(.weekOfYear, month)
        let length = dateComponents([.day], from: first, to: add(1, .month, to: month)).day ?? 35
        return days(first, count: fixed ? 42 : ((length + 6) / 7) * 7)
    }
    func at(_ hour: Int, _ minute: Int = 0, on day: Date) -> Date {
        date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
    }
}

enum Period: String, CaseIterable, Codable {
    case none, daily, weekly, monthly, yearly
    var component: Calendar.Component {
        switch self {
        case .daily, .none: .day
        case .weekly: .weekOfYear
        case .monthly: .month
        case .yearly: .year
        }
    }
}

struct Source: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var account: String
    var rgb: Int
    var task = false
    var writable = true
    var local = false
    var synchronized: Bool?
    static let offline = [
        Source(id: "personal", title: "Personal", account: "On this device", rgb: 0x0088e8, local: true),
        Source(id: "work", title: "Work", account: "On this device", rgb: 0x9463dc, local: true),
        Source(id: "home", title: "Family", account: "On this device", rgb: 0x18ad75, local: true),
        Source(id: "tasks", title: "Tasks", account: "On this device", rgb: 0xfb7048, task: true, local: true),
    ]
}

struct Entry: Identifiable, Codable, Hashable {
    var key = UUID().uuidString
    var calendar = "personal"
    var title = ""
    var start: Date
    var end: Date
    var allDay = false
    var location = ""
    var notes = ""
    var url = ""
    var task = false
    var done = false
    var undated = false
    var frequency = Period.none
    var alertMinutes: Int?
    var zone: String?
    var remote = false
    var recurring = false
    var declined: Bool?
    var free: Bool?
    var organizer: String?
    var guests: [String]?
    var id: String { "\(key)|\(start.timeIntervalSinceReferenceDate)" }
    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    var valid: Bool { !trimmedTitle.isEmpty && (task || end > start) }
    var link: URL? {
        for field in [url, location, notes] {
            guard let match = field.firstMatch(of: #/https?://[^\s<>"]+/#),
                let result = URL(
                    string: String(match.output).trimmingCharacters(in: CharacterSet(charactersIn: ".,)>")))
            else { continue }
            return result
        }
        return nil
    }
    func intersects(_ range: DateInterval) -> Bool {
        !undated && start < range.end && (task || end <= start ? start >= range.start : end > range.start)
    }
    // Compute from the original anchor to avoid drifting after a short month or DST.
    func occurrences(in range: DateInterval, using c: Calendar = .planner) -> [Entry] {
        guard frequency != .none, !remote, !undated else { return intersects(range) ? [self] : [] }
        let unit = frequency.component
        let distance = c.dateComponents([unit], from: end, to: range.start).value(for: unit) ?? 0
        var n = max(0, distance - 1)
        var results = [Entry]()
        while true {
            var copy = self
            copy.start = c.add(n, unit, to: start)
            if copy.start >= range.end { break }
            let dayCount = c.dateComponents([.day], from: start, to: end).day ?? 1
            copy.end =
                allDay
                ? c.add(max(1, dayCount), to: copy.start)
                : copy.start.addingTimeInterval(end.timeIntervalSince(start))
            if copy.intersects(range) { results.append(copy) }
            n += 1
        }
        return results
    }
}

struct Slot: Identifiable {
    var entry: Entry
    var lane: Int
    var width = 1
    var id: String { entry.id }

    static func pack(_ entries: [Entry]) -> [Slot] {
        var result = [Slot]()
        var ends = [Date]()
        var group = 0
        for item in entries.sorted(by: { $0.start < $1.start }) {
            if ends.allSatisfy({ $0 <= item.start }) {
                ends.removeAll()
                group = result.count
            }
            let lane = ends.firstIndex { $0 <= item.start } ?? ends.count
            let end = max(item.end, item.start.addingTimeInterval(900))
            if lane == ends.count {
                ends.append(end)
                for i in group..<result.count { result[i].width = ends.count }
            } else {
                ends[lane] = end
            }
            result.append(Slot(entry: item, lane: lane, width: ends.count))
        }
        return result
    }
}
