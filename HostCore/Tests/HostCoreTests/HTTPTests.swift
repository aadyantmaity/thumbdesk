import Darwin
import Foundation
import Testing
import os

@testable import HostCore

/// Talks to the server like a program that does not follow the rules.
private final class RawClient: @unchecked Sendable {
    private let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)

    init?(port: UInt16) {
        var one: Int32 = 1
        setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &one, 4)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if result != 0 { return nil }
    }

    deinit { Darwin.close(socket) }

    func stopSending() { shutdown(socket, SHUT_WR) }

    @discardableResult func send(_ text: String) -> Bool { send(Data(text.utf8)) }
    @discardableResult func send(_ data: Data) -> Bool {
        data.withUnsafeBytes { Darwin.send(socket, $0.baseAddress, data.count, 0) == data.count }
    }

    var isOpen: Bool {
        var byte: UInt8 = 0
        return recv(socket, &byte, 1, MSG_PEEK | MSG_DONTWAIT) < 0 && errno == EAGAIN
    }

    /// Everything until the server closes, or nil if it does not within the limit.
    func readToEnd(seconds: Int) async -> String? {
        await Task.detached { [socket] in
            var limit = timeval(tv_sec: seconds, tv_usec: 0)
            setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
            var all = Data(), buffer = [UInt8](repeating: 0, count: 65536)
            while true {
                let count = recv(socket, &buffer, buffer.count, 0)
                if count < 0, errno == EAGAIN { return nil }
                if count <= 0 { return String(decoding: all, as: UTF8.self) }
                all.append(contentsOf: buffer[..<count])
            }
        }.value
    }
}

struct HTTPReaderTests {
    private func read(_ text: String) throws -> HTTPRequest? {
        var reader = HTTPReader()
        return try reader.add(Data(text.utf8))
    }

