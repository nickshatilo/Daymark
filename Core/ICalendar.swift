import CryptoKit
import Foundation

/// A deliberately narrow interchange format. Never flatten a bounded series into an endless one.
enum ICalendar {
    struct Batch {
        var entries = [Entry]()
        var skipped = 0
    }

    private static func stamp(_ value: Date, allDay: Bool, zone: TimeZone?, formats: BatchDateFormatters) -> String {
        let format = allDay ? "yyyyMMdd" : zone == nil ? "yyyyMMdd'T'HHmmss'Z'" : "yyyyMMdd'T'HHmmss"
        return formats.formatter(format, zone: zone ?? .gmt).string(from: value)
    }

    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,")
    }
    private static func unescape(_ value: String) -> String {
        var result = ""
        var slash = false
        for char in value {
            if slash {
                result.append(char == "n" || char == "N" ? "\n" : char)
                slash = false
            } else if char == "\\" {
                slash = true
            } else {
                result.append(char)
            }
        }
        return result
    }
    private static func fold(_ value: String) -> String {
        var length = 0
        var result = ""
        for scalar in value.unicodeScalars {
            let bytes = scalar.utf8.count
            if length + bytes > 75 {
                result += "\r\n "
                length = 1
            }
            result.unicodeScalars.append(scalar)
            length += bytes
        }
        return result
    }

    private static let dayCodes = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]

    private static func rule(for item: Entry, zone: TimeZone?, formats: BatchDateFormatters) -> String {
        var c = Calendar.planner
        c.timeZone = zone ?? .gmt
        var parts = ["FREQ=" + item.frequency.rawValue.uppercased()]
        if item.interval != 1 { parts.append("INTERVAL=\(item.interval)") }
        let days = item.weekdays(using: c).sorted()
        if days.count > 1 {
            parts.append("BYDAY=" + days.map { dayCodes[$0 - 1] }.joined(separator: ","))
        }
        if let count = item.repeatCount {
            parts.append("COUNT=\(count)")
        } else if let last = item.repeatUntil {
            parts.append(
                "UNTIL=" + stamp(last, allDay: item.allDay, zone: item.allDay ? zone : nil, formats: formats))
        }
        return "RRULE:" + parts.joined(separator: ";")
    }

    private static func parseRule(_ value: String, into entry: inout Entry, formats: BatchDateFormatters) -> Bool {
        var fields = [String: String]()
        for component in value.uppercased().components(separatedBy: ";") {
            let pair = component.components(separatedBy: "=")
            guard pair.count == 2, fields[pair[0]] == nil,
                ["FREQ", "INTERVAL", "COUNT", "UNTIL", "BYDAY"].contains(pair[0])
            else { return false }
            fields[pair[0]] = pair[1]
        }
        guard let frequency = Period(rawValue: (fields["FREQ"] ?? "").lowercased()), frequency != .none else {
            return false
        }
        entry.frequency = frequency
        if let value = fields["INTERVAL"] {
            guard let interval = Int(value), (1...999).contains(interval) else { return false }
            entry.repeatInterval = interval
        }
        if let value = fields["COUNT"] {
            guard fields["UNTIL"] == nil, let count = Int(value), (1...9999).contains(count) else { return false }
            entry.repeatCount = count
        }
        if let value = fields["UNTIL"] {
            guard entry.allDay == (value.count == 8),
                let last = Field("UNTIL:" + value)?.date(formats), last >= entry.start
            else { return false }
            entry.repeatUntil = last
        }
        if let value = fields["BYDAY"] {
            guard frequency == .weekly else { return false }
            let codes = value.components(separatedBy: ",")
            var days = Set<Int>()
            for code in codes {
                guard let index = dayCodes.firstIndex(of: code) else { return false }
                days.insert(index + 1)
            }
            var c = Calendar.planner
            if let zone = entry.zone, let tz = TimeZone(identifier: zone) { c.timeZone = tz }
            guard days.remove(c.component(.weekday, from: entry.start)) != nil else { return false }
            entry.extraWeekdays = days
        }
        return true
    }

    static func encode(_ items: [Entry]) -> String {
        let formats = BatchDateFormatters()
        let timestamp = stamp(.now, allDay: false, zone: nil, formats: formats)
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Daymark//Calendar//EN"]
        for item in items where !item.task {
            let zone =
                item.allDay
                ? TimeZone.current
                : item.zone.flatMap(TimeZone.init(identifier:))
                    ?? (item.frequency == .none ? nil : TimeZone.current)
            let params = item.allDay ? ";VALUE=DATE" : zone.map { ";TZID=\($0.identifier)" } ?? ""
            lines += [
                "BEGIN:VEVENT", "UID:\(escape(item.key))@daymark.local",
                "DTSTAMP:" + timestamp,
                "DTSTART\(params):" + stamp(item.start, allDay: item.allDay, zone: zone, formats: formats),
                "DTEND\(params):" + stamp(item.end, allDay: item.allDay, zone: zone, formats: formats),
                "SUMMARY:" + escape(item.title),
            ]
            if !item.notes.isEmpty { lines.append("DESCRIPTION:" + escape(item.notes)) }
            if !item.location.isEmpty { lines.append("LOCATION:" + escape(item.location)) }
            if !item.url.isEmpty { lines.append("URL:" + item.url.filter { !$0.isNewline }) }
            if item.frequency != .none {
                lines.append(rule(for: item, zone: zone, formats: formats))
                for start in (item.excludedStarts ?? []).sorted() {
                    lines.append(
                        "EXDATE" + params + ":" + stamp(start, allDay: item.allDay, zone: zone, formats: formats))
                }
            }
            lines.append("END:VEVENT")
        }
        lines.append("END:VCALENDAR")
        return lines.map(fold).joined(separator: "\r\n") + "\r\n"
    }

    private struct Field {
        let name: String
        let parameters: [String]
        let value: String
        init?(_ line: String) {
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let pieces = line[..<colon].components(separatedBy: ";")
            name = pieces[0].uppercased()
            parameters = Array(pieces.dropFirst())
            value = String(line[line.index(after: colon)...])
        }
        var zone: String? {
            parameters.first { $0.uppercased().hasPrefix("TZID=") }.map {
                String($0.dropFirst(5)).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            }
        }
        func date(_ formats: BatchDateFormatters) -> Date? {
            let timeZone: TimeZone
            if let zone {
                guard let tz = TimeZone(identifier: zone) else { return nil }
                timeZone = tz
            } else {
                timeZone = value.hasSuffix("Z") ? .gmt : .current
            }
            let format =
                value.count == 8 ? "yyyyMMdd" : value.hasSuffix("Z") ? "yyyyMMdd'T'HHmmss'Z'" : "yyyyMMdd'T'HHmmss"
            return formats.formatter(format, zone: timeZone).date(from: value)
        }
    }

    static func decode(_ text: String, calendar: String, stableKeys: Bool = false) -> Batch {
        let formats = BatchDateFormatters()
        var batch = Batch()
        var events = [[String: Field]]()
        var exclusions = [Int: [Field]]()
        var fields = [String: Field]()
        let unfolded = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n ", with: "", options: .literal).replacingOccurrences(
                of: "\n\t", with: "", options: .literal)
        var reading = false
        var inAlarm = false
        for line in unfolded.split(separator: "\n") {
            if line == "BEGIN:VEVENT" {
                reading = true
                fields = [:]
                inAlarm = false
            } else if line == "END:VEVENT" && reading {
                events.append(fields)
                reading = false
            } else if line == "BEGIN:VALARM" {
                inAlarm = true
            } else if line == "END:VALARM" {
                inAlarm = false
            } else if reading && !inAlarm, let field = Field(String(line)) {
                if field.name == "EXDATE" {
                    exclusions[events.count, default: []].append(field)
                    continue
                }
                if field.name == "RRULE", fields["RRULE"] != nil { fields["multipleRules"] = field }
                fields[field.name] = field
            }
        }
        var overrides = [String: Set<Date>]()
        var unsupported = Set<String>()
        for fields in events {
            guard let id = fields["UID"]?.value, let instance = fields["RECURRENCE-ID"] else { continue }
            guard let date = instance.date(formats),
                !instance.parameters.contains(where: { $0.uppercased().hasPrefix("RANGE=") }),
                fields["RRULE"] == nil
            else {
                unsupported.insert(id)
                continue
            }
            overrides[id, default: []].insert(date)
        }
        for (index, fields) in events.enumerated() {
            let uid = fields["UID"]?.value
            let instance = fields["RECURRENCE-ID"]
            guard let first = fields["DTSTART"], let start = first.date(formats),
                fields["STATUS"]?.value != "CANCELLED", fields["multipleRules"] == nil, fields["EXRULE"] == nil,
                fields["DURATION"] == nil,
                fields["RDATE"] == nil, instance == nil || uid != nil,
                !unsupported.contains(uid ?? "")
            else {
                batch.skipped += 1
                continue
            }
            let allDay = first.value.count == 8
            let explicitEnd = fields["DTEND"]?.date(formats)
            let end = explicitEnd ?? (allDay ? Calendar.planner.add(1, to: start) : start.addingTimeInterval(3600))
            guard end > start, fields["DTEND"] == nil || explicitEnd != nil else {
                batch.skipped += 1
                continue
            }
            var entry = Entry(
                calendar: calendar, title: unescape(fields["SUMMARY"]?.value ?? "(Untitled)"),
                start: start, end: end, allDay: allDay, location: unescape(fields["LOCATION"]?.value ?? ""),
                notes: unescape(fields["DESCRIPTION"]?.value ?? ""), url: fields["URL"]?.value ?? "",
                zone: first.zone ?? (first.value.hasSuffix("Z") ? TimeZone.gmt.identifier : nil))
            if let rule = fields["RRULE"]?.value, !parseRule(rule, into: &entry, formats: formats) {
                batch.skipped += 1
                continue
            }
            if entry.frequency != .none {
                var excluded = uid.flatMap { overrides[$0] } ?? []
                var malformed = false
                for field in exclusions[index] ?? [] {
                    let prefix = (["EXDATE"] + field.parameters).joined(separator: ";") + ":"
                    for raw in field.value.components(separatedBy: ",") {
                        guard (raw.count == 8) == allDay, let date = Field(prefix + raw)?.date(formats) else {
                            malformed = true
                            break
                        }
                        excluded.insert(date)
                    }
                }
                if malformed {
                    batch.skipped += 1
                    continue
                }
                if !excluded.isEmpty { entry.excludedStarts = excluded }
            } else if exclusions[index] != nil {
                batch.skipped += 1
                continue
            }
            if stableKeys {
                var identity = uid ?? (entry.title + "|" + first.value)
                if let original = instance?.date(formats) {
                    identity += "|occurrence|" + String(original.timeIntervalSince1970)
                }
                let digest = SHA256.hash(data: Data(identity.utf8))
                entry.key = calendar + ":" + Data(digest).base64EncodedString()
                entry.free = fields["TRANSP"]?.value == "TRANSPARENT"
            }
            batch.entries.append(entry)
        }
        return batch
    }
}
