import Foundation
import Testing

@testable import DaymarkCore

struct CalendarTests {
    var c: Calendar {
        var calendar = Calendar.planner
        calendar.firstWeekday = 2
        calendar.timeZone = TimeZone(identifier: "Europe/Lisbon")!
        return calendar
    }
    func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        c.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }
    var now: Date { date(2026, 12, 14, 12) }
    var seed: Entry { Entry(start: now, end: now.addingTimeInterval(3600)) }
    func parse(_ line: String) -> Entry { QuickAdd.parse(line, seed: seed, now: now, calendar: c) }

    @Test func mixedZonesAndMalformedEndInBatch() {
        let calendar = """
            BEGIN:VCALENDAR
            BEGIN:VEVENT
            DTSTART;TZID=America/New_York:20261214T070000
            DTEND;TZID=America/New_York:20261214T080000
            SUMMARY:New York
            END:VEVENT
            BEGIN:VEVENT
            DTSTART;TZID=Europe/Lisbon:20261214T120000
            DTEND:20261214T130000Z
            SUMMARY:Lisbon
            END:VEVENT
            BEGIN:VEVENT
            DTSTART:20261214T120000Z
            DTEND:invalid
            SUMMARY:Bad end
            END:VEVENT
            END:VCALENDAR
            """
        let batch = ICalendar.decode(calendar, calendar: "work")
        #expect(batch.skipped == 1)
        #expect(batch.entries.map(\.start) == [now, now])
        let exported = ICalendar.encode(batch.entries)
        let roundTrip = ICalendar.decode(exported, calendar: "work")
        #expect(roundTrip.entries.map(\.end) == [now.addingTimeInterval(3600), now.addingTimeInterval(3600)])
    }

    @Test func meetingAfterOrdinaryLinks() {
        var item = seed
        item.url = "https://example.org/details"
        item.notes = "See https://example.org/docs then https://meet.google.com/abc-defg-hij."
        #expect(item.resolvedLinks.first?.absoluteString == item.url)
        #expect(item.link?.host == "meet.google.com")
        item.task = true
        #expect(item.meeting == nil)
        #expect(item.link?.absoluteString == item.url)
    }

    @Test func quickEntry() {
        let item = parse("Lunch tomorrow at 1pm for 45m @ Café Lisboa")
        #expect(item.title == "Lunch")
        #expect(item.start == date(2026, 12, 15, 13))
        #expect(item.end == date(2026, 12, 15, 13, 45))
        #expect(item.location == "Café Lisboa")
    }
    @Test func clockBoundaries() {
        #expect(parse("Midnight 12am").start == date(2026, 12, 14))
        #expect(parse("Lunch at 12pm").start == now)
        #expect(parse("Train 23:55").start == date(2026, 12, 14, 23, 55))
        #expect(parse("Room 42").title == "Room 42")
        #expect(parse("Call on 2027-01-03 at 14:30").start == date(2027, 1, 3, 14, 30))
        #expect(parse("Launch 2026-02-31").title.contains("2026-02-31"))
    }
    @Test func namedDatesAndTimeRanges() {
        let span = parse("Interview January 4 from 2 to 3:30pm")
        #expect(span.title == "Interview")
        #expect(span.start == date(2027, 1, 4, 14))
        #expect(span.end == date(2027, 1, 4, 15, 30))
        let overnight = parse("Flight on Dec 23rd 10pm–2am")
        #expect(overnight.start == date(2026, 12, 23, 22))
        #expect(overnight.end == date(2026, 12, 24, 2))
    }
    @Test func naturalTasksAndRepeats() {
        let task = parse("Remind me to order prints next Wednesday at 9am")
        #expect(task.task && task.title == "order prints")
        #expect(task.start == date(2026, 12, 16, 9))
        #expect(parse("Gym every Tuesday at 7am").frequency == .weekly)
        #expect(parse("Call every Friday at noon").start == date(2026, 12, 18, 12))
        #expect(parse("Holiday tomorrow all day").allDay)
    }
    @Test func monthGrid() {
        let grid = c.grid(date(2026, 3, 15))
        #expect(grid.count == 42)
        #expect(grid.first == date(2026, 2, 23))
        #expect(grid.last == date(2026, 4, 5))
        #expect(c.grid(date(2021, 2, 1)).count == 28)
        #expect(c.grid(date(2021, 2, 1), fixed: true).count == 42)
    }
    @Test func midnightIsExclusive() {
        let item = Entry(start: date(2026, 12, 13, 23), end: date(2026, 12, 14))
        #expect(!item.intersects(DateInterval(start: date(2026, 12, 14), end: date(2026, 12, 15))))
        #expect(item.intersects(DateInterval(start: date(2026, 12, 13), end: date(2026, 12, 14))))
    }
    @Test func dstPreservesWallHour() {
        let entry = Entry(start: date(2025, 1, 1, 10), end: date(2025, 1, 1, 11), frequency: .daily)
        let items = entry.occurrences(in: DateInterval(start: date(2026, 3, 28), end: date(2026, 3, 31)), using: c)
        #expect(items.map(\.start) == [date(2026, 3, 28, 10), date(2026, 3, 29, 10), date(2026, 3, 30, 10)])
        #expect(items[1].start.timeIntervalSince(items[0].start) == 23 * 3600)
    }
    @Test func monthEndAnchor() {
        let event = Entry(start: date(2024, 1, 31), end: date(2024, 2, 1), allDay: true, frequency: .monthly)
        let items = event.occurrences(in: DateInterval(start: date(2024, 1, 31), end: date(2024, 4, 1)), using: c)
        #expect(items.map(\.start) == [date(2024, 1, 31), date(2024, 2, 29), date(2024, 3, 31)])
    }
    @Test func lanesReuseOnlyAfterEnd() {
        func event(_ a: Int, _ b: Int) -> Entry { Entry(start: date(2026, 12, 14, a), end: date(2026, 12, 14, b)) }
        let slots = Slot.pack([event(9, 12), event(10, 11), event(11, 13), event(13, 14)])
        #expect(slots.map(\.width) == [2, 2, 2, 1])
        #expect(slots.map(\.lane) == [0, 1, 1, 0])
    }
    @Test func meetingLink() {
        var entry = seed
        entry.notes = "Join at https://meet.example.org/test. See you!"
        #expect(entry.link?.host == "meet.example.org")
        #expect(entry.link?.path == "/test")
    }
    @Test func localRoundTrip() throws {
        let item = parse("Standup tomorrow at 1pm weekly")
        #expect(try JSONDecoder().decode(Entry.self, from: JSONEncoder().encode(item)) == item)
    }
    @Test func icsRoundTrip() throws {
        var item = parse("Standup tomorrow at 1pm weekly")
        item.zone = "Europe/Lisbon"
        item.notes = "comma, semicolon; line\nbackslash\\ end " + String(repeating: "☕️", count: 40)
        let text = ICalendar.encode([item])
        #expect(text.components(separatedBy: "\r\n").allSatisfy { $0.utf8.count <= 75 })
        let decoded = try #require(ICalendar.decode(text, calendar: "home").entries.first)
        #expect(decoded.notes == item.notes)
        #expect(decoded.start == item.start && decoded.end == item.end)
        #expect(decoded.frequency == .weekly)
        #expect(decoded.calendar == "home")
    }
    @Test func icsSkipsUnsupportedRules() {
        let input = "BEGIN:VEVENT\nDTSTART:20260604T170000Z\nRRULE:FREQ=DAILY;COUNT=3;BYHOUR=10\nEND:VEVENT"
        let batch = ICalendar.decode(input, calendar: "home")
        #expect(batch.skipped == 1)
        #expect(batch.entries.isEmpty)
    }
    @Test func boundedSeriesRoundTrip() throws {
        var item = parse("Planning every other week on Wednesday at 9am for 6 sessions")
        item.zone = c.timeZone.identifier
        #expect(item.title == "Planning")
        #expect(item.repeatCount == 6 && item.interval == 2)
        item.extraWeekdays = [2, 6]
        let range = DateInterval(start: now, end: date(2027, 3, 1))
        let expected = [
            date(2026, 12, 16, 9), date(2026, 12, 18, 9), date(2026, 12, 28, 9),
            date(2026, 12, 30, 9), date(2027, 1, 1, 9), date(2027, 1, 11, 9),
        ]
        let decoded = try #require(ICalendar.decode(ICalendar.encode([item]), calendar: "home").entries.first)
        #expect(decoded.occurrences(in: range, using: c).map(\.start) == expected)
        let tail = DateInterval(start: date(2027, 1, 1), end: date(2027, 3, 1))
        #expect(decoded.occurrences(in: tail, using: c).map(\.start) == Array(expected.suffix(2)))
        item.repeatCount = nil
        item.repeatUntil = expected[2]
        let bounded = try #require(ICalendar.decode(ICalendar.encode([item]), calendar: "home").entries.first)
        #expect(bounded.occurrences(in: range, using: c).map(\.start) == Array(expected.prefix(3)))
    }

    @Test func invalidRulesDoNotBecomeEndless() {
        for rule in [
            "COUNT=0", "INTERVAL=-2", "COUNT=2;UNTIL=20300101", "BYDAY=XX", "COUNT=3;COUNT=9",
            "UNTIL=bogus", "BYDAY=FR", "COUNT=2\nRRULE:FREQ=DAILY",
        ] {
            let input = "BEGIN:VEVENT\nDTSTART:20260604T170000Z\nRRULE:FREQ=WEEKLY;\(rule)\nEND:VEVENT"
            let batch = ICalendar.decode(input, calendar: "home")
            #expect(batch.skipped == 1 && batch.entries.isEmpty)
        }
    }

    @Test func icsAllDayEnd() throws {
        let input = "BEGIN:VEVENT\nDTSTART;VALUE=DATE:20260604\nSUMMARY:Party\nEND:VEVENT"
        let item = try #require(ICalendar.decode(input, calendar: "home").entries.first)
        #expect(item.allDay)
        #expect(Calendar.planner.add(1, to: item.start) == item.end)
    }
}

