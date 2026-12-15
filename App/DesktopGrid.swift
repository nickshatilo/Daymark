#if os(macOS)
    import AppKit
    import SwiftUI
    import CoreText

    /// One backing view for a grid or a whole timed schedule.
    /// Drawing and hit testing share the same rectangles, even after a resize.
    @available(macOS 14.4, *)
    struct DesktopGrid: View {
        @Environment(Planner.self) private var plan
        @Environment(\.layoutDirection) private var direction
        @Environment(\.openURL) private var openURL
        struct Hours {
            let days: [Date]
            let hour: CGFloat
            let now: Date
        }
        var schedule: Hours?

        var body: some View {
            let mode = plan.mode
            let grid = GridSurface(
                plan: plan, mode: mode, date: plan.c.startOfDay(for: plan.date),
                revision: plan.revision, index: plan.index, sources: plan.sourcesByID, weather: plan.forecast,
                fahrenheit: plan.library.fahrenheit == true, rtl: direction == .rightToLeft,
                schedule: schedule, openURL: openURL)
            if schedule != nil {
                grid.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { geo in
                    ScrollView {
                        grid.frame(width: geo.size.width, height: max(geo.size.height, mode == .year ? 637 : 0))
                    }
                }
            }
        }
    }

    @available(macOS 14.4, *)
    private struct GridSurface: NSViewRepresentable {
        let plan: Planner
        let mode: Mode
        let date: Date
        let revision: Int
        let index: [Date: [Entry]]
        let sources: [String: Source]
        let weather: [Date: Forecast]
        let fahrenheit: Bool
        let rtl: Bool
        let schedule: DesktopGrid.Hours?
        let openURL: OpenURLAction

        func makeNSView(context: Context) -> CalendarSurface {
            let view = CalendarSurface(frame: .zero)
            view.identifier = NSUserInterfaceItemIdentifier("Daymark.CalendarGrid")
            view.wantsLayer = true
            view.layer?.contentsFormat = .RGBA8Uint
            view.layerContentsRedrawPolicy = .onSetNeedsDisplay
            if schedule != nil { view.trackSchedule() }
            return view
        }

        func updateNSView(_ view: CalendarSurface, context: Context) {
            // Toolbar and focus changes should not repaint the schedule or interrupt a drag.
            if let old = view.model, old.plan === plan, old.revision == revision,
                old.mode == mode, old.date == date, old.rtl == rtl,
                old.fahrenheit == fahrenheit, old.weather == weather,
                old.schedule?.hour == schedule?.hour, old.schedule?.now == schedule?.now,
                old.schedule?.days == schedule?.days
            {
                return
            }
            view.model = self
        }
    }

    @available(macOS 14.4, *)
    private final class CalendarSurface: NSView, NSDraggingSource, NSViewToolTipOwner {
        enum Action {
            case month, day, select
            case event(Int)
            case join(Meeting)
            case column
        }
        struct Target {
            let frame: CGRect
            let date: Date
            let action: Action
        }

        var model: GridSurface! {
            didSet {
                preview = nil
                hovered = nil
                accessible = nil
                down = nil
                targets.removeAll(keepingCapacity: true)
                needsDisplay = true
            }
        }

        private var targets = [Target]()
        private var entries = [Entry]()
        private var hovered: CGRect?
        private var preview: Entry?
        private var resizingStart: Bool?
        private var camera = [Bool: NSImage]()

        private func event(_ item: Entry) -> Action {
            entries.append(item)
            return .event(entries.count - 1)
        }
        private var accessible: [AccessibleTarget]?
        private var down: (target: Target, point: CGPoint)?
        private var colors = [Int: NSColor]()
        private var months = [Date: [Date]]()
        private let small = NSFont.systemFont(ofSize: 10, weight: .semibold)
        private let bodyFont = NSFont.systemFont(ofSize: 12, weight: .medium)
        private let heading = NSFont.systemFont(ofSize: 13, weight: .bold)
        private let number = NSFont.systemFont(ofSize: 15, weight: .medium)
        private let tinyNumber = NSFont.systemFont(ofSize: 11, weight: .medium)
        private let timeFont = NSFont.systemFont(ofSize: 10)
        private struct LabelKey: Hashable {
            let text: String
            let font: NSFont
        }
        private struct Glyphs {
            let line: CTLine
            let width: CGFloat
        }
        private var glyphs = [LabelKey: Glyphs]()
        private var times = [Date: String]()
        private var symbols: [String] = []

        private func shape(_ text: String, _ font: NSFont) -> Glyphs {
            let key = LabelKey(text: text, font: font)
            if let hit = glyphs[key] { return hit }
            let value = NSAttributedString(
                string: text,
                attributes: [
                    .font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
                ])
            let line = CTLineCreateWithAttributedString(value)
            let result = Glyphs(line: line, width: CTLineGetTypographicBounds(line, nil, nil, nil))
            if glyphs.count >= 1024 { glyphs.removeAll(keepingCapacity: true) }
            glyphs[key] = result
            return result
        }

        override var isFlipped: Bool { true }
        override func setFrameSize(_ newSize: NSSize) {
            let changed = frame.size != newSize
            super.setFrameSize(newSize)
            if changed {
                accessible = nil
                down = nil
                preview = nil
                hovered = nil
                targets.removeAll(keepingCapacity: true)
                needsDisplay = true
            }
        }
        override var acceptsFirstResponder: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            needsDisplay = true
        }

        private func color(_ item: Entry) -> NSColor {
            let rgb = model.sources[item.calendar]?.rgb ?? 0x888888
            if let cached = colors[rgb] { return cached }
            let value = NSColor(
                srgbRed: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
            colors[rgb] = value
            return value
        }

        private func dates(_ month: Date) -> [Date] {
            if let cached = months[month] { return cached }
            if months.count >= 48 { months.removeAll(keepingCapacity: true) }
            let days = model.plan.c.grid(month, fixed: true)
            months[month] = days
            return days
        }

        private func label(
            _ text: String, _ font: NSFont, _ color: NSColor, in rect: CGRect,
            align: NSTextAlignment = .center, strike: Bool = false
        ) {
            guard rect.width > 0, let ctx = NSGraphicsContext.current?.cgContext else { return }
            let shaped = shape(text, font)
            let line: CTLine
            if shaped.width > rect.width {
                guard let short = CTLineCreateTruncatedLine(shaped.line, rect.width, .end, shape("…", font).line)
                else { return }
                line = short
            } else {
                line = shaped.line
            }
            let width = min(rect.width, shaped.width)
            let x = align == .left ? rect.minX : align == .right ? rect.maxX - width : rect.midX - width / 2
            let y = rect.midY + (font.ascender + font.descender) / 2
            color.setFill()
            ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            ctx.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(line, ctx)
            if strike {
                CGRect(x: x, y: rect.midY, width: width, height: 1).fill()
            }
        }

        private func fill(_ rect: CGRect, _ color: NSColor, radius: CGFloat = 0) {
            color.setFill()
            if radius > 0 {
                NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            } else {
                rect.fill(using: .copy)
            }
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let model, bounds.width > 0, bounds.height > 0 else { return }
            targets.removeAll(keepingCapacity: true)
            entries.removeAll(keepingCapacity: true)
            removeAllToolTips()
            if let schedule = model.schedule {
                drawSchedule(schedule)
                return
            }
            symbols = model.plan.c.shortWeekdaySymbols.map { $0.uppercased() }
            let c = model.plan.c
            let first = c.start(.month, model.date)
            let today = c.startOfDay(for: .now)
            if model.mode == .month {
                drawMonth(first, today: today)
            } else {
                let year = model.mode == .year
                let base = c.start(year ? .year : .quarter, first)
                let columns = year ? 4 : 3
                let width = (bounds.width - 16 * CGFloat(columns + 1)) / CGFloat(columns)
                for i in 0..<(year ? 12 : 3) {
                    let column = model.rtl ? columns - 1 - i % columns : i % columns
                    let x = 16 + CGFloat(column) * (width + 16)
                    let y = 16 + CGFloat(i / columns) * 209
                    drawOverview(
                        c.add(i, .month, to: base), today: today, x: x, y: y, width: width,
                        height: year ? 23 : 34)
                }
            }
        }

        private func drawOverview(_ month: Date, today: Date, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat)
        {
            let c = model.plan.c
            let days = dates(month)
            let end = c.add(1, .month, to: month)
            let title = CGRect(x: x, y: y, width: width, height: 20)
            label(
                month.formatted(.dateTime.month(.wide)), heading,
                month <= today && today < end ? .systemRed : .labelColor,
                in: title, align: model.rtl ? .right : .left)
            targets.append(Target(frame: title, date: month, action: .month))
            let w = width / 7
            let selectedWeekday = c.component(.weekday, from: model.date)
            for i in 0..<7 {
                let rect = CGRect(x: x + CGFloat(model.rtl ? 6 - i : i) * w, y: y + 24, width: w, height: 22)
                let weekday = c.component(.weekday, from: days[i])
                label(
                    symbols[weekday - 1], small,
                    weekday == selectedWeekday ? .systemBlue : .secondaryLabelColor, in: rect)
            }
            for (i, date) in days.enumerated() {
                let col = model.rtl ? 6 - i % 7 : i % 7
                let rect = CGRect(
                    x: x + CGFloat(col) * w, y: y + 46 + CGFloat(i / 7) * height, width: w, height: height)
                let selected = date == model.date
                let alpha: CGFloat = date < month || date >= end ? 0.38 : 1
                if selected {
                    let diameter = min(w, height)
                    fill(
                        rect.insetBy(dx: (w - diameter) / 2, dy: (height - diameter) / 2),
                        NSColor.systemBlue.withAlphaComponent(alpha), radius: diameter / 2)
                }
                let ink: NSColor = selected ? .white : date == today ? .systemBlue : .labelColor
                label(
                    String(c.component(.day, from: date)), height == 23 ? tinyNumber : number,
                    ink.withAlphaComponent(alpha), in: rect.offsetBy(dx: 0, dy: -2.5))
                if let items = model.index[date] {
                    let count = min(items.count, 4, max(0, Int(w / 6)))
                    for n in 0..<count {
                        let dot = CGRect(
                            x: rect.midX - 2 + CGFloat(6 * n - (count - 1) * 3),
                            y: rect.midY + height * 0.23, width: 4, height: 4)
                        let dotColor = selected ? NSColor.white : color(items[n])
                        (alpha == 1 ? dotColor : dotColor.withAlphaComponent(alpha)).setFill()
                        NSGraphicsContext.current?.cgContext.fillEllipse(in: dot)
                    }
                }
                targets.append(Target(frame: rect, date: date, action: .day))
            }
        }

        private func drawMonth(_ first: Date, today: Date) {
            let c = model.plan.c
            let days = c.grid(first)
            let end = c.add(1, .month, to: first)
            let width = bounds.width / 7
            let height = (bounds.height - 27) / CGFloat(days.count / 7)
            let leading: NSTextAlignment = model.rtl ? .right : .left
            let trailing: NSTextAlignment = model.rtl ? .left : .right
            let limit = max(1, Int((height - 30) / 19))
            let line = 1 / (window?.backingScaleFactor ?? 1)
            for (i, date) in days.enumerated() {
                let col = model.rtl ? 6 - i % 7 : i % 7
                let rect = CGRect(
                    x: CGFloat(col) * width, y: 27 + CGFloat(i / 7) * height, width: width, height: height)
                targets.append(Target(frame: rect, date: date, action: .select))
                let weekend = c.isDateInWeekend(date)
                if i < 7 {
                    let header = CGRect(x: rect.minX + 10, y: 0, width: width - 20, height: 27)
                    label(
                        symbols[c.component(.weekday, from: date) - 1], heading,
                        weekend ? .secondaryLabelColor : .labelColor, in: header, align: trailing)
                }
                let selected = date == model.date
                if selected || weekend {
                    fill(
                        rect, (selected ? NSColor.systemBlue : NSColor.secondaryLabelColor).withAlphaComponent(0.065))
                }
                fill(CGRect(x: rect.minX, y: rect.minY, width: width, height: line), .separatorColor)
                fill(CGRect(x: rect.minX, y: rect.minY, width: line, height: height), .separatorColor)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current?.cgContext.clip(to: rect)
                if date < first || date >= end { NSGraphicsContext.current?.cgContext.setAlpha(0.48) }
                let long = first == date || date == today || date == end
                let name =
                    long ? date.formatted(.dateTime.month(.abbreviated).day()) : String(c.component(.day, from: date))
                let labelWidth = min(
                    width - 6, long ? (name as NSString).size(withAttributes: [.font: number]).width + 14 : 33)
                let badge = CGRect(
                    x: model.rtl ? rect.minX + 4 : rect.maxX - 4 - labelWidth,
                    y: rect.minY + 3, width: labelWidth, height: 21)
                if selected || date == today {
                    fill(badge, NSColor.systemBlue.withAlphaComponent(selected ? 1 : 0.13), radius: 10.5)
                }
                label(name, number, selected ? .white : date == today ? .systemBlue : .labelColor, in: badge)
                targets.append(Target(frame: badge, date: date, action: .day))
                let info = CGRect(
                    x: model.rtl ? badge.maxX + 2 : rect.minX + 5, y: badge.minY,
                    width: max(0, width - labelWidth - 12), height: 21)
                if let f = model.weather[date], info.width > 18 {
                    let icon = NSImage(systemSymbolName: f.symbol, accessibilityDescription: nil)
                    icon?.draw(in: CGRect(x: info.minX, y: info.midY - 7, width: 16, height: 14))
                    if width > 132 {
                        func temp(_ n: Double) -> Int { Int((model.fahrenheit ? n * 1.8 + 32 : n).rounded()) }
                        label(
                            "\(temp(f.high))°/\(temp(f.low))°", small, .secondaryLabelColor,
                            in: CGRect(x: info.minX + 18, y: info.minY, width: info.width - 18, height: 21),
                            align: .left)
                    }
                    addToolTip(info, owner: self, userData: nil)
                } else if i % 7 == 0 {
                    label(
                        "W\(c.component(.weekOfYear, from: date))", small, .secondaryLabelColor, in: info,
                        align: leading)
                }
                let items = model.index[date] ?? []
                let count = items.count > limit ? limit - 1 : items.count
                for n in 0..<count {
                    let row = CGRect(
                        x: rect.minX + 2, y: rect.minY + 28 + CGFloat(n) * 19, width: width - 4, height: 18)
                    drawRow(items[n], in: row, showTime: width > 132)
                    targets.append(Target(frame: row, date: date, action: event(items[n])))
                    addToolTip(row, owner: self, userData: nil)
                }
                if items.count > count {
                    let row = CGRect(x: rect.minX, y: rect.minY + 28 + CGFloat(count) * 19, width: width, height: 17)
                    label("+\(items.count - count) more", tinyNumber, .secondaryLabelColor, in: row)
                    targets.append(Target(frame: row, date: date, action: .day))
                }
                NSGraphicsContext.restoreGraphicsState()
            }
        }

        private func drawRow(_ item: Entry, in rect: CGRect, showTime: Bool) {
            let rgb = color(item)
            if item.allDay { fill(rect, rgb.withAlphaComponent(0.27), radius: 3) }
            var left = rect.minX + 4
            var right = rect.maxX - 4
            if item.task || !item.allDay {
                let side: CGFloat = item.task ? 10 : 7
                let box = CGRect(
                    x: model.rtl ? right - side : left, y: rect.midY - side / 2, width: side, height: side)
                if item.task {
                    rgb.setStroke()
                    NSBezierPath(roundedRect: box, xRadius: 2, yRadius: 2).stroke()
                } else {
                    fill(box, rgb, radius: side / 2)
                }
                if model.rtl { right -= side + 4 } else { left += side + 4 }
            }
            if showTime && !item.allDay {
                let time = times[item.start] ?? item.start.formatted(date: .omitted, time: .shortened)
                if times.count >= 1024 { times.removeAll(keepingCapacity: true) }
                times[item.start] = time
                let width = shape(time, timeFont).width
                label(
                    time, timeFont, .secondaryLabelColor,
                    in: CGRect(x: model.rtl ? left : right - width, y: rect.minY, width: width, height: rect.height))
                if model.rtl { left += width + 4 } else { right -= width + 4 }
            }
            label(
                item.title, bodyFont, .labelColor,
                in: CGRect(x: left, y: rect.minY, width: right - left, height: rect.height),
                align: model.rtl ? .right : .left, strike: item.done || item.declined == true)
        }

        // MARK: - Day and week

        func trackSchedule() {
            addTrackingArea(
                NSTrackingArea(
                    rect: .zero,
                    options: [.inVisibleRect, .activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited],
                    owner: self, userInfo: nil))
        }

        private func resizable(_ target: Target) -> Entry? {
            guard model.schedule != nil, target.frame.height >= 24, target.frame.width >= 27,
                case .event(let i) = target.action
            else { return nil }
            let item = entries[i]
            return item.canResize && model.sources[item.calendar]?.writable == true ? item : nil
        }

        override func mouseMoved(with event: NSEvent) {
            let target = hit(convert(event.locationInWindow, from: nil))
            let rect = target.flatMap { resizable($0) == nil ? nil : $0.frame }
            if hovered != rect {
                hovered = rect
                needsDisplay = true
            }
        }

        override func mouseExited(with event: NSEvent) {
            if hovered != nil {
                hovered = nil
                needsDisplay = true
            }
        }

        private func quarter(at point: CGPoint) -> Int {
            min(95, max(0, Int(point.y * 4 / (model.schedule?.hour ?? 60))))
        }

        private func drawSchedule(_ schedule: DesktopGrid.Hours) {
            let c = model.plan.c
            let width = bounds.width / CGFloat(schedule.days.count)
            for (i, day) in schedule.days.enumerated() {
                let end = c.add(1, to: day)
                let x = width * CGFloat(model.rtl ? schedule.days.count - 1 - i : i)
                let column = CGRect(x: x, y: 0, width: width, height: bounds.height)
                func y(_ time: Date) -> CGFloat {
                    if time <= day { return 0 }
                    if time >= end { return 24 * schedule.hour }
                    let parts = c.dateComponents([.hour, .minute], from: time)
                    return schedule.hour * (CGFloat(parts.hour ?? 0) + CGFloat(parts.minute ?? 0) / 60)
                }
                targets.append(Target(frame: column, date: day, action: .column))
                if model.date == day { fill(column, NSColor.systemBlue.withAlphaComponent(0.055)) }
                fill(CGRect(x: x, y: 0, width: 0.6, height: bounds.height), .separatorColor)
                let slots = Slot.pack((model.index[day] ?? []).filter { !$0.allDay })
                for slot in slots {
                    let item = slot.entry
                    let w = width / CGFloat(slot.width)
                    let top = y(item.start)
                    let lane = model.rtl ? slot.width - 1 - slot.lane : slot.lane
                    let rect = CGRect(
                        x: x + CGFloat(lane) * w, y: top, width: max(1, w - 1),
                        height: max(17, y(item.end) - top - 1))
                    let target = Target(frame: rect, date: day, action: event(item))
                    targets.append(target)
                    addToolTip(rect, owner: self, userData: nil)
                    drawBlock(item, in: rect, day: day, now: schedule.now)
                    if hovered == rect, resizable(target) != nil {
                        for edge in [item.start >= day ? rect.minY : nil, item.end <= end ? rect.maxY : nil] {
                            if let edge {
                                fill(
                                    CGRect(x: rect.midX - 10, y: edge - 1.5, width: 20, height: 3), color(item),
                                    radius: 1.5)
                            }
                        }
                    }
                }
                if day <= schedule.now && schedule.now < end {
                    let pos = y(schedule.now)
                    fill(CGRect(x: x, y: pos, width: width, height: 1), .systemRed)
                    fill(CGRect(x: x, y: pos - 3, width: 7, height: 7), .systemRed, radius: 3.5)
                }
            }
            if let preview, let down, case .event(let i) = down.target.action {
                let original = entries[i]
                var rect = down.target.frame
                let top = preview.start.timeIntervalSince(original.start) / 3600 * schedule.hour
                rect.origin.y += top
                rect.size.height = max(
                    8, rect.height + preview.end.timeIntervalSince(original.end) / 3600 * schedule.hour - top)
                let ink = color(original)
                fill(rect, ink.withAlphaComponent(0.25), radius: 4)
                ink.setStroke()
                NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).stroke()
                let description =
                    preview.start.formatted(date: .omitted, time: .shortened)
                    + " – " + preview.end.formatted(date: .omitted, time: .shortened)
                let tag = CGRect(x: rect.midX - 55, y: rect.midY - 9, width: 110, height: 18)
                fill(tag, .windowBackgroundColor, radius: 9)
                label(description, small, .labelColor, in: tag)
            }
        }

        private func drawBlock(_ item: Entry, in rect: CGRect, day: Date, now: Date) {
            let ink = color(item)
            fill(rect, ink.withAlphaComponent(0.22), radius: 3)
            fill(
                CGRect(
                    x: model.rtl ? rect.maxX - 2 : rect.minX, y: rect.minY,
                    width: min(2, rect.width), height: rect.height), ink, radius: 1)
            let size: CGFloat = rect.width < 37 ? 9 : rect.width < 77 ? 10 : 12
            var text = rect.insetBy(dx: rect.width < 84 ? 3 : 6, dy: 1)
            if rect.width >= 54, rect.height >= 24, let meeting = item.meeting {
                let ready = item.withinJoinWindow(at: now)
                let box = CGRect(x: model.rtl ? rect.minX : rect.maxX - 22, y: rect.minY, width: 22, height: 22)
                if camera[ready] == nil {
                    camera[ready] = NSImage(
                        systemSymbolName: ready ? "video.fill" : "video", accessibilityDescription: nil)?
                        .withSymbolConfiguration(.init(hierarchicalColor: .controlAccentColor))
                }
                camera[ready]?.draw(in: box.insetBy(dx: 3, dy: 5))
                text.size.width -= 20
                if model.rtl { text.origin.x += 20 }
                targets.append(Target(frame: box, date: day, action: .join(meeting)))
                addToolTip(box, owner: self, userData: nil)
            }
            let line = size + 2
            var top = text.minY
            func write(_ value: String, bold: Bool = false) {
                guard top + line <= rect.maxY else { return }
                let row = CGRect(x: text.minX, y: top, width: text.width, height: line)
                label(
                    value, .systemFont(ofSize: size, weight: bold ? .semibold : .regular), .labelColor, in: row,
                    align: model.rtl ? .right : .left, strike: bold && (item.done || item.declined == true))
                top += line + 1
            }
            if rect.height >= 32 && rect.width >= 44 { write(item.start.formatted(date: .omitted, time: .shortened)) }
            let titleFont = NSFont.systemFont(ofSize: size, weight: .semibold)
            let lines = min(rect.width < 84 ? 4 : 2, Int((rect.maxY - top) / line))
            if lines > 1, text.width > 0, shape(item.title, titleFont).width > text.width {
                let box = CGRect(x: text.minX, y: top, width: text.width, height: CGFloat(lines) * line)
                let title = NSAttributedString(
                    string: item.title, attributes: [.font: titleFont, .foregroundColor: NSColor.labelColor])
                title.draw(with: box, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
                top += box.height
            } else {
                write(item.title, bold: true)
            }
            if rect.height >= 52 && rect.width > 89 && !item.location.isEmpty { write(item.location) }
        }

        private func hit(_ point: CGPoint) -> Target? {
            targets.last { $0.frame.contains(point) }
        }

        private func activate(_ target: Target, doubleClick: Bool = false) {
            let plan = model.plan
            switch target.action {
            case .month:
                plan.date = target.date
                plan.mode = .month
            case .day:
                plan.date = target.date
                plan.mode = .day
            case .select:
                plan.date = target.date
                if doubleClick { plan.create() }
            case .event(let i): plan.open(entries[i])
            case .join(let meeting): model.openURL(meeting.url)
            case .column:
                let quarter = down.map { quarter(at: $0.point) } ?? 36
                plan.create(plan.c.at(quarter / 4, quarter % 4 * 15, on: target.date))
            }
        }

        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            down = hit(point).map { ($0, point) }
            resizingStart = nil
            if let target = down?.target, let item = resizable(target) {
                if point.y <= target.frame.minY + 6 && item.start >= target.date { resizingStart = true }
                if point.y >= target.frame.maxY - 6 && item.end <= model.plan.c.add(1, to: target.date) {
                    resizingStart = false
                }
            }
            window?.makeFirstResponder(self)
        }

        override func mouseUp(with event: NSEvent) {
            defer {
                down = nil
                resizingStart = nil
            }
            if let preview, let down, case .event(let i) = down.target.action {
                self.preview = nil
                needsDisplay = true
                if preview != entries[i] { model.plan.edit = Edit(item: preview, original: entries[i]) }
                return
            }
            guard let down, down.target.frame.contains(convert(event.locationInWindow, from: nil)) else { return }
            activate(down.target, doubleClick: event.clickCount == 2)
        }

        override func keyDown(with event: NSEvent) {
            let plan = model.plan
            switch event.keyCode {
            case 123: plan.date = plan.c.add(model.rtl ? 1 : -1, to: plan.date)
            case 124: plan.date = plan.c.add(model.rtl ? -1 : 1, to: plan.date)
            case 125: plan.date = plan.c.add(7, to: plan.date)
            case 126: plan.date = plan.c.add(-7, to: plan.date)
            case 36, 76: plan.mode = model.mode == .month || model.schedule != nil ? .day : .month
            default: super.keyDown(with: event)
            }
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            guard let target = hit(convert(event.locationInWindow, from: nil)) else { return nil }
            let plan = model.plan
            if case .event(let i) = target.action {
                let entry = entries[i]
                return NSHostingMenu(rootView: ItemActions(item: entry).environment(plan))
            }
            return NSHostingMenu(
                rootView: Group {
                    Button("New Event") {
                        plan.date = target.date
                        plan.create()
                    }
                    Button("New Task") {
                        plan.date = target.date
                        plan.create(task: true)
                    }
                    Button("Show Day") {
                        plan.date = target.date
                        plan.mode = .day
                    }
                })
        }

        func view(
            _ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
            userData data: UnsafeMutableRawPointer?
        ) -> String {
            if let target = hit(point) {
                switch target.action {
                case .event(let i):
                    let item = entries[i]
                    return item.title
                        + (model.schedule == nil
                            ? "" : " · " + item.start.formatted(date: .omitted, time: .shortened))
                case .join(let meeting): return "Join via " + meeting.name
                default: break
                }
            }
            return "Weather by Open-Meteo"
        }

        override func mouseDragged(with event: NSEvent) {
            guard let down, case .event(let i) = down.target.action else { return }
            let item = entries[i]
            let point = convert(event.locationInWindow, from: nil)
            guard hypot(point.x - down.point.x, point.y - down.point.y) >= 3 else { return }
            if let resizingStart, let schedule = model.schedule {
                let steps = Int(((point.y - down.point.y) * 4 / schedule.hour).rounded())
                let next = item.resizing(start: resizingStart, quarters: steps)
                if preview != next {
                    preview = next
                    needsDisplay = true
                }
                return
            }
            self.down = nil
            let row = down.target.frame
            let image = NSImage(size: CGSize(width: min(row.width, 320), height: 20))
            image.lockFocusFlipped(true)
            drawRow(item, in: CGRect(origin: .zero, size: image.size), showTime: row.width > 128)
            image.unlockFocus()
            let drag = NSDraggingItem(pasteboardWriter: model.plan.dragToken(item) as NSString)
            drag.setDraggingFrame(
                CGRect(x: point.x - 12, y: point.y - 10, width: image.size.width, height: image.size.height),
                contents: image)
            beginDraggingSession(with: [drag], event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
            -> NSDragOperation
        {
            context == .withinApplication ? .copy : []
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            registerForDraggedTypes([.string])
        }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            sender.draggingSource == nil ? [] : .copy
        }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            guard let target = hit(convert(sender.draggingLocation, from: nil)),
                let token = sender.draggingPasteboard.string(forType: .string)
            else { return false }
            let point = convert(sender.draggingLocation, from: nil)
            return model.plan.drop(
                [token], on: target.date, quarter: model.schedule == nil ? nil : quarter(at: point))
        }

        private final class AccessibleTarget: NSAccessibilityElement {
            var press: (() -> Void)?
            override func accessibilityPerformPress() -> Bool {
                guard let press else { return false }
                press()
                return true
            }
        }

        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityRole() -> NSAccessibility.Role? { .group }
        override func accessibilityChildren() -> [Any]? {
            if let accessible { return accessible }
            guard !targets.isEmpty else { return [] }
            let children = targets.map { target in
                let child = AccessibleTarget()
                child.setAccessibilityParent(self)
                child.setAccessibilityRole(.button)
                // Accessibility parent space uses a bottom-left origin, even for flipped views.
                var frame = target.frame
                frame.origin.y = bounds.height - frame.maxY
                child.setAccessibilityFrameInParentSpace(frame)
                let name: String
                switch target.action {
                case .join(let meeting): name = "Join via " + meeting.name
                case .column: name = "New event on " + target.date.formatted(date: .complete, time: .omitted)
                case .event(let i):
                    let item = entries[i]
                    name =
                        item.title
                        + (item.allDay ? ", all day" : ", " + item.start.formatted(date: .omitted, time: .shortened))
                case .month: name = target.date.formatted(.dateTime.month(.wide).year())
                case .day, .select:
                    name =
                        target.date.formatted(date: .complete, time: .omitted)
                        + ", \(model.index[target.date]?.count ?? 0) items"
                }
                child.setAccessibilityLabel(name)
                child.press = { [weak self, weak child] in
                    guard let self, let child, accessible?.contains(where: { $0 === child }) == true else { return }
                    activate(target)
                }
                return child
            }
            accessible = children
            return children
        }
    }
#endif
