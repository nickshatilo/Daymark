import CryptoKit
import Foundation

struct MirrorRule: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    let source: String
    let destination: String
    var days = 14
    var includeAllDay = false
    var copyTitle = false
    var copyLocation = false
    var label = "Blocked Time"

    var prefix: String { "Daymark mirror " + id.uuidString + " " }

    // Hash only the public fields of the destination block. A modified block
    // must not be deleted just because its source time changed.
    func marker(for item: Entry) -> String {
        let fields = [
            item.title, item.location, String(Int(item.start.timeIntervalSince1970)),
            String(Int(item.end.timeIntervalSince1970)), item.allDay ? "1" : "0",
        ]
        let value = fields.map { String($0.utf8.count) + ":" + $0 }.joined()
        return prefix + Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
    }

    func preview(_ entries: [Entry], in range: DateInterval) -> MirrorPreview {
        var wanted = [String: Entry]()
        var existing = [String: Entry]()
        var protected = Set<String>()
        for item in entries
        where !item.task && item.start >= range.start && item.start < range.end && item.end > item.start {
            if item.calendar == source {
                guard !item.notes.hasPrefix("Daymark mirror "), item.declined != true,
                    item.free != true, includeAllDay || !item.allDay
                else { continue }
                var block = Entry(
                    calendar: destination, title: copyTitle ? item.title : label, start: item.start,
                    end: item.end, allDay: item.allDay, location: copyLocation ? item.location : "", zone: item.zone)
                block.notes = marker(for: block)
                block.key = block.notes
                wanted[block.notes] = block
            } else if item.calendar == destination, item.notes.hasPrefix(prefix) {
                guard item.notes == marker(for: item), !item.recurring, item.url.isEmpty,
                    item.guests?.isEmpty != false, item.free != true, existing[item.notes] == nil
                else {
                    protected.insert(item.notes)
                    continue
                }
                existing[item.notes] = item
            }
        }
        let add = wanted.filter { existing[$0.key] == nil && !protected.contains($0.key) }
        let remove = existing.filter { wanted[$0.key] == nil && !protected.contains($0.key) }
        func sorted(_ items: [String: Entry]) -> [Entry] {
            items.values.sorted { $0.start == $1.start ? $0.notes < $1.notes : $0.start < $1.start }
        }
        return MirrorPreview(
            rule: self, range: range, add: sorted(add), remove: sorted(remove), protectedCount: protected.count)
    }
}

struct MirrorPreview: Equatable, Sendable {
    let rule: MirrorRule
    let range: DateInterval
    let add: [Entry]
    let remove: [Entry]
    let protectedCount: Int
}
