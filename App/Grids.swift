import SwiftUI

struct MonthGrid: View {
    @Environment(Planner.self) private var plan
    var compact = false
    var body: some View {
        let dates = plan.c.grid(plan.date)
        let rows = dates.count / 7
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(dates.prefix(7), id: \.self) { date in
                    Text(date, format: .dateTime.weekday(.abbreviated))
                        .font(.system(size: compact ? 11 : 14, weight: .semibold)).textCase(.uppercase)
                        .foregroundStyle(plan.c.isDateInWeekend(date) ? .secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: compact ? .center : .trailing).padding(
                            .trailing, compact ? 0 : 10)
                }
            }.frame(height: 27)
            GeometryReader { geo in
                let h = geo.size.height / CGFloat(rows)
                let w = geo.size.width / 7
                VStack(spacing: 0) {
                    ForEach(0..<rows, id: \.self) { row in
                        HStack(spacing: 0) {
                            ForEach(0..<7, id: \.self) { col in
                                MonthCell(date: dates[row * 7 + col], compact: compact, height: h, showTimes: w > 132)
                                    .frame(width: w, height: h).clipped()
                            }
                        }
                    }
                }
            }
        }
    }
}

struct MonthCell: View {
    @Environment(Planner.self) private var plan
    let date: Date
    let compact: Bool
    let height: CGFloat
    let showTimes: Bool
    var body: some View {
        let selected = plan.c.isDate(date, inSameDayAs: plan.date)
        let today = plan.c.isDateInToday(date)
        let outside = !plan.c.isDate(date, equalTo: plan.date, toGranularity: .month)
        let items = plan.items(date)
        let limit = max(1, Int((height - (compact ? 24 : 30)) / (compact ? 15 : 19)))
        let count = items.count > limit ? limit - 1 : items.count
        VStack(spacing: 1) {
            HStack(spacing: 1) {
                if !compact && plan.forecast[date] != nil {
                    ForecastLabel(day: date, iconOnly: !showTimes)
                } else if !compact && plan.c.component(.weekday, from: date) == plan.c.firstWeekday {
                    Text("W\(plan.c.component(.weekOfYear, from: date))")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text(label)
                    .font(.system(size: compact ? 12 : 15, weight: .medium))
                    .foregroundStyle(selected ? .white : today ? .blue : Color.primary)
                    .padding(.horizontal, compact ? 4 : 7).padding(.vertical, 1)
                    .background(selected ? Color.blue : today ? Color.blue.opacity(0.13) : Color.clear, in: Capsule())
                    .onTapGesture { showDay() }
            }.padding(.horizontal, compact ? 2 : 5).frame(height: compact ? 21 : 27)
            if count > 0 {
                MonthRows(items: items.prefix(count), compact: compact, showTimes: showTimes)
            }
            if items.count > count {
                Button("+\(items.count-count) more") { showDay() }
                    .font(.system(size: compact ? 9 : 11)).buttonStyle(.plain).foregroundStyle(.secondary).lineLimit(
                        1)
            }
            Spacer(minLength: 0)
        }
        .opacity(outside ? 0.48 : 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        .background(
            selected ? Color.blue.opacity(0.065) : plan.c.isDateInWeekend(date) ? .secondary.opacity(0.065) : .clear
        )
        .overlay(alignment: .top) { Rectangle().fill(.secondary.opacity(0.26)).frame(height: 0.6) }.overlay(
            alignment: .leading
        ) { Rectangle().fill(.secondary.opacity(0.26)).frame(width: 0.6) }
        #if os(macOS)
            .onTapGesture {
                let event = NSApp.currentEvent
                let doubleClick =
                    (event?.type == .leftMouseUp || event?.type == .leftMouseDown)
                    && event?.clickCount == 2
                plan.date = date
                if doubleClick { plan.create() }
            }
        #else
            .onTapGesture {
                plan.date = date
                if compact { plan.mode = .agenda }
            }
            .simultaneousGesture(
                TapGesture(count: 2).onEnded {
                    if !compact {
                        plan.date = date
                        plan.create()
                    }
                })
        #endif
        .dropDestination(for: String.self) { (tokens: [String], _: CGPoint) -> Bool in plan.drop(tokens, on: date) }
        .contextMenu {
            Button("New Event") {
                plan.date = date
                plan.create()
            }
            Button("New Task") {
                plan.date = date
                plan.create(task: true)
            }
            Button("Show Day") { showDay() }
        }
    }
    private var label: String {
        if plan.c.component(.day, from: date) == 1 || plan.c.isDateInToday(date) {
            return date.formatted(.dateTime.month(.abbreviated).day())
        }
        return date.formatted(.dateTime.day())
    }
    func showDay() {
        plan.date = date
        plan.mode = .day
    }
}

/// Lay out the visible text once per cell. Keep a native interactive target
/// for every row so that drag, keyboard navigation and menus still work.
private struct MonthRows: View {
    @Environment(Planner.self) private var plan
    @Environment(\.layoutDirection) private var direction
    let items: ArraySlice<Entry>
    let compact: Bool
    let showTimes: Bool
    private var lineHeight: CGFloat { compact ? 14 : 18 }

    var body: some View {
        let colors = items.map { plan.source($0).color }
        let rtl = direction == .rightToLeft
        VStack(spacing: 1) {
            ForEach(items.indices, id: \.self) { i in
                let item = items[i]
                Button {
                    plan.open(item)
                } label: {
                    Color.clear.frame(height: lineHeight).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityValue(item.allDay ? "All day" : item.start.formatted(date: .omitted, time: .shortened))
                .help(item.title)
                .onDrag { plan.beginDrag(item) }
                .contextMenu { ItemActions(item: item) }
            }
        }
        .background {
            Canvas { context, size in
                for (i, item) in items.enumerated() {
                    let top = CGFloat(i) * (lineHeight + 1)
                    let center = top + lineHeight / 2
                    let color = colors[i]
                    var left: CGFloat = compact ? 4 : 6
                    var right = size.width - left
                    if item.allDay {
                        let rect = CGRect(x: 2, y: top, width: max(0, size.width - 4), height: lineHeight)
                        context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(color.opacity(0.27)))
                    }
                    if item.task || !item.allDay {
                        let side: CGFloat = item.task ? (compact ? 8 : 10) : (compact ? 5 : 7)
                        let rect = CGRect(
                            x: rtl ? right - side : left, y: center - side / 2, width: side, height: side)
                        if item.task {
                            context.stroke(
                                Path(roundedRect: rect, cornerRadius: 2), with: .color(color), lineWidth: 1)
                        } else {
                            context.fill(Path(ellipseIn: rect), with: .color(color))
                        }
                        if rtl { right -= side + (compact ? 2 : 4) } else { left += side + (compact ? 2 : 4) }
                    }
                    if !compact && showTimes && !item.allDay {
                        let time = context.resolve(
                            Text(verbatim: item.start.formatted(date: .omitted, time: .shortened))
                                .font(.system(size: 10)).foregroundColor(.secondary))
                        let width = time.measure(in: size).width
                        context.draw(time, at: CGPoint(x: rtl ? left + width / 2 : right - width / 2, y: center))
                        if rtl { left += width + 4 } else { right -= width + 4 }
                    }
                    guard right > left else { continue }
                    let label = Text(verbatim: item.title).font(.system(size: compact ? 10 : 12, weight: .medium))
                        .strikethrough(item.done || item.declined == true)
                    let line: CGFloat = compact ? 12 : 15
                    context.draw(label, in: CGRect(x: left, y: center - line / 2, width: right - left, height: line))
                }
            }
        }
    }
}

struct MonthLine: View {
    @Environment(Planner.self) private var plan
    let item: Entry
    let compact: Bool
    var showTimes = true
    var body: some View {
        let color = plan.source(item).color
        HStack(spacing: compact ? 2 : 4) {
            if item.task {
                Image(systemName: "square").foregroundStyle(color)
            } else if !item.allDay {
                Circle().fill(color).frame(width: compact ? 5 : 7)
            }
            Text(item.title).strikethrough(item.done || item.declined == true).fontWeight(.medium).minimumScaleFactor(
                0.89)
            Spacer(minLength: 0)
            if !compact && showTimes && !item.allDay {
                Text(verbatim: item.start.formatted(date: .omitted, time: .shortened)).font(.system(size: 10))
                    .fixedSize().foregroundStyle(.secondary)
            }
        }.lineLimit(1).font(.system(size: compact ? 10 : 12))
            .padding(.horizontal, compact ? 2 : 4).frame(height: compact ? 14 : 18)
            .background(item.allDay ? color.opacity(0.27) : .clear, in: RoundedRectangle(cornerRadius: 3))
            .padding(.horizontal, 2).contentShape(Rectangle())
    }
}

struct Overview: View {
    @Environment(Planner.self) private var plan
    var compact: Bool
    var body: some View {
        let year = plan.mode == .year
        let first = plan.c.start(.year, plan.date)
        let offset = year ? 0 : ((plan.c.component(.month, from: plan.date) - 1) / 3) * 3
        let columns = compact ? (year ? 2 : 1) : (year ? 4 : 3)
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: columns), spacing: 22) {
                ForEach(0..<(year ? 12 : 3), id: \.self) { index in
                    let month = plan.c.add(offset + index, .month, to: first)
                    VStack {
                        Button {
                            plan.date = month
                            plan.mode = .month
                        } label: {
                            Text(month, format: .dateTime.month(.wide)).font(.headline)
                                .foregroundStyle(
                                    plan.c.isDate(month, equalTo: .now, toGranularity: .month) ? Color.red : .primary
                                )
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain)
                        MiniGrid(month: month, overview: true, height: year ? 23 : 34)
                    }
                }
            }.padding()
        }
    }
}
