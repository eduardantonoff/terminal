import Foundation
import Security

struct CredentialStore {
    let service: String
    let account: String
    let label: String
    static let saturn = CredentialStore(
        service: "local.lumen.console.saturn", account: "OPENAI_API_KEY", label: "lumen · Saturn API key")
    static let feishu = CredentialStore(
        service: "local.lumen.console.feishu", account: "refresh_token", label: "lumen · Feishu sign-in")

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private func check(_ status: OSStatus) throws {
        guard status != errSecSuccess else { return }
        throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }

    func exists() throws -> Bool {
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        if status == errSecItemNotFound { return false }
        try check(status)
        return true
    }

    func read() throws -> Data? {
        var request = query
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        return result as? Data
    }

    func save(_ key: Data) throws {
        let attributes: [String: Any] = [
            kSecAttrLabel as String: label,
            kSecValueData as String: key,
        ]
        let item = query.merging(attributes) { _, value in value }
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            try check(SecItemUpdate(query as CFDictionary, attributes as CFDictionary))
        } else {
            try check(status)
        }
    }

    func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }
}
