import SwiftUI
import WidgetKit

#if WIDGET_TEST
    @testable import Daymark
#endif

struct WidgetView: View {
    @Environment(\.widgetFamily) private var systemFamily
    #if WIDGET_TEST
        var testFamily: WidgetFamily?
        var family: WidgetFamily { testFamily ?? systemFamily }
    #else
        var family: WidgetFamily { systemFamily }
    #endif
    let layout: Layout
    let moment: Moment
    private var small: Bool { family == .systemSmall }
    private var tall: Bool { family == .systemLarge || family == .systemExtraLarge }
    private var action: QuickAction { moment.options.action }
    private var destination: URL {
        if layout == .action { return action.url }
        if layout == .next, let next = moment.next { return DaymarkRoute.dayURL(next.start) }
        return URL(string: "daymark://today")!
    }
    var body: some View {
        Group {
            #if os(iOS)
                switch family {
                case .accessoryInline:
                    if let item = moment.next {
                        Text("\(item.start, style: .time) \(moment.label(item))").privacySensitive()
                    } else {
                        Text("No upcoming events")
                    }
                case .accessoryCircular:
                    ZStack {
                        AccessoryWidgetBackground()
                        if layout == .action {
                            Image(systemName: action.icon).font(.title2)
                        } else if let next = moment.next {
                            VStack(spacing: 0) {
                                Image(systemName: next.task ? "checkmark.circle" : "calendar")
                                Text(next.start, style: .time).font(.caption.bold()).lineLimit(1).minimumScaleFactor(
                                    0.55)
                            }.padding(3).privacySensitive()
                        } else {
                            Image(systemName: "calendar")
                        }
                    }
                case .accessoryRectangular:
                    if layout == .calendar {
                        WidgetMonth(moment: moment, month: moment.date, weeks: true)
                    } else {
                        upNext
                    }
                default: home
                }
            #else
                home
            #endif
        }.containerBackground(for: .widget) {
            if layout == .icon { Rectangle().fill(Color.blue.gradient) } else { Color.clear }
        }.widgetURL(destination)
    }
    @ViewBuilder private var home: some View {
        switch layout {
        case .icon: dateCard.foregroundStyle(.white)
        case .date: dateCard
        case .action:
            VStack(spacing: 9) {
                Image(systemName: action.icon).font(.system(size: 38)).foregroundStyle(.blue).widgetAccentable()
                Text(action.label).font(.headline)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        case .next:
            VStack(alignment: .leading, spacing: 6) {
                header("Up Next")
                Spacer(minLength: 0)
                upNext
                Spacer(minLength: 0)
            }
        case .calendar:
            HStack(spacing: 12) {
                month
                if family == .systemMedium {
                    WidgetMonth(moment: moment, month: Calendar.planner.add(1, .month, to: moment.date))
                }
            }
        case .dateMonth:
            if tall {
                VStack {
                    dateCard.frame(height: 95)
                    month
                }
            } else {
                HStack {
                    dateCard
                    Divider()
                    month
                }
            }
        case .listDate:
            HStack(spacing: 10) {
                dateCard.frame(width: 92)
                Divider()
                list
            }
        case .list: list
        case .listMonth:
            if family == .systemLarge {
                VStack(spacing: 9) {
                    month
                    Divider()
                    list
                }
            } else {
                HStack(spacing: 12) {
                    month
                    Divider()
                    list
                }
            }
        }
    }

    private var month: some View { WidgetMonth(moment: moment, month: moment.date) }
    private var dateCard: some View {
        VStack(spacing: 0) {
            Text(moment.date, format: .dateTime.weekday(.wide)).font(.headline)
            Text(moment.date, format: .dateTime.day()).font(.system(size: 60, weight: .light, design: .rounded))
                .foregroundStyle(layout == .icon ? Color.white : .red).widgetAccentable()
            Text(moment.date, format: .dateTime.month(.wide)).font(.subheadline)
            if let weather = moment.weather {
                HStack {
                    Image(systemName: weather.symbol)
                    Text("\(weather.high)° / \(weather.low)°")
                }.font(.caption2)
            }
        }.lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    func header(_ title: String) -> some View {
        HStack {
            Text(title).font(.caption.bold()).foregroundStyle(.blue).textCase(.uppercase).widgetAccentable()
            Spacer(minLength: 2)
            if moment.options.showAction && !small {
                Link(destination: action.url) { Image(systemName: action.icon).font(.caption) }
            }
        }.lineLimit(1).minimumScaleFactor(0.7)
    }
    @ViewBuilder private var upNext: some View {
        if let item = moment.next {
            VStack(alignment: .leading, spacing: 3) {
                Text(moment.label(item)).font(.headline).lineLimit(2)
                timing(item).font(.caption)
            }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 9)
                .overlay(alignment: .leading) { Capsule().fill(color(item)).frame(width: 4) }.privacySensitive()
        } else {
            empty
        }
    }
    private var empty: some View {
        Text("Nothing coming up").font(.caption).foregroundStyle(.secondary).frame(
            maxWidth: .infinity, alignment: .leading)
    }
    func timing(_ item: WidgetItem) -> some View {
        HStack(spacing: 4) {
            if !Calendar.planner.isDate(moment.date, inSameDayAs: item.start) {
                Text(item.start, format: .dateTime.month(.abbreviated).day())
            }
            if item.allDay { Text("All day") } else { Text(item.start, style: .time) }
        }.lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(.secondary)
    }
    func color(_ item: WidgetItem) -> Color {
        Color(
            red: Double(item.rgb >> 16 & 255) / 255, green: Double(item.rgb >> 8 & 255) / 255,
            blue: Double(item.rgb & 255) / 255)
    }
    private var list: some View {
        GeometryReader { geo in
            let count = max(1, Int((geo.size.height - 20) / 36))
            VStack(alignment: .leading, spacing: 3) {
                header("Upcoming")
                let upcoming = moment.upcoming
                if upcoming.isEmpty { empty }
                ForEach(upcoming.prefix(count)) { item in
                    let row = HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 2).fill(color(item)).frame(width: 3, height: 26)
                        VStack(alignment: .leading, spacing: 0) {
                            timing(item).font(.caption2)
                            Text(moment.label(item)).font(.caption.weight(.medium)).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }.frame(height: 33).privacySensitive()
                    if small { row } else { Link(destination: DaymarkRoute.dayURL(item.start)) { row } }
                }
            }
        }
    }
}

