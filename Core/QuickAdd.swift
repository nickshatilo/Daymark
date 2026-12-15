import Foundation

enum QuickAdd {
    private enum Pattern {
        private static func compile(_ pattern: String) -> NSRegularExpression {
            try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
        }
        private static let weekdayPattern = #"(?:sun|mon|tue|wed|thu|fri|sat)(?:day|sday|nesday|rsday|urday)?"#
        static let task = compile(#"^(?:(?:todo|task|reminder|remind me to)\b:?|√)\s*"#)
        static let priority = compile(#"(!{1,3})\s*$"#)
        static let alert = compile(#"\balert\s+(\d{1,4})\s*(minutes?|mins?|m|hours?|hrs?|h|days?|d)\b(?:\s+before)?"#)
        static let location = compile(#"\s+@\s*(.+)$"#)
        static let duration = compile(#"\bfor\s+(\d{1,4})\s*(minutes?|mins?|m|hours?|hrs?|h)\b"#)
        static let repeatInterval = compile(#"\bevery\s+(other|[1-9]\d{0,2})\s+(day|week|month|year)s?\b"#)
        static let repeatWord = compile(#"\b(daily|weekly|monthly|yearly|every (?:day|week|month|year))\b"#)
        static let until = compile(#"\buntil\s+(\d{1,2})/(\d{1,2})(?:/(\d{4}))?\b"#)
        static let vacation = compile(
            #"\b(?:from\s+)?(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:tember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\s+(\d{1,2})\s*[-–]\s*(\d{1,2})\b(?!:)"#
        )
        static let multiple = compile(
            #"\b(?:every\s+)?"# + weekdayPattern + #"s?(?:\s*(?:,\s*(?:and\s+)?|and\s+)"# + weekdayPattern
                + #"s?)+\b"#)
        static let relative = compile(#"\b(?:(?:due|by|on)\s+)?(today|tomorrow|tonight|yesterday)\b"#)
        static let weekday = compile(
            #"\b(?:(?:on|due|by)\s+)?(?:(next|every)\s+)?(sun|mon|tue|wed|thu|fri|sat)(?:day|sday|nesday|rsday|urday)?(s)?\b"#
        )
        static let numeric = compile(#"(?<![\d/])\b(?:(?:due|by|on)\s+)?(\d{1,2})/(\d{1,2})(?:/(\d{4}))?\b(?!/)"#)
        static let iso = compile(#"\b(?:on )?(\d{4})-(\d\d)-(\d\d)\b"#)
        static let named = compile(
            #"\b(?:(?:due|by|on) )?(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:tember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\s+(\d{1,2})(?:st|nd|rd|th)?(?:,?\s+(\d{4}))?\b"#
        )
        static let repeatCount = compile(#"\bfor\s+([1-9]\d{0,2})\s+(?:times|occurrences|sessions)\b"#)
        static let allDay = compile(#"\ball[ -]day\b"#)
        static let span = compile(
            #"(?<![\d-])\b(?:(?:from|at)\s+)?([01]?\d|2[0-3])(?::([0-5]\d))?\s*([ap]m)?\s*(?:to|–|-)\s*([01]?\d|2[0-3])(?::([0-5]\d))?\s*([ap]m)?\b"#
        )
        static let time = compile(
            #"\b(?:at\s+|(?=\d{1,2}(?::\d\d|\s*[ap]m)))([01]?\d|2[0-3])(?::([0-5]\d))?(?:\s*([ap]m))?\b"#)
        static let noon = compile(#"\b(?:at )?noon\b"#)
        static let place = compile(#"\s+at\s+([^@]+)$"#)
    }

    /// Only resolve an unambiguous writable destination. Leave unmatched text intact.
    static func draft(_ text: String, seed: Entry, sources: [Source], defaultTask: String) -> Entry {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        func result(_ input: String) -> Entry {
            var item = parse(input, seed: seed)
            if item.task != seed.task { item.calendar = defaultTask }
            return item
        }
        guard let marker = line.range(of: " /", options: .backwards) else { return result(line) }
        let suffix = line[marker.upperBound...].lowercased()
        guard !suffix.isEmpty else { return result(line) }
        var item = result(String(line[..<marker.lowerBound]))
        let matches = sources.filter {
            $0.task == item.task && $0.writable && $0.title.lowercased().hasPrefix(suffix)
        }
        let exact = matches.filter { $0.title.lowercased() == suffix }
        let candidates = exact.isEmpty ? matches : exact
        guard candidates.count == 1, let destination = candidates.first else { return result(line) }
        item.calendar = destination.id
        return item
    }

    /// English, evaluated against the selected day. Relative words always use the clock.
    static func parse(_ text: String, seed: Entry, now: Date = .now, calendar c: Calendar = .planner) -> Entry {
        var item = seed
        var line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var literals = [String: String]()
        for match in line.matches(of: #/["“]([^"”]+)["”]/#).reversed() {
            let placeholder = "Q" + UUID().uuidString.replacingOccurrences(of: "-", with: "") + "Q"
            literals[placeholder] = String(match.1)
            line.replaceSubrange(match.range, with: placeholder)
        }
        func restore(_ string: String) -> String {
            literals.reduce(string) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
        }
        func extract(_ re: NSRegularExpression) -> [String]? {
            guard let match = re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                let range = Range(match.range, in: line)
            else { return nil }
            let parts = (0..<match.numberOfRanges).map { i in
                Range(match.range(at: i), in: line).map { String(line[$0]) } ?? ""
            }
            line.replaceSubrange(range, with: " ")
            return parts
        }
        if extract(Pattern.task) != nil { item.task = true }
        if item.task, let priority = extract(Pattern.priority) {
            item.priority = [1: 9, 2: 5, 3: 1][priority[1].count]
        }
        if let alert = extract(Pattern.alert),
            let value = Int(alert[1])
        {
            let unit = alert[2].lowercased().prefix(1)
            item.alertMinutes = value * (unit == "d" ? 1440 : unit == "h" ? 60 : 1)
        }
        if let location = extract(Pattern.location) {
            item.location = restore(location[1]).trimmingCharacters(in: .whitespaces)
        }
        if let duration = extract(Pattern.duration),
            let value = Int(duration[1])
        {
            item.end = item.start.addingTimeInterval(
                Double(value) * (duration[2].lowercased().hasPrefix("h") ? 3600 : 60))
        }
        let length = item.end.timeIntervalSince(item.start)
        if let pattern = extract(Pattern.repeatInterval) {
            item.repeatInterval = Int(pattern[1]) ?? 2
            item.frequency =
                ["day": .daily, "week": .weekly, "month": .monthly, "year": .yearly][pattern[2].lowercased()] ?? .none
        } else if let repeatWord = extract(Pattern.repeatWord) {
            item.frequency =
                switch repeatWord[1].lowercased() {
                case "daily", "every day": .daily
                case "weekly", "every week": .weekly
                case "monthly", "every month": .monthly
                default: .yearly
                }
        }
        var day = item.start
        let weekdays = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
        let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        func upcoming(_ month: Int, _ number: Int, since base: Date, year: Int? = nil) -> Date? {
            var fields = DateComponents(year: year ?? c.component(.year, from: base), month: month, day: number)
            if year == nil, let date = c.date(from: fields), date < c.startOfDay(for: base) {
                fields.year = (fields.year ?? 0) + 1
            }
            return fields.isValidDate(in: c) ? c.date(from: fields) : nil
        }
        var through: Date?
        let until = extract(Pattern.until)
        if let vacation = extract(Pattern.vacation) {
            if let index = months.firstIndex(of: String(vacation[1].lowercased().prefix(3))),
                let start = upcoming(index + 1, Int(vacation[2]) ?? 0, since: now),
                let end = upcoming(
                    index + 1, Int(vacation[3]) ?? 0, since: start, year: c.component(.year, from: start)),
                end >= start
            {
                day = start
                through = end
                item.allDay = true
            } else {
                line += " " + vacation[0]
            }
        } else if let multiple = extract(Pattern.multiple) {
            let names = multiple[0].lowercased().split { !$0.isLetter }
            let chosen = Set(
                names.compactMap { name in weekdays.firstIndex(of: String(name.prefix(3))).map { $0 + 1 } })
            let today = c.component(.weekday, from: now)
            let offset = chosen.map { ($0 - today + 7) % 7 }.min() ?? 0
            day = c.add(offset, to: now)
            item.frequency = .weekly
            item.extraWeekdays = chosen.subtracting([c.component(.weekday, from: day)])
        } else if let relative = extract(Pattern.relative) {
            day = c.add(["yesterday": -1, "tomorrow": 1][relative[1].lowercased()] ?? 0, to: now)
            if relative[1].lowercased() == "tonight" { item.start = c.at(19, on: day) }
        } else if let weekday = extract(Pattern.weekday),
            let index = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"].firstIndex(of: weekday[2].lowercased())
        {
            let offset = (index + 1 - c.component(.weekday, from: now) + 7) % 7
            day = c.add(offset == 0 && weekday[1].lowercased() == "next" ? 7 : offset, to: now)
            if weekday[1].lowercased() == "every" || !weekday[3].isEmpty { item.frequency = .weekly }
        } else if let numeric = extract(Pattern.numeric) {
            if let date = upcoming(Int(numeric[1]) ?? 0, Int(numeric[2]) ?? 0, since: now, year: Int(numeric[3])) {
                day = date
            } else {
                line += " " + numeric[0]
            }
        } else if let iso = extract(Pattern.iso) {
            let fields = DateComponents(year: Int(iso[1]), month: Int(iso[2]), day: Int(iso[3]))
            if fields.isValidDate(in: c), let date = c.date(from: fields) { day = date } else { line += " " + iso[0] }
        } else if let named = extract(Pattern.named),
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
        if let until {
            if item.frequency != .none,
                let last = upcoming(Int(until[1]) ?? 0, Int(until[2]) ?? 0, since: day, year: Int(until[3])),
                last >= c.startOfDay(for: day)
            {
                item.repeatUntil = c.add(1, to: last).addingTimeInterval(-1)
                item.repeatCount = nil
            } else {
                line += " " + until[0]
            }
        }
        if item.frequency != .none, let limit = extract(Pattern.repeatCount) {
            item.repeatCount = Int(limit[1])
            item.repeatUntil = nil
        }
        var rangeEnd: Date?
        var hour = c.component(.hour, from: item.start)
        var minute = c.component(.minute, from: item.start)
        if extract(Pattern.allDay) != nil {
            item.allDay = true
        } else if let span = extract(Pattern.span) {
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
        } else if let time = extract(Pattern.time) {
            hour = Int(time[1]) ?? hour
            minute = Int(time[2]) ?? 0
            if !time[3].isEmpty { hour = hour % 12 + (time[3].lowercased() == "pm" ? 12 : 0) }
            item.allDay = false
        } else if extract(Pattern.noon) != nil {
            hour = 12
            minute = 0
        }
        item.start = item.allDay ? c.startOfDay(for: day) : c.at(hour, minute, on: day)
        item.end = item.allDay ? c.add(1, to: through ?? item.start) : item.start.addingTimeInterval(length)
        if let rangeEnd { item.end = rangeEnd <= item.start ? c.add(1, to: rangeEnd) : rangeEnd }
        if item.location.isEmpty, let place = extract(Pattern.place) {
            item.location = restore(place[1]).trimmingCharacters(in: .whitespaces)
        }
        item.title = restore(line.split(whereSeparator: \.isWhitespace).joined(separator: " "))
        return item
    }
}
