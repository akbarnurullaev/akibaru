import Foundation
import Darwin

public struct NetworkAddressInfo: Sendable, Equatable {
    public let address: String
    public let interfaceName: String
    public let isTailscale: Bool

    public init(address: String, interfaceName: String, isTailscale: Bool) {
        self.address = address
        self.interfaceName = interfaceName
        self.isTailscale = isTailscale
    }
}

/// Detects the Mac's preferred IPv4 address for iPhone pairing:
/// prioritizes Tailscale CGNAT addresses (`100.64.0.0/10`), then falls back to local LAN (`en0`, `en1`, etc.).
public enum NetworkInterfaceDetector {
    /// Returns true if an IPv4 string lies within Tailscale's CGNAT range (`100.64.0.0/10`, i.e., `100.64.x.x` - `100.127.x.x`).
    public static func isTailscaleIPv4(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".").compactMap { UInt8($0) }
        guard parts.count == 4 else { return false }
        return parts[0] == 100 && parts[1] >= 64 && parts[1] <= 127
    }

    /// Returns all active non-loopback IPv4 interfaces on this Mac.
    public static func listIPv4Interfaces() -> [NetworkAddressInfo] {
        var ifaddrPointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPointer) == 0, let firstAddr = ifaddrPointer else {
            return []
        }
        defer { freeifaddrs(ifaddrPointer) }

        var results: [NetworkAddressInfo] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr

        while let interface = cursor?.pointee {
            defer { cursor = interface.ifa_next }

            let flags = Int32(interface.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isRunning = (flags & IFF_RUNNING) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            guard isUp, isRunning, !isLoopback,
                  let addr = interface.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET) else {
                continue
            }

            let name = String(cString: interface.ifa_name)
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let status = getnameinfo(
                addr,
                socklen_t(addr.pointee.sa_len),
                &hostname,
                socklen_t(hostname.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard status == 0 else { continue }

            let ip = String(cString: hostname)
            // Skip link-local 169.254.x.x
            if ip.hasPrefix("169.254.") { continue }

            results.append(NetworkAddressInfo(
                address: ip,
                interfaceName: name,
                isTailscale: isTailscaleIPv4(ip)
            ))
        }

        return results
    }

    /// Selects the best IPv4 address for pairing (Tailscale first, then `en0`, then any other LAN IP, then `127.0.0.1`).
    public static func preferredAddress() -> NetworkAddressInfo {
        let all = listIPv4Interfaces()
        if let tailscale = all.first(where: { $0.isTailscale }) {
            return tailscale
        }
        if let en0 = all.first(where: { $0.interfaceName == "en0" }) {
            return en0
        }
        if let en = all.first(where: { $0.interfaceName.hasPrefix("en") }) {
            return en
        }
        if let any = all.first {
            return any
        }
        return NetworkAddressInfo(address: "127.0.0.1", interfaceName: "lo0", isTailscale: false)
    }
}
