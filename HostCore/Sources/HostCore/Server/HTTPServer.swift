import Darwin
import Foundation
import os

/// A small web server on one address, with limits on everything that somebody on the network can
/// make it do: how much, how long, and how many at once.
///
/// It uses plain sockets. Network.framework accepts connections to a Tailscale address of this Mac,
/// but then fails with "address already in use" (macOS 27.0.1).
final class HTTPServer: Sendable {
    typealias Handler = @Sendable (HTTPRequest) async -> HTTPResponse

    struct Limits: Sendable {
        /// Browsers open about six.
        var perSender = 16
        var total = 64
        /// To send one whole request, or to take one whole answer.
        var time: Duration = .seconds(10)
    }

    private struct State {
        var isStopped = false
        var open: [ObjectIdentifier: (sender: String, socket: Socket)] = [:]
    }

    private let source: any DispatchSourceRead
    private let handler: Handler
    private let limits: Limits
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Any port that nobody uses now.
    static func freePort(on address: String) -> UInt16? { try? Socket(listeningOn: address, port: 0).port }

    /// Starts at once. Fails if macOS does not allow this address or port.
    init(address: String, port: UInt16, limits: Limits = Limits(), handler: @escaping Handler) throws {
        let listener = try Socket(listeningOn: address, port: port)
        self.handler = handler
        self.limits = limits
        source = DispatchSource.makeReadSource(
            fileDescriptor: listener.number, queue: DispatchQueue(label: "app.thumbdesk.web"))
        source.setEventHandler { [weak self] in self?.accept(from: listener) }
        // The only owner is the source, so the port is free once it is cancelled.
        source.setCancelHandler { [listener] in _ = listener }
        source.activate()
    }

    deinit { source.cancel() }

    func stop() {
        source.cancel()
        let left = state.withLock { state in
            state.isStopped = true
            return state.open.values.map(\.socket)
        }
        left.forEach { $0.end() }
    }

    private func accept(from listener: Socket) {
        while true {
            let socket: Socket, sender: String
            do {
                guard let next = try listener.accept() else { return }
                (socket, sender) = next
            } catch {
                // Probably no free files. The connection keeps waiting, so do not try again at once.
                usleep(100_000)
                return
            }
            let hasRoom = state.withLock { state in
                guard !state.isStopped, state.open.count < limits.total,
                    state.open.values.count(where: { $0.sender == sender }) < limits.perSender
                else { return false }
                state.open[ObjectIdentifier(socket)] = (sender, socket)
                return true
            }
            // Without room, the socket closes here.
            guard hasRoom else { continue }
            Task {
                await serve(socket, sender: sender)
                socket.end()
                _ = state.withLock { $0.open.removeValue(forKey: ObjectIdentifier(socket)) }
            }
        }
    }

    private func serve(_ socket: Socket, sender: String) async {
        var isOpen = true
        while isOpen {
            var answer: HTTPResponse
            do {
                guard var request = try await withTimeLimit(socket, { try await Self.nextRequest(from: socket) })
                else { return }
                request.sender = sender
                answer = await handler(request)
                isOpen = answer.status == 200 && request.headers["connection"]?.lowercased() != "close"
            } catch let refused as HTTPReader.Refused {
                // What the sender does after this is not read any more.
                answer = HTTPResponse(status: refused.status)
                isOpen = false
            } catch { return }
            let data = answer.data(keepsOpen: isOpen)
            do { try await withTimeLimit(socket) { try await socket.send(data) } } catch { return }
        }
    }

    /// Ending the socket makes every wait on it fail at once.
    private func withTimeLimit<Value: Sendable>(
        _ socket: Socket, _ work: () async throws -> Value
    ) async throws -> Value {
        let limit = Task { [limits] in
            try await Task.sleep(for: limits.time)
            socket.end()
        }
        defer { limit.cancel() }
        return try await work()
    }