extension CalendarTests {
    @Test func quotedTitlesAndPlaces() {
        let literal = parse(#""Prepare for Wacky Wednesday" on Tuesday at 9pm"#)
        #expect(literal.title == "Prepare for Wacky Wednesday")
        #expect(literal.start == date(2026, 12, 15, 21))
        let event = parse("Haircut tomorrow at Quick Cuts 10am alert 30 minutes")
        #expect(event.title == "Haircut")
        #expect(event.location == "Quick Cuts")
        #expect(event.alertMinutes == 30)
        #expect(event.start == date(2026, 12, 15, 10))
        let other = parse("Grocery shopping at Wegmans Thursday at 5pm")
        #expect(other.location == "Wegmans" && other.title == "Grocery shopping")
    }
    @Test func calendarSelection() {
        let draft = QuickAdd.draft(
            "Interview at 2pm on Tuesday /w", seed: seed, sources: Source.offline, defaultTask: "tasks")
        #expect(draft.calendar == "work" && draft.title == "Interview")
        var extra = Source.offline[1]
        extra.id = "second"
        extra.title = "Work projects"
        let ambiguous = QuickAdd.draft(
            "Discuss /w", seed: seed, sources: Source.offline + [extra], defaultTask: "tasks")
        #expect(ambiguous.calendar == seed.calendar && ambiguous.title == "Discuss /w")
        let matched = QuickAdd.draft(
            "Discuss /Work", seed: seed, sources: Source.offline + [extra], defaultTask: "tasks")
        #expect(matched.calendar == "work")
    }
    @Test func taskPriorities() {
        let task = parse("√ Finish project by Thursday!!!")
        #expect(task.task && task.priority == 1 && task.title == "Finish project")
        #expect(task.start == date(2026, 12, 17, 12))
        let other = parse("reminder Final project due August 15!!")
        #expect(other.task && other.priority == 5 && other.title == "Final project")
        #expect(other.start == date(2027, 8, 15, 12))
    }
    @Test func weekdaySetsAndDateSpans() {
        let trip = parse("Family vacation from August 9-18")
        #expect(trip.title == "Family vacation" && trip.allDay)
        #expect(trip.start == date(2027, 8, 9) && trip.end == date(2027, 8, 19))
        let classTime = parse("Piano lessons Tuesdays and Thursdays at 5-6pm until 1/5")
        #expect(classTime.title == "Piano lessons")
        #expect(classTime.frequency == .weekly && classTime.extraWeekdays == [5])
        #expect(classTime.start == date(2026, 12, 15, 17))
        #expect(classTime.occurrences(in: DateInterval(start: now, end: date(2027, 2, 1)), using: c).count == 7)
        let yearly = parse("Birthday every year on 5/16")
        #expect(yearly.title == "Birthday" && yearly.start == date(2027, 5, 16, 12))
    }
}

extension CalendarTests {
    @Test func localSeriesExceptionRoundTrip() throws {
        var series = parse("Team every Wednesday at 9am for 4 sessions")
        series.zone = c.timeZone.identifier
        series.alertMinutes = 15
        let span = DateInterval(start: now, end: date(2027, 2, 1))
        let original = series.occurrences(in: span, using: c)
        let second = try #require(original.dropFirst().first)
        var changed = second
        changed.title = "Different time"
        changed.start = c.add(1, .hour, to: second.start)
        changed.end = c.add(1, .hour, to: second.end)
        let edited = try #require(series.replacingOccurrence(second, with: changed))
        #expect(edited.count == 2)
        #expect(edited.last?.frequency == Period.none && edited.last?.excludedStarts == nil)
        #expect(LocalAlert.upcoming(edited, muted: [], now: now, calendar: c).count == 4)
        let imported = ICalendar.decode(ICalendar.encode(edited), calendar: "home")
        #expect(imported.skipped == 0)
        let items = imported.entries.flatMap { $0.occurrences(in: span, using: c) }
        #expect(items.count == 4 && items.contains { $0.start == changed.start })
        #expect(!items.contains { $0.start == second.start })
        let trimmed = try #require(series.replacingOccurrence(second, with: nil, deleteFuture: true))
        #expect(trimmed.flatMap { $0.occurrences(in: span, using: c) }.map(\.start) == [series.start])
        #expect(series.replacingOccurrence(changed, with: nil) == nil)
    }

