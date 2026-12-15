import Foundation

struct LocalAlert: Equatable, Sendable {
    let id: String
    let title: String
    let fire: Date
    let start: Date
    let task: Bool
    let allDay: Bool
    let leaving: Bool

    static func upcoming(
        _ items: [Entry], muted: Set<String>, now: Date, limit: Int = 56,
        calendar c: Calendar = .planner
    ) -> [Self] {
        let span = DateInterval(start: now, end: c.add(1, .year, to: now))
        var alerts = [Self]()
        for item in items where !item.remote && !item.done && !item.undated && !muted.contains(item.calendar) {
            guard let minutes = item.alertMinutes else { continue }
            for entry in item.occurrences(in: span, using: c) {
                let base = entry.allDay ? c.at(9, on: entry.start) : entry.start
                let fire = base.addingTimeInterval(-Double(minutes) * 60)
                guard fire > now else { continue }
                alerts.append(
                    Self(
                        id: "local." + entry.id, title: entry.title, fire: fire, start: entry.start,
                        task: entry.task, allDay: entry.allDay, leaving: minutes > 0 && minutes == item.travelMinutes)
                )
            }
        }
        alerts.sort { $0.fire == $1.fire ? $0.id < $1.id : $0.fire < $1.fire }
        return Array(alerts.prefix(max(0, limit)))
    }
}
