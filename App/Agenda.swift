import SwiftUI

struct MonthTitle: View {
    let date: Date
    var size: CGFloat = 28
    var yearOnly = false
    var body: some View {
        HStack(spacing: size * 0.24) {
            if !yearOnly { Text(date, format: .dateTime.month(.wide)).fontWeight(.bold) }
            Text(date, format: .dateTime.year()).foregroundStyle(Color.red).fontWeight(.light)
        }
        .font(.system(size: size)).lineLimit(1).minimumScaleFactor(0.65)
    }
}

struct Arrows: View {
    @Environment(Planner.self) private var plan
    var mode: Mode?
    var today = false
    var compact = false
    var body: some View {
        HStack(spacing: 10) {
            Button("Previous", systemImage: "chevron.left") { plan.step(-1, mode: mode, compact: compact) }
                .labelStyle(.iconOnly)
            if today { Button("Today") { plan.today() }.fontWeight(.medium) }
            Button("Next", systemImage: "chevron.right") { plan.step(1, mode: mode, compact: compact) }.labelStyle(
                .iconOnly)
        }
        .buttonStyle(.plain).imageScale(.medium).foregroundStyle(.secondary)
    }
}

struct MiniGrid: View {
    @Environment(Planner.self) private var plan
    let month: Date
    var overview = false
    var ticker = false
    var height: CGFloat = 29
    private var grid: [Date] {
        ticker ? plan.c.days(plan.c.start(.weekOfYear, plan.date), count: 7) : plan.c.grid(month, fixed: true)
    }
    var body: some View {
        let dates = grid
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(dates.prefix(7), id: \.self) { date in
                    Text(date, format: .dateTime.weekday(.abbreviated))
                        .textCase(.uppercase).font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(
                            plan.c.component(.weekday, from: date) == plan.c.component(.weekday, from: plan.date)
                                ? Color.blue : .secondary
                        )
                        .frame(maxWidth: .infinity)
                }
            }.frame(height: 22)
            ForEach(0..<(dates.count / 7), id: \.self) { row in
                let days = dates[(row * 7)..<(row * 7 + 7)]
                HStack(spacing: 0) {
                    ForEach(days, id: \.self) { date in
                        dayButton(date)
                    }
                }
                .background {
                    if !overview && !ticker && days.contains(plan.date) {
                        RoundedRectangle(cornerRadius: 6).fill(.secondary.opacity(0.1)).padding(.vertical, 2)
                    }
                }
            }
        }
    }

    private func dayButton(_ date: Date) -> some View {
        let selected = plan.c.isDate(date, inSameDayAs: plan.date)
        let active = ticker || plan.c.isDate(date, equalTo: month, toGranularity: .month)
        let items = plan.items(date)
        return Button {
            plan.date = date
            if overview { plan.mode = .day }
        } label: {
            VStack(spacing: 1) {
                Text(date, format: .dateTime.day())
                    .font(.system(size: ticker ? 19 : min(15, height * 0.48), weight: .medium))
                    .foregroundStyle(selected ? .white : plan.c.isDateInToday(date) ? Color.blue : .primary)
                HStack(spacing: 2) {
                    ForEach(items.prefix(4)) { item in
                        Circle().fill(selected ? .white : plan.source(item).color).frame(width: 4, height: 4)
                    }
                }.frame(height: 4)
            }
            .frame(maxWidth: .infinity).frame(height: height)
            .background { if selected { Circle().fill(.blue).frame(width: min(38, height)) } }
            .contentShape(Rectangle()).opacity(active ? 1 : 0.38)
        }
        .buttonStyle(.plain)
        .dropDestination(for: String.self) { tokens, _ in plan.drop(tokens, on: date) }
        .accessibilityLabel(date.formatted(date: .complete, time: .omitted) + ", \(items.count) items")
    }
}

struct MiniMonth: View {
    @Environment(Planner.self) private var plan
    var body: some View {
        VStack(spacing: 8) {
            HStack {
                MonthTitle(date: plan.date, size: 23)
                Spacer()
                Arrows(mode: .month)
            }.padding(.horizontal, 6)
            MiniGrid(month: plan.date)
        }.padding(12)
    }
}

struct Agenda: View {
    @Environment(Planner.self) private var plan
    var tasks = false
    var searching = false
    private var matches: [Entry] {
        let term = plan.query.trimmingCharacters(in: .whitespaces)
        return plan.visible.filter { entry in
            (!tasks || entry.task)
                && (term.isEmpty
                    || [entry.title, entry.notes, entry.location, plan.source(entry).title]
                        .contains { $0.localizedCaseInsensitiveContains(term) })
        }
    }

