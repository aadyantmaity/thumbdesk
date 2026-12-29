import CryptoKit
import Foundation
import Observation
import SystemConfiguration

/// The networks where phones may connect without Tailscale. None, until someone at the Mac allows one.
@MainActor
@Observable
public final class NetworkAccess {
    public enum State: Equatable, Sendable {
        /// Not on a private network.
        case none
        /// The network has no router that it could be recognized by.
        case unknown
        case off, on
    }

    public private(set) var state: State = .none
    /// How many allowed networks the Mac is not on now.
    public private(set) var others = 0

    @ObservationIgnored private let system: NetworkSystem
    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "allowedNetworks"

    init(system: NetworkSystem, defaults: UserDefaults) {
        self.system = system
        self.defaults = defaults
    }

    private var allowed: Set<String> {
        get { Set(defaults.stringArray(forKey: Self.key) ?? []) }
        set { defaults.set(newValue.sorted(), forKey: Self.key) }
    }

    /// The addresses to answer on, best first.
    func addresses() -> [String] {
        let interfaces = system.interfaces(), networks = system.networks()
        let home = LocalAddress.home(interfaces), here = home.compactMap { networks[$0.name] }
        let open = home.filter { networks[$0.name].map(allowed.contains) ?? false }
        state = home.isEmpty ? .none : here.isEmpty ? .unknown : open.isEmpty ? .off : .on
        others = allowed.subtracting(here).count
        return (open + LocalAddress.tailscale(interfaces)).map(\.ip)
    }

    /// Only for the network the Mac is on now.
    func set(_ isAllowed: Bool) {
        let networks = system.networks()
        let here = LocalAddress.home(system.interfaces()).compactMap { networks[$0.name] }
        // The Mac can be on Wi-Fi and a cable at once, and only one was asked about.
        if isAllowed { allowed.formUnion(here.prefix(1)) } else { allowed.subtract(here) }
    }

    func forgetOthers() {
        let networks = system.networks()
        allowed.formIntersection(LocalAddress.home(system.interfaces()).compactMap { networks[$0.name] })
    }
}

struct NetworkSystem {
    var interfaces: () -> [LocalAddress.Interface]
    /// What each interface's network can be recognized by.
    var networks: () -> [String: String]

    @MainActor static let real = NetworkSystem(interfaces: LocalAddress.interfaces, networks: readNetworks)

    /// macOS recognizes a network by its router's hardware address. The name of the Wi-Fi would need
    /// permission for the Mac's location, and anyone can give their Wi-Fi the same name.
    private static func readNetworks() -> [String: String] {
        guard let store = SCDynamicStoreCreate(nil, "Thumbdesk" as CFString, nil, nil),
            let found = SCDynamicStoreCopyMultiple(store, nil, [NetworkWatch.pattern] as CFArray)
                as? [String: [String: Any]]
        else { return [:] }
        var networks: [String: String] = [:]
        for service in found.values {
            guard let name = service["InterfaceName"] as? String,
                let signature = service["NetworkSignature"] as? String
            else { continue }
            networks[name] = identity(signature)
        }
        return networks
    }

    /// Kept as a fingerprint, because a router's address can tell where it is.
    static func identity(_ signature: String) -> String? {
        guard signature.contains("RouterHardwareAddress=") else { return nil }
        return Secret.hash(signature).base64EncodedString()
    }
}

/// Says when macOS recognizes a network, which can be a moment after the address is known.
final class NetworkWatch {
    static let pattern = "State:/Network/Service/[^/]+/IPv4"
    private let onChange: @MainActor () -> Void
    private var store: SCDynamicStore?

    init(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        var context = SCDynamicStoreContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil,
            copyDescription: nil)
        store = SCDynamicStoreCreate(
            nil, "Thumbdesk" as CFString,
            { _, _, info in
                guard let info else { return }
                let onChange = Unmanaged<NetworkWatch>.fromOpaque(info).takeUnretainedValue().onChange
                // The queue below is the main one.
                MainActor.assumeIsolated { onChange() }
            }, &context)
        guard let store else { return }
        SCDynamicStoreSetNotificationKeys(store, nil, [Self.pattern] as CFArray)
        SCDynamicStoreSetDispatchQueue(store, .main)
    }

    deinit { if let store { SCDynamicStoreSetDispatchQueue(store, nil) } }
}
