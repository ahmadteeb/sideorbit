import Combine
import Foundation
#if canImport(Darwin)
import Darwin
#endif

public struct NetworkInterface: Equatable, Sendable {
    public let name: String
    public let isUp: Bool
    public let ipv4: String?

    public init(name: String, isUp: Bool, ipv4: String?) {
        self.name = name
        self.isUp = isUp
        self.ipv4 = ipv4
    }
}

public enum VPNProbe {
    /// A tunnel interface with an IPv4 address is up. iOS keeps system `utun`
    /// interfaces that only have IPv6, so requiring IPv4 skips those.
    /// shortcut: any VPN with an IPv4 tunnel passes, not only LocalDevVPN; replace
    /// with minimuxer's own probe once the device connection is wired and testable.
    public static func isTunnelUp(_ interfaces: [NetworkInterface]) -> Bool {
        interfaces.contains { $0.name.hasPrefix("utun") && $0.isUp && $0.ipv4 != nil }
    }

    /// The URL that asks LocalDevVPN to turn on and return to Orbit (D31).
    public static let enableURL = URL(string: "localdevvpn://enable?scheme=orbit")!

    public static func systemInterfaces() -> [NetworkInterface] {
        #if canImport(Darwin)
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var found: [String: NetworkInterface] = [:]
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            let name = String(cString: entry.ifa_name)
            let isUp = Int32(entry.ifa_flags) & IFF_UP != 0
            var address: String?
            if let sockaddr = entry.ifa_addr, sockaddr.pointee.sa_family == UInt8(AF_INET) {
                var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(sockaddr, socklen_t(sockaddr.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                    address = String(cString: buffer)
                }
            }
            let earlier = found[name]
            found[name] = NetworkInterface(name: name, isUp: isUp || (earlier?.isUp ?? false), ipv4: address ?? earlier?.ipv4)
        }
        return Array(found.values)
        #else
        return []
        #endif
    }
}

/// Whether the VPN Orbit needs to reach this iPhone is on.
@MainActor
public final class ConnectionModel: ObservableObject {
    @Published public private(set) var vpnOn = false

    private let interfaces: @Sendable () -> [NetworkInterface]

    public init(interfaces: @escaping @Sendable () -> [NetworkInterface] = VPNProbe.systemInterfaces) {
        self.interfaces = interfaces
        refresh()
    }

    public func refresh() {
        vpnOn = VPNProbe.isTunnelUp(interfaces())
    }
}
