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
        let hosting = NSHostingView(rootView: Desktop().environment(plan))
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
        window.orderOut(nil)
    }
}
