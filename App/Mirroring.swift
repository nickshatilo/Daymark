import EventKit
import SwiftUI

extension Accounts {
    func mirrorPreview(_ rule: MirrorRule, range: DateInterval) throws -> MirrorPreview {
        let store = EKEventStore()
        guard rule.source != rule.destination, let source = store.calendar(withIdentifier: rule.source),
            let destination = store.calendar(withIdentifier: rule.destination),
            destination.allowsContentModifications,
            source.type != .birthday || rule.includeAllDay,
            source.allowedEntityTypes.contains(.event), destination.allowedEntityTypes.contains(.event)
        else { throw CalendarFailure.unavailable }
        let predicate = store.predicateForEvents(
            withStart: range.start, end: range.end, calendars: [source, destination])
        let events = store.events(matching: predicate).filter { $0.status != .canceled }.map {
            Self.read($0, start: $0.startDate, end: $0.endDate, allDay: $0.isAllDay)
        }
        return rule.preview(events, in: range)
    }

    func applyMirror(_ preview: MirrorPreview, removeOld: Bool) throws {
        let rule = preview.rule
        guard try mirrorPreview(rule, range: preview.range) == preview else { throw CalendarFailure.changed }
        let store = EKEventStore()
        defer { store.reset() }
        guard let destination = store.calendar(withIdentifier: rule.destination),
            destination.allowsContentModifications
        else { throw CalendarFailure.unavailable }
        if removeOld {
            for original in preview.remove {
                guard let event = store.calendarItem(withIdentifier: original.key) as? EKEvent,
                    event.calendar.calendarIdentifier == rule.destination, !event.hasAttendees,
                    !event.hasRecurrenceRules,
                    Self.read(event, start: event.startDate, end: event.endDate, allDay: event.isAllDay) == original,
                    original.notes == rule.marker(for: original)
                else { throw CalendarFailure.changed }
                try store.remove(event, span: .thisEvent, commit: false)
            }
        }
        for item in preview.add {
            let event = EKEvent(eventStore: store)
            event.calendar = destination
            event.isAllDay = item.allDay
            event.timeZone = item.zone.flatMap(TimeZone.init(identifier:))
            event.startDate = item.start
            event.endDate = item.end
            event.title = item.title
            event.location = item.location.isEmpty ? nil : item.location
            event.notes = item.notes
            if destination.supportedEventAvailabilities.contains(.busy) { event.availability = .busy }
            try store.save(event, span: .thisEvent, commit: false)
        }
        try store.commit()
    }
}

struct Mirroring: View {
    @Environment(Planner.self) private var plan
    @State private var source = ""
    @State private var destination = ""
    @State private var removing: MirrorRule?
    private var calendars: [Source] { plan.snapshot.sources.filter { !$0.task } }
    private func name(_ id: String) -> String {
        guard let calendar = calendars.first(where: { $0.id == id }) else { return "Unavailable" }
        return calendar.title + " · " + calendar.account
    }
    private var rules: [MirrorRule] { plan.library.mirrors ?? [] }
    var body: some View {
        Form {
            if !rules.isEmpty {
                Section("Saved rules") {
                    ForEach(rules) { rule in
                        HStack {
                            NavigationLink {
                                MirrorReview(rule: rule, destination: name(rule.destination))
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(name(rule.source))
                                    Text("→ " + name(rule.destination)).foregroundStyle(.secondary)
                                }
                            }
                            Button("Remove", systemImage: "trash", role: .destructive) { removing = rule }
                                .buttonStyle(.borderless).labelStyle(.iconOnly)
                        }
                    }
                }
            }
            Section {
                Picker("From", selection: $source) {
                    Text("Choose calendar").tag("")
                    ForEach(calendars) { Text(name($0.id)).tag($0.id) }
                }
                Picker("To", selection: $destination) {
                    Text("Choose calendar").tag("")
                    ForEach(calendars.filter { $0.writable && $0.id != source }) { Text(name($0.id)).tag($0.id) }
                }
                Button("Save rule") {
                    let rule = MirrorRule(source: source, destination: destination)
                    if plan.change({ $0.mirrors = rules + [rule] }) {
                        source = ""
                        destination = ""
                    }
                }.disabled(
                    source.isEmpty || destination.isEmpty || source == destination
                        || rules.contains { $0.source == source && $0.destination == destination })
            } header: {
                Text("New rule")
            } footer: {
                Text(
                    "Rules stay on this device. Open a rule to preview and apply busy blocks to another system calendar. Hidden calendars and hidden events are included. Saving a rule makes no calendar changes."
                )
            }
        }.formStyle(.grouped).navigationTitle("Calendar Mirroring")
            .onChange(of: source) { _, value in if destination == value { destination = "" } }
            .confirmationDialog(
                "Remove this rule and leave existing blocks in the calendar?",
                isPresented: Binding(
                    get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible,
                presenting: removing
            ) { rule in
                Button("Remove Rule", role: .destructive) {
                    plan.change { $0.mirrors?.removeAll { $0.id == rule.id } }
                }
            }
    }
}

