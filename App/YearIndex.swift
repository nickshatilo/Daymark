import Foundation

/// A value snapshot. A year can be prepared off the UI thread, then presented
/// in one observation update without exposing a partially filtered calendar.
struct YearIndex: Sendable {
    let window: DateInterval
    let remote: Snapshot
    let sources: [Source]
    let local: [Entry]
    let ordered: [Entry]
    let visible: [Entry]
    let index: [Date: [Entry]]
    let days: [Date]
    let latestEnds: [Date]
    let longestTravel: TimeInterval

    @concurrent static func prepare(
        _ window: DateInterval, library: Library, remote: Snapshot, external: Snapshot,
        focus: Set<String>?, calendar: Calendar, previous: YearIndex?
    ) async -> YearIndex {
        YearIndex(
            window: window, library: library, remote: remote, external: external,
            focus: focus, calendar: calendar, previous: previous, reuseOrder: false)
    }

    init(
        window: DateInterval, library settings: Library, remote: Snapshot, external: Snapshot, focus: Set<String>?,
        calendar c: Calendar, previous: YearIndex?, reuseOrder: Bool
    ) {
        self.window = window
        self.remote = remote
        sources =
            Source.offline + settings.extra + remote.sources + external.sources
            + (settings.feeds ?? []).map(\.source)
        if let previous, previous.window == window {
            local = previous.local
        } else {
            local = settings.onDeviceEntries.flatMap { $0.undated ? [$0] : $0.occurrences(in: window, using: c) }
        }
        if reuseOrder, let previous, previous.window == window {
            ordered = previous.ordered
        } else {
            let entries = local + remote.entries + external.entries
            let indices = entries.indices.sorted { entries[$0].start < entries[$1].start }
            ordered = indices.map { entries[$0] }
        }
        var seen = Set<String>()
        seen.reserveCapacity(ordered.count)
        let included = focus ?? Set(sources.map(\.id)).subtracting(settings.hidden)
        let filtered = ordered.filter { item in
            guard included.contains(item.calendar), !item.done || settings.showCompleted == true,
                item.declined != true || settings.showDeclined == true,
                settings.showHidden == true || settings.hiddenItems?.contains(item.id) != true
            else { return false }
            let key =
                settings.combine == true && !item.task
                ? "\(item.start.timeIntervalSince1970)|\(item.end.timeIntervalSince1970)|\(item.title.lowercased())"
                : item.id
            return seen.insert(key).inserted
        }
        var result = [Date: [Entry]]()
        var allDay = [Date: [Entry]]()
        // Prefix maxima retain long events spanning the start of a query.
        var lastEnd = Date.distantPast
        var longestTravel: TimeInterval = 0
        let latestEnds = filtered.map { item in
            if !item.task {
                lastEnd = max(lastEnd, item.end)
                longestTravel = max(longestTravel, item.start.timeIntervalSince(item.departure))
            }
            return lastEnd
        }
        var start = window.start
        var next = start
        for item in filtered where item.intersects(window) {
            if item.start >= next || start == next {
                start = c.startOfDay(for: max(window.start, item.start))
                next = c.add(1, to: start)
            }
            var day = start
            repeat {
                if item.allDay {
                    allDay[day, default: []].append(item)
                } else {
                    result[day, default: []].append(item)
                }
                day = day == start ? next : c.add(1, to: day)
            } while day < min(item.end, window.end) && !item.task
        }
        for (day, rows) in allDay { result[day] = rows.reversed() + (result[day] ?? []) }
        self.longestTravel = longestTravel
        self.latestEnds = latestEnds
        visible = filtered
        index = result
        days = result.keys.sorted()
    }
}
