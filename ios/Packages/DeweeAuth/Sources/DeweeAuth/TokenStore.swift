import Foundation
#if canImport(Security)
import Security
#endif

/// Durable storage for the current sign-in's credentials.
public protocol TokenStore: Sendable {
    func load() throws -> Credentials?
    func save(_ credentials: Credentials) throws
    func clear() throws
}

#if canImport(Security)
/// Keychain-backed store: a generic password item readable after first unlock on this device only,
/// never synced to iCloud Keychain and never restored to another device.
public struct KeychainTokenStore: TokenStore {
    public enum KeychainError: Error, Equatable {
        case unexpectedStatus(OSStatus)
        case corruptItem
    }

    public let service: String
    public let account: String

    public init(service: String = "com.nextlevelbuilder.dewee.session", account: String = "current") {
        self.service = service
        self.account = account
    }

    /// Identifies the item. Uses the data protection keychain on every platform.
    public var identityQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    /// Attributes written with the secret.
    public static var protectionAttributes: [String: Any] {
        [
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecAttrSynchronizable as String: false,
        ]
    }

    public func load() throws -> Credentials? {
        var query = identityQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data, let credentials = try? JSONDecoder().decode(Credentials.self, from: data) else {
                try clear()
                throw KeychainError.corruptItem
            }
            return credentials
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError.unexpectedStatus(status)
        }
    }

    public func save(_ credentials: Credentials) throws {
        let data = try JSONEncoder().encode(credentials)
        var update = Self.protectionAttributes
        update[kSecValueData as String] = data
        let status = SecItemUpdate(identityQuery as CFDictionary, update as CFDictionary)
        switch status {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            var add = identityQuery.merging(update) { _, new in new }
            add[kSecValueData as String] = data
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainError.unexpectedStatus(addStatus) }
        default:
            throw KeychainError.unexpectedStatus(status)
        }
    }

    public func clear() throws {
        let status = SecItemDelete(identityQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }
}
#endif
