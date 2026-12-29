import Foundation
import os

/// Serves the phone page on the given addresses only, never on all of them.
@MainActor
final class WebServer {
    static let preferredPort: UInt16 = 8765
    private(set) var port: UInt16?
    private var servers: [String: HTTPServer] = [:]
    private let firstPort: UInt16
    private let log = Logger(subsystem: "app.thumbdesk.mac", category: "web")
    private let makeHandler: (_ host: String) -> RequestHandler

    var addresses: Set<String> { Set(servers.keys) }

    /// `makeHandler` gets the address and port, such as `192.168.1.5:8765`.
    init(preferredPort: UInt16 = preferredPort, makeHandler: @escaping (_ host: String) -> RequestHandler) {
        firstPort = preferredPort
        self.makeHandler = makeHandler
    }

    /// Starts and stops servers until exactly these addresses are served, as far as macOS allows.
    func listen(on wanted: [String]) {
        for (address, server) in servers where !wanted.contains(address) {
            servers[address] = nil
            server.stop()
        }
        for address in wanted where servers[address] == nil {
            // Phones remember address and port, so keep the port while it is in use here.
            var ports = (0..<5).map { firstPort + $0 }
            if let port { ports = servers.isEmpty ? [port] + ports : [port] }
            if servers.isEmpty, let free = HTTPServer.freePort(on: address) { ports.append(free) }
            for port in ports {
                if start(address, port) {
                    self.port = port
                    break
                }
            }
            if servers[address] == nil { log.error("No port is free for one address") }
        }
    }

    private func start(_ address: String, _ port: UInt16) -> Bool {
        let handler = makeHandler("\(address):\(port)")
        servers[address] = try? HTTPServer(address: address, port: port, handler: handler.handle)
        return servers[address] != nil
    }

    func stop() { listen(on: []) }
}
