#if targetEnvironment(simulator)
    import EventKit
    import SwiftUI
    import Testing
    import WidgetKit
    @testable import Daymark

    @Suite(.serialized) @MainActor
    struct SyncTests {
        private let c = Calendar.planner
        private var start: Date { c.at(12, on: c.add(1, to: .now)) }

        @Test func focusRestoresManualSelection() {
            let plan = Planner(demo: true)
            plan.change { lib in
                lib.sets["Office"] = ["work"]
                lib.hidden = ["work"]
            }
            let original = plan.visible
            #expect(!original.isEmpty)
            plan.setFocus("Office")
            #expect(!plan.visible.isEmpty)
            #expect(plan.visible.allSatisfy { $0.calendar == "work" })
            #expect(plan.destination(task: false) == "work")
            plan.setFocus("Removed")
            #expect(plan.visible.isEmpty)
            plan.setFocus(nil)
            #expect(plan.visible == original)
        }

        @Test func readAndWriteTwoStores() async throws {
            // Simulator-only. Never use a cloud-backed calendar or a calendar belonging to a user.
            let peer = EKEventStore()
            let planner = Planner()
            let local = try #require(peer.sources.first { $0.sourceType == .local })
            let calendar = EKCalendar(for: .event, eventStore: peer)
            calendar.source = local
            calendar.title = "Daymark test " + UUID().uuidString
            try peer.saveCalendar(calendar, commit: true)
            defer { try? peer.removeCalendar(calendar, commit: true) }
            let title = UUID().uuidString
            let date = start
            let remote = EKEvent(eventStore: peer)
            remote.calendar = calendar
            remote.title = title
            remote.startDate = date
            remote.endDate = date.addingTimeInterval(3600)
            try peer.save(remote, span: .thisEvent, commit: true)

            await planner.reload()
            let original = try #require(planner.items(date).first { $0.title == title })
            #expect(original.remote)
            #expect(WidgetData.read().items.contains { $0.title == title })
            var edit = original
            edit.title += " changed"
            try await planner.save(edit, replacing: original)
            peer.reset()
            let changed = try #require(peer.calendarItem(withIdentifier: original.key) as? EKEvent)
            #expect(changed.title == edit.title)
            let stale = try #require(planner.items(date).first { $0.key == original.key })
            changed.title = title + " external"
            try peer.save(changed, span: .thisEvent, commit: true)
            do {
                try await planner.save(stale, replacing: stale)
                Issue.record("A stale draft overwrote the external edit")
            } catch CalendarFailure.changed {}
            changed.startDate = date.addingTimeInterval(600)
            try peer.save(changed, span: .thisEvent, commit: true)
            await planner.reload()
            let moved = try #require(planner.items(date).first { $0.key == original.key })
            #expect(moved.start == date.addingTimeInterval(600))
            #expect(moved.title == title + " external")
            try await planner.save(moved, replacing: moved, delete: true)
            peer.reset()
            #expect(peer.calendarItem(withIdentifier: original.key) == nil)
            #expect(!WidgetData.read().items.contains { $0.id == moved.id })
        }

        @Test func splitRepeatingSeries() async throws {
            let peer = EKEventStore()
            let local = try #require(peer.sources.first { $0.sourceType == .local })
            let calendar = EKCalendar(for: .event, eventStore: peer)
            calendar.source = local
            calendar.title = "Daymark series " + UUID().uuidString
            try peer.saveCalendar(calendar, commit: true)
            defer { try? peer.removeCalendar(calendar, commit: true) }
            let planner = Planner()
            await planner.reload()
            let id = calendar.calendarIdentifier
            let title = UUID().uuidString
            let date = start
            let extra = c.component(.weekday, from: date) % 7 + 1
            let series = Entry(
                calendar: id, title: title, start: date, end: date.addingTimeInterval(3600),
                frequency: .weekly, repeatInterval: 2, repeatCount: 6, extraWeekdays: [extra])
            try await planner.save(series, replacing: nil)
            func events() -> [Entry] {
                planner.visible.filter { $0.calendar == id }
            }
            let expected = series.occurrences(in: DateInterval(start: date, end: c.add(100, to: date)))
            #expect(events().map(\.start) == expected.map(\.start))
            try #require(events().count == 6)
            let third = events()[2]
            #expect(third.recurring)
            let details = try SystemOccurrence(third)
            #expect(details.event.startDate == third.start)
            #expect(details.event.title == title)
            var replacement = third
            replacement.title = title + " updated"
            try await planner.save(replacement, replacing: third, future: true)
            #expect(events().map(\.title) == [title, title] + Array(repeating: replacement.title, count: 4))
            try #require(events().count >= 5)
            let fifth = events()[4]
            try await planner.save(fifth, replacing: fifth, delete: true, future: true)
            #expect(events().map(\.start) == expected.prefix(4).map(\.start))
        }

        @Test func remindersRoundTrip() async throws {
            let peer = EKEventStore()
            let local = try #require(peer.calendars(for: .reminder).first { $0.source.sourceType == .local })
            let planner = Planner()
            await planner.reload()
            let title = UUID().uuidString
            let task = Entry(
                calendar: local.calendarIdentifier, title: title, start: start, end: start.addingTimeInterval(1800),
                task: true)
            try await planner.save(task, replacing: nil)
            let stored = try #require(planner.visible.first { $0.title == title })
            let external = try #require(peer.calendarItem(withIdentifier: stored.key) as? EKReminder)
            defer { try? peer.remove(external, commit: true) }
            #expect(external.title == title)
            #expect(WidgetData.read().items.contains { $0.title == title && $0.task })
            external.isCompleted = true
            try peer.save(external, commit: true)
            await planner.reload()
            #expect(!planner.visible.contains { $0.key == stored.key })
            #expect(!WidgetData.read().items.contains { $0.title == title })
        }

        @Test func renderWidgetFamilies() throws {
            let moment = ScheduleProvider().example(DisplayOptions())
            var total = 0
            for layout in Layout.allCases {
                for family in layout.families {
                    let size: CGSize =
                        switch family {
                        case .systemMedium: CGSize(width: 336, height: 150)
                        case .systemLarge: CGSize(width: 336, height: 336)
                        case .systemExtraLarge: CGSize(width: 680, height: 336)
                        case .accessoryInline: CGSize(width: 160, height: 20)
                        case .accessoryCircular: CGSize(width: 62, height: 62)
                        case .accessoryRectangular: CGSize(width: 152, height: 64)
                        default: CGSize(width: 150, height: 150)
                        }
                    let view = WidgetView(testFamily: family, layout: layout, moment: moment)
                        .frame(width: size.width, height: size.height)
                    let image = ImageRenderer(content: view).uiImage
                    #expect(image?.size == size)
                    total += 1
                }
            }
            #expect(total == 22)
        }
    }
#endif
