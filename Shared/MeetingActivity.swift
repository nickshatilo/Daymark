#if os(iOS)
    import ActivityKit
    import Foundation

    struct MeetingActivity: ActivityAttributes {
        struct ContentState: Codable, Hashable {
            let title: String
            let start: Date
            let end: Date
            let ongoing: Bool

            init(_ entry: Entry, now: Date, hideTitle: Bool) {
                title = hideTitle ? "Calendar event" : String(entry.title.prefix(128))
                start = entry.start
                end = entry.end
                ongoing = entry.start <= now
            }
        }
        let itemID: String
        let automatic: Bool
    }
#endif
