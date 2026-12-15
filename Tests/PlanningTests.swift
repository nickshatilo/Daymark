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

extension PlanningTests {
    @Test func resizingKeepsOtherEdgeAndMinimumDuration() {
        let event = Entry(start: now, end: now.addingTimeInterval(3600))
        let earlier = event.resizing(start: true, quarters: -2)
        #expect(earlier.start == now.addingTimeInterval(-1800))
        #expect(earlier.end == event.end)
        #expect(event.resizing(start: true, quarters: 8).start == now.addingTimeInterval(2700))
        #expect(event.resizing(start: false, quarters: -8).end == now.addingTimeInterval(900))
        var local = event
        local.frequency = .daily
        #expect(local.resizing(start: true, quarters: 1) == local)
    }

    @Test func duplicateDoesNotCopyInviteesOrRecurrence() {
        let item = Entry(
            title: "Review", start: now, end: now.addingTimeInterval(3600),
            frequency: .weekly, repeatCount: 6, remote: true, recurring: true, declined: true,
            organizer: "Organizer", guests: ["Attendee"])
        let copy = item.singleCopy()
        #expect(copy.key != item.key)
        #expect(copy.title == item.title && copy.start == item.start && copy.end == item.end)
        #expect(copy.guests == nil && copy.organizer == nil && copy.declined == nil)
        #expect(copy.frequency == .none && !copy.remote && !copy.recurring && copy.repeatCount == nil)
    }
}

extension PlanningTests {
    @Test func conferenceLinkCreation() {
        var item = Entry(title: "Private", start: now, end: now.addingTimeInterval(3600))
        var other = item
        item.addJitsiLink()
        other.addJitsiLink()
        #expect(item.meeting?.name == "Jitsi Meet")
        #expect(item.url != other.url && !item.url.contains(item.title))
        let original = item.url
        item.addJitsiLink()
        #expect(item.url == original)
        item.url = "https://example.org"
        item.addJitsiLink()
        #expect(item.url == "https://example.org")
    }
}
