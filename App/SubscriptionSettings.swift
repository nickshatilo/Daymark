import SwiftUI

actor FeedReader {
    private let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    private func key(_ id: String) -> KeychainItem { KeychainItem(service: "subscriptions", account: id) }

    func subscribe(name: String, address: String) async throws -> CalendarFeed {
        let url = try CalendarFeed.address(address)
        let source = Source(
            id: "feed:" + UUID().uuidString, title: name, account: "Subscriptions",
            rgb: 0x008e87, writable: false, local: true)
        let result = try await CalendarFeed.fetch(url, source: source, previous: nil, session: session)
        try key(source.id).store(url.absoluteString)
        return result
    }
    func refresh(_ feed: CalendarFeed) async throws -> CalendarFeed {
        let url = try CalendarFeed.address(key(feed.id).read())
        return try await CalendarFeed.fetch(url, source: feed.source, previous: feed, session: session)
    }
    func remove(_ id: String) throws { try key(id).delete() }
}

extension Planner {
    func refreshSubscriptions(force: Bool) async {
        guard publishes, !demo else { return }
        for feed in library.feeds ?? [] {
            guard force || Date.now.timeIntervalSince(feed.updated) >= 3600 else { continue }
            guard readingFeeds.insert(feed.id).inserted else { continue }
            defer { readingFeeds.remove(feed.id) }
            do {
                let latest = try await feedReader.refresh(feed)
                guard let index = library.feeds?.firstIndex(where: { $0.id == feed.id }) else { continue }
                change { $0.feeds?[index] = latest }
                failedFeeds.remove(feed.id)
            } catch {
                if library.feeds?.contains(where: { $0.id == feed.id }) == true {
                    failedFeeds.insert(feed.id)
                }
            }
        }
    }
}

struct SubscriptionSettings: View {
    @Environment(Planner.self) private var plan
    @State private var name = ""
    @State private var address = ""
    @State private var busy = false
    @State private var issue: String?
    @State private var removal: CalendarFeed?

    var body: some View {
        Section {
            ForEach(plan.library.feeds ?? []) { feed in
                HStack {
                    VStack(alignment: .leading) {
                        Text(feed.source.title)
                        Text("\(feed.entries.count) events · \(feed.skipped) skipped").font(.caption)
                        Text(feed.updated, style: .relative).font(.caption).foregroundStyle(.secondary)
                        if plan.failedFeeds.contains(feed.id) {
                            Text("Refresh failed. Showing saved events.").font(.caption).foregroundStyle(.orange)
                        }
                    }
                    Spacer()
                    if plan.readingFeeds.contains(feed.id) { ProgressView().controlSize(.small) }
                    Button("Unsubscribe", systemImage: "trash", role: .destructive) { removal = feed }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            }
            TextField("Calendar name", text: $name)
            SecureField("HTTPS or webcal URL", text: $address)
            Button(busy ? "Subscribing…" : "Subscribe") {
                busy = true
                issue = nil
                let url = address
                let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
                Task {
                    defer { busy = false }
                    do {
                        let feed = try await plan.feedReader.subscribe(name: title, address: url)
                        guard plan.change({ $0.feeds = ($0.feeds ?? []) + [feed] }) else {
                            try await plan.feedReader.remove(feed.id)
                            return
                        }
                        address = ""
                        name = ""
                    } catch let error as CalendarFeed.Failure { issue = error.localizedDescription } catch {
                        issue = "Could not download or store this subscription. Check its URL and Keychain access."
                    }
                }
            }.disabled(busy || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || address.isEmpty)
            if let issue { Text(issue).foregroundStyle(.orange) }
        } header: {
            Text("Calendar subscriptions")
        } footer: {
            Text(
                "Read-only. Use a direct iCalendar link from a trusted source. Daymark stores the address in Keychain and caches supported events on this device. Refresh All checks for updates."
            )
        }
        .confirmationDialog(
            "Unsubscribe and remove saved events?",
            isPresented: Binding(
                get: { removal != nil }, set: { if !$0 { removal = nil } }), titleVisibility: .visible,
            presenting: removal
        ) { feed in
            Button("Unsubscribe", role: .destructive) {
                Task {
                    do {
                        try await plan.feedReader.remove(feed.id)
                        plan.change { lib in
                            lib.feeds?.removeAll { $0.id == feed.id }
                            lib.hidden.remove(feed.id)
                            lib.sets = lib.sets.mapValues { $0.subtracting([feed.id]) }
                        }
                    } catch { issue = "Could not remove the address from Keychain." }
                }
            }
        }
    }
}
