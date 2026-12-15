import Foundation

struct ProposedSlot: Codable, Equatable, Hashable, Identifiable, Sendable {
    let start: Int
    let end: Int
    var id: Int { start }
    var date: Date { Date(timeIntervalSince1970: Double(start)) }
    var finish: Date { Date(timeIntervalSince1970: Double(end)) }

    static func choices(_ windows: Set<DateInterval>, minutes: Int, after: Date = .now) -> [Self] {
        guard (1...1440).contains(minutes) else { return [] }
        let seconds = minutes * 60
        var slots = Set<Self>()
        for window in windows {
            var start = Int(ceil(window.start.timeIntervalSince1970))
            let end = Int(window.end.timeIntervalSince1970)
            while start + seconds <= end {
                if Double(start) > after.timeIntervalSince1970 {
                    slots.insert(Self(start: start, end: start + seconds))
                }
                start += seconds
            }
        }
        return slots.sorted { $0.start < $1.start }
    }
}

struct SchedulingPage: Codable, Identifiable, Sendable {
    struct Response: Codable, Sendable {
        let name: String
        let choices: [Int]
    }
    let id: String
    let title: String
    let kind: String
    let selected: Int?
    let slots: [ProposedSlot]
    let replies: [Response]

    func votes(for slot: ProposedSlot) -> [String] {
        replies.filter { $0.choices.contains(slot.start) }.map(\.name)
    }
}

enum SchedulingError: LocalizedError {
    case address, denied, unavailable, conflict
    var errorDescription: String? {
        switch self {
        case .address: "Use the HTTPS origin of your Daymark scheduling server, without a path."
        case .denied: "The scheduling server did not accept the owner key."
        case .conflict: "That time is unavailable. Refresh the page to review bookings."
        case .unavailable: "The server could not confirm the change. Refresh before retrying."
        }
    }

    static func origin(_ input: String) throws -> URL {
        guard let url = URL(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
            url.scheme == "https", url.host?.isEmpty == false, url.user == nil, url.password == nil,
            url.query == nil && url.fragment == nil && (url.path.isEmpty || url.path == "/")
        else { throw Self.address }
        return url
    }
}
