import SwiftUI
import UniformTypeIdentifiers

struct CalendarFile: FileDocument {
    static let type = UTType(filenameExtension: "ics") ?? .plainText
    static var readableContentTypes: [UTType] { [type] }
    var data: Data
    init(_ events: [Entry]) { data = Data(ICalendar.encode(events).utf8) }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct Files: View {
    @Environment(Planner.self) private var plan
    @State private var importing = false
    @State private var exporting = false
    @State private var batch: ICalendar.Batch?
    @State private var message: String?
    @State private var busy = false
    var body: some View {
        Section {
            Button("Import .ics into Personal", systemImage: "square.and.arrow.down") { importing = true }.disabled(
                busy)
            Button("Export Local Events", systemImage: "square.and.arrow.up") { exporting = true }
                .disabled(!plan.library.items.contains { !$0.task })
            if busy { ProgressView() }
            if let message { Text(message).font(.caption) }
        } header: {
            Text("Calendar files")
        } footer: {
            Text(
                "Imports a local copy. Exports all on-device events, including hidden calendars. Tasks and connected accounts are excluded."
            )
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [CalendarFile.type]) { result in
            busy = true
            Task {
                defer { busy = false }
                do {
                    let parsed = try await Self.read(result.get())
                    if parsed.entries.isEmpty {
                        message = "No supported events. Skipped \(parsed.skipped)."
                    } else {
                        batch = parsed
                    }
                } catch { message = error.localizedDescription }
            }
        }
        .confirmationDialog(
            "Import \(batch?.entries.count ?? 0) events? \(batch?.skipped ?? 0) skipped. Existing copies will be duplicated.",
            isPresented: Binding(get: { batch != nil }, set: { if !$0 { batch = nil } }),
            titleVisibility: .visible, presenting: batch
        ) { parsed in
            Button("Import") {
                if plan.change({
                    $0.items += parsed.entries
                    $0.hidden.remove("personal")
                }) {
                    message = "Imported \(parsed.entries.count) events."
                }
            }
        }
        .fileExporter(
            isPresented: $exporting, document: exporting ? CalendarFile(plan.library.items) : nil,
            contentType: CalendarFile.type, defaultFilename: "Daymark.ics"
        ) { result in
            if case .failure(let error) = result { message = error.localizedDescription }
        }
    }
    nonisolated static func read(_ url: URL) async throws -> ICalendar.Batch {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 5_000_000 else { throw CocoaError(.fileReadTooLarge) }
        return ICalendar.decode(try String(contentsOf: url, encoding: .utf8), calendar: "personal")
    }
}
