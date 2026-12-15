import Foundation
import Security

final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

struct KeychainItem {
    let service: String
    let account: String
    enum Failure: LocalizedError {
        case access
        var errorDescription: String? { "Daymark could not access its entry in Keychain." }
    }
    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Daymark") + "." + service,
            kSecAttrAccount as String: account,
        ]
    }

    func read() throws -> String {
        var read = query
        read[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(read as CFDictionary, &result) == errSecSuccess,
            let data = result as? Data, let value = String(data: data, encoding: .utf8)
        else { throw Failure.access }
        return value
    }

    func store(_ token: String) throws {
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
            else { throw Failure.access }
        } else if status != errSecSuccess {
            throw Failure.access
        }
    }
    func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.access }
    }
}
