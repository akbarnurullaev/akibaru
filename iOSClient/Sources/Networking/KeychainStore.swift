import Foundation
import Security

enum KeychainError: Error, LocalizedError {
    case encodingFailed
    case unhandledError(status: OSStatus)

    var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "Failed to encode data for Keychain storage."
        case .unhandledError(let status):
            return "Keychain error (OSStatus \(status))."
        }
    }
}

struct KeychainStore: Sendable {
    let service: String

    init(service: String = "com.akibaru.ios.keychain") {
        self.service = service
    }

    func save<T: Encodable>(_ value: T, forKey key: String) throws {
        let data = try JSONEncoder().encode(value)
        try saveData(data, forKey: key)
    }

    func load<T: Decodable>(_ type: T.Type, forKey key: String) throws -> T? {
        guard let data = try loadData(forKey: key) else {
            return nil
        }
        return try JSONDecoder().decode(type, from: data)
    }

    private func fallbackKey(for key: String) -> String {
        "\(service).\(key)"
    }

    func saveData(_ data: Data, forKey key: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]

        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]

        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var newItem = query
            newItem[kSecValueData as String] = data
            newItem[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(newItem as CFDictionary, nil)
            if addStatus == errSecMissingEntitlement {
                UserDefaults.standard.set(data, forKey: fallbackKey(for: key))
                return
            }
            guard addStatus == errSecSuccess else {
                throw KeychainError.unhandledError(status: addStatus)
            }
        } else if status == errSecMissingEntitlement {
            UserDefaults.standard.set(data, forKey: fallbackKey(for: key))
            return
        } else if status != errSecSuccess {
            throw KeychainError.unhandledError(status: status)
        }
    }

    func loadData(forKey key: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return UserDefaults.standard.data(forKey: fallbackKey(for: key))
        }
        if status == errSecMissingEntitlement {
            return UserDefaults.standard.data(forKey: fallbackKey(for: key))
        }
        guard status == errSecSuccess else {
            throw KeychainError.unhandledError(status: status)
        }
        return item as? Data
    }

    func delete(forKey key: String) throws {
        UserDefaults.standard.removeObject(forKey: fallbackKey(for: key))
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound && status != errSecMissingEntitlement {
            throw KeychainError.unhandledError(status: status)
        }
    }
}
