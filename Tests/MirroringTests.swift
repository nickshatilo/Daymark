import Foundation
import Testing

@testable import DaymarkCore

struct MirroringTests {
    let source = Entry(
        calendar: "one", title: "Doctor", start: Date(timeIntervalSince1970: 1_800_000_000),
        end: Date(timeIntervalSince1970: 1_800_003_600), location: "Private address", notes: "Private note",
        url: "https://example.org", alertMinutes: 10, guests: ["Person"])
    var range: DateInterval { DateInterval(start: source.start, duration: 86400) }
    let rule = MirrorRule(source: "one", destination: "two")

    @Test func privacyAndIdempotence() throws {
        let changes = rule.preview([source, source], in: range)
        let block = try #require(changes.add.first)
        #expect(changes.add.count == 1)
        #expect(block.title == "Blocked Time" && block.location.isEmpty && block.url.isEmpty)
        #expect(!block.notes.contains("Private") && block.guests == nil && block.alertMinutes == nil)
        #expect(rule.preview([source, block], in: range).add.isEmpty)
        #expect(rule.preview([block], in: range).remove == [block])
        let reverse = MirrorRule(source: "two", destination: "one")
        #expect(reverse.preview([block], in: range).add.isEmpty)
        var edited = block
        edited.title = "Renamed"
        let protected = rule.preview([edited], in: range)
        #expect(protected.remove.isEmpty && protected.protectedCount == 1)
        #expect(rule.preview([block, block], in: range).remove.isEmpty)
    }

    @Test func skipFreeDeclinedAndAllDay() {
        var free = source
        free.free = true
        var declined = source
        declined.declined = true
        var day = source
        day.allDay = true
        #expect(rule.preview([free, declined, day], in: range).add.isEmpty)
        var custom = rule
        custom.includeAllDay = true
        custom.copyTitle = true
        custom.copyLocation = true
        let result = custom.preview([day], in: range)
        #expect(result.add.first?.title == day.title && result.add.first?.location == day.location)
    }
}