    var body: some View {
        let filtered = searching || tasks
        let entries = filtered ? matches : []
        let grouped = Dictionary(grouping: entries.filter { !$0.undated }) { plan.c.startOfDay(for: $0.start) }
        let days = filtered ? grouped.keys.sorted() : plan.index.keys.filter { $0 >= plan.date }.sorted()
        let undated = entries.filter(\.undated)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !undated.isEmpty { section("No due date", items: undated) }
                if !filtered && !days.contains(plan.date) {
                    section(heading(plan.date), items: [], day: plan.date, today: plan.c.isDateInToday(plan.date))
                }
                ForEach(days, id: \.self) { day in
                    section(
                        heading(day), items: filtered ? grouped[day] ?? [] : plan.items(day),
                        day: day, today: plan.c.isDateInToday(day))
                }
                if days.isEmpty && undated.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: searching ? "magnifyingglass" : tasks ? "checkmark.circle" : "calendar")
                            .font(.largeTitle).foregroundStyle(.secondary)
                        Text(
                            searching
                                ? "No matches in this date range" : tasks ? "No open tasks" : "Nothing coming up"
                        )
                        .font(.headline)
                        if !searching {
                            Button(tasks ? "New Task" : "New Event") { plan.create(task: tasks) }
                            if plan.snapshot.sources.isEmpty && !plan.demo {
                                Button("Connect Calendars") { plan.showCalendars = true }
                            }
                        }
                    }.frame(maxWidth: .infinity).padding(.top, 48)
                }
            }.padding(.bottom, 24)
        }
        .id(filtered ? plan.query : plan.date.description)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.105)).environment(\.colorScheme, .dark)
    }

    func heading(_ day: Date) -> String {
        let name =
            plan.c.isDateInToday(day)
            ? "Today" : plan.c.isDateInTomorrow(day) ? "Tomorrow" : day.formatted(.dateTime.weekday(.wide))
        return name.uppercased() + "  " + day.formatted(date: .numeric, time: .omitted)
    }
    func section(_ title: String, items: [Entry], day: Date? = nil, today: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider()
            HStack {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                Spacer()
                if let day { ForecastLabel(day: day) }
            }
            .foregroundStyle(today ? Color.cyan : .white.opacity(0.68)).padding(.top, 11).padding(.bottom, 5)
            if items.isEmpty { Text("No events").foregroundStyle(.secondary).padding(.vertical, 6) }
            ForEach(items) { item in
                AgendaRow(item: item)
            }
        }.padding(.horizontal, 16).padding(.bottom, 9)
    }
}

struct AgendaRow: View {
    @Environment(Planner.self) private var plan
    let item: Entry
    var body: some View {
        let source = plan.source(item)
        HStack(alignment: .top, spacing: 8) {
            if item.task {
                Button(item.done ? "Reopen" : "Complete", systemImage: item.done ? "checkmark.square.fill" : "square")
                { plan.complete(item) }
                .labelStyle(.iconOnly).foregroundStyle(source.color).disabled(!source.writable)
            } else {
                Circle().fill(source.color).frame(width: 10, height: 10).padding(.top, 3)
            }
            Button {
                plan.open(item)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    if !item.allDay && !item.undated {
                        HStack(spacing: 3) {
                            Text(item.start, style: .time)
                            if !item.task {
                                Text("–")
                                Text(item.end, style: .time)
                            }
                            if item.recurring || item.frequency != .none {
                                Image(systemName: "repeat").imageScale(.small)
                            }
                        }.font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                    }
                    Text(item.title).font(.system(size: 15, weight: .medium)).strikethrough(
                        item.done || item.declined == true
                    )
                    .padding(.horizontal, item.allDay ? 5 : 0)
                    .background(
                        item.allDay ? source.color.opacity(0.55) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 4))
                    if !item.location.isEmpty { Text(item.location).lineLimit(1).foregroundStyle(.secondary) }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            if item.meeting != nil {
                MeetingButton(item: item)
            } else if let url = item.link {
                Link(destination: url) { Image(systemName: "arrow.up.right.circle.fill") }.accessibilityLabel(
                    "Open link")
            }
        }.buttonStyle(.plain).padding(.vertical, 6).onDrag { plan.beginDrag(item) }
            .contextMenu {
                let hidden = plan.library.hiddenItems?.contains(item.id) == true
                Button(hidden ? "Unhide Item" : "Hide Item") { plan.setHidden(item, hidden: !hidden) }
            }
    }
}