private struct MirrorReview: View {
    @Environment(Planner.self) private var plan
    @State var rule: MirrorRule
    let destination: String
    @State private var preview: MirrorPreview?
    @State private var busy = false
    @State private var removeOld = false
    @State private var confirm = false
    @State private var message: String?
    private var count: Int { (preview?.add.count ?? 0) + (removeOld ? preview?.remove.count ?? 0 : 0) }
    var body: some View {
        Form {
            Section {
                Picker("Look ahead", selection: $rule.days) {
                    ForEach([7, 14, 30, 60, 90], id: \.self) { Text("\($0) days").tag($0) }
                }
                Toggle("Include all-day events", isOn: $rule.includeAllDay)
                Toggle("Copy original titles", isOn: $rule.copyTitle)
                if !rule.copyTitle { TextField("Block title", text: $rule.label) }
                Toggle("Copy locations", isOn: $rule.copyLocation)
                Button("Save and preview") { review() }
                    .disabled(!rule.copyTitle && rule.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } header: {
                Text("To " + destination)
            } footer: {
                Text(
                    "Each busy occurrence becomes a separate event with a Daymark identifier in its notes. Original notes, guests, alerts and links stay private. Free and declined events are skipped."
                )
            }
            if busy { ProgressView() }
            if let message { Text(message) }
            if let preview {
                if preview.protectedCount > 0 {
                    Text("\(preview.protectedCount) modified or duplicate blocks left untouched.").foregroundStyle(
                        .orange)
                }
                if preview.add.isEmpty && preview.remove.isEmpty { Text("No changes needed") }
                if !preview.add.isEmpty { rows("Add", preview.add) }
                if !preview.remove.isEmpty {
                    Section {
                        Toggle("Remove obsolete blocks", isOn: $removeOld)
                    } footer: {
                        Text("Review these blocks before removing them. Some source events may still be syncing.")
                    }
                    rows(removeOld ? "Remove" : "Keep", preview.remove)
                }
                if count > 0 {
                    Button("Apply \(count) changes…") { confirm = true }
                        .confirmationDialog(
                            "Apply \(count) changes to \(destination)?", isPresented: $confirm,
                            titleVisibility: .visible
                        ) {
                            Button("Apply Changes") { apply(preview) }
                        }
                }
            }
        }.disabled(busy).formStyle(.grouped).navigationTitle("Review Blocks")
            .onChange(of: rule) { _, _ in
                preview = nil
                removeOld = false
                message = nil
            }
            .interactiveDismissDisabled(busy)
    }

    private func rows(_ title: String, _ entries: [Entry]) -> some View {
        Section(title + " · " + String(entries.count)) {
            ForEach(entries) { item in
                VStack(alignment: .leading) {
                    Text(item.title)
                    Text(item.start.formatted() + " – " + item.end.formatted()).font(.caption)
                    if !item.location.isEmpty { Text(item.location).font(.caption) }
                }
            }
        }
    }

    private func review() {
        guard
            plan.change({ library in
                if let index = library.mirrors?.firstIndex(where: { $0.id == rule.id }) {
                    library.mirrors?[index] = rule
                }
            })
        else { return }
        busy = true
        preview = nil
        removeOld = false
        message = nil
        let now = plan.c.startOfDay(for: .now)
        let range = DateInterval(start: now, end: plan.c.add(rule.days, to: now))
        Task {
            defer { busy = false }
            do { preview = try await plan.accounts.mirrorPreview(rule, range: range) } catch {
                message = error.localizedDescription
            }
        }
    }

    private func apply(_ changes: MirrorPreview) {
        busy = true
        Task {
            defer {
                busy = false
                preview = nil
            }
            do {
                try await plan.accounts.applyMirror(changes, removeOld: removeOld)
                message = "Changes saved. Preview again after the account finishes syncing."
            } catch { message = error.localizedDescription }
            await plan.reload()
        }
    }
}
