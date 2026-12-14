import Foundation

/// A deliberately narrow interchange format. Never flatten a bounded series into an endless one.
enum ICalendar {
    struct Batch {
        var entries = [Entry]()
        var skipped = 0
    }

    private static func stamp(_ value: Date, allDay: Bool, zone: TimeZone?) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone ?? .gmt
        f.dateFormat = allDay ? "yyyyMMdd" : zone == nil ? "yyyyMMdd'T'HHmmss'Z'" : "yyyyMMdd'T'HHmmss"
        return f.string(from: value)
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

    static func encode(_ items: [Entry]) -> String {
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Daymark//Calendar//EN"]
        for item in items where !item.task {
            let zone = item.allDay ? TimeZone.current : item.zone.flatMap(TimeZone.init(identifier:))
            let params = item.allDay ? ";VALUE=DATE" : zone.map { ";TZID=\($0.identifier)" } ?? ""
            lines += [
                "BEGIN:VEVENT", "UID:\(escape(item.key))@daymark.local",
                "DTSTAMP:" + stamp(.now, allDay: false, zone: nil),
                "DTSTART\(params):" + stamp(item.start, allDay: item.allDay, zone: zone),
                "DTEND\(params):" + stamp(item.end, allDay: item.allDay, zone: zone),
                "SUMMARY:" + escape(item.title),
            ]
            if !item.notes.isEmpty { lines.append("DESCRIPTION:" + escape(item.notes)) }
            if !item.location.isEmpty { lines.append("LOCATION:" + escape(item.location)) }
            if !item.url.isEmpty { lines.append("URL:" + item.url.filter { !$0.isNewline }) }
            if item.frequency != .none { lines.append("RRULE:FREQ=" + item.frequency.rawValue.uppercased()) }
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
        var date: Date? {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            if let zone {
                guard let tz = TimeZone(identifier: zone) else { return nil }
                f.timeZone = tz
            } else {
                f.timeZone = value.hasSuffix("Z") ? .gmt : .current
            }
            f.dateFormat =
                value.count == 8 ? "yyyyMMdd" : value.hasSuffix("Z") ? "yyyyMMdd'T'HHmmss'Z'" : "yyyyMMdd'T'HHmmss"
            return f.date(from: value)
        }
    }

    static func decode(_ text: String, calendar: String) -> Batch {
        var batch = Batch()
        var events = [[String: Field]]()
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
                fields[field.name] = field
            }
        }
        let exceptions = Set(events.filter { $0["RECURRENCE-ID"] != nil }.compactMap { $0["UID"]?.value })
        for fields in events {
            guard let first = fields["DTSTART"], let start = first.date,
                fields["STATUS"]?.value != "CANCELLED", fields["DURATION"] == nil,
                fields["RDATE"] == nil, fields["EXDATE"] == nil, fields["RECURRENCE-ID"] == nil,
                !exceptions.contains(fields["UID"]?.value ?? "")
            else {
                batch.skipped += 1
                continue
            }
            let allDay = first.value.count == 8
            let end =
                fields["DTEND"]?.date
                ?? (allDay ? Calendar.planner.add(1, to: start) : start.addingTimeInterval(3600))
            guard end > start, fields["DTEND"] == nil || fields["DTEND"]?.date != nil else {
                batch.skipped += 1
                continue
            }
            var period = Period.none
            if let rule = fields["RRULE"]?.value {
                guard
                    let match = Period.allCases.first(where: {
                        $0 != .none && rule == "FREQ=" + $0.rawValue.uppercased()
                    })
                else {
                    batch.skipped += 1
                    continue
                }
                period = match
            }
            batch.entries.append(
                Entry(
                    calendar: calendar, title: unescape(fields["SUMMARY"]?.value ?? "(Untitled)"),
                    start: start, end: end, allDay: allDay, location: unescape(fields["LOCATION"]?.value ?? ""),
                    notes: unescape(fields["DESCRIPTION"]?.value ?? ""), url: fields["URL"]?.value ?? "",
                    frequency: period, zone: first.zone))
        }
        return batch
    }
}
