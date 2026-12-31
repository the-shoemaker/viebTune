import Foundation
import Security

enum Keychain {
    private static func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: AppInfo.id, kSecAttrAccount: account]
    }

    static func read(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String?, _ account: String) {
        guard let value else { SecItemDelete(query(account) as CFDictionary); return }
        // Changed in place: taken out first, it would be lost if it couldn't be put back.
        var new: [CFString: Any] = [kSecValueData: Data(value.utf8)]
        #if !os(macOS)
        new[kSecAttrAccessible] = readable
        #endif
        guard SecItemUpdate(query(account) as CFDictionary, new as CFDictionary) == errSecItemNotFound else { return }
        SecItemAdd(query(account).merging(new) { $1 } as CFDictionary, nil)
    }

    #if !os(macOS)
    /// Also with the screen locked, once the iPhone was unlocked after starting: music goes on and downloads arrive in a pocket.
    private static let readable = kSecAttrAccessibleAfterFirstUnlock

    /// What versions before this one put in could only be read while the iPhone was unlocked.
    static func openWhileLocked() {
        let all: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: AppInfo.id]
        SecItemUpdate(all as CFDictionary, [kSecAttrAccessible: readable] as CFDictionary)
    }
    #endif
}
