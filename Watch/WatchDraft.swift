import SwiftUI

struct WatchDraft: View {
    @Environment(\.dismiss) private var dismiss
    @State private var line = ""
    @State private var draft: Entry?
    @State private var issue: String?
    @State private var saving = false
    var body: some View {
        NavigationStack {
            List {
                TextField("Event or task", text: $line)
                if let draft {
                    Text(draft.title).font(.headline)
                    Text(draft.start.formatted(date: .abbreviated, time: draft.allDay ? .omitted : .shortened))
                    if !draft.task && !draft.allDay { Text(draft.end, style: .time) }
                    if !draft.location.isEmpty { Text(draft.location) }
                    if draft.frequency != .none { Text("Repeats " + draft.frequency.rawValue) }
                    Text(draft.task ? "iPhone default reminder list" : "iPhone default calendar").font(.caption)
                    Button(saving ? "Saving…" : "Add") {
                        saving = true
                        Task {
                            issue = await WatchLink.shared.send(.create(draft))
                            saving = false
                            if issue == nil { dismiss() }
                        }
                    }.disabled(!draft.valid || saving)
                } else {
                    Text("Try “Lunch tomorrow at noon” or “Task order prints Friday at 9am”.")
                        .font(.caption)
                }
                if let issue { Text(issue).foregroundStyle(.orange) }
            }.navigationTitle("Quick Entry")
        }.onChange(of: line) { _, value in
            issue = nil
            let c = Calendar.planner
            let start = c.add(1, .hour, to: c.start(.hour, .now))
            draft =
                value.isEmpty
                ? nil : QuickAdd.parse(value, seed: Entry(start: start, end: c.add(1, .hour, to: start)))
        }
    }
}
