import Foundation
import Security

/// Secrets on the phone. Readable after the first unlock, because the system
/// wakes the app in the background to report who is home.
nonisolated enum Vault {
    private static let service = "com.alfonsobries.app"

    static func set(_ value: String?, for key: String) {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: key]
        SecItemDelete(query as CFDictionary)

        guard let value else { return }

        var item = query
        item[kSecValueData] = Data(value.utf8)
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        read([kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: key])
    }

    /// The session the previous app kept, so updating doesn't sign anyone out.
    static func previousAppToken() -> String? {
        for service in ["app:no-auth", "app"] {
            let account = Data("auth_token".utf8)
            if let token = read([kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]) {
                return token
            }
        }
        return nil
    }

    private static func read(_ query: [CFString: Any]) -> String? {
        var query = query
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne

        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }

        return String(data: data, encoding: .utf8)
    }
}
