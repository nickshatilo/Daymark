import AppIntents
import Foundation

struct CalendarSetNames: DynamicOptionsProvider {
    @MainActor func results() async throws -> [String] {
        Planner.shared.library.sets.keys.sorted()
    }
}

struct CalendarFocus: SetFocusFilterIntent {
    static var title: LocalizedStringResource { "Filter Daymark Calendars" }
    static var description: IntentDescription { "Show a saved calendar set while this Focus is active." }
    @Parameter(title: "Calendar Set", optionsProvider: CalendarSetNames()) var name: String?
    var displayRepresentation: DisplayRepresentation {
        if let name { return DisplayRepresentation(title: "Show \(name)") }
        return DisplayRepresentation(title: "Use current calendars")
    }
    @MainActor func perform() async throws -> some IntentResult {
        let plan = Planner.shared
        plan.setFocus(name)
        if plan.lastRead == nil { await plan.reload() }
        return .result()
    }
}

extension Planner {
    func refreshFocus() async {
        guard !demo else { return }
        do { setFocus(try await CalendarFocus.current.name) } catch SetFocusFilterIntentError.notFound {
            setFocus(nil)
        } catch { return }
    }
}

enum ShortcutView: String, AppEnum {
    case agenda, day, week, month, quarter, year, tasks
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Calendar View" }
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] {
        [
            .agenda: "Agenda", .day: "Day", .week: "Week", .month: "Month", .quarter: "Quarter", .year: "Year",
            .tasks: "Tasks",
        ]
    }
}

struct OpenSchedule: AppIntent {
    static var title: LocalizedStringResource { "Show Schedule" }
    static var openAppWhenRun: Bool { true }
    @Parameter(title: "Date") var date: Date?
    @Parameter(title: "View", default: .day) var view: ShortcutView

    @MainActor func perform() async throws -> some IntentResult {
        let plan = Planner.shared
        plan.query = ""
        plan.date = plan.c.startOfDay(for: date ?? .now)
        plan.mode = Mode(rawValue: view.rawValue.capitalized) ?? .day
        return .result()
    }
}

struct ChangeCalendarSet: AppIntent {
    static var title: LocalizedStringResource { "Change Calendar Set" }
    static var openAppWhenRun: Bool { true }
    @Parameter(title: "Calendar Set", optionsProvider: CalendarSetNames()) var name: String?
    @MainActor func perform() async throws -> some IntentResult {
        let plan = Planner.shared
        if plan.lastRead == nil { await plan.reload() }
        if let name {
            guard plan.library.sets[name] != nil else { throw ShortcutFailure.missing }
            plan.applySet(name)
        } else {
            plan.change { $0.hidden.removeAll() }
        }
        return .result()
    }
}

enum ShortcutFailure: LocalizedError {
    case missing, editing
    var errorDescription: String? {
        switch self {
        case .missing: "This calendar set no longer exists."
        case .editing: "Finish your current draft in Daymark and try again."
        }
    }
}

struct DraftFromText: AppIntent {
    static var title: LocalizedStringResource { "Create Draft from Text" }
    static var openAppWhenRun: Bool { true }
    @Parameter(title: "Quick Entry") var text: String
    @MainActor func perform() async throws -> some IntentResult {
        let plan = Planner.shared
        if plan.lastRead == nil { await plan.reload() }
        guard plan.edit == nil else { throw ShortcutFailure.editing }
        plan.today()
        plan.create()
        if let seed = plan.edit?.item {
            plan.edit?.item = QuickAdd.draft(
                text, seed: seed, sources: plan.sources, defaultTask: plan.destination(task: true))
        }
        return .result()
    }
}

struct SearchSchedule: AppIntent {
    static var title: LocalizedStringResource { "Search Daymark" }
    static var openAppWhenRun: Bool { true }
    @Parameter(title: "Search") var text: String
    @MainActor func perform() async throws -> some IntentResult {
        Planner.shared.query = text
        Planner.shared.searchRequest += 1
        return .result()
    }
}

struct ListCalendarSets: AppIntent {
    static var title: LocalizedStringResource { "Find Calendar Sets" }
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<[String]> {
        .result(value: Planner.shared.library.sets.keys.sorted())
    }
}

enum ScheduleQuery: String, AppEnum {
    case day, overdue, next, tasks, calendars
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Schedule Query" }
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] {
        [
            .day: "Day's Schedule", .overdue: "Overdue Tasks", .next: "Upcoming Item", .tasks: "Incomplete Tasks",
            .calendars: "Visible Calendars",
        ]
    }
}

struct FindSchedule: AppIntent {
    static var title: LocalizedStringResource { "Find Calendar Items" }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @Parameter(title: "Find", default: .day) var query: ScheduleQuery
    @Parameter(title: "Starting Date") var date: Date?
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<[String]> {
        let plan = Planner(publishes: false)
        let start = date ?? Date.now
        plan.date = plan.c.startOfDay(for: start)
        await plan.refreshFocus()
        await plan.reload()
        let entries: [Entry]
        switch query {
        case .calendars:
            return .result(value: plan.sources.filter { plan.selected.contains($0.id) }.map(\.title).sorted())
        case .day: entries = plan.items(start)
        case .overdue:
            entries = plan.visible.filter {
                $0.task && !$0.done && !$0.undated && $0.start < ($0.allDay ? plan.date : start)
            }
        case .tasks: entries = Entry.outstandingTasks(plan.visible).filter { !$0.done }
        case .next:
            entries = Array(plan.visible.lazy.filter { !$0.done && !$0.undated && $0.start >= start }.prefix(1))
        }
        return .result(
            value: entries.map { entry in
                if entry.undated { return entry.title }
                return entry.start.formatted(date: .abbreviated, time: entry.allDay ? .omitted : .shortened) + " · "
                    + entry.title
            })
    }
}

struct DaymarkShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenSchedule(), phrases: ["Show my schedule in \(.applicationName)"],
            shortTitle: "Show Schedule", systemImageName: "calendar")
        AppShortcut(
            intent: DraftFromText(), phrases: ["Create a draft in \(.applicationName)"],
            shortTitle: "Create Draft", systemImageName: "calendar.badge.plus")
        AppShortcut(
            intent: SearchSchedule(), phrases: ["Search \(.applicationName)"],
            shortTitle: "Search Calendar", systemImageName: "magnifyingglass")
        AppShortcut(
            intent: ChangeCalendarSet(), phrases: ["Change my calendar set in \(.applicationName)"],
            shortTitle: "Change Calendar Set", systemImageName: "square.stack")
    }
}
