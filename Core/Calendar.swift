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

struct Attachment: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    let name: String
    let size: Int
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
    var repeatInterval: Int?
    var repeatCount: Int?
    var repeatUntil: Date?
    var excludedStarts: Set<Date>?
    var extraWeekdays: Set<Int>?
    var alertMinutes: Int?
    var travelMinutes: Int?
    var departure: Date { start.addingTimeInterval(-Double(travelMinutes ?? 0) * 60) }
    var zone: String?
    var remote = false
    var recurring = false
    var declined: Bool?
    var free: Bool?
    var organizer: String?
    var guests: [String]?
    var reminderExternalID: String?
    var files: [Attachment]?
    var priority: Int?
    var priorityMarks: String {
        guard task, let priority, priority > 0 else { return "" }
        return priority < 5 ? "!!! " : priority == 5 ? "!! " : "! "
    }
    var id: String { "\(key)|\(start.timeIntervalSinceReferenceDate)" }
    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    var valid: Bool { !trimmedTitle.isEmpty && (task || end > start) }
    func intersects(_ range: DateInterval) -> Bool {
        !undated && start < range.end && (task || end <= start ? start >= range.start : end > range.start)
    }
    var interval: Int { min(999, max(1, repeatInterval ?? 1)) }
    func weekdays(using c: Calendar) -> Set<Int> {
        let first = c.component(.weekday, from: start)
        guard frequency == .weekly else { return [first] }
        return (extraWeekdays ?? []).intersection(1...7).union([first])
    }

    // RFC 5545 and EventKit anchor multi-week intervals on Monday.
    func occurrences(in range: DateInterval, using calendar: Calendar = .planner) -> [Entry] {
        guard frequency != .none, !remote, !undated else { return intersects(range) ? [self] : [] }
        var c = calendar
        if let zone, !allDay, let tz = TimeZone(identifier: zone) { c.timeZone = tz }
        let unit = frequency.component
        let distance = c.dateComponents([unit], from: end, to: range.start).value(for: unit) ?? 0
        var cycle = max(0, distance / interval - 1)
        let first = (c.component(.weekday, from: start) + 5) % 7
        let offsets = weekdays(using: c).map { ($0 + 5) % 7 - first }.sorted()
        let omitted = offsets.filter { $0 < 0 }.count
        let days = max(1, c.dateComponents([.day], from: start, to: end).day ?? 1)
        var results = [Entry]()
        while true {
            guard let anchor = c.date(byAdding: unit, value: cycle * interval, to: start) else { break }
            for (index, offset) in offsets.enumerated() {
                let position = cycle * offsets.count + index - omitted
                if position < 0 { continue }
                if let repeatCount, position >= repeatCount { return results }
                var copy = self
                copy.start = c.add(offset, to: anchor)
                if copy.start >= range.end || copy.start > (repeatUntil ?? .distantFuture) { return results }
                copy.end =
                    allDay
                    ? c.add(days, to: copy.start)
                    : copy.start.addingTimeInterval(end.timeIntervalSince(start))
                if excludedStarts?.contains(copy.start) != true && copy.intersects(range) { results.append(copy) }
            }
            cycle += 1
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

struct Meeting: Equatable {
    let name: String
    let url: URL

    init?(_ link: URL) {
        guard link.scheme?.lowercased() == "https", link.user == nil, link.password == nil,
            let host = link.host?.lowercased()
        else { return nil }
        let path = link.path.lowercased()
        func domain(_ root: String) -> Bool { host == root || host.hasSuffix("." + root) }
        guard path.count > 1 || (host == "signal.link" && link.fragment != nil) else { return nil }
        if domain("zoom.us") || domain("zoom.com") || domain("zoomgov.com") {
            guard ["/j/", "/my/", "/s/", "/w/", "/wc/"].contains(where: path.hasPrefix) else { return nil }
            name = "Zoom"
        } else if host == "meet.google.com" {
            name = "Google Meet"
        } else if host == "teams.microsoft.com" || host == "teams.live.com" || host == "teams.cloud.microsoft" {
            guard path.contains("/meet") || path.contains("/l/call/") else { return nil }
            name = "Microsoft Teams"
        } else if domain("webex.com") {
            name = "Webex"
        } else if host == "facetime.apple.com" {
            name = "FaceTime"
        } else if domain("gotomeet.me") || domain("gotomeeting.com") || host == "meet.goto.com" {
            name = "GoTo Meeting"
        } else if host == "meet.jit.si" {
            name = "Jitsi Meet"
        } else if host == "call.whatsapp.com" {
            name = "WhatsApp"
        } else if domain("whereby.com") {
            name = "Whereby"
        } else if host == "app.slack.com" && path.hasPrefix("/huddle/") {
            name = "Slack Huddle"
        } else if host == "signal.link" {
            name = "Signal"
        } else if domain("ringcentral.com") {
            name = "RingCentral"
        } else if host == "chime.aws" {
            name = "Amazon Chime"
        } else if host == "telemost.yandex.ru" {
            name = "Telemost"
        } else {
            return nil
        }
        url = link
    }
}

extension Entry {
    private static let linkPattern = try! NSRegularExpression(pattern: #"https?://[^\s<>"]+"#)

    // Stop at the first conference link, keeping the first ordinary link as fallback.
    var resolvedLinks: (meeting: Meeting?, first: URL?) {
        var first: URL?
        for field in [url, location, notes] where field.contains("http") {
            var rest = field.startIndex..<field.endIndex
            while let match = Self.linkPattern.firstMatch(in: field, range: NSRange(rest, in: field)),
                let range = Range(match.range, in: field)
            {
                rest = range.upperBound..<field.endIndex
                let text = String(field[range]).trimmingCharacters(in: CharacterSet(charactersIn: ".,)>]"))
                guard let link = URL(string: text.replacingOccurrences(of: "&amp;", with: "&")) else { continue }
                if first == nil { first = link }
                if task || allDay { return (nil, first) }
                if let meeting = Meeting(link) { return (meeting, first) }
            }
        }
        return (nil, first)
    }
    mutating func addJitsiLink() {
        guard url.isEmpty, meeting == nil, !task, !allDay else { return }
        url = "https://meet.jit.si/Daymark-" + UUID().uuidString
    }
    var meeting: Meeting? {
        guard !task, !allDay else { return nil }
        return resolvedLinks.meeting
    }
    var link: URL? {
        let links = resolvedLinks
        return links.meeting?.url ?? links.first
    }
    func canTrack(at now: Date) -> Bool {
        !task && !allDay && !done && declined != true && start <= now.addingTimeInterval(7 * 3600) && end > now
    }

    func withinJoinWindow(at now: Date) -> Bool {
        declined != true && start <= now.addingTimeInterval(600) && end > now
    }
    func canJoin(at now: Date) -> Bool {
        withinJoinWindow(at: now) && meeting != nil
    }
}

extension Entry {
    var canResize: Bool { !task && !allDay && frequency == .none }

    func resizing(start leading: Bool, quarters: Int) -> Self {
        guard canResize && quarters != 0 else { return self }
        var copy = self
        let shift = Double(quarters) * 900
        let minimum = min(900, max(60, end.timeIntervalSince(start)))
        if leading {
            copy.start = min(start.addingTimeInterval(shift), end.addingTimeInterval(-minimum))
        } else {
            copy.end = max(end.addingTimeInterval(shift), start.addingTimeInterval(minimum))
        }
        return copy
    }

    /// Detach one saved occurrence, or remove this and all later instances.
    /// Keep COUNT anchored to the original series even after excluding a date.
    func replacingOccurrence(_ original: Entry, with replacement: Entry?, deleteFuture: Bool = false) -> [Entry]? {
        guard !remote, frequency != .none, original.key == key,
            !deleteFuture || replacement == nil,
            occurrences(in: DateInterval(start: original.start, duration: 1)).contains(original)
        else { return nil }
        var parent = self
        if deleteFuture {
            if original.start == start { return [] }
            parent.repeatCount = nil
            parent.repeatUntil = original.start.addingTimeInterval(-1)
            parent.excludedStarts = excludedStarts?.filter { $0 < original.start }
        } else {
            parent.excludedStarts = (excludedStarts ?? []).union([original.start])
        }
        var result = parent.repeatCount == 1 ? [] : [parent]
        if let replacement {
            var detached = replacement.singleCopy()
            detached.done = replacement.task && replacement.done
            result.append(detached)
        }
        return result
    }

    func singleCopy() -> Self {
        var copy = self
        copy.key = UUID().uuidString
        copy.remote = false
        copy.recurring = false
        copy.done = false
        copy.organizer = nil
        copy.guests = nil
        copy.reminderExternalID = nil
        copy.declined = nil
        copy.frequency = .none
        copy.extraWeekdays = nil
        copy.repeatInterval = nil
        copy.repeatUntil = nil
        copy.excludedStarts = nil
        copy.repeatCount = nil
        return copy
    }
}

extension Entry {
    /// Date views show every occurrence. Keep long series from crowding
    /// the task list and incomplete-task queries with hundreds of rows.
    static func outstandingTasks(_ ordered: [Entry]) -> [Entry] {
        var seen = Set<String>()
        return ordered.filter { item in
            guard item.task else { return false }
            return item.done || item.frequency == .none || seen.insert(item.key).inserted
        }
    }
}

/// Scoped to a single import or export. No mutable formatter crosses tasks.
final class BatchDateFormatters {
    private struct Key: Hashable {
        let format: String
        let zone: TimeZone
    }
    private var cache = [Key: DateFormatter]()

    func formatter(_ format: String, zone: TimeZone) -> DateFormatter {
        let key = Key(format: format, zone: zone)
        if let existing = cache[key] { return existing }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = format
        cache[key] = formatter
        return formatter
    }
}
