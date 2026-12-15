import SwiftUI

struct Openings: View {
    @Environment(Planner.self) private var plan
    @Environment(\.dismiss) private var dismiss
    @State var date: Date
    @State private var length = 30
    @State private var from = 9
    @State private var until = 18
    @State private var weekends = false
    @State private var proposal = Set<DateInterval>()
    @State private var draft: Date?
    @State private var confirmed: (String, ProposedSlot)?
    private var coversWeek: Bool {
        plan.range.start <= date && plan.c.add(7, to: plan.c.startOfDay(for: date)) <= plan.range.end
    }
    private var days: [Date] {
        plan.c.days(date, count: 7).filter { weekends || !plan.c.isDateInWeekend($0) }
    }
    private func ranges(_ day: Date) -> [DateInterval] {
        let hours = DateInterval(start: plan.c.at(from, on: day), end: plan.c.at(until, on: day))
        let minute = Date(timeIntervalSince1970: ceil(Date.now.timeIntervalSince1970 / 900) * 900)
        return Availability.openings(
            in: hours, entries: plan.busy(from: hours.start, until: hours.end), minimum: Double(length * 60),
            after: minute)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker(
                        "Starting", selection: $date, in: plan.c.startOfDay(for: .now)..., displayedComponents: .date)
                    Picker("Minimum time", selection: $length) {
                        ForEach([15, 30, 45, 60, 90, 120], id: \.self) { Text("\($0) min").tag($0) }
                    }
                    Stepper("From \(from):00", value: $from, in: 0...(until - 1))
                    Stepper("Until \(until):00", value: $until, in: (from + 1)...23)
                    Toggle("Include weekends", isOn: $weekends)
                } footer: {
                    Text(
                        "Based on visible events in \(plan.selectionName). Select windows to share available times, or use + to draft a meeting at the start of a window."
                    )
                }
                if !plan.demo {
                    Section {
                        NavigationLink("Booking pages and polls") {
                            SchedulingPages(windows: proposal, minutes: length) { title, slot in
                                confirmed = (title, slot)
                                dismiss()
                            }
                        }
                    }
                }
                if plan.loading || !coversWeek {
                    ProgressView("Reading calendars…")
                } else {
                    ForEach(days, id: \.self) { day in
                        Section(day.formatted(.dateTime.weekday(.wide).month().day())) {
                            let available = ranges(day)
                            if available.isEmpty { Text("No openings").foregroundStyle(.secondary) }
                            ForEach(available, id: \.self) { gap in
                                HStack {
                                    Button {
                                        if !proposal.insert(gap).inserted { proposal.remove(gap) }
                                    } label: {
                                        HStack {
                                            Image(
                                                systemName: proposal.contains(gap)
                                                    ? "checkmark.circle.fill" : "circle")
                                            Text(gap.start, style: .time)
                                            Text("–")
                                            Text(gap.end, style: .time)
                                        }
                                    }.buttonStyle(.borderless)
                                    Spacer()
                                    Button("New meeting", systemImage: "plus") {
                                        draft = gap.start
                                        dismiss()
                                    }.buttonStyle(.borderless).labelStyle(.iconOnly)
                                }
                            }
                        }
                    }
                }
            }.formStyle(.grouped).navigationTitle("Openings")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: message) { Label("Share times", systemImage: "square.and.arrow.up") }
                            .disabled(proposal.isEmpty)
                    }
                }
        }
        .onChange(of: date, initial: true) { _, value in
            if !coversWeek { plan.date = plan.c.startOfDay(for: value) }
        }
        .onChange(of: days.flatMap(ranges)) { _, current in proposal.formIntersection(current) }
        .onDisappear {
            if let (title, slot) = confirmed {
                plan.date = plan.c.startOfDay(for: slot.date)
                plan.create(slot.date)
                plan.edit?.item.title = title
                plan.edit?.item.end = slot.finish
            } else if let draft {
                plan.date = plan.c.startOfDay(for: draft)
                plan.create(draft)
                plan.edit?.item.end = draft.addingTimeInterval(Double(length * 60))
            }
        }
        #if os(macOS)
            .frame(width: 440, height: 580)
        #endif
    }
    private var message: String {
        Availability.message(for: proposal)
    }
}
