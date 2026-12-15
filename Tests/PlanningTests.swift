import Foundation
import Testing

@testable import DaymarkCore

struct PlanningTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func quickJoin() {
        var item = Entry(title: "Review", start: now, end: now.addingTimeInterval(900))
        item.url = "https://example.org/doc"
        item.notes = "Agenda https://example.org/1. Join <https://work.zoom.us/j/234?foo=1&amp;bar=2>"
        #expect(item.meeting?.name == "Zoom")
        #expect(item.link?.absoluteString == "https://work.zoom.us/j/234?foo=1&bar=2")
        #expect(!item.canJoin(at: now.addingTimeInterval(-601)))
        #expect(item.canJoin(at: now.addingTimeInterval(-600)))
        #expect(!item.canJoin(at: item.end))
        item.declined = true
        #expect(!item.canJoin(at: now))
        item.notes = "https://zoom.us.example.org/j/234 https://zoom.us/pricing https://example.com@meet.google.com/a"
        #expect(item.meeting == nil)
        #expect(item.link?.host == "example.org")
    }
}

extension PlanningTests {
    @Test func localAlertsAndTravel() throws {
        let item = Entry(
            title: "Museum", start: now.addingTimeInterval(3600), end: now.addingTimeInterval(7200),
            frequency: .daily, repeatCount: 3, alertMinutes: 30, travelMinutes: 30)
        let alerts = LocalAlert.upcoming([item], muted: [], now: now)
        #expect(alerts.count == 3)
        #expect(alerts.first?.fire == now.addingTimeInterval(1800))
        #expect(alerts.first?.leaving == true)
        #expect(LocalAlert.upcoming([item], muted: ["personal"], now: now).isEmpty)
        #expect(LocalAlert.upcoming([item], muted: [], now: item.start, limit: 1).count == 1)
        let hours = DateInterval(start: now, end: now.addingTimeInterval(2700))
        let gaps = Availability.openings(in: hours, entries: [item], minimum: 900, after: now)
        #expect(gaps == [DateInterval(start: now, end: item.departure)])
    }
    @Test func noDuplicateSystemOrCompletedAlerts() {
        var item = Entry(
            title: "Review", start: now.addingTimeInterval(3600), end: now.addingTimeInterval(7200), alertMinutes: 0)
        item.remote = true
        #expect(LocalAlert.upcoming([item], muted: [], now: now).isEmpty)
        item.remote = false
        item.done = true
        #expect(LocalAlert.upcoming([item], muted: [], now: now).isEmpty)
    }
}
