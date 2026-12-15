import AppKit
import QuartzCore
import SwiftUI

@main
struct PerformanceRun {
    @MainActor static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let plan = Planner(publishes: false, demo: true)
        let c = plan.c
        let date = c.date(from: DateComponents(year: 2026, month: 7, day: 15))!
        plan.date = date
        let start = plan.range.start
        let sources = (0..<18).map {
            Source(id: "source-\($0)", title: "Calendar \($0)", account: "Demo", rgb: 0x007799, local: true)
        }
        var events = [Entry]()
        let size = 6000
        for i in 0..<size {
            let when = c.at(7 + (i / 545) % 12, on: c.add(i % 545, to: start))
            let task = i % 17 == 0
            let notes =
                i % 3 == 0
                ? "Join at https://meet.google.com/abc-defg-hij. "
                    + String(repeating: "Review the upcoming design milestones and team schedule. ", count: 8) : ""
            events.append(
                Entry(
                    key: String(i), calendar: task ? "tasks" : sources[i % 18].id,
                    title: "\(i%9==0 ? "Planning" : "Team") session \(i)", start: when,
                    end: when.addingTimeInterval(2700), location: "Studio", notes: notes, task: task))
        }
        let stamp = { CACurrentMediaTime() }
        func report(_ label: String, _ samples: [Double]) {
            let sorted = samples.sorted()
            print(
                label, "median", String(format: "%.2f", sorted[sorted.count / 2]), "max",
                String(format: "%.2f", sorted.last!), "ms")
        }
        print("Fixture", events.count, "calendar entries")
        var begin = stamp()
        plan.change {
            $0.items = events
            $0.extra = sources
            $0.sets["Work"] = [sources[0].id, sources[1].id]
        }
        report("initialIndex", [(stamp() - begin) * 1000])
        var checksum = 0
        for name in ["sourceLookup", "settings", "visibility", "reload", "meetings", "quickEntry"] {
            var samples: [Double] = []
            for i in 0..<7 {
                begin = stamp()
                switch name {
                case "sourceLookup": for entry in plan.visible { checksum += plan.source(entry).title.count }
                case "settings": plan.change { $0.fahrenheit = i % 2 == 0 }
                case "visibility": plan.change { $0.hidden = i % 2 == 1 ? [sources[0].id] : [] }
                case "reload": await plan.reload()
                case "meetings": for entry in plan.visible.prefix(150) { if entry.meeting != nil { checksum += 1 } }
                case "quickEntry":
                    var line = ""
                    for char in "Lunch tomorrow 1pm for 45m @ Café Lisboa" {
                        line.append(char)
                        checksum += QuickAdd.parse(line, seed: events[0]).title.count
                    }
                default: break
                }
                samples.append((stamp() - begin) * 1000)
            }
            report(name, samples)
        }
        print("Checksum", checksum)
        precondition(plan.visible.count == size)
        begin = stamp()
        let hits = try await AgendaSearch(term: "planning", tasks: false, revision: plan.revision)
            .run(entries: plan.visible, sources: plan.sourcesByID, calendar: c)
        report("searchWorker", [(stamp() - begin) * 1000])
        precondition(hits.groups.values.reduce(0) { $0 + $1.count } == (size + 8) / 9)
        begin = stamp()
        let archive = try JSONEncoder().encode(plan.library)
        report("encodeLibrary", [(stamp() - begin) * 1000])
        precondition(!archive.isEmpty)
        let rect = NSRect(x: 0, y: 0, width: 1280, height: 800)
        let window = NSWindow(contentRect: rect, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        var opened: URL?
        let hosting = NSHostingView(
            rootView: Desktop().environment(plan).environment(
                \.openURL,
                OpenURLAction { url in
                    opened = url
                    return .handled
                }))
        window.contentView = hosting
        hosting.frame = rect
        window.setFrameOrigin(NSPoint(x: -3000, y: 50))
        window.orderBack(nil)
        // Include layout and display work. Subtract the nominal sleep from
        // samples, keeping any run-loop delays in the reported measurement.
        func paint() {
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
        }
        paint()
        try? await Task.sleep(for: .milliseconds(350))
        for mode in [Mode.week, .month, .agenda, .tasks, .quarter, .year] {
            begin = stamp()
            plan.mode = mode
            paint()
            try? await Task.sleep(for: .milliseconds(10))
            report("show-" + mode.rawValue, [(stamp() - begin) * 1000 - 10])
            var samples: [Double] = []
            for i in 0..<6 {
                begin = stamp()
                plan.step(i % 2 == 0 ? 1 : -1)
                paint()
                try? await Task.sleep(for: .milliseconds(10))
                samples.append((stamp() - begin) * 1000 - 10)
            }
            report("step-" + mode.rawValue, samples)
            // Measure process CPU separately from navigation. An invalidating
            // timeline can keep rendering even when the screen looks still.
            try await Task.sleep(for: .milliseconds(200))
            let startTime = stamp()
            let startCPU = clock()
            try await Task.sleep(for: .milliseconds(1800))
            let used = Double(clock() - startCPU) / Double(CLOCKS_PER_SEC)
            print("idle-" + mode.rawValue, String(format: "%.2f%% CPU", 100 * used / (stamp() - startTime)))
        }
        // Include layout, drawing and toolbar updates in both directions.
        plan.mode = .year
        paint()
        try await Task.sleep(for: .milliseconds(150))
        var toMonth = [Double]()
        var toYear = [Double]()
        var acrossYears = [Double]()
        var uncached = [Double]()
        for i in 0..<7 {
            begin = stamp()
            plan.date = c.add(i, .month, to: c.start(.year, date))
            plan.mode = .month
            paint()
            try await Task.sleep(for: .milliseconds(10))
            toMonth.append((stamp() - begin) * 1000 - 10)
            begin = stamp()
            plan.mode = .year
            paint()
            try await Task.sleep(for: .milliseconds(10))
            toYear.append((stamp() - begin) * 1000 - 10)
            for delta in [1, -1] {
                begin = stamp()
                let previous = plan.date
                plan.step(delta)
                await plan.loadDisplayedYear()
                paint()
                try await Task.sleep(for: .milliseconds(10))
                let elapsed = (stamp() - begin) * 1000 - 10
                if i == 0 && delta == 1 { uncached.append(elapsed) } else { acrossYears.append(elapsed) }
                precondition(plan.date == c.add(delta, .year, to: previous))
                precondition(plan.items(date).isEmpty == (delta == 1))
            }
        }
        report("yearToMonth", toMonth)
        report("monthToYear", toYear)
        report("yearNavigation", acrossYears)
        // Force a new index on each step by refreshing the current year first.
        for delta in [1, -1, 1, -1, 1, -1] {
            await plan.reload()
            begin = stamp()
            plan.step(delta)
            await plan.loadDisplayedYear()
            paint()
            try await Task.sleep(for: .milliseconds(10))
            uncached.append((stamp() - begin) * 1000 - 10)
            precondition(plan.items(date).isEmpty == (delta == 1))
        }
        report("uncachedYear", uncached)
        plan.date = date
        plan.mode = .week
        plan.sidebar = true
        paint()
        try? await Task.sleep(for: .milliseconds(150))
        var samples: [Double] = []
        for term in ["P", "Pl", "Pla", "Plan", "Plann", "Planni", "Planning", "Planning xx", ""] {
            begin = stamp()
            plan.query = term
            paint()
            try? await Task.sleep(for: .milliseconds(10))
            samples.append((stamp() - begin) * 1000 - 10)
        }
        report("typeSearch", samples)
        try? await Task.sleep(for: .milliseconds(400))
        // Check the production Mac hit regions with synthetic events. Nothing is saved.
        if #available(macOS 14.4, *) {
            plan.sidebar = false
            plan.date = date
            plan.mode = .week
            paint()
            func surface(_ root: NSView) -> NSView? {
                if root.identifier?.rawValue == "Daymark.CalendarGrid" { return root }
                for child in root.subviews {
                    if let grid = surface(child) { return grid }
                }
                return nil
            }
            func mouse(_ type: NSEvent.EventType, _ view: NSView, _ point: CGPoint) -> NSEvent {
                NSEvent.mouseEvent(
                    with: type, location: view.convert(point, to: nil), modifierFlags: [],
                    timestamp: stamp(), windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                    clickCount: 1, pressure: 1)!
            }
            let week = surface(hosting)!
            let days = c.days(c.start(.weekOfYear, date), count: 7)
            let x = week.bounds.width / 14
            let startPoint = CGPoint(x: x, y: 7 * 60 + 20)
            week.mouseDown(with: mouse(.leftMouseDown, week, startPoint))
            week.mouseUp(with: mouse(.leftMouseUp, week, startPoint))
            let item = plan.edit!.item
            precondition(item.start == c.at(7, on: days[0]))
            plan.edit = nil
            let row = (week.accessibilityChildren() as! [NSAccessibilityElement]).first {
                $0.accessibilityLabel()?.hasPrefix(item.title + ",") == true
            }!
            let screen = window.convertPoint(toScreen: week.convert(startPoint, to: nil))
            precondition(row.accessibilityFrame().contains(screen), "Accessibility and mouse frames must agree")
            precondition(row.accessibilityPerformPress() && plan.edit?.item == item)
            plan.edit = nil
            let join = (week.accessibilityChildren() as! [NSAccessibilityElement]).first {
                $0.accessibilityLabel()?.hasPrefix("Join via ") == true
            }!
            precondition(join.accessibilityPerformPress() && opened?.host == "meet.google.com")
            let token = plan.dragToken(item)
            precondition(plan.drop([token], on: days[1], quarter: 37))
            precondition(plan.edit?.item.start == c.at(9, 15, on: days[1]))
            plan.edit = nil
            let resizable = days.enumerated().first { _, day in plan.items(day).first?.canResize == true }!
            let edge = CGPoint(x: x * CGFloat(2 * resizable.offset + 1), y: 7 * 60 + 42)
            let moved = CGPoint(x: edge.x, y: edge.y + 15)
            week.mouseDown(with: mouse(.leftMouseDown, week, edge))
            week.mouseDragged(with: mouse(.leftMouseDragged, week, moved))
            week.mouseUp(with: mouse(.leftMouseUp, week, moved))
            precondition(plan.edit?.item.end == c.at(8, on: resizable.element))
            plan.edit = nil
            plan.mode = .year
            paint()
            let year = surface(hosting)!
            let title = CGPoint(x: year.bounds.width / 8, y: 24)
            year.mouseDown(with: mouse(.leftMouseDown, year, title))
            year.mouseUp(with: mouse(.leftMouseUp, year, title))
            precondition(plan.mode == .month && plan.date == c.start(.year, date))
            paint()
            let month = surface(hosting)!
            let rows = month.accessibilityChildren() as! [NSAccessibilityElement]
            let event = rows.first { $0.accessibilityLabel()?.contains(" session ") == true }!
            precondition(event.accessibilityPerformPress() && plan.edit != nil)
            plan.edit = nil
            window.setContentSize(NSSize(width: 720, height: 610))
            for mode in [Mode.month, .quarter, .year, .week, .day] {
                plan.mode = mode
                paint()
                let grid = surface(hosting)!
                precondition(grid.bounds.width > 0 && !(grid.accessibilityChildren() ?? []).isEmpty)
            }
            print("Calendar interactions passed")
        }
        window.orderOut(nil)
    }
}
