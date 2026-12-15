import Foundation

struct CalendarFeed: Identifiable, Codable, Equatable, Sendable {
    let source: Source
    var entries: [Entry]
    var skipped: Int
    var updated: Date
    var etag: String?
    var modified: String?
    var id: String { source.id }

    enum Failure: LocalizedError {
        case address, server, malformed, tooLarge
        var errorDescription: String? {
            switch self {
            case .address: "Use a direct HTTPS or webcal subscription with no username or password."
            case .server: "Unable to download this feed. Check the subscription address."
            case .malformed: "The response was not a supported iCalendar file."
            case .tooLarge: "This calendar exceeds the subscription size limit."
            }
        }
    }

    static func address(_ input: String) throws -> URL {
        guard var parts = URLComponents(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
            ["https", "webcal"].contains(parts.scheme?.lowercased() ?? ""),
            parts.host?.isEmpty == false, parts.user == nil, parts.password == nil, parts.fragment == nil
        else { throw Failure.address }
        parts.scheme = "https"
        guard let url = parts.url else { throw Failure.address }
        return url
    }

    static func parse(_ data: Data, source: Source, now: Date = .now) throws -> Self {
        guard data.count <= 5_000_000 else { throw Failure.tooLarge }
        guard
            let text = String(data: data, encoding: .utf8)?.trimmingCharacters(
                in:
                    CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}"))),
            text.hasPrefix("BEGIN:VCALENDAR"), text.hasSuffix("END:VCALENDAR")
        else { throw Failure.malformed }
        let count = text.components(separatedBy: "BEGIN:VEVENT").count - 1
        guard count <= 10000 else { throw Failure.tooLarge }
        let batch = ICalendar.decode(text, calendar: source.id, stableKeys: true)
        guard batch.entries.count + batch.skipped == count,
            count == 0 || !batch.entries.isEmpty
        else { throw Failure.malformed }
        guard batch.entries.filter({ $0.frequency != .none }).count <= 128,
            batch.entries.allSatisfy({ $0.end.timeIntervalSince($0.start) <= 367 * 86400 })
        else { throw Failure.tooLarge }
        var seen = Set<String>()
        let unique = batch.entries.filter { seen.insert($0.id).inserted }
        return Self(source: source, entries: unique, skipped: count - unique.count, updated: now)
    }

    static func fetch(_ url: URL, source: Source, previous: Self?, session: URLSession) async throws -> Self {
        var request = URLRequest(url: url, timeoutInterval: 25)
        request.setValue("text/calendar, text/plain;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue(previous?.etag, forHTTPHeaderField: "If-None-Match")
        request.setValue(previous?.modified, forHTTPHeaderField: "If-Modified-Since")
        let (bytes, result) = try await session.bytes(for: request)
        guard let response = result as? HTTPURLResponse else { throw Failure.server }
        if response.statusCode == 304, var previous {
            previous.updated = .now
            return previous
        }
        guard response.statusCode == 200 else { throw Failure.server }
        guard response.expectedContentLength <= 5_000_000 else { throw Failure.tooLarge }
        var data = Data()
        for try await byte in bytes {
            if data.count >= 5_000_000 { throw Failure.tooLarge }
            data.append(byte)
        }
        var next = try parse(data, source: source)
        next.etag = response.value(forHTTPHeaderField: "ETag")
        next.modified = response.value(forHTTPHeaderField: "Last-Modified")
        return next
    }
}
