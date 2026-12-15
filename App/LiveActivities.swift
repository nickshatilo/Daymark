#if os(iOS)
    import ActivityKit
    import SwiftUI

    @MainActor
    @Observable final class MeetingTracker {
        typealias Session = Activity<MeetingActivity>
        private(set) var tracking: String?
        var problem: String?
        private var stopped: String?
        private var pending: ([Entry], Int?, Bool)?
        private var worker: Task<Void, Never>?

        var needsUpdate: Bool { tracking != nil || worker != nil || !Session.activities.isEmpty }

        func toggle(_ entry: Entry, hidden: Bool) async {
            if tracking == entry.id {
                stopped = entry.id
                await endAll()
            } else {
                stopped = nil
                await start(entry, automatic: false, hidden: hidden)
            }
        }

        private func endAll() async {
            for activity in Session.activities { await activity.end(nil, dismissalPolicy: .immediate) }
            tracking = nil
        }

        private func start(_ entry: Entry, automatic: Bool, hidden: Bool) async {
            guard ActivityAuthorizationInfo().areActivitiesEnabled else {
                problem = "Enable Live Activities for Daymark in Settings."
                return
            }
            guard UIApplication.shared.applicationState == .active else { return }
            await endAll()
            let attributes = MeetingActivity(itemID: entry.id, automatic: automatic)
            let state = MeetingActivity.ContentState(entry, now: .now, hideTitle: hidden)
            do {
                _ = try Session.request(
                    attributes: attributes,
                    content: ActivityContent(state: state, staleDate: entry.end), pushType: nil)
                tracking = entry.id
                problem = nil
            } catch { problem = error.localizedDescription }
        }

        func reconcile(_ items: [Entry], lead: Int?, hidden: Bool) {
            pending = (items, lead, hidden)
            guard worker == nil else { return }
            worker = Task {
                defer { worker = nil }
                while let (items, lead, hidden) = pending {
                    pending = nil
                    let now = Date()
                    let eligible = items.filter { $0.canTrack(at: now) }
                    if let activity = Session.activities.first {
                        if let current = eligible.first(where: { $0.id == activity.attributes.itemID }),
                            !activity.attributes.automatic || lead != nil
                        {
                            let state = MeetingActivity.ContentState(current, now: now, hideTitle: hidden)
                            if activity.content.state != state {
                                await activity.update(ActivityContent(state: state, staleDate: current.end))
                            }
                            tracking = current.id
                            continue
                        }
                        await endAll()
                    } else if let tracking {
                        stopped = tracking
                        self.tracking = nil
                    }
                    guard let lead,
                        let next = eligible.filter({
                            $0.id != stopped && $0.start <= now.addingTimeInterval(Double(lead) * 60)
                        })
                        .min(by: { $0.start < $1.start })
                    else { continue }
                    await start(next, automatic: true, hidden: hidden)
                }
            }
        }
    }

    struct LiveSettings: View {
        @Environment(Planner.self) private var plan
        var body: some View {
            Section {
                Picker(
                    "Start automatically",
                    selection: Binding(
                        get: { plan.library.liveLead ?? -1 },
                        set: { minutes in
                            plan.change { $0.liveLead = minutes < 0 ? nil : minutes }
                        })
                ) {
                    Text("Off").tag(-1)
                    Text("At start").tag(0)
                    ForEach([5, 10, 15, 30, 60], id: \.self) { Text("\($0) min before").tag($0) }
                }
                Toggle(
                    "Hide event title",
                    isOn: Binding(
                        get: { plan.library.hideLiveTitle == true },
                        set: { hidden in
                            plan.change { $0.hideLiveTitle = hidden }
                        }))
                if let issue = plan.tracker.problem { Text(issue).foregroundStyle(.secondary) }
            } header: {
                Text("Live Activities")
            } footer: {
                Text(
                    "Start one from an event within the next seven hours, or start automatically while Daymark is open. The Lock Screen shows the title unless hidden."
                )
            }
        }
    }

    struct TrackEvent: View {
        @Environment(Planner.self) private var plan
        let entry: Entry
        var body: some View {
            if !plan.demo && entry.canTrack(at: .now) {
                let tracking = plan.tracker.tracking == entry.id
                Button(tracking ? "End Live Activity" : "Start Live Activity", systemImage: "timer") {
                    Task { await plan.tracker.toggle(entry, hidden: plan.library.hideLiveTitle == true) }
                }
                if let issue = plan.tracker.problem { Text(issue).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
#endif