    /// Nil if the sender is done.
    private static func nextRequest(from socket: Socket) async throws -> HTTPRequest? {
        var reader = HTTPReader()
        while let part = try await socket.receive() {
            if let request = try reader.add(part) { return request }
        }
        return nil
    }
}

/// A TCP socket that never blocks a thread. It closes when nobody uses it any more.
private final class Socket: Sendable {
    let number: Int32

    private init(taking number: Int32) {
        self.number = number
        _ = fcntl(number, F_SETFL, O_NONBLOCK)
        // Programs that Thumbdesk starts must not keep it open.
        _ = fcntl(number, F_SETFD, FD_CLOEXEC)
        set(SOL_SOCKET, SO_NOSIGPIPE)
    }

    convenience init(listeningOn address: String, port: UInt16) throws {
        var place = sockaddr_in()
        place.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        place.sin_family = sa_family_t(AF_INET)
        place.sin_port = port.bigEndian
        guard inet_pton(AF_INET, address, &place.sin_addr) == 1 else { throw POSIXError(.EINVAL) }
        let number = socket(AF_INET, SOCK_STREAM, 0)
        guard number >= 0 else { throw Self.problem() }
        self.init(taking: number)
        // Without this, the port is blocked for a while after a restart. It still cannot be shared.
        set(SOL_SOCKET, SO_REUSEADDR)
        let isBound = withUnsafePointer(to: &place) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(number, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
        guard isBound, listen(number, 128) == 0 else { throw Self.problem() }
    }

    deinit { close(number) }

    var port: UInt16 {
        var place = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &place) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(number, $0, &length) }
        }
        return UInt16(bigEndian: place.sin_port)
    }

    /// Nil if nobody is waiting.
    func accept() throws -> (Socket, sender: String)? {
        while true {
            var place = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let new = withUnsafeMutablePointer(to: &place) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.accept(number, $0, &length) }
            }
            if new >= 0 {
                let socket = Socket(taking: new)
                socket.set(IPPROTO_TCP, TCP_NODELAY)
                let ip = withUnsafeBytes(of: place.sin_addr) { $0.map(String.init).joined(separator: ".") }
                return (socket, ip)
            }
            switch errno {
            case EAGAIN: return nil
            case EINTR, ECONNABORTED: continue
            default: throw Self.problem()
            }
        }
    }

    /// Nil at the end.
    func receive() async throws -> Data? {
        while true {
            var buffer = [UInt8](repeating: 0, count: 16 * 1024)
            let count = recv(number, &buffer, buffer.count, 0)
            if count > 0 { return Data(buffer[..<count]) }
            if count == 0 { return nil }
            if errno == EAGAIN {
                await wait(DispatchSource.makeReadSource(fileDescriptor: number))
            } else if errno != EINTR {
                throw Self.problem()
            }
        }
    }

    func send(_ data: Data) async throws {
        var left = data
        while !left.isEmpty {
            let count = left.withUnsafeBytes { Darwin.send(number, $0.baseAddress, $0.count, 0) }
            if count >= 0 {
                left = left.dropFirst(count)
            } else if errno == EAGAIN {
                await wait(DispatchSource.makeWriteSource(fileDescriptor: number))
            } else if errno != EINTR {
                throw Self.problem()
            }
        }
    }

    /// Wakes everyone who waits here. The number stays taken until the last user is gone, so it can
    /// never mean another connection by then.
    func end() {
        // Fails if the sender has already finished, and would leave a waiting `send` asleep for good.
        if shutdown(number, SHUT_RDWR) != 0 { shutdown(number, SHUT_WR) }
    }

    private func wait(_ source: any DispatchSourceProtocol) async {
        await withCheckedContinuation { continuation in
            source.setEventHandler { source.cancel() }
            source.setCancelHandler { continuation.resume() }
            source.activate()
        }
    }

    private func set(_ level: Int32, _ option: Int32) {
        var on: Int32 = 1
        setsockopt(number, level, option, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    private static func problem() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
