import SwiftUI
import UniformTypeIdentifiers
import WidgetKit

#if os(macOS)
    import AppKit
    typealias ShareBase = NSViewController
#else
    import UIKit
    typealias ShareBase = UIViewController
#endif

final class ShareController: ShareBase {
    override func loadView() {
        let form = SharedDraft(context: extensionContext)
        #if os(macOS)
            view = NSHostingView(rootView: form)
            preferredContentSize = CGSize(width: 455, height: 535)
        #else
            let child = UIHostingController(rootView: form)
            view = UIView()
            addChild(child)
            child.view.frame = view.bounds
            child.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(child.view)
            child.didMove(toParent: self)
        #endif
    }
}

struct SharedDraft: View {
    let context: NSExtensionContext?
    @State private var accounts = Accounts()
    @State private var sources = Snapshot()
    @State private var line = ""
    @State private var seed = Entry(start: Date.now.addingTimeInterval(3600), end: Date.now.addingTimeInterval(7200))
    @State private var item = Entry(start: .now, end: .now)
    @State private var busy = true
    @State private var problem: String?
    var choices: [Source] { sources.sources.filter { $0.task == item.task && $0.writable } }

    func choose() {
        let defaultID = item.task ? sources.taskDefault : sources.eventDefault
        item.calendar = choices.first { $0.id == defaultID }?.id ?? choices.first?.id ?? ""
    }

    var body: some View {
        VStack {
            HStack {
                Button("Cancel") { context?.cancelRequest(withError: CocoaError(.userCancelled)) }
                Spacer()
                Text("Add to Daymark").font(.headline)
                Spacer()
                Button("Add") { save() }.disabled(!item.valid || item.calendar.isEmpty || busy)
                    .buttonStyle(.borderedProminent)
            }.padding()
            Form {
                TextField("Quick entry", text: $line).onChange(of: line) { _, value in
                    var base = seed
                    base.task = item.task
                    base.calendar = item.calendar
                    item = QuickAdd.parse(value, seed: base)
                }
                Picker("Type", selection: $item.task) {
                    Text("Event").tag(false)
                    Text("Task").tag(true)
                }
                .pickerStyle(.segmented).onChange(of: item.task) { _, _ in choose() }
                TextField("Title", text: $item.title)
                TextField("Location", text: $item.location)
                if !item.url.isEmpty { Text(item.url).font(.caption).lineLimit(2) }
                if choices.isEmpty && !busy {
                    Button("Connect \(item.task ? "Reminders" : "Calendars")") {
                        Task {
                            do {
                                try await accounts.authorize(tasks: item.task)
                                await load()
                            } catch { problem = error.localizedDescription }
                        }
                    }
                } else {
                    Picker("Save to", selection: $item.calendar) {
                        ForEach(choices) { source in Text("\(source.title) · \(source.account)").tag(source.id) }
                    }
                }
                Toggle("All day", isOn: $item.allDay)
                DatePicker(
                    item.task ? "Due" : "Starts",
                    selection: Binding(
                        get: { item.start },
                        set: { date in
                            let length = item.end.timeIntervalSince(item.start)
                            item.start = date
                            item.end = date.addingTimeInterval(length)
                        }), displayedComponents: item.allDay ? [.date] : [.date, .hourAndMinute])
                if !item.task && !item.allDay { DatePicker("Ends", selection: $item.end, in: item.start...) }
                Picker("Repeat", selection: $item.frequency) {
                    ForEach(Period.allCases, id: \.self) { period in Text(period.rawValue.capitalized).tag(period) }
                }
                if let problem { Text(problem).foregroundStyle(.red) }
            }.formStyle(.grouped)
        }.task {
            let inputs = context?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
            var text = inputs.first?.attributedContentText?.string ?? inputs.first?.attributedTitle?.string ?? ""
            for provider in inputs.flatMap({ $0.attachments ?? [] }) {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    let string: String = await withCheckedContinuation { reply in
                        provider.loadObject(ofClass: NSURL.self) { value, _ in
                            reply.resume(returning: (value as? URL)?.absoluteString ?? "")
                        }
                    }
                    if ["http", "https"].contains(URL(string: string)?.scheme) {
                        seed.url = string
                        if text.isEmpty || text == string { text = URL(string: string)?.host ?? "Web page" }
                    }
                } else if text.isEmpty && provider.canLoadObject(ofClass: NSString.self) {
                    text = await withCheckedContinuation { reply in
                        provider.loadObject(ofClass: NSString.self) { value, _ in
                            reply.resume(returning: value as? String ?? "")
                        }
                    }
                }
            }
            item = seed
            line = String(text.prefix(2048))
            await load()
        }
    }

    func load() async {
        sources = await accounts.destinations()
        choose()
        busy = false
    }
    func save() {
        busy = true
        var value = item
        if value.allDay {
            value.start = Calendar.planner.startOfDay(for: value.start)
            value.end = Calendar.planner.add(1, to: value.start)
        }
        Task {
            do {
                try await accounts.save(value, replacing: nil)
                WidgetCenter.shared.reloadAllTimelines()
                context?.completeRequest(returningItems: nil)
            } catch {
                problem = error.localizedDescription
                busy = false
            }
        }
    }
}
