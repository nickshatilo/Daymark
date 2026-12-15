import Foundation

enum QuickAdd {
    /// English, evaluated against the selected day. Relative words always use the clock.
    static func parse(_ text: String, seed: Entry, now: Date = .now, calendar c: Calendar = .planner) -> Entry {
        var item = seed
        var line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        func extract(_ pattern: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                let match = re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                let range = Range(match.range, in: line)
            else { return nil }
            let parts = (0..<match.numberOfRanges).map { i in
                Range(match.range(at: i), in: line).map { String(line[$0]) } ?? ""
            }
            line.replaceSubrange(range, with: " ")
            return parts
        }
        if extract(#"^(?:todo|task|remind me to)\b:?\s*"#) != nil { item.task = true }
        if let location = extract(#"\s+@\s*(.+)$"#) { item.location = location[1] }
        if let duration = extract(#"\bfor\s+(\d{1,4})\s*(minutes?|mins?|m|hours?|hrs?|h)\b"#),
            let value = Int(duration[1])
        {
            item.end = item.start.addingTimeInterval(
                Double(value) * (duration[2].lowercased().hasPrefix("h") ? 3600 : 60))
        }
        let length = item.end.timeIntervalSince(item.start)
        if let pattern = extract(#"\bevery\s+(other|[1-9]\d{0,2})\s+(day|week|month|year)s?\b"#) {
            item.repeatInterval = Int(pattern[1]) ?? 2
            item.frequency =
                ["day": .daily, "week": .weekly, "month": .monthly, "year": .yearly][pattern[2].lowercased()] ?? .none
        } else if let repeatWord = extract(#"\b(daily|weekly|monthly|yearly|every (?:day|week|month|year))\b"#) {
            item.frequency =
                switch repeatWord[1].lowercased() {
                case "daily", "every day": .daily
                case "weekly", "every week": .weekly
                case "monthly", "every month": .monthly
                default: .yearly
                }
        }
        var day = item.start
        if let relative = extract(#"\b(today|tomorrow|tonight|yesterday)\b"#) {
            day = c.add(["yesterday": -1, "tomorrow": 1][relative[1].lowercased()] ?? 0, to: now)
            if relative[1].lowercased() == "tonight" { item.start = c.at(19, on: day) }
        } else if let weekday = extract(
            #"\b(?:on\s+)?(?:(next|every)\s+)?(sun|mon|tue|wed|thu|fri|sat)(?:day|sday|nesday|rsday|urday)?\b"#),
            let index = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"].firstIndex(of: weekday[2].lowercased())
        {
            let offset = (index + 1 - c.component(.weekday, from: now) + 7) % 7
            day = c.add(offset == 0 && weekday[1].lowercased() == "next" ? 7 : offset, to: now)
            if weekday[1].lowercased() == "every" { item.frequency = .weekly }
        } else if let iso = extract(#"\b(?:on )?(\d{4})-(\d\d)-(\d\d)\b"#) {
            let fields = DateComponents(year: Int(iso[1]), month: Int(iso[2]), day: Int(iso[3]))
            if fields.isValidDate(in: c), let date = c.date(from: fields) { day = date } else { line += " " + iso[0] }
        } else if let named = extract(
            #"\b(?:on )?(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:tember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\s+(\d{1,2})(?:st|nd|rd|th)?(?:,?\s+(\d{4}))?\b"#
        ),
            let month = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
                .firstIndex(of: String(named[1].lowercased().prefix(3)))
        {
            let year = Int(named[3]) ?? c.component(.year, from: now)
            var fields = DateComponents(year: year, month: month + 1, day: Int(named[2]))
            if named[3].isEmpty, let projected = c.date(from: fields), projected < c.startOfDay(for: now) {
                fields.year = year + 1
            }
            if fields.isValidDate(in: c), let date = c.date(from: fields) {
                day = date
            } else {
                line += " " + named[0]
            }
        }
        if item.frequency != .none, let limit = extract(#"\bfor\s+([1-9]\d{0,2})\s+(?:times|occurrences|sessions)\b"#) {
            item.repeatCount = Int(limit[1])
            item.repeatUntil = nil
        }
        var rangeEnd: Date?
        var hour = c.component(.hour, from: item.start)
        var minute = c.component(.minute, from: item.start)
        if extract(#"\ball[ -]day\b"#) != nil {
            item.allDay = true
        } else if let span = extract(
            #"(?<![\d-])\b(?:(?:from|at)\s+)?([01]?\d|2[0-3])(?::([0-5]\d))?\s*([ap]m)?\s*(?:to|–|-)\s*([01]?\d|2[0-3])(?::([0-5]\d))?\s*([ap]m)?\b"#
        ) {
            func clock(_ digits: String, _ ampm: String) -> Int {
                let h = Int(digits) ?? 0
                return ampm.isEmpty ? h : h % 12 + (ampm.lowercased() == "pm" ? 12 : 0)
            }
            hour = clock(span[1], span[3])
            minute = Int(span[2]) ?? 0
            let last = clock(span[4], span[6])
            if span[3].isEmpty && span[6].lowercased() == "pm" && hour + 12 <= last { hour += 12 }
            if span[6].isEmpty && span[3].isEmpty && hour < 12 && last < hour && last < 8 {
                rangeEnd = c.at(last + 12, Int(span[5]) ?? 0, on: day)
            } else {
                rangeEnd = c.at(last, Int(span[5]) ?? 0, on: day)
            }
            item.allDay = false
        } else if let time = extract(
            #"\b(?:at\s+|(?=\d{1,2}(?::\d\d|\s*[ap]m)))([01]?\d|2[0-3])(?::([0-5]\d))?(?:\s*([ap]m))?\b"#)
        {
            hour = Int(time[1]) ?? hour
            minute = Int(time[2]) ?? 0
            if !time[3].isEmpty { hour = hour % 12 + (time[3].lowercased() == "pm" ? 12 : 0) }
            item.allDay = false
        } else if extract(#"\b(?:at )?noon\b"#) != nil {
            hour = 12
            minute = 0
        }
        item.start = item.allDay ? c.startOfDay(for: day) : c.at(hour, minute, on: day)
        item.end = item.allDay ? c.add(1, to: item.start) : item.start.addingTimeInterval(length)
        if let rangeEnd { item.end = rangeEnd <= item.start ? c.add(1, to: rangeEnd) : rangeEnd }
        item.title = line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return item
    }
}
