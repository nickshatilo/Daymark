import EventKit
import SwiftUI
import WidgetKit

extension Planner {
    func publishWidgets() {
        guard publishes, !demo, lastRead != nil else { return }
        guard let file = WidgetData.file else {
            widgetIssue = "The shared widget container is unavailable."
            return
        }
        let window = WidgetData.window(now: .now)
        let local = library.onDeviceEntries.flatMap { $0.occurrences(in: window) }
        let colors = Dictionary(sources.map { ($0.id, $0.rgb) }, uniquingKeysWith: { first, _ in first })
        let rows = (local + widgetRemote + external.entries).filter {
            !$0.done && !$0.undated && $0.intersects(window)
        }
        var data = WidgetData()
        data.items = rows.map { WidgetItem($0, color: colors[$0.calendar] ?? 0x0088e8) }.sorted { $0.id < $1.id }
        data.sets = library.sets
        data.hidden = library.hidden
        data.focus = focusIDs
        data.combine = library.combine == true
        data.excluded = library.hiddenItems ?? []
        if library.showDeclined != true { data.excluded.formUnion(rows.filter { $0.declined == true }.map(\.id)) }
        func temp(_ n: Double) -> Int { Int((library.fahrenheit == true ? n * 1.8 + 32 : n).rounded()) }
        if library.city != nil {
            data.weather = forecast.mapValues {
                DayWeather(symbol: $0.symbol, high: temp($0.high), low: temp($0.low))
            }
        }
        guard lastPublished != data else { return }
        do {
            try JSONEncoder().encode(data).write(
                to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            lastPublished = data
            widgetIssue = nil
            WidgetCenter.shared.reloadAllTimelines()
        } catch { widgetIssue = error.localizedDescription }
    }

    func handle(_ url: URL) async {
        guard let route = DaymarkRoute(url), edit == nil else { return }
        query = ""
        switch route {
        case .today: today()
        case .day(let day):
            date = c.startOfDay(for: day)
            mode = .day
        case .event, .task:
            if lastRead == nil { await reload() }
            guard edit == nil else { return }
            today()
            create(task: route == .task)
        case .search: searchRequest += 1
        case .tasks: mode = .tasks
        case .calendars: showCalendars = true
        }
    }

    func setHidden(_ item: Entry, hidden: Bool) {
        change { lib in
            var ids = lib.hiddenItems ?? []
            if hidden { ids.insert(item.id) } else { ids.remove(item.id) }
            lib.hiddenItems = ids
        }
    }

    func syncInForeground() async {
        guard !demo else { return }
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(300)) } catch { return }
            await reload(refresh: true, forceFeeds: false)
        }
    }

}

struct ConnectionSummary: View {
    @Environment(Planner.self) private var plan
    var body: some View {
        let calendars = plan.snapshot.sources.filter { !$0.task }
        let synced = calendars.filter { $0.synchronized == true }
        VStack(alignment: .leading, spacing: 6) {
            if let read = plan.lastRead {
                Label(
                    "Read device calendars \(read.formatted(date: .omitted, time: .standard))",
                    systemImage: "arrow.triangle.2.circlepath")
                Text(
                    "\(synced.count) account calendars · \(calendars.count - synced.count) other calendars · \(plan.snapshot.sources.filter(\.task).count) reminder lists"
                )
                .font(.caption).foregroundStyle(.secondary)
                if synced.isEmpty {
                    Text("No account calendars found. Enable a provider in system settings for sync between devices.")
                        .font(.caption).foregroundStyle(.orange)
                }
            } else {
                ProgressView()
            }
            if let issue = plan.widgetIssue { Text(issue).font(.caption).foregroundStyle(.orange) }
        }
    }
}

struct ViewSettings: View {
    @Environment(Planner.self) private var plan
    private func setting(_ key: WritableKeyPath<Library, Bool?>) -> Binding<Bool> {
        Binding(
            get: { plan.library[keyPath: key] ?? false },
            set: { value in
                plan.change { $0[keyPath: key] = value }
            })
    }
    var body: some View {
        Section("Display") {
            Toggle("Combine identical events", isOn: setting(\.combine))
            Toggle("Show declined events", isOn: setting(\.showDeclined))
            Toggle("Show completed tasks", isOn: setting(\.showCompleted))
                .onChange(of: plan.library.showCompleted) { _, _ in Task { await plan.reload() } }
            Toggle("Show hidden items", isOn: setting(\.showHidden))
            if let hidden = plan.library.hiddenItems, !hidden.isEmpty {
                Button("Unhide all \(hidden.count) items") { plan.change { $0.hiddenItems = nil } }
            }
        }
    }
}

struct GoToDate: View {
    @Environment(Planner.self) private var plan
    @Environment(\.dismiss) private var dismiss
    @State var date: Date
    var body: some View {
        VStack {
            DatePicker("Go to Date", selection: $date, displayedComponents: .date).datePickerStyle(.graphical)
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Go") {
                    plan.date = plan.c.startOfDay(for: date)
                    if plan.mode == .tasks { plan.mode = .day }
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }.padding().frame(minWidth: 320)
    }
}

#if os(macOS)
    extension Planner {
        func updateDock() {
            let day = Date()
            let face = VStack(spacing: 0) {
                Text(day, format: .dateTime.month(.abbreviated)).textCase(.uppercase)
                    .font(.system(size: 21, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 104, height: 32).background(.blue)
                Text(day, format: .dateTime.day()).font(.system(size: 62, weight: .medium, design: .rounded))
                    .foregroundStyle(.black).frame(width: 104, height: 72).background(.white)
            }.clipShape(RoundedRectangle(cornerRadius: 22)).shadow(color: .black.opacity(0.25), radius: 3, y: 2)
                .frame(width: 128, height: 128)
            let renderer = ImageRenderer(content: face)
            renderer.scale = 4
            if let icon = renderer.nsImage { NSApp.applicationIconImage = icon }
        }
    }
#endif
