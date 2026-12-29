import Foundation
import Security

public enum CredentialStoreError: LocalizedError, Equatable, Sendable {
    case emptyCredential
    case keychainStatus(OSStatus)
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .emptyCredential:
            "API credential cannot be empty."
        case .keychainStatus(let status):
            "macOS Keychain operation failed (OSStatus \(status))."
        case .encodingFailed:
            "Failed to encode credential as UTF-8."
        }
    }
}

/// Secure credential abstraction (ADR-0016).
public protocol CredentialStore: Sendable {
    func saveAPIKey(_ key: String, for providerID: ProviderID) async throws
    func loadAPIKey(for providerID: ProviderID) async throws -> String?
    func deleteAPIKey(for providerID: ProviderID) async throws
    func hasAPIKey(for providerID: ProviderID) async -> Bool
}

/// Production macOS Keychain-backed credential store.
public actor KeychainCredentialStore: CredentialStore {
    private let service: String

    public init(service: String = "dev.synora.app.credentials") {
        self.service = service
    }

    public func saveAPIKey(_ key: String, for providerID: ProviderID) async throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CredentialStoreError.emptyCredential }
        guard let data = trimmed.data(using: .utf8) else { throw CredentialStoreError.encodingFailed }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: providerID.rawValue
        ]

        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }

        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw CredentialStoreError.keychainStatus(addStatus)
            }
            return
        }

        throw CredentialStoreError.keychainStatus(updateStatus)
    }

    public func loadAPIKey(for providerID: ProviderID) async throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: providerID.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw CredentialStoreError.keychainStatus(status)
        }
        guard let data = item as? Data, let key = String(data: data, encoding: .utf8) else {
            throw CredentialStoreError.encodingFailed
        }
        return key
    }

    public func deleteAPIKey(for providerID: ProviderID) async throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: providerID.rawValue
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CredentialStoreError.keychainStatus(status)
        }
    }

    public func hasAPIKey(for providerID: ProviderID) async -> Bool {
        (try? await loadAPIKey(for: providerID)) != nil
    }
}

/// Ephemeral in-memory credential store exclusively for automated tests.
public actor InMemoryCredentialStore: CredentialStore {
    private var storage: [ProviderID: String] = [:]

    public init(initial: [ProviderID: String] = [:]) {
        self.storage = initial
    }

    public func saveAPIKey(_ key: String, for providerID: ProviderID) async throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CredentialStoreError.emptyCredential }
        storage[providerID] = trimmed
    }

    public func loadAPIKey(for providerID: ProviderID) async throws -> String? {
        storage[providerID]
    }

    public func deleteAPIKey(for providerID: ProviderID) async throws {
        storage.removeValue(forKey: providerID)
    }

    public func hasAPIKey(for providerID: ProviderID) async -> Bool {
        storage[providerID] != nil
    }
}