    @Test func aRequestIsReadWholeOrInPieces() throws {
        let text = "POST /api/pair?x=1 HTTP/1.1\r\nHost: a:1\r\ncontent-LENGTH: 4\r\nX-Empty:\r\n\r\nbody"
        let whole = try #require(try read(text))
        #expect(whole.method == "POST" && whole.path == "/api/pair" && whole.body == Data("body".utf8))
        #expect(whole.headers == ["host": "a:1", "content-length": "4", "x-empty": ""])
        var reader = HTTPReader()
        for byte in text.utf8.dropLast() { #expect(try reader.add(Data([byte])) == nil) }
        #expect(try reader.add(Data("y".utf8)) == whole)
        #expect(try reader.add(Data("GET / HTTP/1.1\r\n\r\n".utf8))?.path == "/", "ready for the next one")
    }

    @Test func unclearRequestsAreRefused() {
        let bad = [
            "GET / HTTP/1.1\r\nHost: a\r\nHost: b\r\n\r\n", "GET / HTTP/1.0\r\n\r\n", "GET  / HTTP/1.1\r\n\r\n",
            "GET http://a/ HTTP/1.1\r\n\r\n", "GET / HTTP/1.1\r\nHost : a\r\n\r\n", "GET / HTTP/1.1\r\n folded\r\n\r\n",
            "GET / HTTP/1.1\r\nHost: a\nX: b\r\n\r\n", "GET /\u{e9} HTTP/1.1\r\n\r\n", "\r\n\r\n",
            "POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n",
            "POST / HTTP/1.1\r\nContent-Length: 1\r\nContent-Length: 2\r\n\r\nab",
            "POST / HTTP/1.1\r\nContent-Length: +1\r\n\r\na", "POST / HTTP/1.1\r\nContent-Length: -1\r\n\r\n",
            "POST / HTTP/1.1\r\nContent-Length:\r\n\r\n",
            // A second request behind the first.
            "GET / HTTP/1.1\r\n\r\nGET /secret HTTP/1.1\r\n\r\n",
        ]
        for text in bad { #expect(throws: HTTPReader.Refused(status: 400), "\(text)") { try read(text) } }
        for length in ["65537", "99999999999999999999999"] {
            #expect(throws: HTTPReader.Refused(status: 413)) { try read("POST / HTTP/1.1\r\nContent-Length: \(length)\r\n\r\n") }
        }
        let long = String(repeating: "a", count: HTTPReader.maxHead + 1)
        #expect(throws: HTTPReader.Refused(status: 431)) { try read("GET /" + long) }
        #expect(throws: HTTPReader.Refused(status: 431)) { try read("GET / HTTP/1.1\r\nX: \(long)\r\n\r\n") }
    }
}

@Suite(.serialized)
struct HTTPServerTests {
    private static let get = "GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n"

    private func serve(
        _ port: UInt16, _ limits: HTTPServer.Limits = HTTPServer.Limits(),
        _ handler: @escaping HTTPServer.Handler = { _ in HTTPResponse(status: 200, body: Data("hello".utf8)) }
    ) throws -> HTTPServer {
        try HTTPServer(address: "127.0.0.1", port: port, limits: limits, handler: handler)
    }

    @Test func twoRequestsCanShareAConnection() async throws {
        let server = try serve(28_761) { HTTPResponse(status: 200, body: Data("\($0.path) \($0.sender)".utf8)) }
        defer { server.stop() }
        let client = try #require(RawClient(port: 28_761))
        client.send("GET /one HTTP/1.1\r\nHost: a\r\n\r\n")
        try await Task.sleep(for: .milliseconds(200))
        client.send("GET /two HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n")
        let answer = try #require(await client.readToEnd(seconds: 3))
        #expect(answer.contains("/one 127.0.0.1") && answer.contains("/two 127.0.0.1"))
        #expect(answer.components(separatedBy: "HTTP/1.1 200 OK").count == 3)
    }

    @Test func aRequestHiddenInABodyIsNeverRun() async throws {
        let paths = OSAllocatedUnfairLock(initialState: [String]())
        let server = try serve(28_762) { request in
            paths.withLock { $0.append(request.path) }
            return HTTPResponse(status: 403)
        }
        defer { server.stop() }
        let hidden = "GET /hidden HTTP/1.1\r\nHost: a\r\n\r\n"
        for (length, extra) in [(3_000_000, 3_000_000), (hidden.utf8.count, 0), (0, 0)] {
            let client = try #require(RawClient(port: 28_762))
            client.send("POST /front HTTP/1.1\r\nHost: a\r\nContent-Length: \(length)\r\n\r\n")
            client.send(hidden + String(repeating: "x", count: extra))
            _ = await client.readToEnd(seconds: 3)
        }
        #expect(paths.withLock { $0 }.allSatisfy { $0 == "/front" })
    }

    @Test func slowAndEndlessSendersAreCutOff() async throws {
        let server = try serve(28_763, HTTPServer.Limits(time: .seconds(1)))
        defer { server.stop() }
        let silent = try #require(RawClient(port: 28_763)), slow = try #require(RawClient(port: 28_763))
        silent.send("GET / HT")
        let drip = Task {
            slow.send("GET / HTTP/1.1\r\n")
            for _ in 0..<20 { slow.send("A: b\r\n"); try? await Task.sleep(for: .milliseconds(100)) }
        }
        #expect(await silent.readToEnd(seconds: 3) != nil)
        await drip.value
        #expect(await slow.readToEnd(seconds: 1) != nil, "each piece must not buy more time")

        let endless = try #require(RawClient(port: 28_763))
        endless.send("GET /" + String(repeating: "a", count: 40_000))
        #expect(await endless.readToEnd(seconds: 3) != nil)
        let normal = try #require(RawClient(port: 28_763))
        normal.send(Self.get)
        #expect(await normal.readToEnd(seconds: 3)?.contains("hello") == true)
    }

    @Test func manyConnectionsAreRefusedAndTheServerGoesOn() async throws {
        let server = try serve(28_764, HTTPServer.Limits(time: .seconds(2)))
        defer { server.stop() }
        // macOS itself turns some away when so many come at once.
        var held = (0..<300).compactMap { _ in RawClient(port: 28_764) }
        try await Task.sleep(for: .milliseconds(300))
        let open = held.count(where: \.isOpen)
        #expect(held.count > 16 && (1...16).contains(open), "\(open) of \(held.count) are open")
        held = []
        try await Task.sleep(for: .milliseconds(300))
        let next = try #require(RawClient(port: 28_764))
        next.send(Self.get)
        #expect(await next.readToEnd(seconds: 3)?.contains("hello") == true)
    }

    /// Tailscale's address behaves differently from the others, so the real ones are tried.
    @Test func thisMacsOwnAddressesAnswer() async throws {
        let all = LocalAddress.interfaces()
        for address in (LocalAddress.home(all) + LocalAddress.tailscale(all)).map(\.ip) {
            let server = try HTTPServer(address: address, port: 28_766) { _ in
                HTTPResponse(status: 200, body: Data(repeating: 65, count: 300_000))
            }
            defer { server.stop() }
            let url = try #require(URL(string: "http://\(address):28766/"))
            let (data, _) = try await URLSession(configuration: .ephemeral).data(from: url)
            #expect(data.count == 300_000)
        }
    }

    /// macOS then refuses to shut both directions, so the writing side has to be ended alone.
    @Test func aReaderThatStopsHalfwayIsCutOff() async throws {
        let server = try serve(28_767, HTTPServer.Limits(perSender: 1, time: .seconds(1))) { _ in
            HTTPResponse(status: 200, body: Data(repeating: 65, count: 8_000_000))
        }
        defer { server.stop() }
        let stuck = try #require(RawClient(port: 28_767))
        stuck.send("GET / HTTP/1.1\r\nHost: a\r\n\r\n")
        try await Task.sleep(for: .milliseconds(200))
        stuck.stopSending()
        try await Task.sleep(for: .seconds(2))
        let next = try #require(RawClient(port: 28_767))
        next.send("GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n")
        #expect(await next.readToEnd(seconds: 3)?.hasPrefix("HTTP/1.1 200") == true, "the place was never free again")
        withExtendedLifetime(stuck) {}
    }

    @Test func aStoppedServerLetsGoOfEveryone() async throws {
        let server = try serve(28_765)
        let client = try #require(RawClient(port: 28_765))
        try await Task.sleep(for: .milliseconds(100))
        server.stop()
        #expect(await client.readToEnd(seconds: 2) != nil)
        for _ in 0..<100 where RawClient(port: 28_765) != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(RawClient(port: 28_765) == nil)
        let again = try serve(28_765)
        again.stop()
    }
}
