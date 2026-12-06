import Foundation
import JellyfinMusicCore
import Security
import Testing

/// Exercises the real Keychain inside the hosted app on the simulator. The package's
/// macOS `swift test` can't, because an unsigned test binary has no data-protection keychain.
@Suite("Keychain", .serialized)
@MainActor
struct KeychainTests {
    let store = KeychainSecretStore(service: "com.AC.FinMusic.tests.\(UUID().uuidString)")

    @Test func storesReadsAndRemoves() throws {
        defer { cleanUp() }
        #expect(try store.data(forKey: "a") == nil)
        try store.set(Data("one".utf8), forKey: "a")
        try store.set(Data("two".utf8), forKey: "a")
        try store.set(Data("three".utf8), forKey: "b")
        #expect(try store.data(forKey: "a") == Data("two".utf8))
        #expect(Set(try store.allKeys()) == ["a", "b"])

        try store.remove(forKey: "a")
        #expect(try store.data(forKey: "a") == nil)
        #expect(try store.allKeys() == ["b"])
        try store.remove(forKey: "missing")
    }

    @Test func itemsAreAfterFirstUnlockThisDeviceOnlyAndNotSynchronizable() throws {
        defer { cleanUp() }
        try store.set(Data("token".utf8), forKey: "token.test")
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: store.service,
            kSecAttrAccount as String: "token.test",
            kSecUseDataProtectionKeychain as String: true,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        #expect(SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess)
        let attributes = try #require(result as? [String: Any])
        let accessible = try #require(attributes[kSecAttrAccessible as String])
        #expect(CFEqual(accessible as CFTypeRef, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly))
        let synchronizable = attributes[kSecAttrSynchronizable as String] as? Bool ?? false
        #expect(!synchronizable)
    }

    @Test func removingOneServerLeavesOthersInRealKeychain() async throws {
        defer { cleanUp() }
        try store.set(Data("x".utf8), forKey: "token.serverA.user1")
        try store.set(Data("y".utf8), forKey: "token.serverB.user2")
        try store.remove(forKey: "token.serverB.user2")
        #expect(try store.allKeys() == ["token.serverA.user1"])
    }

    private func cleanUp() {
        for key in (try? store.allKeys()) ?? [] {
            try? store.remove(forKey: key)
        }
    }
}
