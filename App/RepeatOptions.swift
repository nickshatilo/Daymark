import SwiftUI

struct RepeatOptions: View {
    @Binding var item: Entry
    private enum Limit { case never, count, date }
    private var calendar: Calendar {
        var calendar = Calendar.planner
        if let zone = item.zone, let tz = TimeZone(identifier: zone) { calendar.timeZone = tz }
        return calendar
    }
    private func through(_ day: Date) -> Date {
        let start = calendar.startOfDay(for: max(day, item.start))
        return item.allDay ? start : calendar.add(1, to: start).addingTimeInterval(-1)
    }
    private var limit: Binding<Limit> {
        Binding(
            get: {
                item.repeatUntil != nil ? .date : item.repeatCount != nil ? .count : .never
            },
            set: { choice in
                item.repeatCount = choice == .count ? 10 : nil
                item.repeatUntil = choice == .date ? through(calendar.add(3, .month, to: item.start)) : nil
            })
    }

    var body: some View {
        Picker("Repeat", selection: $item.frequency) {
            ForEach(Period.allCases, id: \.self) { period in Text(period.rawValue.capitalized).tag(period) }
        }.onChange(of: item.frequency) { _, value in
            if value != .weekly { item.extraWeekdays = nil }
            if value == .none {
                item.repeatInterval = nil
                item.repeatCount = nil
                item.repeatUntil = nil
            }
        }
        if item.frequency != .none {
            let unit =
                [Period.daily: "day", .weekly: "week", .monthly: "month", .yearly: "year"][item.frequency] ?? "day"
            Stepper(
                "Every \(item.interval) \(unit)\(item.interval == 1 ? "" : "s")",
                value: Binding(get: { item.interval }, set: { item.repeatInterval = $0 }), in: 1...999)
            if item.frequency == .weekly {
                HStack {
                    ForEach(0..<7, id: \.self) { index in
                        let day = (calendar.firstWeekday + index - 1) % 7 + 1
                        let selected = item.weekdays(using: calendar).contains(day)
                        Button {
                            var extra = item.extraWeekdays ?? []
                            if selected { extra.remove(day) } else { extra.insert(day) }
                            item.extraWeekdays = extra
                        } label: {
                            Text(calendar.veryShortStandaloneWeekdaySymbols[day - 1])
                                .font(.body.weight(.medium)).frame(maxWidth: .infinity, minHeight: 32)
                                .background(selected ? Color.accentColor : .secondary.opacity(0.1), in: Capsule())
                                .foregroundStyle(selected ? Color.white : .primary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(calendar.standaloneWeekdaySymbols[day - 1])
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .disabled(day == calendar.component(.weekday, from: item.start))
                    }
                }
            }
            Picker("End repeat", selection: limit) {
                Text("Never").tag(Limit.never)
                Text("After").tag(Limit.count)
                Text("On date").tag(Limit.date)
            }
            if let count = item.repeatCount {
                Stepper(
                    "\(count) occurrences", value: Binding(get: { count }, set: { item.repeatCount = $0 }), in: 1...9999
                )
            } else if let last = item.repeatUntil {
                DatePicker(
                    "Last day", selection: Binding(get: { last }, set: { item.repeatUntil = through($0) }),
                    in: calendar.startOfDay(for: item.start)..., displayedComponents: .date
                )
                .environment(\.timeZone, calendar.timeZone)
                .onChange(of: item.start) { _, value in
                    if value > last { item.repeatUntil = through(value) }
                }
            }
        }
    }
}
