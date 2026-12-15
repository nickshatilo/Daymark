import SwiftUI

struct MeetingButton: View {
    let item: Entry
    var compact = false

    var body: some View {
        if let meeting = item.meeting {
            TimelineView(.everyMinute) { clock in
                let ready = item.canJoin(at: clock.date)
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
}

struct JoinNow: View {
    @Environment(Planner.self) private var plan
    var body: some View {
        TimelineView(.everyMinute) { clock in
            let now = clock.date
            let calls = plan.visible.filter { $0.canJoin(at: now) }
            if !calls.isEmpty {
                VStack(alignment: .leading) {
                    ForEach(calls) { item in
                        HStack {
                            Text(item.title).lineLimit(1)
                            Spacer()
                            MeetingButton(item: item)
                        }
                    }
                }.padding(.horizontal).padding(.vertical, 6)
            }
        }
    }
}
