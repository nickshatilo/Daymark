import SwiftUI

struct MeetingButton: View {
    let item: Entry
    let meeting: Meeting
    var compact = false

    var body: some View {
        TimelineView(.everyMinute) { clock in
            let ready = item.withinJoinWindow(at: clock.date)
            Link(destination: meeting.url) {
                if ready && !compact {
                    Label("Join", systemImage: "video.fill").font(.caption.bold())
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .foregroundStyle(.white).background(.blue, in: Capsule())
                } else {
                    Image(systemName: ready ? "video.fill" : "video").foregroundStyle(Color.accentColor)
                }
            }
            .help("Join via " + meeting.name)
            .accessibilityLabel("Join via " + meeting.name)
        }
    }
}

struct JoinNow: View {
    @Environment(Planner.self) private var plan
    var body: some View {
        TimelineView(.everyMinute) { clock in
            let now = clock.date
            let soon = now.addingTimeInterval(600)
            let tomorrow =
                plan.c.isDate(now, inSameDayAs: soon)
                ? []
                : plan.items(soon).filter {
                    $0.start >= plan.c.startOfDay(for: soon)
                }
            let calls = (plan.items(now) + tomorrow).filter { $0.canJoin(at: now) }
            if !calls.isEmpty {
                VStack(alignment: .leading) {
                    ForEach(calls) { item in
                        HStack {
                            Text(item.title).lineLimit(1)
                            Spacer()
                            if let meeting = item.meeting { MeetingButton(item: item, meeting: meeting) }
                        }
                    }
                }.padding(.horizontal).padding(.vertical, 6)
            }
        }
    }
}