    @Test func feedMovesAndExcludesOccurrences() throws {
        let ics = """
            BEGIN:VCALENDAR
            BEGIN:VEVENT
            UID:morning
            DTSTART:20261215T090000Z
            DTEND:20261215T100000Z
            RRULE:FREQ=DAILY;COUNT=6
            EXDATE:20261216T090000Z,20261217T090000Z
            EXDATE:20261218T090000Z
            SUMMARY:Morning
            END:VEVENT
            BEGIN:VEVENT
            UID:morning
            RECURRENCE-ID:20261219T090000Z
            DTSTART:20261219T110000Z
            SUMMARY:Late
            END:VEVENT
            END:VCALENDAR
            """
        let batch = ICalendar.decode(ics, calendar: "feed", stableKeys: true)
        #expect(batch.skipped == 0 && batch.entries.count == 2)
        #expect(Set(batch.entries.map(\.key)).count == 2)
        let items = batch.entries.flatMap { $0.occurrences(in: DateInterval(start: now, end: date(2027, 1, 1))) }
        #expect(
            items.map(\.start).sorted() == [date(2026, 12, 15, 9), date(2026, 12, 19, 11), date(2026, 12, 20, 9)])
        let invalid = ics.replacingOccurrences(of: "20261218T090000Z", with: "invalid")
        #expect(ICalendar.decode(invalid, calendar: "feed").skipped == 1)
    }
}

extension CalendarTests {
    @Test func taskCompletionDetachesOnlyOneDay() throws {
        var task = parse("reminder Read daily at 10am for 3 times!")
        task.calendar = "tasks"
        task.alertMinutes = 0
        task.files = [Attachment(name: "Book.pdf", size: 12)]
        let span = DateInterval(start: date(2026, 12, 14), end: date(2027, 1, 1))
        let occurrences = task.occurrences(in: span, using: c)
        let first = try #require(occurrences.first)
        #expect(Entry.outstandingTasks(occurrences) == [first])
        var done = first
        done.done = true
        let changed = try #require(task.replacingOccurrence(first, with: done))
        let detached = try #require(changed.last)
        #expect(detached.done && detached.frequency == .none && detached.priority == 9)
        #expect(detached.files == task.files && detached.key != task.key)
        let remaining = changed.flatMap { $0.occurrences(in: span, using: c) }.filter { !$0.done }
        #expect(remaining.count == 2)
        #expect(Entry.outstandingTasks(remaining).first?.start == date(2026, 12, 15, 10))
        #expect(LocalAlert.upcoming(changed, muted: [], now: span.start, calendar: c).count == 2)
    }
}
