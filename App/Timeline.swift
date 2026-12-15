import SwiftUI

struct Schedule: View {
    @Environment(Planner.self) private var plan
    var compact: Bool
    var body: some View {
        let c = plan.c
        let single = plan.mode == .day
        let dates =
            single
            ? [plan.date] : compact ? c.days(plan.date, count: 5) : c.days(c.start(.weekOfYear, plan.date), count: 7)
        let gutter: CGFloat = compact ? 39 : 63
        let hour: CGFloat = compact ? 64 : 60
        let narrow = compact && !single
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("All day").font(.caption2).foregroundStyle(.secondary).frame(width: gutter)
                ForEach(dates.indices, id: \.self) { column in
                    let date = dates[column]
                    Button {
                        plan.date = date
                        plan.mode = .day
                    } label: {
                        VStack(spacing: 2) {
                            Text(date, format: .dateTime.weekday(.abbreviated))
                                .font(.system(size: 10, weight: .semibold)).textCase(.uppercase)
                            Text(date, format: .dateTime.day()).font(.headline)
                                .foregroundStyle(date == plan.date ? Color.white : .primary)
                                .frame(width: 27, height: 27).background(
                                    date == plan.date ? Color.blue : .clear, in: Circle())
                            if !plan.forecast.isEmpty { ForecastLabel(day: date, iconOnly: !single) }
                        }.frame(maxWidth: .infinity)
                    }.buttonStyle(.plain)
                }
            }.padding(.vertical, 4)
            let rows = dates.map { plan.items($0).filter(\.allDay) }
            let maxCount = rows.map(\.count).max() ?? 0
            if maxCount > 0 {
                ScrollView {
                    HStack(alignment: .top, spacing: 0) {
                        Spacer().frame(width: gutter)
                        ForEach(rows.indices, id: \.self) { i in
                            VStack(spacing: 1) {
                                ForEach(rows[i]) { item in
                                    Button {
                                        plan.open(item)
                                    } label: {
                                        MonthLine(item: item, compact: narrow)
                                    }.buttonStyle(.plain)
                                        .contextMenu { ItemActions(item: item) }
                                        .onDrag { plan.beginDrag(item) }
                                }
                            }.frame(maxWidth: .infinity)
                        }
                    }
                }.frame(height: CGFloat(min(4, maxCount)) * (narrow ? 15 : 19))
            }
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    ZStack(alignment: .topLeading) {
                        VStack(spacing: 0) {
                            ForEach(0..<24, id: \.self) { h in
                                HStack(alignment: .center, spacing: 0) {
                                    Text(String(format: "%02d:00", h)).font(.system(size: compact ? 10 : 11))
                                        .foregroundStyle(.secondary).frame(width: gutter)

                                    Rectangle().fill(.secondary.opacity(0.23)).frame(height: 0.6)
                                }.offset(y: -7).frame(height: hour, alignment: .top).id(h)
                            }
                        }
                        HStack(spacing: 0) {
                            Spacer().frame(width: gutter)
                            #if os(macOS)
                                if #available(macOS 14.4, *) {
                                    TimelineView(.everyMinute) { clock in
                                        DesktopGrid(schedule: .init(days: dates, hour: hour, now: clock.date))
                                    }
                                } else {
                                    columns(dates, hour: hour, narrow: narrow)
                                }
                            #else
                                columns(dates, hour: hour, narrow: narrow)
                            #endif
                        }.frame(height: 24 * hour)
                    }.padding(.vertical, 10)
                }.onAppear { reader.scrollTo(7, anchor: UnitPoint(x: 0, y: 0.035)) }
            }
        }
    }

    private func columns(_ dates: [Date], hour: CGFloat, narrow: Bool) -> some View {
        ForEach(dates.indices, id: \.self) { column in
            TimeColumn(date: dates[column], hour: hour, narrow: narrow)
        }
    }
}

struct TimeColumn: View {
    @Environment(Planner.self) private var plan
    let date: Date
    let hour: CGFloat
    let narrow: Bool
    func y(_ time: Date, until end: Date) -> CGFloat {
        if time <= date { return 0 }
        if time >= end { return 24 * hour }
        let pieces = plan.c.dateComponents([.hour, .minute], from: time)
        return hour * (CGFloat(pieces.hour ?? 0) + CGFloat(pieces.minute ?? 0) / 60)
    }

    var body: some View {
        let dayEnd = plan.c.add(1, to: date)
        let slots = Slot.pack(plan.items(date).filter { !$0.allDay })
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Rectangle().fill(date == plan.date ? Color.blue.opacity(0.055) : .clear)
                    .contentShape(Rectangle())
                    .onTapGesture { point in
                        let step = min(95, max(0, Int(point.y / hour * 4)))
                        plan.create(plan.c.at(step / 4, (step % 4) * 15, on: date))
                    }
                ForEach(slots.indices, id: \.self) { i in
                    let slot = slots[i]
                    let item = slot.entry
                    let source = plan.source(item)
                    let color = source.color
                    let time = item.start.formatted(date: .omitted, time: .shortened)
                    let width = geo.size.width / CGFloat(slot.width)
                    let top = y(item.start, until: dayEnd)
                    let height = max(17, y(item.end, until: dayEnd) - top - 1)
                    let meeting = width >= 55 && height >= 24 ? item.meeting : nil
                    Button {
                        plan.open(item)
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            if height >= 32 && width >= 45 {
                                Text(verbatim: time).lineLimit(1).minimumScaleFactor(0.8)
                            }
                            Text(item.title).fontWeight(.semibold).lineLimit(width < 85 ? 4 : 2).minimumScaleFactor(
                                0.85)
                            if height >= 52 && width > 90 && !item.location.isEmpty {
                                Text(item.location).lineLimit(1)
                            }
                        }.font(.system(size: width < 38 ? 9 : width < 78 ? 10 : 12))
                            .padding(.leading, width < 85 ? 3 : 6)
                            .padding(.trailing, meeting != nil ? 26 : 3)
                            .padding(.vertical, 1)
                            .frame(width: max(1, width - 1), height: height, alignment: .topLeading)
                            .background(color.opacity(0.22))
                            .overlay(alignment: .leading) { Rectangle().fill(color).frame(width: 2) }
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                    }.buttonStyle(.plain)
                        .overlay(alignment: .topTrailing) {
                            if let meeting {
                                MeetingButton(item: item, meeting: meeting, compact: true).font(.caption).padding(4)
                            }
                        }
                        .onDrag { plan.beginDrag(item) }
                        .contextMenu { ItemActions(item: item) }
                        #if os(macOS)
                            .overlay {
                                if item.canResize && source.writable && height >= 24 && width >= 28 {
                                    ResizeHandles(entry: item, day: date, hour: hour, color: color)
                                }
                            }
                        #endif
                        .help(item.title + " · " + time)
                        .offset(x: CGFloat(slot.lane) * width, y: top)
                }
                if plan.c.isDateInToday(date) {
                    TimelineView(.everyMinute) { context in
                        Rectangle().fill(.red).frame(height: 1)
                            .overlay(alignment: .leading) { Circle().fill(.red).frame(width: 7) }
                            .offset(y: y(context.date, until: dayEnd))
                    }.allowsHitTesting(false)
                }
            }
        }.dropDestination(for: String.self) { tokens, point in
            plan.drop(tokens, on: date, quarter: min(95, max(0, Int(point.y / hour * 4))))
        }.overlay(alignment: .leading) { Rectangle().fill(.secondary.opacity(0.26)).frame(width: 0.6) }.clipped()
    }
}
