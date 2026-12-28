import Foundation
import Network
import os

/// A small web server on one address, with limits on everything that somebody on the network can
/// make it do: how much, how long, and how many at once.
final class HTTPServer: Sendable {
    typealias Handler = @Sendable (HTTPRequest) async -> HTTPResponse

    struct Limits: Sendable {
        /// Browsers open about six.
        var perSender = 16
        var total = 64
        /// To send one whole request, or to take one whole answer.
        var time: Duration = .seconds(10)
    }

    private struct Open { var connections: [ObjectIdentifier: (sender: String, connection: NWConnection)] = [:] }

    private let listener: NWListener
    private let handler: Handler
    private let limits: Limits
    private let queue = DispatchQueue(label: "app.thumbdesk.web")
    private let open = OSAllocatedUnfairLock(uncheckedState: Open())
    /// Says once that the server is ready, or that it never will be.
    private let start: AsyncStream<Bool>
    /// Ends when the server does.
    private let end: AsyncStream<Void>

    init(address: String, port: UInt16, limits: Limits = Limits(), handler: @escaping Handler) throws {
        guard let ip = IPv4Address(address), let port = NWEndpoint.Port(rawValue: port) else {
            throw CocoaError(.formatting)
        }
        let parameters = NWParameters.tcp
        (parameters.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options)?.noDelay = true
        // Without this, the port is blocked for a while after a restart. It cannot be shared.
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(ip), port: port)
        listener = try NWListener(using: parameters)
        self.handler = handler
        self.limits = limits
        let (start, started) = AsyncStream.makeStream(of: Bool.self)
        let (end, ended) = AsyncStream.makeStream(of: Void.self)
        self.start = start
        self.end = end
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: started.yield(true)
            case .waiting, .failed, .cancelled:
                started.yield(false)
                ended.finish()
            default: break
            }
        }
    }

    /// Returns false if macOS does not allow this address or port.
    func run() async -> Bool {
        listener.newConnectionHandler = { [weak self] in self?.accept($0) }
        listener.start(queue: queue)
        for await isReady in start {
            if !isReady { stop() }
            return isReady
        }
        return false
    }

    func waitUntilEnd() async { for await _ in end {} }

    func stop() {
        listener.cancel()
        let left = open.withLockUnchecked { open in
            defer { open.connections = [:] }
            return open.connections.values.map(\.connection)
        }
        left.forEach { $0.cancel() }
    }

    private func accept(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        guard case .hostPort(.ipv4(let ip), _) = connection.endpoint else { return connection.cancel() }
        let sender = ip.rawValue.map(String.init).joined(separator: ".")
        let hasRoom = open.withLockUnchecked { open in
            guard open.connections.count < limits.total,
                open.connections.values.count(where: { $0.sender == sender }) < limits.perSender
            else { return false }
            open.connections[id] = (sender, connection)
            return true
        }
        guard hasRoom else { return connection.cancel() }
        connection.start(queue: queue)
        Task {
            await serve(connection, sender: sender)
            connection.cancel()
            _ = open.withLockUnchecked { $0.connections.removeValue(forKey: id) }
        }
    }

    private func serve(_ connection: NWConnection, sender: String) async {
        while true {
            let request: HTTPRequest
            do {
                guard let next = try await withTimeLimit(connection, { try await Self.nextRequest(from: connection) })
                else { return }
                request = next
            } catch let refused as HTTPReader.Refused {
                // What the sender does after this is not read any more.
                let answer = HTTPResponse(status: refused.status)
                try? await withTimeLimit(connection) { try await Self.send(answer.data(keepsOpen: false), on: connection) }
                return
            } catch { return }
            var identified = request
            identified.sender = sender
            let answer = await handler(identified)
            let keepsOpen = answer.status == 200 && request.headers["connection"]?.lowercased() != "close"
            do {
                try await withTimeLimit(connection) {
                    try await Self.send(answer.data(keepsOpen: keepsOpen), on: connection)
                }
            } catch { return }
            if !keepsOpen { return }
        }
    }

    /// Cancelling the connection makes every wait on it fail at once.
    private func withTimeLimit<Value: Sendable>(
        _ connection: NWConnection, _ work: () async throws -> Value
    ) async throws -> Value {
        let limit = Task { [limits] in
            try await Task.sleep(for: limits.time)
            connection.cancel()
        }
        defer { limit.cancel() }
        return try await work()
    }

    /// Nil if the sender is done.
    private static func nextRequest(from connection: NWConnection) async throws -> HTTPRequest? {
        var reader = HTTPReader()
        while true {
            let part: Data? = try await withCheckedThrowingContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { data, _, isOver, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let data, !data.isEmpty {
                        continuation.resume(returning: data)
                    } else {
                        continuation.resume(returning: isOver ? nil : Data())
                    }
                }
            }
            guard let part else { return nil }
            if let request = try reader.add(part) { return request }
        }
    }

    private static func send(_ data: Data, on connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            connection.send(
                content: data,
                completion: .contentProcessed { error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                })
        }
    }
}
