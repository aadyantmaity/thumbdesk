import FlyingFox
import FlyingSocks
import Foundation

/// Serves the phone page on the local network.
@MainActor
final class WebServer {
    static let preferredPort: UInt16 = 8765
    private var server: HTTPServer?

    /// Returns the port in use. If the preferred ones are taken, macOS picks a free one.
    func start(handler: RequestHandler, preferredPort: UInt16 = preferredPort) async throws -> UInt16 {
        let ports = (0..<5).map { preferredPort + $0 } + [0]
        var lastError: any Error = SocketError.disconnected
        for port in ports {
            // IPv4 only: macOS lets an IPv6 listener share a port that another app already has.
            let server = HTTPServer(
                address: sockaddr_in.inet(port: port), timeout: 10, logger: .disabled,
                handler: handler)
            let run = Task { try await server.run() }
            do {
                try await server.waitUntilListening(timeout: 5)
                guard case .ip4(_, let actual) = await server.listeningAddress else {
                    throw SocketError.unsupportedAddress
                }
                self.server = server
                return actual
            } catch {
                run.cancel()
                lastError = error
            }
        }
        throw lastError
    }

    func stop() async {
        await server?.stop()
        server = nil
    }
}
