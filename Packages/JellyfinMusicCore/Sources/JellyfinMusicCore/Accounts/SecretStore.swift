import Foundation
import Security
import Synchronization

/// Small secrets (tokens, the device ID) keyed by name.
public protocol SecretStore: Sendable {
    func data(forKey key: String) throws -> Data?
    func set(_ data: Data, forKey key: String) throws
    func remove(forKey key: String) throws
    func allKeys() throws -> [String]
}

extension SecretStore {
    func string(forKey key: String) throws -> String? {
        try data(forKey: key).map { String(decoding: $0, as: UTF8.self) }
    }

    func set(_ string: String, forKey key: String) throws {
        try set(Data(string.utf8), forKey: key)
    }
}

struct KeychainError: Error, Equatable, Sendable {
    let status: OSStatus
}

/// Generic-password Keychain items under one service name.
///
/// Items are `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` and not synchronizable, so
/// locked-screen playback keeps working after the first unlock and tokens never leave the
/// device through iCloud Keychain or backups.
public struct KeychainSecretStore: SecretStore {
    public let service: String

    public init(service: String = "com.AC.FinMusic.secrets") {
        self.service = service
    }

    public func data(forKey key: String) throws -> Data? {
        var query = baseQuery(forKey: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess: return result as? Data
        case errSecItemNotFound: return nil
        default: throw KeychainError(status: status)
        }
    }

    public func set(_ data: Data, forKey key: String) throws {
        let status = SecItemAdd(addAttributes(forKey: key, data: data) as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let update: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
            let updateStatus = SecItemUpdate(baseQuery(forKey: key) as CFDictionary, update as CFDictionary)
            guard updateStatus == errSecSuccess else { throw KeychainError(status: updateStatus) }
        } else if status != errSecSuccess {
            throw KeychainError(status: status)
        }
    }

    public func remove(forKey key: String) throws {
        let status = SecItemDelete(baseQuery(forKey: key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }

    public func allKeys() throws -> [String] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecUseDataProtectionKeychain as String: true,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        query[kSecAttrSynchronizable as String] = false
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            let items = result as? [[String: Any]] ?? []
            return items.compactMap { $0[kSecAttrAccount as String] as? String }
        case errSecItemNotFound:
            return []
        default:
            throw KeychainError(status: status)
        }
    }

    /// Identifies one item. Exposed for tests.
    func baseQuery(forKey key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecAttrSynchronizable as String: false,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    /// Attributes of a newly added item. Exposed for tests.
    func addAttributes(forKey key: String, data: Data) -> [String: Any] {
        var attributes = baseQuery(forKey: key)
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return attributes
    }
}

/// In-memory store for tests and previews.
public final class InMemorySecretStore: SecretStore {
    private let items: Mutex<[String: Data]>

    public init(_ items: [String: Data] = [:]) {
        self.items = Mutex(items)
    }

    public func data(forKey key: String) throws -> Data? {
        items.withLock { $0[key] }
    }

    public func set(_ data: Data, forKey key: String) throws {
        items.withLock { $0[key] = data }
    }

    public func remove(forKey key: String) throws {
        _ = items.withLock { $0.removeValue(forKey: key) }
    }

    public func allKeys() throws -> [String] {
        items.withLock { Array($0.keys) }
    }
}
