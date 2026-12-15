import EventKit
import SwiftUI
import WidgetKit

@main
struct DaymarkWatch: App {
    init() { WatchLink.shared.start() }
    var body: some Scene {
        WindowGroup { WatchSchedule() }
    }
}

struct WatchSchedule: View {
    enum Page: String, CaseIterable {
        case next = "Up Next"
        case agenda = "Schedule"
        case tasks = "Tasks"
    }
    @Environment(\.scenePhase) private var phase
    @State private var page = Page.next
    @State private var accounts = Accounts()
    @State private var snapshot = Snapshot()
    @State private var message: String?
    @State private var refreshing = false
    @State private var loaded = false
    @State private var draft = false
    @State private var sending = false
    @State private var access = false
    @State private var options = false
    private let c = Calendar.planner

    var body: some View {
        NavigationStack {
            List {
                if !loaded {
                    ProgressView()
                } else if snapshot.sources.isEmpty {
                    Text("Connect Calendars or Reminders to see your schedule.")
                    Button("Connect") { access = true }
                } else {
                    schedule
                }
            }
            .navigationTitle(page.rawValue)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Add", systemImage: "plus") { draft = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Options", systemImage: "ellipsis") { options = true }
                }
            }
            .confirmationDialog("Schedule", isPresented: $options) {
                ForEach(Page.allCases, id: \.self) { choice in
                    Button(choice.rawValue) { page = choice }
                }
                Button("Refresh") { Task { await load() } }
                Button("Access") { access = true }
            }
            .sheet(isPresented: $draft, onDismiss: { Task { await load() } }) { WatchDraft() }
            .sheet(isPresented: $access) {
                List {
                    ForEach([false, true], id: \.self) { tasks in
                        let allowed = EKEventStore.authorizationStatus(for: tasks ? .reminder : .event) == .fullAccess
                        Button {
                            Task {
                                do {
                                    try await accounts.authorize(tasks: tasks)
                                    await load()
                                    access = false
                                } catch { message = error.localizedDescription }
                            }
                        } label: {
                            Label(tasks ? "Reminders" : "Calendars", systemImage: allowed ? "checkmark" : "plus")
                        }.disabled(allowed)
                    }
                    Text("Uses the calendars and lists available on this watch. Edit on iPhone or Mac.")
                    if let message { Text(message).foregroundStyle(.orange) }
                }.navigationTitle("Access")
            }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                await load()
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in
            if phase == .active { Task { await load() } }
        }
    }

    @ViewBuilder private var schedule: some View {
        let now = Date()
        let upcoming = snapshot.entries.filter {
            !$0.undated && ($0.allDay && $0.task ? c.add(1, to: $0.start) : $0.end) > now
                && $0.start < c.add(7, to: c.startOfDay(for: now)) && $0.declined != true
        }
        switch page {
        case .next:
            if let next = upcoming.first(where: { !$0.allDay }) ?? upcoming.first {
                Section(next.start.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))) {
                    row(next)
                    if !next.allDay {
                        ProgressView(
                            timerInterval: next.start...max(next.end, next.start.addingTimeInterval(1)),
                            countsDown: false
                        ).tint(color(next))
                    }
                }
            } else {
                Text("Nothing coming up")
            }
        case .agenda:
            let groups = Dictionary(grouping: upcoming) { c.startOfDay(for: $0.start) }
            if groups.isEmpty { Text("No events this week") }
            ForEach(groups.keys.sorted(), id: \.self) { day in
                Section(day.formatted(.dateTime.weekday().month().day())) {
                    ForEach(groups[day] ?? []) { item in row(item) }
                }
            }
        case .tasks:
            let tasks = snapshot.entries.filter { $0.task && !$0.done }
            if tasks.isEmpty { Text("No open tasks") }
            ForEach(tasks) { item in row(item) }
        }
    }

    private func color(_ item: Entry) -> Color {
        let rgb = snapshot.sources.first { $0.id == item.calendar }?.rgb ?? 0x0088e8
        return Color(
            red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }

    private func row(_ item: Entry) -> some View {
        NavigationLink {
            List {
                Text(item.title).font(.headline)
                if !item.undated {
                    Text(item.start.formatted(date: .abbreviated, time: item.allDay ? .omitted : .shortened))
                    if !item.task && !item.allDay { Text(item.end, style: .time) }
                }
                if !item.location.isEmpty { Label(item.location, systemImage: "mappin") }
                if !item.notes.isEmpty { Text(item.notes) }
                if let source = snapshot.sources.first(where: { $0.id == item.calendar }) {
                    Text(source.title).foregroundStyle(color(item))
                    if item.task, let external = item.reminderExternalID {
                        Button(sending ? "Saving…" : "Complete") {
                            sending = true
                            Task {
                                let result = await WatchLink.shared.send(
                                    .complete(
                                        identifier: external, list: source.title,
                                        title: item.title, start: item.start))
                                message = result ?? "Completed on iPhone"
                                sending = false
                                await load()
                            }
                        }.disabled(sending)
                        if let message { Text(message).font(.caption) }
                    }
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                if !item.undated {
                    Text(
                        item.allDay && page != .tasks
                            ? "All day"
                            : item.start.formatted(
                                date: page == .tasks ? .abbreviated : .omitted,
                                time: item.allDay ? .omitted : .shortened)
                    )
                    .font(.caption).foregroundStyle(color(item))
                }
                Label(item.title, systemImage: item.task ? "circle" : "calendar").lineLimit(3)
            }
        }
    }

    private func load() async {
        guard !refreshing else { return }
        refreshing = true
        let now = c.startOfDay(for: .now)
        var fresh = await accounts.load(DateInterval(start: now, end: c.add(7, to: now)), refresh: false)
        fresh.entries.sort { $0.start < $1.start }
        if snapshot.entries != fresh.entries || snapshot.sources != fresh.sources {
            WidgetCenter.shared.reloadAllTimelines()
        }
        snapshot = fresh
        loaded = true
        refreshing = false
    }
}
