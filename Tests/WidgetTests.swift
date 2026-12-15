import Foundation
import Testing

@testable import DaymarkCore

struct WidgetTests {
    let c = Calendar.planner
    let day = Calendar.planner.startOfDay(for: .now)
    func entry(_ hour: Int, _ end: Int, _ name: String = "Private meeting") -> Entry {
        Entry(title: name, start: c.at(hour, on: day), end: c.at(end, on: day))
    }

    @Test func availabilityMergesOverlapsAndIgnoresDeclinedEvents() {
        var declined = entry(16, 17)
        declined.declined = true
        var free = entry(9, 10)
        free.free = true
        var task = entry(13, 14)
        task.task = true
        let hours = DateInterval(start: c.at(9, on: day), end: c.at(17, on: day))
        let gaps = Availability.openings(
            in: hours, entries: [entry(10, 12), entry(11, 13), free, task, declined], minimum: 1800, after: day)
        #expect(gaps.count == 2)
        #expect(gaps.last?.start == c.at(13, on: day))
        #expect(gaps.last?.end == hours.end)
        let message = Availability.message(for: Set(gaps))
        #expect(!message.contains("Private meeting"))
        #expect(message.split(separator: "\n").count == 3)
    }

    @Test func calendarSetDoesNotRevealHiddenItems() {
        var data = WidgetData()
        let one = WidgetItem(entry(9, 10), color: 23)
        var two = entry(10, 12)
        two.calendar = "work"
        data.items = [one, WidgetItem(two, color: 3)]
        data.hidden = ["personal"]
        data.sets = ["Saved": ["personal"]]
        #expect(data.filtered(set: nil, events: true, tasks: true, allDay: true).map(\.id) == [two.id])
        #expect(data.filtered(set: "Saved", events: true, tasks: true, allDay: true).map(\.id) == [one.id])
        data.excluded = [one.id]
        #expect(data.filtered(set: "Saved", events: true, tasks: true, allDay: true).isEmpty)
    }

    @Test func focusLimitsNamedAndDefaultWidgets() {
        var data = WidgetData()
        let one = WidgetItem(entry(9, 10), color: 23)
        var two = entry(10, 12)
        two.calendar = "work"
        data.items = [one, WidgetItem(two, color: 3)]
        data.hidden = ["personal"]
        data.sets = ["Saved": ["work"]]
        data.focus = ["personal"]
        #expect(data.filtered(set: nil, events: true, tasks: true, allDay: true).map(\.id) == [one.id])
        #expect(data.filtered(set: "Saved", events: true, tasks: true, allDay: true).isEmpty)
        data.focus = []
        #expect(data.filtered(set: nil, events: true, tasks: true, allDay: true).isEmpty)
        data.focus = nil
        #expect(data.filtered(set: nil, events: true, tasks: true, allDay: true).map(\.id) == [two.id])
    }

    @Test func widgetDataExcludesNotesAndURLs() throws {
        var source = entry(9, 10)
        source.notes = "Do not copy this note"
        source.url = "https://example.org/private"
        source.location = "Confidential location"
        source.guests = ["Do not copy guests"]
        let encoded = try JSONEncoder().encode(WidgetItem(source, color: 5))
        let raw = String(decoding: encoded, as: UTF8.self)
        for text in [source.notes, "example.org", source.location, "copy guests"] { #expect(!raw.contains(text)) }
    }

    @Test func duplicateEventsAndTaskFilters() {
        let entry1 = entry(9, 10)
        var entry2 = entry(9, 10)
        entry2.calendar = "work"
        var task = entry(9, 10)
        task.task = true
        var data = WidgetData()
        data.items = [entry1, entry2, task].map { WidgetItem($0, color: 1) }
        data.combine = true
        #expect(data.filtered(set: nil, events: true, tasks: false, allDay: true).count == 1)
        #expect(data.filtered(set: nil, events: false, tasks: true, allDay: true).count == 1)
    }

    @Test func widgetLinksAreReadOrDraftOnly() {
        #expect(DaymarkRoute(DaymarkRoute.dayURL(day)) == .day(day))
        #expect(DaymarkRoute(URL(string: "daymark://event")!) == .event)
        #expect(DaymarkRoute(URL(string: "daymark://delete/a")!) == nil)
        #expect(DaymarkRoute(URL(string: "daymark://day/999999999999")!) == nil)
    }
}
