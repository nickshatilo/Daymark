import EventKit
import SwiftUI
import UserNotifications

enum Mode: String, CaseIterable {
    case agenda = "Agenda"
    case day = "Day"
    case week = "Week"
    case month = "Month"
    case quarter = "Quarter"
    case year = "Year"
    case tasks = "Tasks"
    var step: (Int, Calendar.Component) {
        switch self {
        case .day, .tasks: (1, .day)
        case .agenda, .week: (1, .weekOfYear)
        case .month: (1, .month)
        case .quarter: (3, .month)
        case .year: (1, .year)
        }
    }
}

struct Edit: Identifiable {
    var id = UUID()
    var item: Entry
    var original: Entry?
    var requestDeletion = false
    var localSeries: Entry?
}

struct Library: Codable {
    var feeds: [CalendarFeed]?
    var onDeviceEntries: [Entry] { items + (feeds ?? []).flatMap(\.entries) }
    var schedulingServer: URL?
    var mirrors: [MirrorRule]?
    var todoist: Bool?
    var watchWrites: Bool?
    var liveLead: Int?
    var hideLiveTitle: Bool?
    var muted: Set<String>?
    var combine: Bool?
    var showCompleted: Bool?
    var showDeclined: Bool?
    var showHidden: Bool?
    var hiddenItems: Set<String>?
    var city: WeatherCity?
    var fahrenheit: Bool?
    var items = [Entry]()
    var attachmentIDs: Set<UUID> { Set(items.flatMap { $0.files?.map(\.id) ?? [] }) }
    var extra = [Source]()
    var hidden = Set<String>()
    var sets = [String: Set<String>]()
    var templates = [Entry]()
    var eventDefault: String?
    var taskDefault: String?
}

