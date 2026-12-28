import Darwin

/// Finds the addresses a phone can reach. Public ones are left out, so nothing is offered to the internet.
enum LocalAddress {
    struct Interface: Equatable {
        var name: String
        var ip: String
    }

    static func current() -> [String] { usable(interfaces()) }

    /// Home addresses first, then Tailscale. The first is the one to open on the phone.
    static func usable(_ interfaces: [Interface]) -> [String] {
        // Built-in and plugged-in networks are named `en`. VPNs and virtual networks have other names.
        let home =
            interfaces
            .filter { $0.name.hasPrefix("en") && isPrivate($0.ip) }
            .sorted { Int($0.name.dropFirst(2)) ?? .max < Int($1.name.dropFirst(2)) ?? .max }
        let tailscale = interfaces.filter { $0.name.hasPrefix("utun") && isTailscale($0.ip) }
        return (home + tailscale).map(\.ip)
    }

    static func isPrivate(_ ip: String) -> Bool {
        guard let part = parts(of: ip) else { return false }
        return part[0] == 10 || (part[0] == 172 && (16...31).contains(part[1]))
            || (part[0] == 192 && part[1] == 168)
    }

    /// 100.64.0.0/10. Some internet providers use it too, so also check the interface.
    static func isTailscale(_ ip: String) -> Bool {
        guard let part = parts(of: ip) else { return false }
        return part[0] == 100 && (64...127).contains(part[1])
    }

    private static func parts(of ip: String) -> [Int]? {
        let parts = ip.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
        return parts.count == 4 ? parts.map(Int.init) : nil
    }

    private static func interfaces() -> [Interface] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        return sequence(first: first, next: { $0?.pointee.ifa_next }).compactMap { item in
            guard let item = item?.pointee, let address = item.ifa_addr,
                address.pointee.sa_family == sa_family_t(AF_INET),
                item.ifa_flags & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING)
            else { return nil }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                nil, 0, NI_NUMERICHOST) == 0
            else { return nil }
            let ip = String(decoding: host.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            return Interface(name: String(cString: item.ifa_name), ip: ip)
        }
    }
}
