#if os(iOS)
    import ActivityKit
    import SwiftUI
    import WidgetKit

    struct LiveMeeting: Widget {
        var body: some WidgetConfiguration {
            ActivityConfiguration(for: MeetingActivity.self) { context in
                let state = context.state
                HStack(spacing: 14) {
                    Image(systemName: "calendar").font(.title2).foregroundStyle(.blue)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(state.title).font(.headline).lineLimit(2).privacySensitive()
                        Text(state.start..<state.end, format: .interval.hour().minute()).font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Clock(state: state, stale: context.isStale)
                }.padding().widgetURL(DaymarkRoute.dayURL(state.start))
            } dynamicIsland: { context in
                let state = context.state
                return DynamicIsland {
                    DynamicIslandExpandedRegion(.leading) {
                        Label("Daymark", systemImage: "calendar").foregroundStyle(.cyan)
                    }
                    DynamicIslandExpandedRegion(.trailing) { Clock(state: state, stale: context.isStale) }
                    DynamicIslandExpandedRegion(.bottom) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(state.title).privacySensitive().font(.headline).lineLimit(2)
                            Text(state.start..<state.end, format: .interval.hour().minute()).font(.caption)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
                    }
                } compactLeading: {
                    Image(systemName: "calendar").foregroundStyle(.cyan)
                } compactTrailing: {
                    Text(state.ongoing ? state.end : state.start, style: .time).font(.caption2).monospacedDigit()
                } minimal: {
                    Image(systemName: "calendar").foregroundStyle(.cyan)
                }.widgetURL(DaymarkRoute.dayURL(state.start))
            }
        }

        private struct Clock: View {
            let state: MeetingActivity.ContentState
            let stale: Bool
            var body: some View {
                if stale {
                    Text("Ended").font(.caption)
                } else {
                    VStack(alignment: .trailing) {
                        Text(state.ongoing ? "Ends" : "Starts").font(.caption).foregroundStyle(.secondary)
                        Text(state.ongoing ? state.end : state.start, style: .relative).monospacedDigit()
                            .font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
            }
        }
    }
#endif
