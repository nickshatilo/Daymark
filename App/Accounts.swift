import EventKit
import Foundation

struct Snapshot: Equatable, Sendable {
    var sources = [Source]()
    var entries = [Entry]()
    var eventDefault: String?
    var taskDefault: String?
}

enum CalendarFailure: LocalizedError {
    case changed, denied, unavailable
    var errorDescription: String? {
        switch self {
        case .changed: "This item changed or was removed. Close it and refresh before editing."
        case .denied: "Full access is required. Allow Daymark in Privacy & Security settings, then try again."
        case .unavailable: "This calendar is unavailable or read-only."
        }
    }
}

/// Keep mutable EventKit objects inside a single isolation domain.
actor Accounts {
    private let store = EKEventStore()

    func authorize(tasks: Bool) async throws {
        let granted = try await tasks ? store.requestFullAccessToReminders() : store.requestFullAccessToEvents()
        if !granted { throw CalendarFailure.denied }
    }

    private static func source(_ calendar: EKCalendar, task: Bool) -> Source {
        let rgb = calendar.cgColor?.converted(
            to: CGColorSpaceCreateDeviceRGB(), intent: .defaultIntent, options: nil)?.components
        let color = rgb?.prefix(3).reduce(0) { ($0 << 8) | Int(max(0, min(1, $1)) * 255) } ?? 0x0088e8
        return Source(
            id: calendar.calendarIdentifier, title: calendar.title,
            account: calendar.source?.title ?? "System", rgb: color, task: task,
            writable: calendar.allowsContentModifications,
            synchronized: [EKCalendarType.calDAV, .exchange, .subscription].contains(calendar.type))
    }

    static func read(_ object: EKCalendarItem, start: Date, end: Date, allDay: Bool) -> Entry {
        let reminder = object as? EKReminder
        let event = object as? EKEvent
        let attendees = object.attendees
        let people = event == nil ? nil : attendees?.compactMap { $0.name }.sorted()
        let free = event.flatMap { $0.availability == .notSupported ? nil : $0.availability == .free }
        return Entry(
            key: object.calendarItemIdentifier, calendar: object.calendar.calendarIdentifier,
            title: object.title ?? "(Untitled)", start: start, end: end, allDay: allDay,
            location: object.location ?? "", notes: object.notes ?? "", url: object.url?.absoluteString ?? "",
            task: reminder != nil, done: reminder?.isCompleted ?? false,
            undated: reminder != nil && reminder?.dueDateComponents == nil,
            alertMinutes: object.alarms?.first.map { Int(-$0.relativeOffset / 60) },
            zone: object.timeZone?.identifier, remote: true, recurring: object.hasRecurrenceRules,
            declined: attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined },
            free: free, organizer: event?.organizer?.name, guests: people,
            reminderExternalID: reminder?.calendarItemExternalIdentifier, priority: reminder?.priority)
    }

    private static func readReminder(_ task: EKReminder) -> Entry {
        let parts = task.dueDateComponents
        let date = parts.flatMap { Calendar.planner.date(from: $0) } ?? .distantPast
        return read(task, start: date, end: date.addingTimeInterval(1800), allDay: parts?.hour == nil)
    }

    func destinations() -> Snapshot { Self.destinations(in: store) }

    private static func destinations(in store: EKEventStore) -> Snapshot {
        var result = Snapshot()
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess {
            result.sources += store.calendars(for: .event).map { Self.source($0, task: false) }
            result.eventDefault = store.defaultCalendarForNewEvents?.calendarIdentifier
        }
        if EKEventStore.authorizationStatus(for: .reminder) == .fullAccess {
            result.sources += store.calendars(for: .reminder).map { Self.source($0, task: true) }
            result.taskDefault = store.defaultCalendarForNewReminders()?.calendarIdentifier
        }
        return result
    }

    @concurrent nonisolated func load(
        _ range: DateInterval, refresh: Bool, completed: Bool = false, includeReminders: Bool = true
    ) async
        -> Snapshot
    {
        // An asynchronous reminder fetch can overlap a save on the actor. Never reset its store.
        let store = EKEventStore()
        defer { withExtendedLifetime(store) {} }
        var result = Self.destinations(in: store)
        let events = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        let tasks = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
        #if !os(watchOS)
            if refresh && (events || tasks) { store.refreshSourcesIfNecessary() }
        #endif
        if events {
            let predicate = store.predicateForEvents(withStart: range.start, end: range.end, calendars: nil)
            let matches = store.events(matching: predicate)
            result.entries.reserveCapacity(matches.count)
            for event in matches where event.status != .canceled {
                guard !Task.isCancelled else { return Snapshot() }
                result.entries.append(
                    Self.read(event, start: event.startDate, end: event.endDate, allDay: event.isAllDay))
            }
        }
        if tasks && includeReminders {
            let predicate =
                completed
                ? store.predicateForReminders(in: nil)
                : store.predicateForIncompleteReminders(
                    withDueDateStarting: nil, ending: nil, calendars: nil)
            let reminders: [Entry] = await withCheckedContinuation { continuation in
                store.fetchReminders(matching: predicate) { values in
                    continuation.resume(
                        returning: (values ?? []).map(Self.readReminder))
                }
            }
            result.entries += reminders
        }
        return result
    }

    #if os(iOS) && DAYMARK_PHONE
        func applyWatchRequest(_ request: WatchRequest) throws {
            switch request {
            case .create(var entry):
                let defaults = destinations()
                guard entry.valid, !entry.remote, let id = entry.task ? defaults.taskDefault : defaults.eventDefault,
                    defaults.sources.contains(where: { $0.id == id && $0.writable && $0.task == entry.task })
                else { throw CalendarFailure.unavailable }
                entry.calendar = id
                try save(entry, replacing: nil)
            case .complete(let identifier, let list, let title, let start):
                guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess,
                    !identifier.isEmpty
                else { throw CalendarFailure.denied }
                store.reset()
                let matches = store.calendarItems(withExternalIdentifier: identifier).compactMap { $0 as? EKReminder }
                    .filter {
                        $0.calendar.title == list && $0.calendar.allowsContentModifications && !$0.isCompleted
                            && $0.title == title && Self.readReminder($0).start == start
                    }
                guard matches.count == 1, let match = matches.first else { throw CalendarFailure.changed }
                let original = Self.readReminder(match)
                var completed = original
                completed.done = true
                try save(completed, replacing: original)
            }
        }
    #endif

    #if !os(watchOS)
        private func event(_ original: Entry) throws -> EKEvent {
            guard let source = store.calendar(withIdentifier: original.calendar) else {
                throw CalendarFailure.unavailable
            }
            let query = store.predicateForEvents(
                withStart: original.start.addingTimeInterval(-1),
                end: original.start.addingTimeInterval(1), calendars: [source])
            guard
                let event = store.events(matching: query).first(where: {
                    $0.calendarItemIdentifier == original.key && $0.startDate == original.start
                }), Self.read(event, start: event.startDate, end: event.endDate, allDay: event.isAllDay) == original
            else { throw CalendarFailure.changed }
            return event
        }

        private func reminder(_ original: Entry) throws -> EKReminder {
            guard let reminder = store.calendarItem(withIdentifier: original.key) as? EKReminder,
                Self.readReminder(reminder) == original
            else { throw CalendarFailure.changed }
            return reminder
        }

        func save(_ item: Entry, replacing original: Entry?, future: Bool = false) throws {
            // Revalidate against the latest committed version before mutating anything.
            store.reset()
            guard let calendar = store.calendar(withIdentifier: item.calendar),
                calendar.allowsContentModifications
            else { throw CalendarFailure.unavailable }
            func update(_ object: EKCalendarItem) {
                if object.calendar != calendar { object.calendar = calendar }
                object.title = item.trimmedTitle
                object.location = item.location.isEmpty ? nil : item.location
                object.notes = item.notes.isEmpty ? nil : item.notes
                if original?.url != item.url { object.url = item.url.isEmpty ? nil : URL(string: item.url) }
                if original?.alertMinutes != item.alertMinutes {
                    if let first = object.alarms?.first { object.removeAlarm(first) }
                    if let minutes = item.alertMinutes {
                        object.addAlarm(EKAlarm(relativeOffset: -Double(minutes) * 60))
                    }
                }
                if original == nil, item.frequency != .none {
                    let rule: EKRecurrenceFrequency =
                        switch item.frequency {
                        case .daily, .none: .daily
                        case .weekly: .weekly
                        case .monthly: .monthly
                        case .yearly: .yearly
                        }
                    let end =
                        item.repeatCount.flatMap { $0 > 0 ? EKRecurrenceEnd(occurrenceCount: $0) : nil }
                        ?? item.repeatUntil.map { EKRecurrenceEnd(end: $0) }
                    var calendar = Calendar.planner
                    if let zone = item.zone, let tz = TimeZone(identifier: zone) { calendar.timeZone = tz }
                    let days = item.weekdays(using: calendar).sorted().compactMap { EKWeekday(rawValue: $0) }
                    let recurrence = EKRecurrenceRule(
                        recurrenceWith: rule, interval: item.interval,
                        daysOfTheWeek: days.count > 1 ? days.map { EKRecurrenceDayOfWeek($0) } : nil,
                        daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil,
                        daysOfTheYear: nil, setPositions: nil, end: end)
                    object.addRecurrenceRule(recurrence)
                }
            }
            var committed = false
            defer { if !committed { store.reset() } }
            if item.task {
                let task = try original.map(reminder) ?? EKReminder(eventStore: store)
                update(task)
                let fields: Set<Calendar.Component> =
                    item.allDay ? [.year, .month, .day] : [.year, .month, .day, .hour, .minute]
                if original == nil || original?.start != item.start || original?.allDay != item.allDay
                    || original?.undated != item.undated
                {
                    task.dueDateComponents =
                        item.undated ? nil : Calendar.planner.dateComponents(fields, from: item.start)
                    if item.frequency != .none { task.startDateComponents = task.dueDateComponents }
                }
                if original?.priority != item.priority { task.priority = item.priority ?? 0 }
                task.isCompleted = item.done
                try store.save(task, commit: true)
                committed = true
            } else {
                let event = try original.map(event) ?? EKEvent(eventStore: store)
                update(event)
                if let free = item.free, original?.free != free {
                    event.availability = free ? .free : .busy
                }
                event.isAllDay = item.allDay
                event.timeZone = item.zone.flatMap(TimeZone.init(identifier:))
                event.startDate = item.start
                event.endDate = item.end
                try store.save(event, span: future ? .futureEvents : .thisEvent, commit: true)
                committed = true
            }
        }

        func delete(_ item: Entry, future: Bool = false) throws {
            store.reset()
            var committed = false
            defer { if !committed { store.reset() } }
            if item.task {
                try store.remove(reminder(item), commit: true)
                committed = true
            } else {
                try store.remove(event(item), span: future ? .futureEvents : .thisEvent, commit: true)
                committed = true
            }
        }
    #endif
}
