import Security
import SwiftUI

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

actor TodoistAccount {
    private let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Daymark") + ".todoist",
            kSecAttrAccount as String: "api-v1",
        ]
    }

    private func client(_ token: String) -> TodoistClient {
        let session = self.session
        return TodoistClient { request in
            var request = request
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }

    private func connected() throws -> TodoistClient {
        var read = query
        read[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(read as CFDictionary, &result) == errSecSuccess,
            let data = result as? Data, let value = String(data: data, encoding: .utf8)
        else { throw TodoistError.keychain }
        return client(value)
    }

    func connect(_ token: String) async throws -> Snapshot {
        guard !token.isEmpty, !token.contains(where: \.isWhitespace) else { throw TodoistError.credentials }
        let result = try await client(token).read()
        var insert = query
        #if os(iOS)
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        #endif
        insert[kSecValueData as String] = Data(token.utf8)
        let status = SecItemAdd(insert as CFDictionary, nil)
        if status == errSecDuplicateItem {
            guard
                SecItemUpdate(query as CFDictionary, [kSecValueData as String: Data(token.utf8)] as CFDictionary)
                    == errSecSuccess
            else { throw TodoistError.keychain }
        } else if status != errSecSuccess {
            throw TodoistError.keychain
        }
        return Snapshot(sources: result.sources, entries: result.items)
    }
    func disconnect() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw TodoistError.keychain }
    }
    func load() async throws -> Snapshot {
        let result = try await connected().read()
        return Snapshot(sources: result.sources, entries: result.items)
    }
    func save(_ item: Entry, original: Entry?, delete: Bool) async throws {
        try await connected().save(item, original: original, delete: delete)
    }
}

struct TodoistSettings: View {
    @Environment(Planner.self) private var plan
    @State private var input = ""
    @State private var connecting = false
    var body: some View {
        Section {
            if plan.library.todoist == true {
                Text("\(plan.external.sources.count) projects · \(plan.external.entries.count) active tasks")
                Button("Disconnect Todoist", role: .destructive) {
                    Task { await plan.disconnectTodoist() }
                }
            } else {
                SecureField("Personal API token", text: $input)
                Button(connecting ? "Connecting…" : "Connect Todoist") {
                    connecting = true
                    let token = input.trimmingCharacters(in: .whitespacesAndNewlines)
                    input = ""
                    Task {
                        await plan.connectTodoist(token)
                        connecting = false
                    }
                }.disabled(connecting || input.isEmpty)
            }
            if let error = plan.todoistIssue { Text(error).font(.caption).foregroundStyle(.orange) }
        } header: {
            Text("Todoist")
        } footer: {
            Text(
                "Use the token under Todoist Settings → Integrations → Developer. It stays in this device’s Keychain. Daymark reads active tasks and projects and sends edits to Todoist. Disconnecting leaves tasks on the server."
            )
        }
    }
}
