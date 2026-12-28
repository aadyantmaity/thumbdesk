import Darwin

/// Finds the address a phone on the same network can reach.
enum LocalAddress {
    struct Interface: Equatable {
        var name: String
        var ip: String
    }

    static func current() -> String? { best(of: interfaces()) }

    /// Built-in and plugged-in networks are named `en`. VPNs and virtual networks have other names.
    static func best(of interfaces: [Interface]) -> String? {
        interfaces
            .filter { $0.name.hasPrefix("en") && !$0.ip.hasPrefix("169.254.") }
            .min { Int($0.name.dropFirst(2)) ?? .max < Int($1.name.dropFirst(2)) ?? .max }?
            .ip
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
