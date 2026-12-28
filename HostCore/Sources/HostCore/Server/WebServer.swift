import Foundation

/// Serves the phone page on the given addresses only, never on all of them.
@MainActor
final class WebServer {
    static let preferredPort: UInt16 = 8765
    private(set) var port: UInt16?
    private var servers: [String: HTTPServer] = [:]
    private var wanted: Set<String> = []
    private let firstPort: UInt16
    private let makeHandler: (_ host: String) -> RequestHandler

    var addresses: Set<String> { Set(servers.keys) }

    /// `makeHandler` gets the address and port, such as `192.168.1.5:8765`.
    init(preferredPort: UInt16 = preferredPort, makeHandler: @escaping (_ host: String) -> RequestHandler) {
        firstPort = preferredPort
        self.makeHandler = makeHandler
    }

    /// Starts and stops servers until exactly these addresses are served, as far as macOS allows.
    /// Do not call it again before it returns.
    func listen(on wanted: [String]) async {
        self.wanted = Set(wanted)
        for (address, server) in servers where !wanted.contains(address) {
            servers[address] = nil
            server.stop()
        }
        for address in wanted where servers[address] == nil {
            // Phones remember address and port, so keep the port while it is in use here.
            var ports = (0..<5).map { firstPort + $0 }
            if let port { ports = servers.isEmpty ? [port] + ports : [port] }
            for port in ports {
                if await start(address, port) {
                    self.port = port
                    break
                }
            }
        }
    }

    private func start(_ address: String, _ port: UInt16) async -> Bool {
        let handler = makeHandler("\(address):\(port)")
        guard let server = try? HTTPServer(address: address, port: port, handler: handler.handle),
            await server.run()
        else { return false }
        servers[address] = server
        Task { [weak self] in
            // Ends when stopped, or if macOS takes the address away.
            await server.waitUntilEnd()
            guard let self, servers[address] === server else { return }
            server.stop()
            servers[address] = nil
            // Nothing else would bring it back while the network stays the same.
            while wanted.contains(address), servers[address] == nil {
                try? await Task.sleep(for: .seconds(1))
                guard wanted.contains(address), servers[address] == nil else { return }
                if await start(address, port) { return }
            }
        }
        return true
    }

    func stop() async { await listen(on: []) }
}
