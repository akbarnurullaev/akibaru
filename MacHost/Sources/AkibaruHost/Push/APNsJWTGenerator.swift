import Foundation
import CryptoKit

public enum APNsJWTError: Error, LocalizedError, Sendable {
    case invalidPrivateKey(String)
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .invalidPrivateKey(let reason):
            return "Invalid APNs .p8 private key: \(reason)"
        case .encodingFailed:
            return "Failed to encode APNs JWT header or claims"
        }
    }
}

/// Generates ES256 JWTs for Apple Push Notification service (APNs) token-based authentication
/// using CryptoKit's `P256.Signing.PrivateKey`.
public final class APNsJWTGenerator: @unchecked Sendable {
    public let keyID: String
    public let teamID: String
    private let privateKey: P256.Signing.PrivateKey

    private let lock = NSLock()
    private var cachedToken: String?
    private var cachedIssuedAt: Date?

    /// APNs tokens are valid for up to 60 minutes; we refresh after 50 minutes.
    public static let tokenRefreshInterval: TimeInterval = 50 * 60

    public init(p8PEM: String, keyID: String, teamID: String) throws {
        self.keyID = keyID
        self.teamID = teamID
        do {
            self.privateKey = try P256.Signing.PrivateKey(pemRepresentation: p8PEM.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            throw APNsJWTError.invalidPrivateKey(error.localizedDescription)
        }
    }

    public init(privateKey: P256.Signing.PrivateKey, keyID: String, teamID: String) {
        self.keyID = keyID
        self.teamID = teamID
        self.privateKey = privateKey
    }

    /// Returns a cached JWT if still fresh, otherwise mints a new one.
    public func validToken(now: Date = Date()) throws -> String {
        lock.lock()
        defer { lock.unlock() }

        if let token = cachedToken,
           let issuedAt = cachedIssuedAt,
           now.timeIntervalSince(issuedAt) < Self.tokenRefreshInterval {
            return token
        }

        let token = try generateToken(issuedAt: now)
        cachedToken = token
        cachedIssuedAt = now
        return token
    }

    /// Mints a fresh ES256 JWT (`header.payload.signature`) with IEEE P1363 64-byte raw ECDSA signature.
    public func generateToken(issuedAt: Date = Date()) throws -> String {
        let header: [String: String] = [
            "alg": "ES256",
            "kid": keyID
        ]
        let iat = Int(issuedAt.timeIntervalSince1970)
        let payload: [String: Any] = [
            "iss": teamID,
            "iat": iat
        ]

        guard let headerData = try? JSONSerialization.data(withJSONObject: header, options: [.sortedKeys]),
              let payloadData = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else {
            throw APNsJWTError.encodingFailed
        }

        let encodedHeader = Self.base64URLEncode(headerData)
        let encodedPayload = Self.base64URLEncode(payloadData)
        let signingInput = "\(encodedHeader).\(encodedPayload)"

        guard let signingData = signingInput.data(using: .utf8) else {
            throw APNsJWTError.encodingFailed
        }

        let signature = try privateKey.signature(for: signingData)
        // JWT ES256 requires raw 64-byte (r || s) IEEE P1363 format, which is CryptoKit's rawRepresentation.
        let encodedSignature = Self.base64URLEncode(signature.rawRepresentation)

        return "\(signingInput).\(encodedSignature)"
    }

    public static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func base64URLDecode(_ string: String) -> Data? {
        var base64 = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 {
            base64.append(String(repeating: "=", count: 4 - remainder))
        }
        return Data(base64Encoded: base64)
    }
}
