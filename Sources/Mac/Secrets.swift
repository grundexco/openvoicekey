import Security
import LocalAuthentication
import Foundation

enum Secrets {
    private static func query(_ provider: Provider) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "io.github.grundexco.openvoicekey.transcription",
         kSecAttrAccount as String: provider.rawValue,
         kSecAttrSynchronizable as String: false]
    }
    // Check for a saved item without requesting the secret or opening a dialog.
    static func hasKey(_ provider: Provider) -> Bool {
        guard provider != .local else { return false }
        var options = query(provider)
        options[kSecReturnAttributes as String] = true
        let context = LAContext()
        context.interactionNotAllowed = true
        options[kSecUseAuthenticationContext as String] = context
        var attributes: CFTypeRef?
        return SecItemCopyMatching(options as CFDictionary, &attributes) == errSecSuccess
    }
    static func save(_ key: String, for provider: Provider) throws {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard provider != .local, !clean.isEmpty, !clean.contains(where: \.isWhitespace) else {
            throw Problem("Enter a key without spaces.")
        }
        let base = query(provider)
        let fields: [String: Any] = [kSecValueData as String: Data(clean.utf8),
                                     kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let added = SecItemAdd(base.merging(fields, uniquingKeysWith: { _, new in new }) as CFDictionary, nil)
        let status = added == errSecDuplicateItem ? SecItemUpdate(base as CFDictionary, fields as CFDictionary) : added
        guard status == errSecSuccess else { throw Problem("Keychain couldn’t save this key.") }
    }
    static func read(_ provider: Provider) throws -> String {
        var item: CFTypeRef?
        var options = query(provider)
        options[kSecReturnData as String] = true
        guard SecItemCopyMatching(options as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty else {
            throw Problem("Add or unlock your \(provider.rawValue) key in Models.")
        }
        return key
    }
    static func remove(_ provider: Provider) throws {
        let status = SecItemDelete(query(provider) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Problem("Keychain couldn’t remove the key.")
        }
    }
}
