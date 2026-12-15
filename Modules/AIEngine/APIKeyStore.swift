import Foundation
import Security

/// Range les clés d'API des serveurs d'IA dans le Trousseau de macOS
/// (jamais dans les réglages ni dans un fichier).
public enum APIKeyStore {
    static let service = "BetterCoding.AIServer"

    private static func query(for serverID: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: serverID,
        ]
    }

    /// Clé enregistrée pour ce serveur, ou `nil`.
    public static func key(for serverID: String) -> String? {
        var query = query(for: serverID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        let key = String(decoding: data, as: UTF8.self)
        return key.isEmpty ? nil : key
    }

    /// Enregistre (ou efface, si `key` est vide) la clé de ce serveur.
    @discardableResult
    public static func setKey(_ key: String?, for serverID: String) -> Bool {
        let key = key?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let query = query(for: serverID)
        guard !key.isEmpty else {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = Data(key.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrLabel as String] = "BetterCoding – clé d'API"
            return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    /// Vrai si une clé est enregistrée (sans la lire).
    public static func hasKey(for serverID: String) -> Bool {
        var query = query(for: serverID)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }
}
