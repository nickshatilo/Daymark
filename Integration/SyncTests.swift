#if targetEnvironment(simulator)
    import ActivityKit
    import EventKit
    import SwiftUI
    import PDFKit
    import Testing
    import WidgetKit
    @testable import Daymark

    @Suite(.serialized) @MainActor
    struct SyncTests {
        private let c = Calendar.planner
        private var start: Date { c.at(12, on: c.add(1, to: .now)) }

        @Test func switchingYearsKeepsEditsAndFiltersCurrent() async throws {
            let plan = Planner(publishes: false, demo: true)
            let first = c.add(5, .month, to: c.start(.year, plan.date))
            let second = c.add(1, .year, to: first)
            let initial = Entry(
                title: "Annual review", start: first, end: c.add(1, .hour, to: first),
                frequency: .yearly)
            plan.date = first
            plan.change { $0.items = [initial] }
            plan.mode = .year
            await plan.reload()
            plan.step(1)
            await plan.loadDisplayedYear()
            #expect(plan.items(second).first?.key == initial.key)
            let read = plan.lastRead
            plan.step(-1)
            #expect(plan.items(first).first?.key == initial.key)
            plan.step(1)
            #expect(plan.items(second).first?.key == initial.key)
            #expect(plan.lastRead == read)
            plan.step(-1)
            plan.change { $0.items[0].title = "Renamed" }
            plan.step(1)
            await plan.loadDisplayedYear()
            #expect(plan.items(second).first?.title == "Renamed")
            plan.setFocus("Empty")
            plan.step(-1)
            await plan.loadDisplayedYear()
            #expect(plan.items(first).isEmpty)
            plan.setFocus(nil)
            plan.change { $0.hidden.insert("personal") }
            plan.step(1)
            await plan.loadDisplayedYear()
            #expect(plan.items(second).isEmpty)
            plan.change { $0.hidden.removeAll() }
            #expect(plan.items(second).first?.title == "Renamed")
            plan.step(-1)
            await plan.loadDisplayedYear()
            plan.storeChanged()
            plan.step(1)
            await plan.loadDisplayedYear()
            #expect(plan.items(second).first?.title == "Renamed")
        }

        @Test func rapidYearNavigationSettlesOnLastRequest() async {
            let plan = Planner(publishes: true, demo: true)
            let day = c.add(4, .month, to: c.start(.year, plan.date))
            plan.date = day
            plan.mode = .year
            plan.change {
                $0.items = [Entry(title: "Review", start: day, end: c.add(1, .hour, to: day), frequency: .yearly)]
            }
            await plan.reload()
            for step in [1, 1, -1, 1, 1, -1] {
                plan.step(step)
                await Task.yield()
            }
            await plan.loadDisplayedYear()
            #expect(plan.date == c.add(2, .year, to: day))
            #expect(plan.items(plan.date).first?.title == "Review")
            #expect(plan.items(day).isEmpty)
            plan.mode = .month
        }

        @Test func indexInvalidationAndRanges() async throws {
            let plan = Planner(publishes: false, demo: true)
            let day = c.startOfDay(for: plan.date)
            let midnight = c.add(1, to: day)
            let late = Entry(title: "Late", start: c.at(23, on: day), end: midnight)
            let trip = Entry(
                title: "Departure", start: c.at(0, 15, on: midnight),
                end: c.at(1, on: midnight), travelMinutes: 45)
            let span = Entry(title: "Conference", start: c.add(-2, to: day), end: midnight, allDay: true)
            let recurring = Entry(
                title: "Standup", start: c.at(9, on: day),
                end: c.at(10, on: day), frequency: .daily)
            plan.change { $0.items = [late, trip, recurring, span] }
            let revision = plan.revision
            plan.change { $0.fahrenheit = true }
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<10 { group.addTask { await plan.reload() } }
            }
            #expect(plan.revision == revision)
            #expect(!plan.loading && plan.lastRead != nil)
            #expect(plan.items(late.start).first == span)
            #expect(!plan.items(midnight).contains(late))
            #expect(plan.busy(from: c.at(23, 45, on: day), until: midnight) == [span, late, trip])
            #expect(plan.busy(from: midnight, until: trip.end) == [trip])
            let window = DateInterval(start: day, end: midnight)
            #expect(plan.widgetLocal(in: window).count == 3)
            plan.change { $0.items.removeAll { $0.key == late.key } }
            #expect(plan.widgetLocal(in: window).count == 2)
            plan.setHidden(trip, hidden: true)
            #expect(plan.busy(from: midnight, until: trip.end).isEmpty)
            plan.date = c.add(1, .year, to: day)
            await plan.reload()
            #expect(plan.items(plan.date).first?.key == recurring.key)
            #expect(plan.indexedDays == plan.index.keys.sorted())
            #expect(plan.widgetLocal(in: window).count == 2)
        }

        @Test func agendaSearchAndSourceUpdates() async throws {
            let plan = Planner(publishes: false, demo: true)
            let source = Source(id: "test", title: "Illustration", account: "Demo", rgb: 1)
            let entry = Entry(
                calendar: source.id, title: "Design", start: start, end: start.addingTimeInterval(3600),
                location: "Studio", notes: "Review sketches")
            let task = Entry(
                calendar: "tasks", title: "Review", start: .distantPast, end: .distantPast,
                task: true, undated: true)
            plan.change {
                $0.extra = [source]
                $0.items = [entry, task]
            }
            func search(_ term: String, tasks: Bool = false) async throws -> AgendaSearch.Results {
                try await AgendaSearch(term: term, tasks: tasks, revision: plan.revision)
                    .run(entries: plan.visible, sources: plan.sourcesByID, calendar: c)
            }
            for term in ["design", "STUDIO", "illustration", "sketches"] {
                let hits = try await search(term)
                #expect(hits.groups[c.startOfDay(for: start)] == [entry])
            }
            let hits = try await search("review", tasks: true)
            #expect(hits.days.isEmpty && hits.undated == [task])
            plan.change {
                $0.extra[0].title = "Planning"
                $0.extra[0].rgb = 2
            }
            #expect(plan.source(entry).rgb == 2)
            #expect(try await search("illustration").days.isEmpty)
            plan.change { $0.hidden.insert(source.id) }
            #expect(try await search("design").days.isEmpty)
            let request = AgendaSearch(term: "Review", tasks: false, revision: plan.revision)
            let work = Task {
                try await request.run(entries: plan.visible, sources: plan.sourcesByID, calendar: c)
            }
            work.cancel()
            do {
                _ = try await work.value
                Issue.record("Cancelled search returned results")
            } catch is CancellationError {}
        }

        @Test func overviewDateTargets() {
            let dates = c.grid(start, fixed: true)
            let size = CGSize(width: 350, height: 180)
            for i in dates.indices {
                let point = CGPoint(x: 25 + i % 7 * 50, y: 15 + i / 7 * 30)
                #expect(MiniGrid.day(at: point, size: size, dates: dates, rtl: false) == dates[i])
                #expect(MiniGrid.day(at: point, size: size, dates: dates, rtl: true) == dates[i / 7 * 7 + 6 - i % 7])
            }
            #expect(MiniGrid.day(at: CGPoint(x: 350, y: 180), size: size, dates: dates, rtl: false) == nil)
        }

        @Test func recurringTaskCheckbox() async throws {
            let plan = Planner(publishes: false, demo: true)
            let series = Entry(
                calendar: "tasks", title: "Water plants", start: start,
                end: start.addingTimeInterval(1800), task: true, frequency: .daily, repeatCount: 3)
            try await plan.save(series, replacing: nil)
            let item = try #require(plan.items(start).first { $0.key == series.key })
            plan.complete(item)
            for _ in 0..<50 {
                if plan.library.items.contains(where: { $0.title == series.title && $0.done }) { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            let remaining = plan.visible.filter { $0.key == series.key }
            #expect(remaining.count == 2 && remaining.first?.start == c.add(1, to: start))
            let done = try #require(plan.library.items.first { $0.title == series.title && $0.done })
            #expect(done.frequency == .none && done.start == start)
            var reopened = done
            reopened.done = false
            try await plan.save(reopened, replacing: done)
            #expect(plan.visible.filter { $0.title == series.title }.count == 3)
        }

        @Test func localOccurrenceEditAndStaleDraft() async throws {
            let plan = Planner(publishes: false, demo: true)
            let parent = Entry(
                title: "Reading", start: start, end: start.addingTimeInterval(3600), frequency: .daily, repeatCount: 4
            )
            try await plan.save(parent, replacing: nil)
            let second = try #require(plan.items(c.add(1, to: start)).first { $0.key == parent.key })
            plan.open(second)
            let edit = try #require(plan.edit)
            #expect(edit.localSeries == parent && edit.item.start == second.start)
            var replacement = edit.item
            replacement.title = "Field trip"
            try await plan.save(replacement, replacing: second, localSeries: edit.localSeries)
            #expect(plan.visible.filter { $0.key == parent.key }.count == 3)
            #expect(
                plan.visible.contains {
                    $0.title == "Field trip" && $0.start == second.start && $0.frequency == .none
                })
            do {
                try await plan.save(replacement, replacing: second, localSeries: edit.localSeries)
                Issue.record("A stale local draft was accepted")
            } catch CalendarFailure.changed {}
        }

        @Test func attachmentLifecycle() async throws {
            let input = URL.applicationSupportDirectory.appending(path: UUID().uuidString + ".txt")
            try FileManager.default.createDirectory(
                at: input.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = Data("Synthetic attachment".utf8)
            try data.write(to: input, options: .atomic)
            defer { try? FileManager.default.removeItem(at: input) }
            let copy = try await Attachment.copy(input)
            defer { copy.removeCopy() }
            #expect(try Data(contentsOf: copy.url) == data)
            let abandoned = try await Attachment.copy(input)
            do {
                let draft = DraftFiles()
                draft.copies = [copy, abandoned]
                draft.keep([copy.id])
            }
            #expect(!FileManager.default.fileExists(atPath: abandoned.url.path))
            let plan = Planner()
            let entry = Entry(title: "Reading", start: start, end: start.addingTimeInterval(3600), files: [copy])
            try await plan.save(entry, replacing: nil)
            let duplicate = entry.singleCopy()
            try await plan.save(duplicate, replacing: nil)
            try await plan.save(entry, replacing: entry, delete: true)
            #expect(FileManager.default.fileExists(atPath: copy.url.path))
            #expect(!ICalendar.encode([duplicate]).contains(copy.name))
            try await plan.save(duplicate, replacing: duplicate, delete: true)
            #expect(!FileManager.default.fileExists(atPath: copy.url.path))
            #expect(try Data(contentsOf: input) == data)
        }

        @Test func subscriptionAddressStorage() throws {
            let key = KeychainItem(service: "daymark-test", account: UUID().uuidString)
            defer { try? key.delete() }
            try key.store("https://example.org/first.ics")
            #expect(try key.read() == "https://example.org/first.ics")
            try key.store("https://example.org/second.ics")
            #expect(try key.read() == "https://example.org/second.ics")
            try key.delete()
            #expect(throws: KeychainItem.Failure.self) { try key.read() }
        }

        @Test func printableSchedule() throws {
            let rows = (1...35).map { number in
                ScheduleRow(
                    entry: Entry(
                        title: "Demo \(number)", start: start, end: start.addingTimeInterval(3600),
                        notes: "Not for printing"), day: start, source: Source.offline[0])
            }
            let data = try PrintedSchedule.pdf(
                rows: rows, heading: "Test", selection: "Calendar", color: true, size: 11)
            let doc = try #require(PDFDocument(data: data))
            #expect(doc.pageCount == 3)
            let text = try #require(doc.string)
            #expect(text.contains("Demo 35"))
            #expect(!text.contains("Not for printing"))
        }

        @Test func liveActivityLifecycle() async throws {
            let item = Entry(
                title: "Demo call", start: Date.now.addingTimeInterval(600), end: Date.now.addingTimeInterval(1800))
            let state = MeetingActivity.ContentState(item, now: .now, hideTitle: true)
            #expect(state.title == "Calendar event" && !state.ongoing)
            #expect(item.canTrack(at: .now))
            #expect(!item.canTrack(at: item.end))
            try #require(ActivityAuthorizationInfo().areActivitiesEnabled)
            let activity = try Activity<MeetingActivity>.request(
                attributes: MeetingActivity(itemID: item.id, automatic: false),
                content: ActivityContent(state: state, staleDate: item.end), pushType: nil)
            #expect(activity.activityState == .active)
            await activity.end(nil, dismissalPolicy: .immediate)
            // The ActivityKit daemon propagates state changes after end() returns.
            for _ in 0..<50 {
                if activity.activityState == .ended || activity.activityState == .dismissed { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            #expect(activity.activityState == .ended || activity.activityState == .dismissed)
        }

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

        @Test func reviewedMirroring() async throws {
            let store = EKEventStore()
            let local = try #require(store.sources.first { $0.sourceType == .local })
            func calendar() throws -> EKCalendar {
                let value = EKCalendar(for: .event, eventStore: store)
                value.source = local
                value.title = "Mirroring " + UUID().uuidString
                try store.saveCalendar(value, commit: true)
                return value
            }
            let source = try calendar()
            defer { try? store.removeCalendar(source, commit: true) }
            let target = try calendar()
            defer { try? store.removeCalendar(target, commit: true) }
            let event = EKEvent(eventStore: store)
            event.calendar = source
            event.title = "Private"
            event.startDate = start
            event.endDate = start.addingTimeInterval(3600)
            try store.save(event, span: .thisEvent, commit: true)
            let accounts = Accounts()
            let rule = MirrorRule(source: source.calendarIdentifier, destination: target.calendarIdentifier)
            let range = DateInterval(start: start, duration: 86400)
            let first = try await accounts.mirrorPreview(rule, range: range)
            #expect(first.add.count == 1)
            try await accounts.applyMirror(first, removeOld: false)
            let next = try await accounts.mirrorPreview(rule, range: range)
            #expect(next.add.isEmpty && next.remove.isEmpty)
            do {
                try await accounts.applyMirror(first, removeOld: false)
                Issue.record("Applied a stale preview")
            } catch CalendarFailure.changed {}
            try store.remove(event, span: .thisEvent, commit: true)
            let cleanup = try await accounts.mirrorPreview(rule, range: range)
            #expect(cleanup.remove.count == 1 && cleanup.remove.first?.title == "Blocked Time")
            try await accounts.applyMirror(cleanup, removeOld: true)
            let final = try await accounts.mirrorPreview(rule, range: range)
            #expect(final.remove.isEmpty)
        }

        @Test func externalEditsInvalidateNeighboringYears() async throws {
            let peer = EKEventStore()
            let calendar = EKCalendar(for: .event, eventStore: peer)
            let local = try #require(peer.sources.first { $0.sourceType == .local })
            calendar.source = local
            calendar.title = "Daymark navigation " + UUID().uuidString
            try peer.saveCalendar(calendar, commit: true)
            defer { try? peer.removeCalendar(calendar, commit: true) }

            let plan = Planner(publishes: false)
            let first = c.add(5, .month, to: c.start(.year, plan.date))
            let second = c.add(1, .year, to: first)
            let remote = EKEvent(eventStore: peer)
            remote.calendar = calendar
            remote.title = UUID().uuidString
            remote.startDate = c.at(11, on: second)
            remote.endDate = c.at(12, on: second)
            try peer.save(remote, span: .thisEvent, commit: true)
            let id = remote.calendarItemIdentifier
            plan.date = first
            await plan.reload()
            plan.date = second
            await plan.loadDisplayedYear()
            #expect(plan.items(second).contains { $0.key == id })
            plan.date = first
            #expect(plan.items(second).isEmpty)
            remote.title = UUID().uuidString
            try peer.save(remote, span: .thisEvent, commit: true)
            plan.storeChanged()
            plan.date = second
            await plan.loadDisplayedYear()
            #expect(plan.items(second).first { $0.key == id }?.title == remote.title)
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

        @Test func watchReminders() async throws {
            let store = EKEventStore()
            let defaultList = try #require(store.defaultCalendarForNewReminders())
            try #require(defaultList.source.sourceType == .local)
            let accounts = Accounts()
            let title = UUID().uuidString
            let draft = Entry(title: title, start: start, end: start.addingTimeInterval(1800), task: true)
            let payload = try JSONEncoder().encode(WatchRequest.create(draft))
            try await accounts.applyWatchRequest(JSONDecoder().decode(WatchRequest.self, from: payload))
            let window = DateInterval(start: start, duration: 3600)
            let loaded = await accounts.load(window, refresh: false)
            let task = try #require(loaded.entries.first { $0.task && $0.title == title })
            defer {
                if let original = store.calendarItem(withIdentifier: task.key) as? EKReminder {
                    try? store.remove(original, commit: true)
                }
            }
            let external = try #require(task.reminderExternalID)
            let list = defaultList.title
            do {
                try await accounts.applyWatchRequest(
                    .complete(identifier: external, list: list, title: "stale", start: start))
                Issue.record("A stale watch edit was accepted")
            } catch CalendarFailure.changed {}
            try await accounts.applyWatchRequest(
                .complete(identifier: external, list: list, title: title, start: start))
            let refreshed = await accounts.load(window, refresh: false, completed: true)
            #expect(refreshed.entries.contains { $0.key == task.key && $0.done })
        }

        @Test func remindersRoundTrip() async throws {
            let peer = EKEventStore()
            let local = try #require(peer.calendars(for: .reminder).first { $0.source.sourceType == .local })
            let planner = Planner()
            await planner.reload()
            let title = UUID().uuidString
            let task = Entry(
                calendar: local.calendarIdentifier, title: title, start: start, end: start.addingTimeInterval(1800),
                task: true, priority: 1)
            try await planner.save(task, replacing: nil)
            let stored = try #require(planner.visible.first { $0.title == title })
            let external = try #require(peer.calendarItem(withIdentifier: stored.key) as? EKReminder)
            defer { try? peer.remove(external, commit: true) }
            #expect(external.title == title)
            #expect(external.priority == 1 && stored.priority == 1)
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
