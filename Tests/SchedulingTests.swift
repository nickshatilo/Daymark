import Foundation
import Testing

@testable import DaymarkCore

@Test func proposedSlotsRespectBoundaries() {
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    let windows: Set<DateInterval> = [
        DateInterval(start: date, duration: 6000),
        DateInterval(start: date.addingTimeInterval(1800), duration: 3600),
    ]
    let slots = ProposedSlot.choices(windows, minutes: 30, after: date)
    #expect(slots.map(\.start) == [1_800_001_800, 1_800_003_600])
    #expect(slots.last?.finish == date.addingTimeInterval(5400))
    #expect(ProposedSlot.choices(windows, minutes: 0, after: date).isEmpty)
}

@Test func schedulingOriginAndResponses() throws {
    for invalid in [
        "http://example.org", "https://example.org/api", "https://owner@example.org", "https://example.org?x=1",
        "https://example.org/#test",
    ] {
        #expect(throws: SchedulingError.self) { try SchedulingError.origin(invalid) }
    }
    #expect(try SchedulingError.origin(" https://example.org/ ").host == "example.org")
    let json =
        #"[{"id":"0123456789012345678901234567890123456789","title":"Visit","kind":"poll","slots":[{"start":1800000000,"end":1800001800}],"selected":null,"replies":[{"name":"Guest","choices":[1800000000]}]}]"#
    let pages = try JSONDecoder().decode([SchedulingPage].self, from: Data(json.utf8))
    let page = try #require(pages.first)
    let first = try #require(page.slots.first)
    #expect(page.votes(for: first) == ["Guest"])
    #expect(page.selected == nil)
}
