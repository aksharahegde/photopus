import Foundation
import Security

/// API keys, one for each provider's host. The app is ad-hoc signed, so macOS may ask once after an update before it
/// lets the new build read a key; the user accepted that for now (docs/phases/phase-28.md, "Open question").
enum Keychain {
    static let service = "Photopus AI"

    private static func query(_ host: String, _ service: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: host]
    }

    static func key(for host: String, service: String = service) -> String? {
        var query = query(host, service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// An empty key deletes it.
    @discardableResult
    static func setKey(_ key: String, for host: String, service: String = service) -> Bool {
        let query = query(host, service)
        guard !key.isEmpty else {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = Data(key.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrLabel as String] = "\(service) (\(host))"
            return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }
}
