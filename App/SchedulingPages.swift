import SwiftUI

actor PageService {
    private let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    private func key(_ origin: URL) -> KeychainItem {
        KeychainItem(service: "schedule", account: origin.absoluteString)
    }
    private func send(
        _ origin: URL, id: String? = nil, method: String = "GET", data: Data? = nil,
        credential: String? = nil
    ) async throws -> Data {
        var url = origin.appending(path: "owner")
        if let id {
            guard id.count == 40, id.allSatisfy(\.isHexDigit) else { throw SchedulingError.unavailable }
            url.append(path: id)
        }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = method
        request.httpBody = data
        let token = try credential ?? key(origin).read()
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (body, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200...299: return body
        case 401, 403: throw SchedulingError.denied
        case 409: throw SchedulingError.conflict
        default: throw SchedulingError.unavailable
        }
    }

    func connect(_ origin: URL, token: String) async throws -> [SchedulingPage] {
        let data = try await send(origin, credential: token)
        let pages = try JSONDecoder().decode([SchedulingPage].self, from: data)
        try key(origin).store(token)
        return pages
    }
    func disconnect(_ origin: URL) throws { try key(origin).delete() }

    func pages(_ origin: URL) async throws -> [SchedulingPage] {
        try JSONDecoder().decode([SchedulingPage].self, from: await send(origin))
    }
    func publish(_ origin: URL, title: String, kind: String, slots: [ProposedSlot]) async throws {
        struct Offer: Encodable {
            let title: String
            let kind: String
            let slots: [ProposedSlot]
        }
        let body = try JSONEncoder().encode(Offer(title: title, kind: kind, slots: slots))
        _ = try await send(origin, method: "POST", data: body)
    }
    func close(_ origin: URL, page: SchedulingPage, slot: ProposedSlot?) async throws {
        let body = try slot.map { try JSONEncoder().encode(["choices": [$0.start]]) }
        _ = try await send(origin, id: page.id, method: slot == nil ? "DELETE" : "POST", data: body)
    }
}

struct SchedulingPages: View {
    @Environment(Planner.self) private var plan
    let windows: Set<DateInterval>
    let minutes: Int
    let makeDraft: (String, ProposedSlot) -> Void
    @State private var service = PageService()
    @State private var host = ""
    @State private var token = ""
    @State private var title = ""
    @State private var kind = "booking"
    @State private var selected = Set<ProposedSlot>()
    @State private var pages = [SchedulingPage]()
    @State private var issue: String?
    @State private var busy = false
    @State private var removal: SchedulingPage?

