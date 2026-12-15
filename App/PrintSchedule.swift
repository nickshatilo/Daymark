import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct SchedulePDF: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct ScheduleRow: Identifiable {
    let entry: Entry
    let day: Date
    let source: Source
    var id: String { "\(day.timeIntervalSinceReferenceDate):\(entry.id)" }
}

struct PrintedSchedule: View {
    let rows: [ScheduleRow]
    let heading: String
    let selection: String
    let page: Int
    let total: Int
    let color: Bool
    let size: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(heading).font(.system(size: 22, weight: .semibold))
                Spacer()
                Text(selection).font(.subheadline).foregroundStyle(.secondary)
            }.padding(.bottom, 20)
            Rectangle().frame(height: 1.5)
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                let event = row.entry
                let first = index == 0 || rows[index - 1].day != row.day
                HStack(spacing: 8) {
                    Group {
                        if first {
                            Text(row.day, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day()).bold()
                        } else {
                            Color.clear
                        }
                    }.frame(width: 92, alignment: .leading)
                    Rectangle().fill(color ? row.source.color : .black).frame(width: 3, height: size * 2)
                    VStack(alignment: .leading) {
                        if event.allDay {
                            Text("All day")
                        } else {
                            Text(event.start, style: .time)
                            if !event.task { Text(event.end, style: .time).foregroundStyle(.secondary) }
                        }
                    }.frame(width: 71, alignment: .leading).monospacedDigit()
                    VStack(alignment: .leading, spacing: 2) {
                        Text((event.task ? (event.done ? "☑ " : "☐ ") : "") + event.title)
                            .fontWeight(.semibold).strikethrough(event.done)
                        if !event.location.isEmpty { Text(event.location).foregroundStyle(.secondary) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Text(row.source.title).frame(width: 90, alignment: .trailing).foregroundStyle(.secondary)
                }.frame(height: size * 3.6)
                Rectangle().fill(.black.opacity(0.18)).frame(height: 0.5)
            }
            Spacer(minLength: 0)
            HStack {
                Text("Daymark  ·  " + TimeZone.current.identifier)
                Spacer()
                Text("\(page) / \(total)").monospacedDigit()
            }.font(.caption).foregroundStyle(.secondary)
        }.font(.system(size: size)).lineLimit(1).minimumScaleFactor(0.8)
            .padding(36).frame(width: 612, height: 792).background(.white).foregroundStyle(.black)
            .environment(\.colorScheme, .light)
    }

    @MainActor static func pdf(
        rows: [ScheduleRow], heading: String, selection: String,
        color: Bool, size: CGFloat
    ) throws -> Data {
        guard !rows.isEmpty else { throw CocoaError(.fileWriteUnknown) }
        let count = max(1, Int(635 / (size * 3.6 + 0.5)))
        let total = (rows.count + count - 1) / count
        let buffer = NSMutableData()
        var bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(data: buffer),
            let context = CGContext(consumer: consumer, mediaBox: &bounds, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        for page in 0..<total {
            let slice = Array(rows.dropFirst(page * count).prefix(count))
            let content = PrintedSchedule(
                rows: slice, heading: heading, selection: selection, page: page + 1,
                total: total, color: color, size: size)
            let renderer = ImageRenderer(content: content)
            context.beginPDFPage(nil)
            renderer.render { _, draw in draw(context) }
            context.endPDFPage()
        }
        context.closePDF()
        return buffer as Data
    }
}

struct PrintSchedule: View {
    @Environment(Planner.self) private var plan
    @Environment(\.dismiss) private var dismiss
    @State var start: Date
    @State var through: Date
    @State private var allDay = true
    @State private var timed = true
    @State private var tasks = true
    @State private var color = true
    @State private var size = 11.0
    @State private var export: SchedulePDF?
    @State private var issue: String?
    private var heading: String {
        if start == through { return start.formatted(date: .complete, time: .omitted) }
        return start.formatted(date: .abbreviated, time: .omitted) + " – "
            + through.formatted(date: .abbreviated, time: .omitted)
    }
    private var rows: [ScheduleRow] {
        plan.index.keys.filter { $0 >= start && $0 <= through }.sorted().flatMap { day in
            plan.items(day).compactMap { item -> ScheduleRow? in
                guard item.task ? tasks : (item.allDay ? allDay : timed) else { return nil }
                return ScheduleRow(entry: item, day: day, source: plan.source(item))
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Schedule") {
                    DatePicker(
                        "From", selection: $start, in: plan.range.start...plan.c.add(-1, to: plan.range.end),
                        displayedComponents: .date
                    )
                    .onChange(of: start) { _, value in through = max(value, through) }
                    DatePicker(
                        "Through", selection: $through, in: start...plan.c.add(-1, to: plan.range.end),
                        displayedComponents: .date)
                    LabeledContent("Calendar set", value: plan.selectionName)
                    Toggle("All-day events", isOn: $allDay)
                    Toggle("Timed events", isOn: $timed)
                    Toggle("Dated tasks", isOn: $tasks)
                }
                Section {
                    Toggle("Calendar colors", isOn: $color)
                    Picker("Text size", selection: $size) {
                        Text("Small").tag(9.0)
                        Text("Medium").tag(11.0)
                        Text("Large").tag(14.0)
                    }
                } footer: {
                    Text(
                        "Includes visible titles, times, locations and calendar names. Multi-day events appear on each day."
                    )
                }
                Section {
                    Text("\(rows.count) rows")
                    Button("Export PDF") { generate(printing: false) }
                    #if os(macOS)
                        Button("Print…") { generate(printing: true) }.keyboardShortcut(.defaultAction)
                    #endif
                }.disabled(rows.isEmpty || plan.loading)
                if let issue { Text(issue).foregroundStyle(.red) }
            }.formStyle(.grouped).navigationTitle("Print Schedule")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
        .fileExporter(
            isPresented: Binding(get: { export != nil }, set: { if !$0 { export = nil } }),
            document: export, contentType: .pdf, defaultFilename: "Daymark Schedule"
        ) { result in
            if case .failure(let error) = result { issue = error.localizedDescription }
        }
        #if os(macOS)
            .frame(width: 450, height: 600)
        #endif
    }

    private func generate(printing: Bool) {
        do {
            let data = try PrintedSchedule.pdf(
                rows: rows, heading: heading, selection: plan.selectionName, color: color, size: size)
            #if os(macOS)
                if printing {
                    guard
                        let operation = PDFDocument(data: data)?.printOperation(
                            for: NSPrintInfo.shared, scalingMode: .pageScaleToFit, autoRotate: true)
                    else { throw CocoaError(.fileWriteUnknown) }
                    operation.showsPrintPanel = true
                    operation.run()
                    return
                }
            #endif
            export = SchedulePDF(data)
        } catch { issue = error.localizedDescription }
    }
}
