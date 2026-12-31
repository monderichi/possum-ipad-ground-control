// Passwords and API keys in the Keychain of this device.

import Foundation
import Security

enum SecretStore {
    private static func query(_ service: String, _ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    static func load(service: String, account: String) -> String {
        var q = query(service, account)
        q[kSecReturnData] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return "" }
        return String(data: d, encoding: .utf8) ?? ""
    }

    @discardableResult
    static func save(_ s: String, service: String, account: String) -> Bool {
        let status = SecItemDelete(query(service, account) as CFDictionary)
        guard !s.isEmpty else { return status == errSecSuccess || status == errSecItemNotFound }
        var q = query(service, account)
        q[kSecValueData] = Data(s.utf8)
        q[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    // MARK: API keys, which earlier versions kept in UserDefaults under the same name

    static func loadKey(_ name: String) -> String {
        guard let old = UserDefaults.standard.string(forKey: name) else { return load(service: "apiKey", account: name) }
        saveKey(old, name)
        return old
    }

    /// Without a usable Keychain (an unsigned test build) the key stays in UserDefaults, so it is not lost.
    static func saveKey(_ value: String, _ name: String) {
        if save(value, service: "apiKey", account: name) {
            UserDefaults.standard.removeObject(forKey: name)
        } else {
            UserDefaults.standard.set(value, forKey: name)
        }
    }
}
