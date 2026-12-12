import Foundation

/// Connection and authentication details exchanged via QR code (`akibaru://pair?...`)
/// or manual entry to pair an Akibaru client with an Akibaru macOS host.
public struct PairingPayload: Codable, Equatable, Hashable, Sendable {
    public static let defaultPort: Int = 9847
    public static let urlScheme: String = "akibaru"
    public static let urlHost: String = "pair"

    public let host: String
    public let port: Int
    public let token: String
    public let hostName: String

    public init(
        host: String,
        port: Int = PairingPayload.defaultPort,
        token: String,
        hostName: String
    ) {
        self.host = host
        self.port = port
        self.token = token
        self.hostName = hostName
    }

    /// Encodes this pairing payload into an `akibaru://pair?host=...&port=...&token=...&name=...` URL
    /// suitable for QR code generation.
    public var pairingURL: URL? {
        var components = URLComponents()
        components.scheme = Self.urlScheme
        components.host = Self.urlHost
        components.queryItems = [
            URLQueryItem(name: "host", value: host),
            URLQueryItem(name: "port", value: String(port)),
            URLQueryItem(name: "token", value: token),
            URLQueryItem(name: "name", value: hostName)
        ]
        return components.url
    }

    /// Returns the WebSocket endpoint URL (`ws://<host>:<port>`) for connecting to the host.
    public var webSocketURL: URL? {
        var components = URLComponents()
        components.scheme = "ws"
        components.host = host
        components.port = port
        return components.url
    }

    /// Decodes a `PairingPayload` from an `akibaru://pair?...` URL.
    public init?(url: URL) {
        guard
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            components.scheme?.lowercased() == Self.urlScheme,
            components.host?.lowercased() == Self.urlHost,
            let queryItems = components.queryItems
        else {
            return nil
        }

        let lookup = Dictionary(
            queryItems.compactMap { item -> (String, String)? in
                guard let value = item.value else { return nil }
                return (item.name, value)
            },
            uniquingKeysWith: { _, latest in latest }
        )

        guard
            let host = lookup["host"], !host.isEmpty,
            let token = lookup["token"], !token.isEmpty
        else {
            return nil
        }

        let port: Int
        if let portString = lookup["port"], !portString.isEmpty {
            guard let parsedPort = Int(portString), (1...65535).contains(parsedPort) else {
                return nil
            }
            port = parsedPort
        } else {
            port = Self.defaultPort
        }

        let hostName = lookup["name"] ?? lookup["hostName"] ?? host

        self.init(
            host: host,
            port: port,
            token: token,
            hostName: hostName.isEmpty ? host : hostName
        )
    }

    /// Convenience initializer decoding from a raw URL string.
    public init?(urlString: String) {
        guard let url = URL(string: urlString) else { return nil }
        self.init(url: url)
    }
}
