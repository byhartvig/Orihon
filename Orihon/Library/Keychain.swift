import Foundation
import Security

/// Keeps the login. It is readable after the first unlock, so a place can be saved while the phone locks.
nonisolated enum Keychain {
    private static var query: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "orihon", kSecAttrAccount: "tokens"] }

    static func save(_ tokens: Tokens) {
        guard let data = try? JSONEncoder().encode(tokens) else { return }
        let value: [CFString: Any] = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        if SecItemUpdate(query as CFDictionary, value as CFDictionary) == errSecItemNotFound {
            SecItemAdd(query.merging(value) { $1 } as CFDictionary, nil)
        }
    }

    static func load() -> Tokens? {
        var result: CFTypeRef?
        guard SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Tokens.self, from: data)
    }

    static func clear() {
        SecItemDelete(query as CFDictionary)
    }
}
