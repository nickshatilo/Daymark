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
            dateGrid(dates)
        }
    }

    private func buttons(_ dates: [Date]) -> some View {
        VStack(spacing: 0) {
            ForEach(0..<(dates.count / 7), id: \.self) { row in
                let days = dates[(row * 7)..<(row * 7 + 7)]
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { column in
                        dayButton(dates[row * 7 + column])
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

    @Environment(\.layoutDirection) private var direction

    // A year contains 504 cells. Draw the dates and dots in one pass per month,
    // keeping the equivalent native date buttons for assistive technologies.
    private func dateGrid(_ dates: [Date]) -> some View {
        let c = plan.c
        let rtl = direction == .rightToLeft
        let selected = c.startOfDay(for: plan.date)
        let today = c.startOfDay(for: .now)
        let first = c.start(.month, month)
        let end = c.add(1, .month, to: first)
        let days = dates.map { date in
            (
                date: date, number: String(c.component(.day, from: date)),
                dots: plan.items(date).prefix(4).map { plan.source($0).color }
            )
        }
        return GeometryReader { geo in
            let cellWidth = geo.size.width / 7
            Canvas { context, size in
                if !ticker && !overview, let index = dates.firstIndex(of: selected) {
                    let rect = CGRect(x: 0, y: CGFloat(index / 7) * height + 2, width: size.width, height: height - 4)
                    context.fill(Path(roundedRect: rect, cornerRadius: 6), with: .color(.secondary.opacity(0.1)))
                }
                for (offset, day) in days.enumerated() {
                    let col = rtl ? 6 - offset % 7 : offset % 7
                    let center = CGPoint(x: (CGFloat(col) + 0.5) * cellWidth, y: (CGFloat(offset / 7) + 0.5) * height)
                    let active = day.date == selected
                    context.opacity = !ticker && (day.date < first || day.date >= end) ? 0.38 : 1
                    if active {
                        let diameter = min(38, height, cellWidth)
                        let rect = CGRect(
                            x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
                        context.fill(Path(ellipseIn: rect), with: .color(.blue))
                    }
                    let color: Color = active ? .white : day.date == today ? .blue : .primary
                    let label = Text(verbatim: day.number).font(
                        .system(size: ticker ? 19 : min(15, height * 0.48), weight: .medium)
                    ).foregroundColor(color)
                    context.draw(label, at: CGPoint(x: center.x, y: center.y - 2.5))
                    for (n, dot) in day.dots.enumerated() {
                        let x = center.x + CGFloat(6 * n - (day.dots.count - 1) * 3)
                        let rect = CGRect(x: x - 2, y: center.y + height * 0.23, width: 4, height: 4)
                        context.fill(Path(ellipseIn: rect), with: .color(active ? .white : dot))
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { point in
                if let day = Self.day(at: point, size: geo.size, dates: dates, rtl: rtl) {
                    plan.date = day
                    if overview { plan.mode = .day }
                }
            }
            .dropDestination(for: String.self) { (tokens: [String], point: CGPoint) -> Bool in
                guard let day = Self.day(at: point, size: geo.size, dates: dates, rtl: rtl) else { return false }
                return plan.drop(tokens, on: day)
            }
            .accessibilityRepresentation { buttons(dates) }
        }.frame(height: height * CGFloat(dates.count / 7))
    }

    static func day(at point: CGPoint, size: CGSize, dates: [Date], rtl: Bool) -> Date? {
        guard size.width > 0, size.height > 0, point.x >= 0, point.x < size.width,
            point.y >= 0, point.y < size.height
        else { return nil }
        let column = min(6, Int(point.x / size.width * 7))
        let row = Int(point.y / size.height * CGFloat(dates.count / 7))
        let index = row * 7 + (rtl ? 6 - column : column)
        return dates.indices.contains(index) ? dates[index] : nil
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
                    ForEach(0..<min(items.count, 4), id: \.self) { index in
                        let item = items[index]
                        Circle().fill(selected ? .white : plan.source(item).color).frame(width: 4, height: 4)
                    }
                }.frame(height: 4)
            }
            .frame(maxWidth: .infinity).frame(height: height)
            .background { if selected { Circle().fill(.blue).frame(width: min(38, height)) } }
            .contentShape(Rectangle()).opacity(active ? 1 : 0.38)
        }
        .buttonStyle(.plain)
        .dropDestination(for: String.self) { (tokens: [String], _: CGPoint) -> Bool in plan.drop(tokens, on: date) }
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

struct AgendaSearch: Equatable, Sendable {
    let term: String
    let tasks: Bool
    let revision: Int

    struct Results: Sendable {
        let request: AgendaSearch
        var undated = [Entry]()
        var days = [Date]()
        var groups = [Date: [Entry]]()
    }

    @concurrent func run(entries: [Entry], sources: [String: Source], calendar: Calendar) async throws -> Results {
        try Task.checkCancellation()
        var results = Results(request: self)
        let calendars = Set(
            sources.values.filter {
                !term.isEmpty && $0.title.localizedCaseInsensitiveContains(term)
            }.map(\.id))
        let rows = tasks && term.isEmpty ? Entry.outstandingTasks(entries) : entries
        for (index, item) in rows.enumerated() {
            if index.isMultiple(of: 64) { try Task.checkCancellation() }
            guard !tasks || item.task else { continue }
            guard
                term.isEmpty || calendars.contains(item.calendar) || item.title.localizedCaseInsensitiveContains(term)
                    || item.location.localizedCaseInsensitiveContains(term)
                    || item.notes.localizedCaseInsensitiveContains(term)
            else { continue }
            if item.undated {
                results.undated.append(item)
                continue
            }
            let day = calendar.startOfDay(for: item.start)
            if results.groups[day] == nil { results.days.append(day) }
            results.groups[day, default: []].append(item)
        }
        // Planner.visible is already in chronological order.
        return results
    }
}

struct Agenda: View {
    @Environment(Planner.self) private var plan
    var tasks = false
    var searching = false
    @State private var results: AgendaSearch.Results?

    var body: some View {
        let filtered = searching || tasks
        let request =
            filtered
            ? AgendaSearch(
                term: plan.query.trimmingCharacters(in: .whitespaces),
                tasks: tasks, revision: plan.revision) : nil
        let current = results?.request == request ? results : nil
        let waiting = filtered && current == nil
        let days = filtered ? (current?.days ?? [])[...] : plan.indexedDays.drop { $0 < plan.date }
        let undated = current?.undated ?? []
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 0).id("top")
                    if waiting { ProgressView().frame(maxWidth: .infinity).padding() }
                    if !undated.isEmpty { section("No due date", items: undated) }
                    if !filtered && days.first != plan.date {
                        section(heading(plan.date), items: [], day: plan.date, today: plan.c.isDateInToday(plan.date))
                    }
                    ForEach(days, id: \.self) { day in
                        section(
                            heading(day), items: filtered ? current?.groups[day] ?? [] : plan.items(day),
                            day: day, today: plan.c.isDateInToday(day))
                    }
                    if !waiting && days.isEmpty && undated.isEmpty {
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
            .onChange(of: filtered ? nil : plan.date) { _, _ in reader.scrollTo("top", anchor: .top) }
            .onChange(of: current?.request) { _, value in
                if value != nil { reader.scrollTo("top", anchor: .top) }
            }
        }
        .task(id: request) {
            guard let request else {
                results = nil
                return
            }
            do {
                if !request.term.isEmpty { try await Task.sleep(for: .milliseconds(90)) }
                let matches = try await request.run(
                    entries: plan.visible, sources: plan.sourcesByID, calendar: plan.c)
                try Task.checkCancellation()
                guard request.revision == plan.revision else { return }
                results = matches
            } catch is CancellationError {} catch { plan.problem = error.localizedDescription }
        }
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
                    Text(item.priorityMarks + item.title).font(.system(size: 15, weight: .medium)).strikethrough(
                        item.done || item.declined == true
                    )
                    .padding(.horizontal, item.allDay ? 5 : 0)
                    .background(
                        item.allDay ? source.color.opacity(0.55) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 4))
                    if !item.location.isEmpty { Text(item.location).lineLimit(1).foregroundStyle(.secondary) }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            let links = item.resolvedLinks
            if let meeting = links.meeting {
                MeetingButton(item: item, meeting: meeting)
            } else if let url = links.first {
                Link(destination: url) { Image(systemName: "arrow.up.right.circle.fill") }.accessibilityLabel(
                    "Open link")
            }
        }.buttonStyle(.plain).padding(.vertical, 6).onDrag { plan.beginDrag(item) }
            .contextMenu { ItemActions(item: item) }
    }
}