struct WidgetMonth: View {
    let moment: Moment
    let month: Date
    var weeks = false
    var body: some View {
        let c = Calendar.planner
        let days = weeks ? c.days(c.add(-7, to: c.start(.weekOfYear, month)), count: 21) : c.grid(month)
        let counts = Dictionary(grouping: moment.items) { c.startOfDay(for: $0.start) }.mapValues(\.count)
        GeometryReader { size in
            let rows = days.count / 7
            let height = max(1, size.size.height / CGFloat(rows + (weeks ? 0 : 1)))
            VStack(spacing: 0) {
                if !weeks {
                    Text(month, format: .dateTime.month(.wide)).font(
                        .system(size: min(17, height * 0.8), weight: .bold)
                    )
                    .foregroundStyle(.red).frame(height: height).widgetAccentable()
                }
                ForEach(0..<rows, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { col in
                            let day = days[row * 7 + col]
                            let today = c.isDate(day, inSameDayAs: moment.date)
                            let count = counts[day] ?? 0
                            Text(day, format: .dateTime.day())
                                .font(
                                    .system(
                                        size: min(size.size.width / 12, height * 0.63),
                                        weight: today ? .bold : .regular)
                                )
                                .foregroundStyle(today ? Color.white : Color.primary)
                                .frame(maxWidth: .infinity).frame(height: height)
                                .background {
                                    if today {
                                        Circle().fill(.blue)
                                    } else if moment.options.heat && count > 0 {
                                        Circle().fill(.blue.opacity(min(0.8, Double(count) * 0.13)))
                                    }
                                }
                                .overlay(alignment: .bottom) {
                                    if !today && count > 0 && !moment.options.heat && !weeks {
                                        Circle().fill(.blue).frame(width: 3, height: 3)
                                    }
                                }.opacity(weeks || c.isDate(day, equalTo: month, toGranularity: .month) ? 1 : 0.3)
                        }
                    }
                }
            }
        }
    }
}
