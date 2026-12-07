import Foundation
import Security

/// Local credential storage for Hue Bridge application keys (`hue-application-key`).
/// Uses an owner-only (`0600`) file in `~/Library/Application Support/Lumen/credentials.json`
/// so ad-hoc signed builds never silently lose bridge credentials when rebuilt, while still
/// falling back to and migrating any existing Keychain entry.
public enum KeychainStore {
    private static let service = "com.lumen.hue.bridge"

    private static var credentialsFileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Lumen", isDirectory: true)
            .appendingPathComponent("credentials.json")
    }

    public static func saveApplicationKey(_ key: String, forBridgeId bridgeId: String) {
        saveToLocalFile(key: key, bridgeId: bridgeId)
        saveToKeychain(key: key, bridgeId: bridgeId)
    }

    public static func loadApplicationKey(forBridgeId bridgeId: String) -> String? {
        if let fileKey = loadFromLocalFile(bridgeId: bridgeId), !fileKey.isEmpty {
            return fileKey
        }
        // Transparent migration from Keychain if present
        if let kcKey = loadFromKeychain(bridgeId: bridgeId), !kcKey.isEmpty {
            saveToLocalFile(key: kcKey, bridgeId: bridgeId)
            return kcKey
        }
        return nil
    }

    public static func deleteApplicationKey(forBridgeId bridgeId: String) {
        deleteFromLocalFile(bridgeId: bridgeId)
        deleteFromKeychain(bridgeId: bridgeId)
    }

    // MARK: - Owner-only (0600) Application Support Credentials File

    static func saveToLocalFile(key: String, bridgeId: String, fileURL: URL? = nil) {
        guard let url = fileURL ?? credentialsFileURL else { return }
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var dict = loadAllFromLocalFile(fileURL: url)
        dict[bridgeId] = key
        guard let data = try? JSONEncoder().encode(dict) else { return }
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func loadFromLocalFile(bridgeId: String, fileURL: URL? = nil) -> String? {
        let dict = loadAllFromLocalFile(fileURL: fileURL ?? credentialsFileURL)
        return dict[bridgeId]
    }

    static func deleteFromLocalFile(bridgeId: String, fileURL: URL? = nil) {
        guard let url = fileURL ?? credentialsFileURL else { return }
        var dict = loadAllFromLocalFile(fileURL: url)
        dict.removeValue(forKey: bridgeId)
        if let data = try? JSONEncoder().encode(dict) {
            try? data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    private static func loadAllFromLocalFile(fileURL: URL?) -> [String: String] {
        guard let url = fileURL,
              let data = try? Data(contentsOf: url),
              let dict = try? JSONDecoder().decode([String: String].self, from: data)
        else { return [:] }
        return dict
    }

    // MARK: - Keychain Fallback

    private static func saveToKeychain(key: String, bridgeId: String) {
        guard let data = key.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: bridgeId
        ]
        SecItemDelete(query as CFDictionary)
        var insert = query
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(insert as CFDictionary, nil)
    }

    private static func loadFromKeychain(bridgeId: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: bridgeId,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let str = String(data: data, encoding: .utf8)
        else { return nil }
        return str
    }

    private static func deleteFromKeychain(bridgeId: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: bridgeId
        ]
        SecItemDelete(query as CFDictionary)
    }
}

public enum LocalBridgePersistence {
    private static let bridgesKey = "lumen.paired.bridges.v2"
    private static let macRulesKey = "lumen.mac.automations.v2"

    public static func saveBridges(_ bridges: [HueBridgeConfig]) {
        if let data = try? JSONEncoder().encode(bridges) {
            UserDefaults.standard.set(data, forKey: bridgesKey)
        }
    }

    public static func loadBridges() -> [HueBridgeConfig] {
        guard let data = UserDefaults.standard.data(forKey: bridgesKey),
              let decoded = try? JSONDecoder().decode([HueBridgeConfig].self, from: data)
        else { return [] }
        return decoded
    }

    public static func saveMacAutomations(_ rules: [AutomationRule]) {
        if let data = try? JSONEncoder().encode(rules) {
            UserDefaults.standard.set(data, forKey: macRulesKey)
        }
    }

    public static func loadMacAutomations() -> [AutomationRule] {
        guard let data = UserDefaults.standard.data(forKey: macRulesKey),
              let decoded = try? JSONDecoder().decode([AutomationRule].self, from: data)
        else { return [] }
        return decoded
    }
}
