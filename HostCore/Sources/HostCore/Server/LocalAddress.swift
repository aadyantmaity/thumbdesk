import Darwin

/// Finds the addresses a phone can reach. Public ones are left out, so nothing is offered to the internet.
enum LocalAddress {
    struct Interface: Equatable {
        var name: String
        var ip: String
        /// Has one of Tailscale's own IPv6 addresses too. Other VPNs also use 100.64.0.0/10.
        var isTailscale = false
    }

    /// Built-in and plugged-in networks are named `en`. VPNs and virtual networks have other names.
    static func home(_ interfaces: [Interface]) -> [Interface] {
        interfaces
            .filter { $0.name.hasPrefix("en") && isPrivate($0.ip) }
            .sorted { Int($0.name.dropFirst(2)) ?? .max < Int($1.name.dropFirst(2)) ?? .max }
    }

    static func tailscale(_ interfaces: [Interface]) -> [Interface] {
        interfaces.filter { $0.isTailscale && $0.name.hasPrefix("utun") && isTailscale($0.ip) }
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

    /// Tailscale's private range, fd7a:115c:a1e0::/48.
    static func isTailscale6(_ ip: String) -> Bool { ip.lowercased().hasPrefix("fd7a:115c:a1e0:") }

    static func interfaces() -> [Interface] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        let all = sequence(first: first, next: { $0?.pointee.ifa_next }).compactMap { item -> Interface? in
            guard let item = item?.pointee, let address = item.ifa_addr,
                [AF_INET, AF_INET6].map(sa_family_t.init).contains(address.pointee.sa_family),
                item.ifa_flags & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING)
            else { return nil }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                nil, 0, NI_NUMERICHOST) == 0
            else { return nil }
            let ip = String(decoding: host.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            return Interface(name: String(cString: item.ifa_name), ip: ip)
        }
        let tailscale = Set(all.filter { isTailscale6($0.ip) }.map(\.name))
        return all.filter { !$0.ip.contains(":") }.map {
            Interface(name: $0.name, ip: $0.ip, isTailscale: tailscale.contains($0.name))
        }
    }
}
