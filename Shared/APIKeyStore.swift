import Foundation
import Security

/// The key pasted in the app wins (stored in the Keychain, shared with the keyboard).
/// Otherwise the key from Config/Secrets.xcconfig is used.
enum APIKeyStore {
    private static let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "SmartKeyboard",
        kSecAttrAccount: "openai-api-key",
    ]

    static var current: String? { savedKey ?? buildKey }

    static var savedKey: String? {
        var item: CFTypeRef?
        let lookup = query.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return clean(String(data: data, encoding: .utf8))
    }

    static var buildKey: String? {
        clean(Bundle.main.object(forInfoDictionaryKey: "OpenAIAPIKey") as? String)
    }

    /// Returns false if the text is not a usable key or the Keychain refused it.
    static func save(_ key: String) -> Bool {
        guard let key = clean(key) else { return false }
        remove()
        let item = query.merging([
            kSecValueData: Data(key.utf8),
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func remove() {
        SecItemDelete(query as CFDictionary)
    }

    static func clean(_ key: String?) -> String? {
        guard let key = key?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty, !key.hasPrefix("YOUR_"), !key.hasPrefix("$(") else { return nil }
        return key
    }
}
