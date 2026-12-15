import Foundation
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

extension Attachment {
    private var directory: URL {
        URL.applicationSupportDirectory.appending(path: "Daymark/Attachments", directoryHint: .isDirectory)
            .appending(path: id.uuidString, directoryHint: .isDirectory)
    }
    var url: URL {
        let safe = name.isEmpty || name == "." || name == ".." || name.contains("/") ? "Attachment" : name
        return directory.appending(component: safe)
    }
    func removeCopy() { try? FileManager.default.removeItem(at: directory) }

    static func copy(_ source: URL) async throws -> Self {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let info = try source.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        guard let size = info.fileSize, size <= 25_000_000 else { throw CocoaError(.fileReadTooLarge) }
        let data = try Data(contentsOf: source)
        guard data.count <= 25_000_000 else { throw CocoaError(.fileReadTooLarge) }
        let file = Self(name: source.lastPathComponent, size: data.count)
        try FileManager.default.createDirectory(at: file.directory, withIntermediateDirectories: true)
        do {
            try data.write(to: file.url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return file
        } catch {
            file.removeCopy()
            throw error
        }
    }
}

/// The editor can disappear temporarily behind Quick Look or a file picker.
/// Release unsaved copies only when the draft itself is discarded.
final class DraftFiles {
    var copies = [Attachment]()
    func keep(_ saved: Set<UUID>) {
        copies.removeAll { saved.contains($0.id) }
    }
    deinit {
        for file in copies { file.removeCopy() }
    }
}

struct AttachmentRows: View {
    @Binding var item: Entry
    let added: DraftFiles
    @Binding var copying: Bool
    @State private var importing = false
    @State private var preview: URL?
    @State private var issue: String?
    @State private var read: Task<Void, Never>?

    var body: some View {
        Section {
            ForEach(item.files ?? []) { file in
                HStack {
                    Button {
                        if FileManager.default.fileExists(atPath: file.url.path) {
                            preview = file.url
                        } else {
                            issue = "This copy is no longer available."
                        }
                    } label: {
                        VStack(alignment: .leading) {
                            Text(file.name).lineLimit(1).truncationMode(.middle)
                            Text(ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.buttonStyle(.borderless)
                    Spacer()
                    ShareLink(item: file.url) { Label("Share copy", systemImage: "square.and.arrow.up") }
                        .buttonStyle(.borderless).labelStyle(.iconOnly)
                    Button("Remove copy", systemImage: "minus.circle", role: .destructive) {
                        item.files?.removeAll { $0.id == file.id }
                    }.labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            }
            if copying {
                ProgressView()
            } else {
                Button("Add Attachment", systemImage: "paperclip") { importing = true }
            }
            if let issue { Text(issue).foregroundStyle(.red) }
        } header: {
            Text("Attachments")
        } footer: {
            Text(
                "Local copies only, up to 25 MB per file. Tap a file for Quick Look. Copies stay out of calendar exports and templates."
            )
        }
        .quickLookPreview($preview)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            copying = true
            issue = nil
            read = Task {
                defer { copying = false }
                do {
                    let file = try await Attachment.copy(result.get())
                    if Task.isCancelled {
                        file.removeCopy()
                        return
                    }
                    added.copies.append(file)
                    item.files = (item.files ?? []) + [file]
                } catch { issue = error.localizedDescription }
            }
        }
        .onDisappear { read?.cancel() }
    }
}
