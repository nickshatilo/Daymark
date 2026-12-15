import SwiftUI

struct Editor: View {
    @Environment(Planner.self) private var plan
    @Environment(\.dismiss) private var dismiss
    let edit: Edit
    @State private var item: Entry
    #if os(iOS)
        @State private var occurrence: SystemOccurrence?
    #endif
    @State private var sentence = ""
    @State private var manualDestination: String?
    @State private var entireLocalSeries = false
    private var oneLocalOccurrence: Bool { edit.localSeries != nil && !entireLocalSeries }
    @State private var confirmSave = false
    @State private var confirmDelete = false
    @State private var error: String?
    @State private var saving = false
    @State private var addedFiles = DraftFiles()
    @State private var copying = false
    @State private var templateSaved = false
    @FocusState private var focused: Bool
    init(_ edit: Edit) {
        self.edit = edit
        _item = State(initialValue: edit.item)
    }
    private var series: Bool { item.remote && item.recurring && !item.task }
    private var new: Bool { edit.original == nil }
    private var writable: Bool { new || plan.source(edit.item).writable }
    private var valid: Bool {
        item.valid && plan.source(item).writable
            && (item.url.isEmpty || ["http", "https"].contains(URL(string: item.url)?.scheme?.lowercased() ?? "")
                || item.url == edit.original?.url)
    }
    private var zone: TimeZone { item.zone.flatMap(TimeZone.init(identifier:)) ?? .current }
    private var destinations: [Source] {
        plan.sources.filter { source in
            source.task == item.task && (source.writable || source.id == item.calendar)
                && (new || source.local != item.remote)
                && (new || (item.isTodoist ? source.id == item.calendar : !source.id.hasPrefix("todoist:")))
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if new {
                    Section {
                        TextField("Lunch tomorrow at 1pm for 45m @ Café", text: $sentence)
                            .focused($focused)
                            .onChange(of: sentence) { _, value in
                                var seed = edit.item
                                seed.task = item.task
                                seed.files = item.files
                                seed.calendar =
                                    manualDestination.flatMap { id in
                                        plan.sources.first { $0.id == id && $0.task == seed.task }?.id
                                    }
                                    ?? (edit.item.task == seed.task
                                        ? edit.item.calendar : plan.destination(task: seed.task))
                                item = QuickAdd.draft(
                                    value, seed: seed, sources: plan.sources,
                                    defaultTask: plan.destination(task: true))
                            }
                    } header: {
                        Text("Quick entry")
                    }
                    Picker("Type", selection: $item.task) {
                        Text("Event").tag(false)
                        Text("Task").tag(true)
                    }.pickerStyle(.segmented).onChange(of: item.task) { _, task in
                        if plan.source(item).task != task { item.calendar = plan.destination(task: task) }
                        item.undated = false
                    }
                }
                if let parent = edit.localSeries {
                    Section {
                        Picker(
                            "Apply to",
                            selection: Binding(
                                get: { entireLocalSeries },
                                set: { all in
                                    entireLocalSeries = all
                                    item = all ? parent : edit.item
                                })
                        ) {
                            Text(item.task ? "Only this task" : "Only this event").tag(false)
                            Text("Entire series").tag(true)
                        }.disabled(item != (entireLocalSeries ? parent : edit.item) || saving)
                    } footer: {
                        Text(
                            entireLocalSeries
                                ? "Editing the series from its first date. Previously detached items stay separate."
                                : "Saving creates a separate item on this date. Switch scope before making changes.")
                    }
                }
                if let original = edit.original {
                    Section {
                        #if os(iOS)
                            if item == original && !entireLocalSeries { TrackEvent(entry: original) }
                            if original.remote && !original.task {
                                Button("System Details & Invitations", systemImage: "person.2") {
                                    do { occurrence = try SystemOccurrence(original) } catch {
                                        self.error = error.localizedDescription
                                    }
                                }
                                .disabled(item != original || saving)
                                .sheet(
                                    item: $occurrence,
                                    onDismiss: {
                                        dismiss()
                                        Task { await plan.reload() }
                                    }
                                ) { selected in
                                    SystemEventDetails(occurrence: selected) { occurrence = nil }
                                }
                            }
                        #endif
                        let hidden = plan.library.hiddenItems?.contains(original.id) == true
                        Button(hidden ? "Unhide Item" : "Hide Item", systemImage: hidden ? "eye" : "eye.slash") {
                            plan.setHidden(original, hidden: !hidden)
                            dismiss()
                        }.disabled(item != edit.item || entireLocalSeries || saving)
                    }
                }
                Group {
                    Section {
                        TextField("Title", text: $item.title)
                        if !item.isTodoist || !item.location.isEmpty { TextField("Location", text: $item.location) }
                        Picker(
                            item.task ? "List" : "Calendar",
                            selection: Binding(
                                get: { item.calendar },
                                set: {
                                    manualDestination = $0
                                    item.calendar = $0
                                })
                        ) {
                            ForEach(destinations) { source in
                                Text("\(source.title) · \(source.account)").tag(source.id)
                            }
                        }
                        if item.task && !item.isTodoist {
                            Picker(
                                "Priority",
                                selection: Binding(
                                    get: {
                                        let number = item.priority ?? 0
                                        return number == 0 ? 0 : number < 5 ? 1 : number == 5 ? 5 : 9
                                    }, set: { item.priority = $0 })
                            ) {
                                Text("None").tag(0)
                                Text("Low").tag(9)
                                Text("Medium").tag(5)
                                Text("High").tag(1)
                            }
                        }
                        if plan.source(item).local {
                            Label(
                                "On this device only. Select an account calendar to sync.",
                                systemImage: "internaldrive"
                            )
                            .font(.caption).foregroundStyle(.secondary)
                        } else if plan.source(item).synchronized == true {
                            Label(
                                "Syncs through " + plan.source(item).account,
                                systemImage: "arrow.triangle.2.circlepath"
                            )
                            .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Section {
                        if item.task {
                            if !item.isTodoist {
                                if oneLocalOccurrence || item.frequency == .none || !plan.source(item).local {
                                    Toggle("Completed", isOn: $item.done)
                                } else {
                                    Text("Complete each occurrence from the task list.").font(.caption)
                                }
                            } else {
                                Text(
                                    "Complete tasks in the task list. Manage reminders and repeating dates in Todoist."
                                ).font(.caption)
                            }
                            Toggle("No due date", isOn: $item.undated).disabled(
                                item.isTodoist && edit.original?.undated == false
                            ).onChange(of: item.undated) { _, undated in
                                if !undated && item.start == .distantPast { item.start = plan.date }
                                if undated {
                                    item.alertMinutes = nil
                                    item.frequency = .none
                                }
                            }
                        }
                        if !item.undated { timing.disabled(item.isTodoist && item.recurring) }
                        if !item.task && (new || item.free != nil || !item.remote) {
                            Toggle("Show as free", isOn: Binding(get: { item.free == true }, set: { item.free = $0 }))
                        }
                        if !item.task && item.end > item.start && !item.allDay && item.free != true {
                            let conflicts = plan.busy(from: item.departure, until: item.end).filter {
                                $0.key != item.key
                            }
                            if let first = conflicts.first {
                                Label(
                                    "Overlaps \(first.title)"
                                        + (conflicts.count > 1 ? " and \(conflicts.count-1) more" : ""),
                                    systemImage: "exclamationmark.triangle"
                                ).foregroundStyle(.orange).font(.caption)
                            }
                        }
                    }
                    Section {
                        if !item.isTodoist || !item.url.isEmpty { TextField("URL", text: $item.url) }
                        if !item.task && !item.allDay && item.url.isEmpty && item.meeting == nil {
                            Button("Create Jitsi Meet Link", systemImage: "video.badge.plus") { item.addJitsiLink() }
                        }
                        TextField("Notes", text: $item.notes, axis: .vertical).lineLimit(2...6)
                    }
                }.disabled(!writable)
                if !plan.demo && writable && plan.source(item).local {
                    AttachmentRows(item: $item, added: addedFiles, copying: $copying)
                } else if item.files?.isEmpty == false {
                    Text(
                        "Attachments stay on this device. Choose a local calendar or remove the attachments before saving."
                    ).foregroundStyle(.orange)
                }
                if let meeting = item.meeting {
                    Link("Join via " + meeting.name, destination: meeting.url)
                }
                if let url = URL(string: item.url), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                    url != item.meeting?.url
                {
                    Link("Open link", destination: url)
                } else if item.meeting == nil, let url = item.link {
                    Link("Open link", destination: url)
                }
                if let organizer = item.organizer { LabeledContent("Organizer", value: organizer) }
                if let guests = item.guests, !guests.isEmpty {
                    DisclosureGroup("Guests (\(guests.count))") {
                        ForEach(guests.indices, id: \.self) { Text(guests[$0]) }
                    }
                }
                if !writable { Text("This calendar is read-only.").foregroundStyle(.secondary) }
                if let error { Text(error).foregroundStyle(.red) }
                if valid && !item.undated {
                    Button(templateSaved ? "Template Saved" : "Save as Template") {
                        var template = item
                        template.key = UUID().uuidString
                        template.remote = false
                        template.recurring = false
                        template.excludedStarts = nil
                        template.files = nil
                        template.done = false
                        template.organizer = nil
                        template.guests = nil
                        template.reminderExternalID = nil
                        template.declined = nil
                        if plan.change({ $0.templates.append(template) }) { templateSaved = true }
                    }.disabled(templateSaved)
                }
                if !new && writable {
                    Button("Delete", role: .destructive) {
                        confirmDelete = true
                    }.confirmationDialog(
                        "Delete \(item.title)?", isPresented: $confirmDelete, titleVisibility: .visible
                    ) {
                        if series || oneLocalOccurrence {
                            Button(
                                item.task ? "Delete This and Future Tasks" : "Delete This and Future Events",
                                role: .destructive
                            ) {
                                commit(delete: true, future: true)
                            }
                        }
                        Button(
                            series || oneLocalOccurrence
                                ? (item.task ? "Delete Only This Task" : "Delete Only This Event")
                                : edit.localSeries != nil ? "Delete Entire Series" : "Delete", role: .destructive
                        ) {
                            commit(delete: true)
                        }
                    }
                }
            }.formStyle(.grouped)
                .navigationTitle(new ? "New \(item.task ? "Task" : "Event")" : item.task ? "Task" : "Event")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(writable ? "Cancel" : "Close") { dismiss() }.disabled(saving)
                    }
                    if writable {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(new ? "Add" : "Save") {
                                if series { confirmSave = true } else { commit() }
                            }.disabled(
                                !valid || saving || copying
                                    || (!plan.source(item).local && item.files?.isEmpty == false)
                            )
                            .confirmationDialog(
                                "Apply changes to repeating event", isPresented: $confirmSave,
                                titleVisibility: .visible
                            ) {
                                Button("Only This Event") { commit() }
                                Button("This and Future Events") { commit(future: true) }
                            }
                        }
                    }
                }
        }
        .onAppear {
            focused = new
            confirmDelete = edit.requestDeletion
        }
        .interactiveDismissDisabled(saving || copying)
        #if os(macOS)
            .frame(width: 475, height: 630)
        #endif
    }

    @ViewBuilder private var timing: some View {
        Toggle("All day", isOn: $item.allDay).onChange(of: item.allDay) { _, allDay in
            if allDay {
                item.zone = nil
                item.start = plan.c.startOfDay(for: item.start)
                item.end = max(plan.c.add(1, to: item.start), plan.c.startOfDay(for: item.end))
            } else if item.start == plan.c.startOfDay(for: item.start) {
                item.start = plan.c.at(9, on: item.start)
                item.end = plan.c.add(1, .hour, to: item.start)
            }
        }
        DatePicker(
            item.task ? "Due" : "Starts",
            selection: Binding(
                get: { item.start },
                set: { date in
                    let length = item.end.timeIntervalSince(item.start)
                    let days = plan.c.dateComponents([.day], from: item.start, to: item.end).day ?? 1
                    item.start = date
                    item.end = item.allDay ? plan.c.add(max(1, days), to: date) : date.addingTimeInterval(length)
                }), displayedComponents: item.allDay ? [.date] : [.date, .hourAndMinute]
        ).environment(\.timeZone, zone)
        if !item.task {
            if item.allDay {
                DatePicker(
                    "Through",
                    selection: Binding(
                        get: { plan.c.add(-1, to: item.end) },
                        set: {
                            item.end = plan.c.add(1, to: $0)
                        }), in: item.start..., displayedComponents: .date)
            } else {
                DatePicker("Ends", selection: $item.end, in: item.start...).environment(\.timeZone, zone)
                ZonePicker(zone: $item.zone)
            }
        }
        if oneLocalOccurrence || (item.isTodoist && item.frequency == .none) {
            EmptyView()
        } else if new || !item.remote {
            RepeatOptions(item: $item)
        } else if item.recurring {
            Text(item.task ? "Repeating reminder" : "Choose which occurrences to update when saving.").font(.caption)
        }
        if plan.source(item).local && !item.task && !item.allDay {
            TravelOptions(item: $item)
        }
        if !item.isTodoist || item.alertMinutes != nil {
            Picker("Alert", selection: $item.alertMinutes) {
                Text("None").tag(nil as Int?)
                ForEach(
                    Array(Set([0, 5, 10, 15, 30, 60, 1440] + [item.alertMinutes].compactMap { $0 })).sorted(),
                    id: \.self
                ) { n in
                    Text(n == 0 ? (item.allDay && plan.source(item).local ? "9 AM" : "At start") : "\(n) min before")
                        .tag(Optional(n))
                }
            }
        }
    }

    private func commit(delete: Bool = false, future: Bool = false) {
        guard !saving else { return }
        saving = true
        let original = entireLocalSeries ? edit.localSeries : edit.original
        var value = delete ? (original ?? edit.item) : item
        if value.frequency == .none { value.excludedStarts = nil }
        if !value.task {
            value.priority = nil
            value.done = false
        }
        if value.isTodoist && !delete {
            if (value.priority ?? 0) != 0 {
                error = "Choose a reminder list or remove the quick-entry priority for Todoist."
                saving = false
                return
            }
            if !value.location.isEmpty || !value.url.isEmpty || value.frequency != .none || value.alertMinutes != nil
            {
                error = "Todoist supports title, notes and due date here. Remove other fields or choose another list."
                saving = false
                return
            }
        }
        if plan.source(value).local {
            if value.allDay || value.task { value.travelMinutes = nil }
            if value.task && value.frequency != .none && !oneLocalOccurrence { value.done = false }
        }
        if value.task && !value.undated { value.end = value.start.addingTimeInterval(1800) }
        Task {
            do {
                try await plan.save(
                    value, replacing: original, delete: delete, future: future,
                    localSeries: oneLocalOccurrence ? edit.localSeries : nil)
                addedFiles.keep(plan.library.attachmentIDs)
                dismiss()
            } catch { self.error = error.localizedDescription }
            saving = false
        }
    }
}

private struct ZonePicker: View {
    @Binding var zone: String?
    private static let zones = TimeZone.knownTimeZoneIdentifiers.map {
        (id: $0, title: $0.replacingOccurrences(of: "_", with: " "))
    }

    var body: some View {
        Picker("Time zone", selection: $zone) {
            Text("Local").tag(nil as String?)
            ForEach(Self.zones, id: \.id) { zone in
                Text(zone.title).tag(Optional(zone.id))
            }
        }
    }
}