extension Source {
    var color: Color {
        Color(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

@Observable @MainActor
final class Planner {
    static let shared = Planner(scheduleAlerts: true)
    private let scheduleAlerts: Bool
    #if os(iOS)
        let tracker = MeetingTracker()
        func updateLiveActivity() {
            guard !demo, scheduleAlerts, lastRead != nil, library.liveLead != nil || tracker.needsUpdate else {
                return
            }
            let window = WidgetData.window(now: .now)
            let items = widgetRemote + widgetLocal(in: window)
            let included = selected
            let relevant = items.filter {
                included.contains($0.calendar) && library.hiddenItems?.contains($0.id) != true
            }
            tracker.reconcile(relevant, lead: library.liveLead, hidden: library.hideLiveTitle == true)
        }
    #endif
    let publishes: Bool
    private let notifications = LocalNotifications()
    var notificationIssue: String?
    let c = Calendar.planner
    let accounts = Accounts()
    let feedReader = FeedReader()
    var readingFeeds = Set<String>()
    var failedFeeds = Set<String>()
    private let todoist = TodoistAccount()
    private var todoistRevision = 0
    private var todoistRead: Date?
    private(set) var external = Snapshot()
    var todoistIssue: String?

    private func replaceTodoist(_ next: Snapshot) {
        todoistRead = .now
        todoistIssue = nil
        guard external != next else { return }
        external = next
        rebuild(entriesChanged: true)
        publishWidgets()
    }
    func connectTodoist(_ token: String) async {
        guard !demo && !locked && library.todoist != true else { return }
        do {
            let next = try await todoist.connect(token)
            guard change({ $0.todoist = true }) else {
                try await todoist.disconnect()
                return
            }
            replaceTodoist(next)
        } catch { todoistIssue = error.localizedDescription }
    }
    func disconnectTodoist() async {
        guard !demo && !locked else { return }
        todoistRevision += 1
        refreshingTodoist = false
        do {
            try await todoist.disconnect()
            replaceTodoist(Snapshot())
            change { lib in
                lib.todoist = nil
                lib.hidden = lib.hidden.filter { !$0.hasPrefix("todoist:") }
                lib.sets = lib.sets.mapValues { $0.filter { !$0.hasPrefix("todoist:") } }
                if lib.taskDefault?.hasPrefix("todoist:") == true { lib.taskDefault = nil }
            }
        } catch { todoistIssue = error.localizedDescription }
    }
    private func refreshTodoist(force: Bool) async {
        guard !demo && library.todoist == true else { return }
        if !force {
            if refreshingTodoist { return }
            if let todoistRead, Date.now.timeIntervalSince(todoistRead) < 60 { return }
        }
        todoistRevision += 1
        let request = todoistRevision
        refreshingTodoist = true
        defer { if request == todoistRevision { refreshingTodoist = false } }
        do {
            let next = try await todoist.load()
            if request == todoistRevision && library.todoist == true { replaceTodoist(next) }
        } catch {
            if request == todoistRevision { todoistIssue = error.localizedDescription }
        }
    }
    let demo: Bool
    private let file = URL.applicationSupportDirectory.appending(path: "Daymark/library.json")
    var forecast = [Date: Forecast]()
    var weatherIssue: String?
    private var weatherRefresh = Date.distantPast
    func loadWeather(force: Bool = false) async {
        guard let city = library.city, force || Date.now.timeIntervalSince(weatherRefresh) > 3600 else { return }
        weatherRefresh = .now
        do {
            let next = try await Forecast.load(city)
            if city == library.city {
                forecast = next
                publishWidgets()
                weatherIssue = nil
            }
        } catch { weatherIssue = error.localizedDescription }
    }
    private var locked = false
    @ObservationIgnored private var readWorker: Task<Void, Never>?
    @ObservationIgnored private var pendingRead = false
    @ObservationIgnored private var pendingRefresh = false
    @ObservationIgnored private var remoteWorker: Task<Void, Never>?
    @ObservationIgnored private var remoteForce = false
    @ObservationIgnored private var refreshingTodoist = false
    private(set) var revision = 0
    private var projection: YearIndex?
    @ObservationIgnored private var nearby = [DateInterval: YearIndex]()
    @ObservationIgnored private var yearRead: (window: DateInterval, work: Task<YearIndex?, Never>)?
    @ObservationIgnored private var prefetch: Task<Void, Never>?
    @ObservationIgnored private var invalidation = 0
    var indexedDays: [Date] { projection?.days ?? [] }
    @ObservationIgnored private var widgetCache: (window: DateInterval, entries: [Entry])?
    var lastRead: Date?
    var widgetIssue: String?
    @ObservationIgnored var widgetRemote = [Entry]()
    @ObservationIgnored var lastPublished: WidgetData?
    var searchRequest = 0
    var showDate = false
    var showOpenings = false
    var showPrint = false
    var printRange: DateInterval {
        let unit: Calendar.Component =
            switch mode {
            case .day: .day
            case .month: .month
            case .year: .year
            case .quarter: .quarter
            default: .weekOfYear
            }
        return c.dateInterval(of: unit, for: date) ?? DateInterval(start: date, end: c.add(1, to: date))
    }
    var showTasks = false
    private(set) var loading = false
    private(set) var refreshing = false
    func reloadIfNeeded() async {
        guard !loading, lastRead.map({ Date.now.timeIntervalSince($0) > 10 }) ?? true else { return }
        await reload()
    }
    @ObservationIgnored private var updatePending: Task<Void, Never>?
    func storeChanged() {
        invalidateYears()
        updatePending?.cancel()
        updatePending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            self?.updatePending = nil
            await self?.reload()
        }
    }
    private(set) var library = Library()
    var snapshot: Snapshot { projection?.remote ?? Snapshot() }
    var index: [Date: [Entry]] { projection?.index ?? [:] }
    var visible: [Entry] { projection?.visible ?? [] }
    var date = Calendar.planner.startOfDay(for: .now) {
        didSet {
            guard c.component(.year, from: date) != c.component(.year, from: oldValue) else { return }
            if !restoreYear(), publishes { Task { await loadDisplayedYear() } }
        }
    }
    var mode: Mode = .week {
        didSet { if oldValue != mode { warmYears() } }
    }
    var sidebar = false
    var tasksOnly = false
    var query = ""
    var edit: Edit?
    var showCalendars = false
    @ObservationIgnored private var drag: (token: String, entry: Entry)?
    func beginDrag(_ entry: Entry) -> NSItemProvider {
        NSItemProvider(object: dragToken(entry) as NSString)
    }
    func dragToken(_ entry: Entry) -> String {
        let token = UUID().uuidString
        drag = (token, entry)
        return token
    }
    func drop(_ tokens: [String], on day: Date, quarter: Int? = nil) -> Bool {
        guard let drag, tokens.contains(drag.token), source(drag.entry).writable else { return false }
        self.drag = nil
        let original = drag.entry
        var copy = original
        if copy.undated {
            copy.undated = false
            copy.allDay = true
        }
        if let quarter {
            copy.allDay = false
            copy.start = c.at(quarter / 4, quarter % 4 * 15, on: day)
        } else {
            copy.start =
                copy.allDay
                ? day
                : c.at(c.component(.hour, from: original.start), c.component(.minute, from: original.start), on: day)
        }
        if copy.allDay {
            let days = c.dateComponents([.day], from: original.start, to: original.end).day ?? 1
            copy.end = c.add(max(1, days), to: copy.start)
        } else {
            copy.end = copy.start.addingTimeInterval(
                original.allDay ? 3600 : original.end.timeIntervalSince(original.start))
        }
        open(original)
        edit?.item = copy
        return true
    }
    var problem: String?
    private(set) var sources = [Source]()
    private(set) var sourcesByID = [String: Source]()
    private(set) var focusName: String?
    var focusIDs: Set<String>? { focusName.map { library.sets[$0] ?? [] } }
    func setFocus(_ name: String?) {
        guard name != focusName else { return }
        focusName = name
        rebuild()
        publishWidgets()
    }
    var selectionName: String {
        if let focusName { return "Focus · " + focusName }
        if library.hidden.isEmpty { return "All Calendars" }
        return library.sets.keys.sorted().first { library.sets[$0] == selected } ?? "Custom"
    }
    var manualSelection: Set<String> { Set(sources.map(\.id)).subtracting(library.hidden) }
    var selected: Set<String> { focusIDs ?? manualSelection }
    var range: DateInterval { window(for: date) }
    private func window(for date: Date) -> DateInterval {
        let start = c.start(.year, date)
        return DateInterval(start: c.add(-93, to: start), end: c.add(93, to: c.add(1, .year, to: start)))
    }

    init(scheduleAlerts: Bool = false, publishes: Bool = true, demo: Bool = CommandLine.arguments.contains("--demo"))
    {
        self.demo = demo
        self.publishes = publishes
        self.scheduleAlerts = scheduleAlerts
        #if os(iOS)
            mode = .agenda
        #endif
        if demo {
            library.items = Samples.events(on: date)
        } else if FileManager.default.fileExists(atPath: file.path) {
            do { library = try JSONDecoder().decode(Library.self, from: Data(contentsOf: file)) } catch {
                locked = true
                problem =
                    "Couldn't read the local library. Writes are disabled to protect your data. \(error.localizedDescription)"
            }
        }
        notifications.onError = { [weak self] message in self?.notificationIssue = message }
        rebuild()
    }

    // A save or EventKit change during a fetch needs a fresh read. Collapse the
    // burst into one trailing pass, and let every caller await that pass.
    func reload(refresh: Bool = false, forceFeeds: Bool = true) async {
        invalidateYears()
        updatePending?.cancel()
        updatePending = nil
        pendingRead = true
        pendingRefresh = pendingRefresh || refresh
        if readWorker == nil {
            loading = true
            readWorker = Task {
                defer {
                    readWorker = nil
                    loading = false
                }
                while pendingRead {
                    pendingRead = false
                    let force = pendingRefresh
                    pendingRefresh = false
                    await readCalendars(refresh: force)
                }
            }
        }
        await readWorker?.value
        // Network requests must never hold up a calendar write or its readback.
        guard refresh else {
            if remoteWorker == nil {
                await refreshTodoist(force: false)
                if publishes { await loadWeather() }
            }
            return
        }
        if remoteWorker == nil {
            refreshing = true
            remoteForce = forceFeeds
            remoteWorker = Task {
                defer {
                    remoteWorker = nil
                    refreshing = false
                }
                await refreshSubscriptions(force: remoteForce)
                await refreshTodoist(force: true)
                if publishes { await loadWeather(force: true) }
            }
        } else if forceFeeds && !remoteForce {
            await remoteWorker?.value
            await refreshSubscriptions(force: true)
            return
        }
        await remoteWorker?.value
    }

    private func readCalendars(refresh: Bool) async {
        let requested = range
        let completed = library.showCompleted == true
        let next = demo ? Snapshot() : await accounts.load(requested, refresh: refresh, completed: completed)
        guard !pendingRead else { return }
        let window = WidgetData.window(now: .now)
        let widgetItems: [Entry]
        if demo || (window.start >= requested.start && window.end <= requested.end) {
            widgetItems = next.entries.filter { $0.intersects(window) }
        } else {
            // The first pass already fetched reminders without a date predicate.
            let events = await accounts.load(window, refresh: false, includeReminders: false)
            widgetItems = events.entries + next.entries.filter { $0.task && !$0.done && $0.intersects(window) }
        }
        guard !pendingRead, requested == range, completed == (library.showCompleted == true) else {
            pendingRead = true
            return
        }
        let reindex = projection?.window != requested || next != snapshot
        let republish =
            next.sources != snapshot.sources || lastRead == nil || widgetItems != widgetRemote
            || widgetCache?.window != window
        if reindex {
            let generation = invalidation
            let result = await YearIndex.prepare(
                requested, library: library, remote: next, external: external,
                focus: focusIDs, calendar: c, previous: projection)
            guard !pendingRead, generation == invalidation, requested == range else {
                pendingRead = true
                return
            }
            install(result)
        }
        if let projection { nearby[requested] = projection }
        if republish { widgetRemote = widgetItems }
        lastRead = .now
        #if os(iOS)
            if republish { updateLiveActivity() }
        #endif
        if !demo && !locked && scheduleAlerts { notifications.reconcile(library) }
        warmYears()
        if republish || widgetIssue != nil { publishWidgets() }
    }

    func connect(tasks: Bool) async throws {
        try await accounts.authorize(tasks: tasks)
        await reload()
    }

    func widgetLocal(in window: DateInterval) -> [Entry] {
        if let widgetCache, widgetCache.window == window { return widgetCache.entries }
        let entries: [Entry]
        if let projection, projection.window.start <= window.start, window.end <= projection.window.end {
            entries = projection.local.filter { $0.intersects(window) }
        } else {
            entries = library.onDeviceEntries.flatMap { $0.occurrences(in: window, using: c) }
        }
        widgetCache = (window, entries)
        return entries
    }

    private func invalidateYears() {
        invalidation &+= 1
        nearby.removeAll()
        yearRead?.work.cancel()
        yearRead = nil
        prefetch?.cancel()
        prefetch = nil
    }

    private func install(_ next: YearIndex) {
        if sources != next.sources {
            sources = next.sources
            sourcesByID = Dictionary(sources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
        projection = next
        revision += 1
        // At most the current year and its immediate neighbors survive navigation.
        let previous = window(for: c.add(-1, .year, to: date))
        let following = window(for: c.add(1, .year, to: date))
        nearby[next.window] = next
        nearby = nearby.filter { $0.key == next.window || $0.key == previous || $0.key == following }
    }

    private func restoreYear() -> Bool {
        guard !loading, let cached = nearby[range] else { return false }
        if cached.window != projection?.window { install(cached) }
        warmYears()
        return true
    }

    func loadDisplayedYear() async {
        let requested = range
        guard projection?.window != requested, !restoreYear() else { return }
        // A pending store notification takes precedence over reusing any data.
        guard lastRead != nil, updatePending == nil, !loading else {
            await reload()
            return
        }
        prefetch?.cancel()
        let next = await readYear(requested)
        guard range == requested, projection?.window != requested else { return }
        guard let next else {
            await reload()
            return
        }
        install(next)
        warmYears()
    }

    // Navigation and speculative reads share one job. Calendar changes cancel it.
    // The full sync path owns reminders (which have no date predicate) and widgets.
    private func readYear(_ window: DateInterval) async -> YearIndex? {
        let work: Task<YearIndex?, Never>
        if let pending = yearRead, pending.window == window {
            work = pending.work
        } else {
            yearRead?.work.cancel()
            let focus = focusIDs
            work = Task.detached(priority: .utility) { [accounts, demo, snapshot, library, external, c] in
                guard !Task.isCancelled else { return nil }
                var remote = demo ? Snapshot() : await accounts.load(window, refresh: false, includeReminders: false)
                guard !Task.isCancelled, remote.sources == snapshot.sources else { return nil }
                remote.entries += snapshot.entries.filter(\.task)
                return await YearIndex.prepare(
                    window, library: library, remote: remote,
                    external: external, focus: focus, calendar: c, previous: nil)
            }
            yearRead = (window, work)
        }
        let generation = invalidation
        let result = await work.value
        if yearRead?.work == work { yearRead = nil }
        guard !work.isCancelled, generation == invalidation else { return nil }
        return result
    }

    private func warmYears() {
        prefetch?.cancel()
        guard publishes, mode == .year, lastRead != nil, updatePending == nil, projection?.window == range else {
            return
        }
        let windows = [1, -1].map { window(for: c.add($0, .year, to: date)) }.filter { nearby[$0] == nil }
        guard !windows.isEmpty else { return }
        prefetch = Task(priority: .utility) { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            guard let self else { return }
            for window in windows {
                guard !Task.isCancelled, !loading, projection?.window == range else { return }
                guard let result = await readYear(window), !Task.isCancelled else { return }
                nearby[window] = result
            }
        }
    }

    private func rebuild(entriesChanged: Bool = false) {
        invalidateYears()
        let next = YearIndex(
            window: demo ? range : projection?.window ?? range, library: library, remote: snapshot,
            external: external, focus: focusIDs, calendar: c, previous: entriesChanged ? nil : projection,
            reuseOrder: !entriesChanged)
        install(next)
        warmYears()
        #if os(iOS)
            updateLiveActivity()
        #endif
        if !demo && !locked && scheduleAlerts { notifications.reconcile(library) }
    }

    func busy(from start: Date, until end: Date) -> [Entry] {
        guard let projection else { return [] }
        let entries = projection.visible
        let latestEnds = projection.latestEnds
        var lower = 0
        var upper = latestEnds.count
        while lower < upper {
            let mid = (lower + upper) / 2
            if latestEnds[mid] <= start { lower = mid + 1 } else { upper = mid }
        }
        let limit = end.addingTimeInterval(projection.longestTravel)
        return entries[lower...].prefix { $0.start < limit }.filter {
            !$0.task && $0.free != true && $0.declined != true && $0.departure < end && $0.end > start
        }
    }

    func source(_ item: Entry) -> Source {
        sourcesByID[item.calendar]
            ?? Source(id: "", title: "Unavailable", account: "", rgb: 0x888888, writable: false)
    }
    func items(_ day: Date) -> [Entry] { index[day] ?? index[c.startOfDay(for: day)] ?? [] }
    func step(_ delta: Int, mode: Mode? = nil, compact: Bool = false) {
        if compact && (mode ?? self.mode) == .week {
            date = c.add(delta * 5, to: date)
            return
        }
        let (n, unit) = (mode ?? self.mode).step
        date = c.add(delta * n, unit, to: date)
    }
    func today() { date = c.startOfDay(for: .now) }
    func destination(task: Bool) -> String {
        let preferred =
            task ? library.taskDefault ?? snapshot.taskDefault : library.eventDefault ?? snapshot.eventDefault
        let included = selected
        let writable = sources.filter {
            $0.task == task && $0.writable && included.contains($0.id)
                && (!$0.id.hasPrefix("todoist:") || $0.id == preferred)
        }
        return writable.first { $0.id == preferred }?.id
            ?? writable.first { $0.synchronized == true }?.id
            ?? writable.first { !$0.local }?.id ?? writable.first?.id ?? (task ? "tasks" : "personal")
    }
    func create(_ start: Date? = nil, task: Bool = false, template: Entry? = nil) {
        let next = c.add(1, .hour, to: c.start(.hour, .now))
        let time = start ?? (c.isDateInToday(date) ? next : c.at(9, on: date))
        var item = Entry(calendar: destination(task: task), start: time, end: c.add(1, .hour, to: time), task: task)
        if let template {
            item = template
            item.key = UUID().uuidString
            item.start =
                template.allDay
                ? date
                : c.at(c.component(.hour, from: template.start), c.component(.minute, from: template.start), on: date)
            item.end = item.start.addingTimeInterval(template.end.timeIntervalSince(template.start))
            if let limit = template.repeatUntil {
                item.repeatUntil = c.add(
                    c.dateComponents([.day], from: c.startOfDay(for: template.start), to: date).day ?? 0, to: limit)
            }
            if !source(item).writable { item.calendar = destination(task: item.task) }
        }
        edit = Edit(item: item)
    }
    func open(_ item: Entry) {
        let parent = !item.remote && item.frequency != .none ? library.items.first { $0.key == item.key } : nil
        edit = Edit(item: item, original: item, localSeries: parent)
    }

    @discardableResult
    func change(_ update: (inout Library) -> Void) -> Bool {
        guard !locked else {
            problem = "Local storage unavailable."
            return false
        }
        var next = library
        update(&next)
        do {
            if !demo {
                try FileManager.default.createDirectory(
                    at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(next).write(to: file, options: .atomic)
            }
            let old = library
            let inputsChanged = !(old.feeds ?? []).elementsEqual(next.feeds ?? []) {
                $0.source == $1.source && $0.entries == $1.entries
            }
            let content = old.items != next.items || inputsChanged
            let sets = old.sets != next.sets
            let reindex =
                content || old.extra != next.extra || old.hidden != next.hidden
                || old.hiddenItems != next.hiddenItems || old.combine != next.combine
                || old.showCompleted != next.showCompleted || old.showDeclined != next.showDeclined
                || old.showHidden != next.showHidden || (sets && focusName != nil)
            library = next
            if content {
                widgetCache = nil
            }
            if reindex {
                rebuild(entriesChanged: content)
            } else {
                if old.muted != next.muted && !demo && scheduleAlerts { notifications.reconcile(next) }
                #if os(iOS)
                    if old.liveLead != next.liveLead || old.hideLiveTitle != next.hideLiveTitle {
                        updateLiveActivity()
                    }
                #endif
            }
            if reindex || sets || old.city != next.city || old.fahrenheit != next.fahrenheit { publishWidgets() }
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }

    func save(
        _ item: Entry, replacing original: Entry?, delete: Bool = false, future: Bool = false,
        localSeries: Entry? = nil
    ) async throws {
        let target = source(item)
        guard target.local || item.files?.isEmpty != false else { throw CalendarFailure.unavailable }
        guard target.writable, target.task == item.task, original == nil || original?.remote == !target.local else {
            throw CalendarFailure.unavailable
        }
        guard original == nil || original?.isTodoist == item.isTodoist else { throw CalendarFailure.unavailable }
        if item.isTodoist {
            guard library.todoist == true, !demo else { throw CalendarFailure.unavailable }
            try await todoist.save(item, original: original, delete: delete)
            await refreshTodoist(force: true)
            if let todoistIssue { problem = "Saved, but refreshing Todoist failed. " + todoistIssue }
        } else if target.local {
            if !demo && !delete && item.alertMinutes != nil && original?.alertMinutes != item.alertMinutes {
                guard try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                else { throw AlertError.denied }
            }
            if let saved = localSeries ?? original, !library.items.contains(saved) { throw CalendarFailure.changed }
            let replacements: [Entry]
            if let localSeries, let original {
                guard
                    let changed = localSeries.replacingOccurrence(
                        original, with: delete ? nil : item, deleteFuture: future)
                else { throw CalendarFailure.changed }
                replacements = changed
            } else {
                replacements = delete ? [] : [item]
            }
            guard
                change({ lib in
                    lib.items.removeAll { $0.key == item.key }
                    lib.items.append(contentsOf: replacements)
                    if !delete {
                        if focusName == nil { lib.hidden.remove(item.calendar) }
                    }
                })
            else { throw CalendarFailure.unavailable }
            if !demo, let removed = original?.files, !removed.isEmpty {
                let saved = library.attachmentIDs
                for file in removed where !saved.contains(file.id) { file.removeCopy() }
            }
        } else {
            if delete, let original {
                try await accounts.delete(original, future: future)
            } else {
                try await accounts.save(item, replacing: original, future: future)
                if focusName == nil && library.hidden.contains(item.calendar) {
                    change { $0.hidden.remove(item.calendar) }
                }
            }
            await reload()
        }
        if !delete && !item.undated { date = c.startOfDay(for: item.start) }
    }

    func complete(_ item: Entry) {
        Task {
            var copy = item
            copy.done.toggle()
            let parent = !item.remote && item.frequency != .none ? library.items.first { $0.key == item.key } : nil
            do { try await save(copy, replacing: item, localSeries: parent) } catch {
                problem = error.localizedDescription
            }
        }
    }
}