    private var slots: [ProposedSlot] { ProposedSlot.choices(windows, minutes: minutes) }
    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        issue = nil
        Task {
            defer { busy = false }
            do { try await action() } catch { issue = error.localizedDescription }
        }
    }
    private func conflict(_ slot: ProposedSlot) -> Bool {
        !plan.range.contains(slot.date) || plan.loading || slot.date <= Date.now
            || plan.visible.contains {
                !$0.task && $0.free != true && $0.declined != true && $0.departure < slot.finish && $0.end > slot.date
            }
    }
    var body: some View {
        Form {
            if let issue { Text(issue).foregroundStyle(.red) }
            if busy { ProgressView() }
            if let origin = plan.library.schedulingServer {
                Section {
                    Text(origin.absoluteString).font(.caption)
                    Button("Refresh responses") { perform { pages = try await service.pages(origin) } }
                    Button("Disconnect", role: .destructive) {
                        perform {
                            try await service.disconnect(origin)
                            plan.change { $0.schedulingServer = nil }
                            pages = []
                        }
                    }
                } footer: {
                    Text("Disconnecting leaves published links online. Delete pages separately to revoke them.")
                }
                if !pages.isEmpty {
                    Section("Published links") {
                        ForEach(pages) { page in published(page, origin: origin) }
                    }
                }
                Section {
                    if slots.isEmpty {
                        Text("Go back and select open windows to offer times.")
                    } else {
                        composer(origin)
                    }
                } header: {
                    Text("New link")
                } footer: {
                    Text(
                        "Publishing sends the title and selected times to your server. Anyone with the link can see the proposal and respond. Times are a snapshot. Later calendar edits do not change them."
                    )
                }
            } else {
                Section {
                    TextField("https://schedule.example.org", text: $host)
                    SecureField("Owner key", text: $token)
                    Button("Connect") {
                        perform {
                            let origin = try SchedulingError.origin(host)
                            pages = try await service.connect(origin, token: token)
                            token = ""
                            if !plan.change({ $0.schedulingServer = origin }) { try await service.disconnect(origin) }
                        }
                    }.disabled(token.count < 32 || host.isEmpty)
                } header: {
                    Text("Self-hosted scheduling")
                } footer: {
                    Text(
                        "Connect only to your own Daymark server. The owner key goes to that server and is kept in Keychain. No times are published until you choose Publish."
                    )
                }
            }
        }.formStyle(.grouped).navigationTitle("Booking & Polls").disabled(busy)
            .onAppear {
                if let origin = plan.library.schedulingServer { perform { pages = try await service.pages(origin) } }
            }
            .confirmationDialog(
                "Delete this page and its responses?",
                isPresented: Binding(
                    get: { removal != nil },
                    set: { if !$0 { removal = nil } }), titleVisibility: .visible, presenting: removal
            ) { page in
                Button("Delete Link", role: .destructive) {
                    guard let origin = plan.library.schedulingServer else { return }
                    perform {
                        try await service.close(origin, page: page, slot: nil)
                        pages.removeAll { $0.id == page.id }
                    }
                }
            }
    }

    @ViewBuilder private func composer(_ origin: URL) -> some View {
        TextField("Public meeting title", text: $title)
        Picker("Type", selection: $kind) {
            Text("First booking").tag("booking")
            Text("Poll").tag("poll")
        }
        let groups = Dictionary(grouping: slots) { plan.c.startOfDay(for: $0.date) }
        ForEach(groups.keys.sorted(), id: \.self) { day in
            DisclosureGroup(day.formatted(date: .abbreviated, time: .omitted)) {
                ForEach(groups[day] ?? []) { slot in
                    Toggle(
                        slot.date.formatted(date: .omitted, time: .shortened),
                        isOn: Binding(
                            get: { selected.contains(slot) },
                            set: { on in if on { selected.insert(slot) } else { selected.remove(slot) } })
                    )
                    .disabled(!selected.contains(slot) && (selected.count >= 96 || conflict(slot)))
                }
            }
        }
        Button("Publish \(selected.count) times") {
            perform {
                guard !selected.contains(where: conflict) else { throw SchedulingError.conflict }
                try await service.publish(origin, title: title, kind: kind, slots: Array(selected))
                selected.removeAll()
                title = ""
                pages = try await service.pages(origin)
            }
        }.disabled(
            selected.isEmpty || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || title.count > 120)
    }

    @ViewBuilder private func published(_ page: SchedulingPage, origin: URL) -> some View {
        DisclosureGroup(page.title + " · " + String(page.replies.count)) {
            ShareLink(item: origin.appending(path: "s").appending(path: page.id)) {
                Label("Share link", systemImage: "square.and.arrow.up")
            }
            ForEach(page.slots) { slot in
                if page.selected == nil || page.selected == slot.start {
                    let names = page.votes(for: slot)
                    VStack(alignment: .leading) {
                        Text(slot.date.formatted(date: .abbreviated, time: .shortened))
                        if !names.isEmpty { Text(names.joined(separator: ", ")).font(.caption) }
                        if page.selected == slot.start {
                            if conflict(slot) { Text("Review time or calendar conflicts").foregroundStyle(.orange) }
                            Button("Draft confirmed event") { makeDraft(page.title, slot) }
                        } else if page.kind == "poll" {
                            Button("Confirm this time") {
                                perform {
                                    try await service.close(origin, page: page, slot: slot)
                                    pages = try await service.pages(origin)
                                }
                            }.disabled(conflict(slot))
                        }
                    }
                }
            }
            Button("Delete link", role: .destructive) { removal = page }
        }
    }
}
