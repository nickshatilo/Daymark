import Foundation

enum TodoistError: LocalizedError {
    case keychain, invalid, conflict, unavailable, credentials, rateLimit, recurring, missingDate

    var errorDescription: String? {
        switch self {
        case .keychain: "Daymark could not access its Todoist entry in Keychain."
        case .invalid: "Todoist returned an unreadable response. Refresh before making changes."
        case .conflict: "This task changed in Todoist. Refresh and reopen it before editing."
        case .unavailable: "Could not reach Todoist or save the change. Refresh before retrying."
        case .credentials: "Todoist did not accept the API token. Check its permissions."
        case .rateLimit: "Todoist asked Daymark to wait. Try refreshing later."
        case .recurring: "Edit repeating dates in Todoist to preserve the recurrence."
        case .missingDate: "Remove the due date in Todoist."
        }
    }
}

struct TodoistClient: Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, Int)
    private let send: Transport

    init(send: @escaping Transport) { self.send = send }

    struct Page<Element: Decodable>: Decodable {
        let results: [Element]
        let next_cursor: String?
    }
    struct Project: Decodable {
        let id: String
        let name: String
        let is_archived: Bool?
        let is_deleted: Bool?
    }
    struct TaskRecord: Decodable {
        struct Due: Decodable {
            let date: String
            let timezone: String?
            let is_recurring: Bool?
        }
        let id: String
        let project_id: String
        let content: String
        let description: String?
        let checked: Bool?
        let is_deleted: Bool?
        let due: Due?
        func entry() throws -> Entry {
            let allDay = due?.date.count == 10
            var start = Date.distantPast
            if let due {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = allDay ? .current : due.timezone.flatMap(TimeZone.init(identifier:)) ?? .current
                formatter.dateFormat = allDay ? "yyyy-MM-dd" : "yyyy-MM-dd'T'HH:mm:ss"
                let iso = ISO8601DateFormatter()
                let precise = ISO8601DateFormatter()
                precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                guard
                    let date = iso.date(from: due.date) ?? precise.date(from: due.date)
                        ?? formatter.date(from: due.date)
                else { throw TodoistError.invalid }
                start = date
            }
            return Entry(
                key: "todoist:" + id, calendar: "todoist:" + project_id,
                title: content, start: start, end: start.addingTimeInterval(1800), allDay: allDay,
                notes: description ?? "", task: true, done: checked == true, undated: due == nil,
                remote: true, recurring: due?.is_recurring == true)
        }
    }

    private func request(
        _ path: String, cursor: String? = nil, method: String = "GET",
        fields: [String: String]? = nil
    ) async throws -> Data {
        var url = URL(string: "https://api.todoist.com/api/v1/")!.appending(path: path)
        if let cursor { url.append(queryItems: [URLQueryItem(name: "cursor", value: cursor)]) }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = method
        if let fields {
            request.httpBody = try JSONEncoder().encode(fields)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, status) = try await send(request)
        switch status {
        case 200...299: return data
        case 401, 403: throw TodoistError.credentials
        case 404, 409: throw TodoistError.conflict
        case 429: throw TodoistError.rateLimit
        default: throw TodoistError.unavailable
        }
    }

    private func list<T: Decodable>(_ path: String) async throws -> [T] {
        var result: [T] = []
        var cursor: String?
        var visited = Set<String>()
        repeat {
            let data = try await request(path, cursor: cursor)
            let page = try JSONDecoder().decode(Page<T>.self, from: data)
            result += page.results
            cursor = page.next_cursor
            if let cursor, !visited.insert(cursor).inserted { throw TodoistError.invalid }
        } while cursor != nil
        return result
    }

    func read() async throws -> (sources: [Source], items: [Entry]) {
        let projects: [Project] = try await list("projects")
        let tasks: [TaskRecord] = try await list("tasks")
        let sources = projects.filter { $0.is_deleted != true && $0.is_archived != true }.map {
            Source(
                id: "todoist:" + $0.id, title: $0.name, account: "Todoist", rgb: 0xdc4c3e,
                task: true, synchronized: true)
        }
        let ids = Set(sources.map(\.id))
        let items = try tasks.filter { $0.checked != true && $0.is_deleted != true }
            .map { try $0.entry() }.filter { ids.contains($0.calendar) }
        return (sources, items)
    }

    func save(_ item: Entry, original: Entry?, delete: Bool) async throws {
        guard item.task, item.isTodoist else { throw TodoistError.invalid }
        var path = "tasks"
        var fields = ["content": item.trimmedTitle, "description": item.notes]
        if let original {
            guard item.calendar == original.calendar, item.key == original.key, original.key.hasPrefix("todoist:")
            else {
                throw TodoistError.conflict
            }
            let id = String(original.key.dropFirst(8))
            guard !id.isEmpty, id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
            else { throw TodoistError.invalid }
            path += "/" + id
            let latest = try JSONDecoder().decode(TaskRecord.self, from: await request(path))
            guard latest.is_deleted != true, try latest.entry() == original else { throw TodoistError.conflict }
            if delete {
                _ = try await request(path, method: "DELETE")
                return
            }
            if item.done {
                _ = try await request(path + "/close", method: "POST")
                return
            }
        } else {
            guard !delete && !item.done else { throw TodoistError.invalid }
            fields["project_id"] = String(item.calendar.dropFirst(8))
        }
        if item.undated && original?.undated == false { throw TodoistError.missingDate }
        if !item.undated
            && (original?.start != item.start || original?.allDay != item.allDay || original?.undated == true)
        {
            guard original?.recurring != true else { throw TodoistError.recurring }
            if item.allDay {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "yyyy-MM-dd"
                fields["due_date"] = formatter.string(from: item.start)
            } else {
                fields["due_datetime"] = ISO8601DateFormatter().string(from: item.start)
            }
        }
        _ = try await request(path, method: "POST", fields: fields)
    }
}

extension Entry {
    var isTodoist: Bool { calendar.hasPrefix("todoist:") }
}
