import EventKit
import SwiftUI

struct SetPicker: View {
    @Environment(Planner.self) private var plan
    var body: some View {
        Menu {
            if let focus = plan.focusName { Text("Focus is showing " + focus) }
            Button("All Calendars") { plan.change { $0.hidden.removeAll() } }
            ForEach(plan.library.sets.keys.sorted(), id: \.self) { name in
                Button(name) { plan.applySet(name) }
            }
            Divider()
            Button("Openings…", systemImage: "calendar.badge.clock") { plan.showOpenings = true }
            Button("Print Schedule…", systemImage: "printer") { plan.showPrint = true }
            Button("Go to Date…", systemImage: "calendar") { plan.showDate = true }
            Button("Refresh All", systemImage: "arrow.clockwise") { Task { await plan.reload(refresh: true) } }
                .disabled(plan.loading || plan.refreshing)
            Button("Manage Calendars…", systemImage: "slider.horizontal.3") { plan.showCalendars = true }
        } label: {
            Text(plan.selectionName).lineLimit(1)
        }.fixedSize()
    }
}

extension Planner {
    func applySet(_ name: String) {
        let ids = Set(sources.map(\.id))
        change { $0.hidden = ids.subtracting($0.sets[name] ?? []) }
    }
}

struct Calendars: View {
    @Environment(Planner.self) private var plan
    @Environment(\.dismiss) private var dismiss
    @State private var setName = ""
    @State private var name = ""
    @State private var rgb = 0x0088e8
    @State private var problem: String?
    var body: some View {
        NavigationStack {
            Form {
                if !plan.demo {
                    Section {
                        ConnectionSummary()
                        NavigationLink("Calendar Mirroring") { Mirroring() }
                        accessButton(tasks: false)
                        accessButton(tasks: true)
                        Button(
                            plan.loading || plan.refreshing ? "Refreshing…" : "Refresh Accounts",
                            systemImage: "arrow.clockwise"
                        ) {
                            Task { await plan.reload(refresh: true) }
                        }.disabled(plan.loading || plan.refreshing)
                    } header: {
                        Text("Accounts")
                    } footer: {
                        #if os(macOS)
                            Text(
                                "Add iCloud, Google, Exchange, Yahoo or CalDAV in System Settings → Internet Accounts. Enable Calendars there. Add subscribed calendars in Calendar → File → New Calendar Subscription."
                            )
                        #else
                            Text(
                                "Add iCloud, Google, Exchange, Yahoo, CalDAV or a subscribed calendar in Settings → Calendar → Accounts. On newer systems, look under Apps → Calendar."
                            )
                        #endif
                    }
                }
                if !plan.demo {
                    TodoistSettings()
                    SubscriptionSettings()
                }
                ViewSettings()
                #if os(iOS)
                    if !plan.demo {
                        LiveSettings()
                        Section {
                            Toggle(
                                "Allow Watch edits",
                                isOn: Binding(
                                    get: { plan.library.watchWrites == true },
                                    set: { enabled in plan.change { $0.watchWrites = enabled } }))
                        } footer: {
                            Text(
                                "Your paired Apple Watch can complete matching reminders and add items to your iPhone’s default system calendar and list."
                            )
                        }
                    }
                #endif
                Section {
                    ForEach(plan.sources.filter(\.local)) { source in
                        Toggle(
                            source.title,
                            isOn: Binding(
                                get: { plan.library.muted?.contains(source.id) != true },
                                set: { enabled in
                                    plan.change { lib in
                                        var muted = lib.muted ?? []
                                        if enabled { muted.remove(source.id) } else { muted.insert(source.id) }
                                        lib.muted = muted
                                    }
                                }))
                    }
                    if let problem = plan.notificationIssue { Text(problem).foregroundStyle(.orange) }
                } header: {
                    Text("Local alerts")
                } footer: {
                    Text(
                        "Daymark schedules up to 56 upcoming alerts. All-day alerts use 9 AM. Account alerts are managed by Calendar and Reminders."
                    )
                }
                Section("Calendar sets") {
                    if let focus = plan.focusName {
                        Text(
                            "Focus is showing " + focus
                                + ". Changes to the manual selection take effect when Focus ends.")
                    }
                    Button("Show All") { plan.change { $0.hidden.removeAll() } }
                    ForEach(plan.library.sets.keys.sorted(), id: \.self) { name in
                        HStack {
                            Button(name) { plan.applySet(name) }
                            Spacer()
                            Menu {
                                Button("Replace with Current Selection") {
                                    let selected = plan.manualSelection
                                    plan.change { $0.sets[name] = selected }
                                }
                                Button("Duplicate") {
                                    var copy = name + " Copy"
                                    var n = 2
                                    while plan.library.sets[copy] != nil {
                                        copy = name + " Copy " + String(n)
                                        n += 1
                                    }
                                    plan.change { $0.sets[copy] = $0.sets[name] }
                                }
                                Button("Remove Set", role: .destructive) { plan.change { $0.sets[name] = nil } }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                            }
                            .accessibilityLabel("Edit " + name)
                        }.buttonStyle(.borderless)
                    }
                    HStack {
                        TextField("New set name", text: $setName)
                        Button("Save Selection") {
                            let selected = plan.manualSelection
                            plan.change { $0.sets[setName] = selected }
                            setName = ""
                        }.disabled(
                            setName.trimmingCharacters(in: .whitespaces).isEmpty || plan.library.sets[setName] != nil)
                    }
                }
                ForEach(Set(plan.sources.map(\.account)).sorted(), id: \.self) { account in
                    Section(account) {
                        ForEach(plan.sources.filter { $0.account == account }) { source in
                            Toggle(
                                isOn: Binding(
                                    get: { !plan.library.hidden.contains(source.id) },
                                    set: { on in
                                        plan.change { lib in
                                            if on {
                                                lib.hidden.remove(source.id)
                                            } else {
                                                lib.hidden.insert(source.id)
                                            }
                                        }
                                    })
                            ) {
                                HStack {
                                    Image(systemName: source.task ? "checklist" : "circle.fill").foregroundStyle(
                                        source.color)
                                    Text(source.title)
                                    if source.synchronized == true {
                                        Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(.secondary)
                                            .accessibilityLabel("Account calendar")
                                    }
                                    if !source.writable { Image(systemName: "lock").foregroundStyle(.secondary) }
                                }
                            }
                        }
                    }
                }
                Section("Defaults") {
                    defaultPicker(task: false)
                    defaultPicker(task: true)
                }
                WeatherSettings()
                Files()
                Section("New local calendar") {
                    TextField("Name", text: $name)
                    HStack {
                        ForEach([0x0088e8, 0x965ddc, 0x16a777, 0xfd9437, 0xf64e68, 0x9a6b45], id: \.self) { color in
                            Button {
                                rgb = color
                            } label: {
                                Circle().fill(Source(id: "", title: "", account: "", rgb: color).color)
                                    .frame(width: 22, height: 22)
                                    .overlay {
                                        if color == rgb { Image(systemName: "checkmark").foregroundStyle(.white) }
                                    }
                            }.buttonStyle(.plain)
                        }
                        Spacer()
                        Button("Add") {
                            plan.change {
                                $0.extra.append(
                                    Source(
                                        id: UUID().uuidString, title: name, account: "On this device", rgb: rgb,
                                        local: true))
                            }
                            name = ""
                        }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                if !plan.library.templates.isEmpty {
                    Section("Templates") {
                        ForEach(plan.library.templates) { item in
                            HStack {
                                Text(item.title)
                                Spacer()
                                Button("Remove", role: .destructive) {
                                    plan.change { $0.templates.removeAll { $0.id == item.id } }
                                }
                            }
                        }
                    }
                }
                let done = plan.library.items.filter(\.done)
                if !done.isEmpty {
                    Section("Completed on this device") {
                        ForEach(done) { task in
                            let due =
                                task.undated ? "" : " · " + task.start.formatted(date: .abbreviated, time: .omitted)
                            Button("Reopen " + task.title + due) {
                                plan.change { lib in
                                    if let i = lib.items.firstIndex(of: task) { lib.items[i].done = false }
                                }
                            }
                        }
                    }
                }
            }.formStyle(.grouped).navigationTitle("Calendars")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .alert(
                    "Account access", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })
                ) {
                    Button("OK") {}
                } message: {
                    Text(problem ?? "")
                }
        }
        #if os(macOS)
            .frame(width: 490, height: 620)
        #endif
    }

    private func accessButton(tasks: Bool) -> some View {
        let granted = EKEventStore.authorizationStatus(for: tasks ? .reminder : .event) == .fullAccess
        let label = tasks ? "Reminders" : "Calendars"
        return Button(
            granted ? "\(label) Connected" : "Connect \(label)",
            systemImage: granted ? "checkmark.circle.fill" : "plus.circle"
        ) {
            Task {
                do { try await plan.connect(tasks: tasks) } catch { problem = error.localizedDescription }
            }
        }.disabled(granted)
    }

    private func defaultPicker(task: Bool) -> some View {
        Picker(
            task ? "Tasks" : "Events",
            selection: Binding(
                get: {
                    (task ? plan.library.taskDefault : plan.library.eventDefault) ?? ""
                },
                set: { value in
                    plan.change {
                        if task {
                            $0.taskDefault = value.isEmpty ? nil : value
                        } else {
                            $0.eventDefault = value.isEmpty ? nil : value
                        }
                    }
                })
        ) {
            Text("Automatic").tag("")
            ForEach(plan.sources.filter { $0.writable && $0.task == task }) { s in
                Text("\(s.title) · \(s.account)").tag(s.id)
            }
        }
    }
}
