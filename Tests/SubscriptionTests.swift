import Foundation
import Testing

@testable import DaymarkCore

struct SubscriptionTests {
    private let source = Source(
        id: "feed:example", title: "Days off", account: "Subscriptions",
        rgb: 0x008e87, writable: false, local: true)
    private let event = """
        BEGIN:VEVENT
        UID:external-identifier@example.invalid
        DTSTART;VALUE=DATE:20261006
        SUMMARY:Day off
        TRANSP:TRANSPARENT
        END:VEVENT
        """

    @Test func addressRules() throws {
        let url = try CalendarFeed.address(" webcal://example.org/days.ics?calendar=first ")
        #expect(url.absoluteString == "https://example.org/days.ics?calendar=first")
        for invalid in ["http://example.org", "file:///calendar", "https://user@example.com", "webcal://"] {
            #expect(throws: CalendarFeed.Failure.self) { try CalendarFeed.address(invalid) }
        }
    }

    @Test func stableIdentityAndDuplicateRemoval() throws {
        let input = "BEGIN:VCALENDAR\n\(event)\n\(event)\nEND:VCALENDAR"
        let first = try CalendarFeed.parse(Data(input.utf8), source: source)
        let renamed = try CalendarFeed.parse(
            Data(input.replacingOccurrences(of: "Day off", with: "Vacation").utf8), source: source)
        #expect(first.entries.count == 1 && first.skipped == 1)
        #expect(first.entries.first?.id == renamed.entries.first?.id)
        #expect(first.entries.first?.free == true)
        #expect(first.entries.first?.key.contains("example.invalid") == false)
        #expect(!first.source.writable)
        let cached = try JSONDecoder().decode(CalendarFeed.self, from: JSONEncoder().encode(first))
        #expect(cached == first)
    }

    @Test func malformedRefreshIsRejected() {
        for input in [
            "<html>Unavailable</html>", "BEGIN:VCALENDAR\nBEGIN:VEVENT\nEND:VCALENDAR",
            "BEGIN:VCALENDAR\nBEGIN:VEVENT\nEND:VEVENT\nEND:VCALENDAR",
        ] {
            #expect(throws: CalendarFeed.Failure.self) { try CalendarFeed.parse(Data(input.utf8), source: source) }
        }
    }
}
