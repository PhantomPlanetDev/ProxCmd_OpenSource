import Foundation
import Security

protocol KeySecretStore {
    func save(_ data: Data, for id: UUID) throws
    func load(for id: UUID) throws -> Data
    func delete(for id: UUID) throws
}

enum KeySecretStoreError: Error {
    case missing
    case keychain(OSStatus)
}

struct KeychainKeySecretStore: KeySecretStore {
    static let defaultService = "dev.singhsoftware.proxcmd.community.keyvault"
    let service: String

    init(service: String = KeychainKeySecretStore.defaultService) {
        self.service = service
    }

    func save(_ data: Data, for id: UUID) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: id.uuidString,
                                    kSecAttrSynchronizable as String: false]
        var newItem = query
        newItem[kSecValueData as String] = data
        let status = SecItemAdd(newItem as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let updated = SecItemUpdate(query as CFDictionary,
                                        [kSecValueData as String: data] as CFDictionary)
            guard updated == errSecSuccess else { throw KeySecretStoreError.keychain(updated) }
        } else if status != errSecSuccess {
            throw KeySecretStoreError.keychain(status)
        }
    }

    func load(for id: UUID) throws -> Data {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: id.uuidString,
                                    kSecAttrSynchronizable as String: false,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { throw KeySecretStoreError.missing }
        guard status == errSecSuccess, let data = result as? Data else {
            throw KeySecretStoreError.keychain(status)
        }
        return data
    }

    func delete(for id: UUID) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: id.uuidString,
                                    kSecAttrSynchronizable as String: false]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeySecretStoreError.keychain(status)
        }
    }
}
