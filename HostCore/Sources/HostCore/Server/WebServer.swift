import FlyingFox
import FlyingSocks
import Foundation

/// Serves the phone page on the given addresses only, never on all of them.
@MainActor
final class WebServer {
    static let preferredPort: UInt16 = 8765
    private(set) var port: UInt16?
    private var servers: [String: HTTPServer] = [:]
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
        for (address, server) in servers where !wanted.contains(address) {
            servers[address] = nil
            await server.stop()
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
        guard let socket = try? sockaddr_in.inet(ip4: address, port: port) else { return false }
        let server = HTTPServer(
            address: socket, timeout: 10, logger: .disabled, handler: makeHandler("\(address):\(port)"))
        let run = Task { try await server.run() }
        do {
            try await server.waitUntilListening(timeout: 5)
        } catch {
            run.cancel()
            return false
        }
        servers[address] = server
        Task { [weak self] in
            // Ends when stopped, or if macOS takes the address away.
            _ = await run.result
            if let self, self.servers[address] === server { self.servers[address] = nil }
        }
        return true
    }

    func stop() async { await listen(on: []) }
}
