import Foundation
import Security

/// Generates, persists, and validates the pairing bearer token.
/// Uses macOS Keychain in production and supports a UserDefaults / ephemeral fallback for tests.
public final class TokenStore: @unchecked Sendable {
    public enum Backend: Sendable {
        case keychain(service: String, account: String)
        case userDefaults(suiteName: String?, key: String)
        case memory
    }

    private let backend: Backend
    private let lock = NSLock()
    private var cachedToken: String?

    public init(
        backend: Backend = .keychain(service: "com.akibaru.host", account: "pairing-token"),
        initialToken: String? = nil
    ) {
        self.backend = backend
        // Test support: a fixed in-memory token (never written to the Keychain).
        if case .memory = backend, let initialToken, !initialToken.isEmpty {
            self.cachedToken = initialToken
        }
    }

    /// Returns the existing token or generates and persists a new cryptographically random token.
    public func loadOrCreateToken() -> String {
        lock.lock()
        defer { lock.unlock() }

        if let cachedToken {
            return cachedToken
        }
        if let stored = readFromBackend(), !stored.isEmpty {
            cachedToken = stored
            return stored
        }
        let generated = Self.generateRandomToken()
        writeToBackend(generated)
        cachedToken = generated
        return generated
    }

    /// Rotates and persists a brand-new random token.
    @discardableResult
    public func rotateToken() -> String {
        lock.lock()
        defer { lock.unlock() }

        let generated = Self.generateRandomToken()
        writeToBackend(generated)
        cachedToken = generated
        return generated
    }

    /// Constant-time comparison to validate a client's bearer token.
    public func validate(token candidate: String) -> Bool {
        let expected = loadOrCreateToken()
        return Self.constantTimeEquals(expected, candidate)
    }

    public static func generateRandomToken(byteCount: Int = 32) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        if status != errSecSuccess {
            for i in 0..<byteCount {
                bytes[i] = UInt8.random(in: 0...255)
            }
        }
        return Data(bytes)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let lhsBytes = Array(lhs.utf8)
        let rhsBytes = Array(rhs.utf8)
        guard lhsBytes.count == rhsBytes.count, !lhsBytes.isEmpty else {
            return false
        }
        var diff: UInt8 = 0
        for i in 0..<lhsBytes.count {
            diff |= lhsBytes[i] ^ rhsBytes[i]
        }
        return diff == 0
    }

    private func readFromBackend() -> String? {
        switch backend {
        case .keychain(let service, let account):
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne
            ]
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            if status == errSecSuccess, let data = item as? Data, let str = String(data: data, encoding: .utf8) {
                return str
            }
            // Fallback to UserDefaults if Keychain is unavailable (e.g. unsigned CLI run)
            return UserDefaults.standard.string(forKey: "\(service).\(account)")

        case .userDefaults(let suiteName, let key):
            let defaults = suiteName.flatMap { UserDefaults(suiteName: $0) } ?? UserDefaults.standard
            return defaults.string(forKey: key)

        case .memory:
            return cachedToken
        }
    }

    private func writeToBackend(_ token: String) {
        switch backend {
        case .keychain(let service, let account):
            guard let data = token.data(using: .utf8) else { return }
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account
            ]
            SecItemDelete(query as CFDictionary)
            var addQuery = query
            addQuery[kSecValueData as String] = data
            let status = SecItemAdd(addQuery as CFDictionary, nil)
            if status != errSecSuccess {
                UserDefaults.standard.set(token, forKey: "\(service).\(account)")
            }

        case .userDefaults(let suiteName, let key):
            let defaults = suiteName.flatMap { UserDefaults(suiteName: $0) } ?? UserDefaults.standard
            defaults.set(token, forKey: key)

        case .memory:
            break
        }
    }
}
