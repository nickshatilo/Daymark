import Foundation

enum Availability {
    static func message(for windows: Set<DateInterval>) -> String {
        let times = windows.sorted { $0.start < $1.start }.map {
            "\($0.start.formatted(date: .abbreviated, time: .shortened)) – \($0.end.formatted(date: .omitted, time: .shortened))"
        }
        return (["I’m available at these times (\(TimeZone.current.identifier))"] + times).joined(separator: "\n")
    }
    /// Half-open intervals. Merge overlapping meetings as the cursor moves through the day.
    static func openings(in hours: DateInterval, entries: [Entry], minimum: TimeInterval, after now: Date)
        -> [DateInterval]
    {
        let busy = entries.filter {
            !$0.task && $0.free != true && $0.declined != true && $0.departure < hours.end && $0.end > hours.start
        }
        .sorted { $0.departure < $1.departure }
        var cursor = max(hours.start, now)
        var gaps = [DateInterval]()
        for event in busy {
            if event.departure.timeIntervalSince(cursor) >= minimum && event.departure > cursor {
                gaps.append(DateInterval(start: cursor, end: event.departure))
            }
            cursor = max(cursor, event.end)
            if cursor >= hours.end { return gaps }
        }
        if hours.end.timeIntervalSince(cursor) >= minimum && hours.end > cursor {
            gaps.append(DateInterval(start: cursor, end: hours.end))
        }
        return gaps
    }
}
