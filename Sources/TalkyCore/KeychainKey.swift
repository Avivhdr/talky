import Foundation
import Security

/// Where the Anthropic key is kept: the macOS Keychain in the app, memory in tests.
public protocol KeyStorage: AnyObject {
    func read() -> String?
    /// Saves the key, or deletes it when `value` is nil. Returns errSecSuccess or the Keychain error.
    func write(_ value: String?) -> OSStatus
}

/// The key as a generic password in the login Keychain. macOS encrypts it and lets only Talky read it
/// without asking: the app that creates an item is the one app the item trusts.
public final class KeychainStorage: KeyStorage {
    static let service = "dev.talky.Talky"
    static let account = "anthropic-api-key"

    public init() {}

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: Self.service,
         kSecAttrAccount as String: Self.account]
    }

    public func read() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        let key = String(decoding: data, as: UTF8.self)
        return key.isEmpty ? nil : key
    }

    public func write(_ value: String?) -> OSStatus {
        guard let value else {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecItemNotFound ? errSecSuccess : status
        }
        let data = Data(value.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard status == errSecItemNotFound else { return status }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrLabel as String] = "Talky: Anthropic API key"
        return SecItemAdd(add as CFDictionary, nil)
    }
}

/// For tests, so they never touch the real Keychain.
public final class MemoryKeyStorage: KeyStorage {
    public var value: String?
    public init(_ value: String? = nil) { self.value = value }
    public func read() -> String? { value }
    public func write(_ value: String?) -> OSStatus { self.value = value; return errSecSuccess }
}

/// The Anthropic key. Talky reads the Keychain once and keeps the key in memory, so a request reads nothing.
public enum APIKey {
    private static let lock = NSLock()
    private static var _storage: KeyStorage = KeychainStorage()
    /// nil: not read yet. .some(nil): read, and there is no key.
    private static var cached: String??

    /// Tests swap in MemoryKeyStorage. Changing it forgets the copy in memory.
    public static var storage: KeyStorage {
        get { lock.withLock { _storage } }
        set { lock.withLock { _storage = newValue; cached = nil } }
    }

    public static var current: String? {
        lock.withLock {
            if let cached { return cached }
            let key = _storage.read()
            cached = .some(key)
            return key
        }
    }

    /// Saves the key. Empty or nil deletes it. Returns errSecSuccess or the Keychain error.
    @discardableResult
    public static func set(_ key: String?) -> OSStatus {
        let value = key?.trimmingCharacters(in: .whitespacesAndNewlines)
        let clean = (value?.isEmpty ?? true) ? nil : value
        return lock.withLock {
            let status = _storage.write(clean)
            if status == errSecSuccess { cached = .some(clean) }
            return status
        }
    }

    /// Uses a key until Talky quits, without saving it. For a key the Keychain refused to take.
    static func useForThisSession(_ key: String) {
        lock.withLock { cached = .some(key) }
    }

    /// A sentence for a Keychain error.
    static func describe(_ status: OSStatus) -> String {
        let reason = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
        return reason.hasSuffix(".") ? String(reason.dropLast()) : reason
    }
}

/// Talky 0.8 and earlier kept the key and the proxy address in ~/.config/talky/.env.
/// On the first launch after that, the key moves to the Keychain and the address to config.json.
@MainActor
public enum LegacyEnvFile {
    static let movedKey = "movedEnvFileToKeychain"
    static let apiKeyName = "ANTHROPIC_API_KEY"
    static let proxyName = "ANTHROPIC_BASE_URL"

    public static func migrate(config: ConfigStore, defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: movedKey) else { return }
        if let proxy = Env.fileValue(proxyName), config.config.llm.proxyAddress.isEmpty {
            config.config.llm.proxyAddress = proxy
        }
        if let key = Env.fileValue(apiKeyName), APIKey.current == nil {
            guard APIKey.set(key) == errSecSuccess else {
                // Keep the file and try again at the next launch. Pipes still work until then.
                NSLog("Talky: could not move the API key to the Keychain")
                APIKey.useForThisSession(key)
                return
            }
        }
        defaults.set(true, forKey: movedKey)

        // Clean up the old file, but never write through a link: it can point to a file Talky doesn't own,
        // such as a .env in a repo checkout.
        let url = Paths.envFile
        guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == false else { return }
        Env.set(apiKeyName, nil)
        Env.set(proxyName, nil)
        let rest = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        if rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
