import Foundation
import Testing
import os

@testable import HostCore

private let webDirectory = URL(filePath: #filePath)
    .deletingLastPathComponent().appending(path: "../../../Web").standardizedFileURL
private let sdp = "v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\n"
private let host = "192.168.1.5:8765"
private let goodKey = "good"

private let api = PhoneAPI(
    hello: { Hello(challenge: "c", key: "k") },
    pair: {
        guard $0.proof == goodKey else { throw RequestError.wrongCode }
        return PairAnswer(id: "id", proof: "p")
    },
    offer: { request, _ in
        guard request.proof == goodKey else { throw RequestError.wrongKey }
        return OfferAnswer(sdp: "answer", proof: "p")
    })

struct RequestTests {
    private let limit = FailureLimit()

    private func send(
        _ method: String = "POST", _ path: String = "/api/offer", body: Data = Data(),
        headers: [String: String?] = [:], from ip: String = "192.168.1.9", api: PhoneAPI = api
    ) async throws -> HTTPResponse {
        let handler = RequestHandler(
            page: try WebPage(directory: webDirectory), host: host, limit: limit, api: api)
        var all: [String: String?] = [
            "Host": host, "Origin": "http://\(host)", "Content-Type": "application/json",
        ]
        all.merge(headers) { $1 }
        var fields: [String: String] = [:]
        for (name, value) in all { fields[name.lowercased()] = value }
        return await handler.handle(
            HTTPRequest(method: method, path: path, headers: fields, body: body, sender: ip))
    }

    private func offer(key: String = goodKey, sdp: String = sdp) throws -> Data {
        try JSONEncoder().encode(OfferRequest(challenge: "c", id: "i", sdp: sdp, proof: key))
    }

    @Test func aGoodOfferGetsTheAnswer() async throws {
        let response = try await send(body: offer())
        #expect(response.status == 200)
        let body = try JSONDecoder().decode([String: String].self, from: response.body)
        #expect(body == ["sdp": "answer", "proof": "p"])
    }

    @Test func otherSitesAndNamesAreRefused() async throws {
        let wrong: [[String: String?]] = [
            ["Origin": "http://evil.example"], ["Origin": nil], ["Origin": "null"],
            ["Origin": "https://\(host)"], ["Origin": "http://192.168.1.5"],
            ["Host": "evil.example:8765"], ["Host": "192.168.1.5"], ["Host": nil],
            ["Host": "evil.example", "Origin": "http://evil.example"],
            ["Content-Type": "text/plain"], ["Content-Type": nil],
        ]
        for headers in wrong {
            for path in ["/api/hello", "/api/pair", "/api/offer"] {
                #expect(try await send("POST", path, body: offer(), headers: headers).status == 403)
            }
        }
        #expect(try await send("GET", "/", headers: ["Host": "evil.example"]).status == 403)
        #expect(try await send("GET", "/api/offer").status == 403)
    }

    @Test func tooManyWrongTriesBlockOnlyThatAddress() async throws {
        for _ in 0..<FailureLimit.allowed {
            #expect(try await send(body: offer(key: "bad")).status == 403)
        }
        #expect(try await send(body: offer(key: "bad")).status == 429)
        // Even the right key is refused now, or the limit could be used to test keys.
        #expect(try await send(body: offer()).status == 429)
        let code = Data(#"{"challenge":"c","key":"k","proof":"good","name":"x"}"#.utf8)
        #expect(try await send("POST", "/api/pair", body: code).status == 429)
        #expect(try await send(body: offer(), from: "192.168.1.10").status == 200)
    }

    /// One stranger must not use up the wrong tries that all share, or nobody could add a phone.
    @MainActor @Test func guessesSentAtOnceDoNotGetPastTheLimit() async throws {
        let guesses = OSAllocatedUnfairLock(initialState: 0)
        let slow = PhoneAPI(
            hello: { Hello(challenge: "c", key: "k") },
            pair: { _ in
                guesses.withLock { $0 += 1 }
                try await Task.sleep(for: .milliseconds(100))
                throw RequestError.wrongCode
            }, offer: { _, _ in OfferAnswer(sdp: "", proof: "") })
        let code = Data(#"{"challenge":"c","key":"k","proof":"0000","name":"x"}"#.utf8)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<30 { group.addTask { _ = try? await send("POST", "/api/pair", body: code, api: slow) } }
        }
        #expect(guesses.withLock { $0 } == FailureLimit.allowed)
        #expect(FailureLimit.allowed * 2 <= PairingDesk.maxWrongTries)
    }

    @Test func theLimitEndsAndStaysSmall() {
        let limit = FailureLimit(), start = Date.now
        for _ in 0..<20 { _ = limit.begin("a", now: start) }
        #expect(!limit.begin("a", now: start + 299))
        for number in 0..<2000 { _ = limit.begin("\(number)", now: start + 1) }
        #expect(limit.begin("a", now: start + 2), "the oldest address is forgotten")
        for _ in 0..<FailureLimit.allowed { _ = limit.begin("b", now: start + 2) }
        #expect(!limit.begin("b", now: start + 2))
        #expect(limit.begin("b", now: start + 303))
        for _ in 0..<20 {
            #expect(limit.begin("c", now: start + 2))
            limit.takeBack("c")
        }
    }

    @Test func malformedRequestsAreRefused() async throws {
        let bodies = try [
            Data(), Data("nonsense".utf8), Data("{}".utf8), Data(#"{"key":1,"sdp":2}"#.utf8),
            offer(sdp: ""), offer(sdp: "hello"), offer(sdp: "v=0\r\nm=audio 9 X 0\r\n"),
        ]
        for body in bodies { #expect(try await send(body: body).status == 400) }
        #expect(try await send("POST", "/api/pair", body: Data("{}".utf8)).status == 400)
        #expect(try await send("POST", "/api/other", body: offer()).status == 400)
        let big = Data(repeating: 65, count: HTTPReader.maxBody + 1)
        #expect(try await send(body: big).status == 413)
    }

    @Test func theReasonIsPassedOnButNotTheDetails() async throws {
        var api = api
        api.offer = { _, _ in throw RequestError.permission }
        #expect(try await send(body: offer(), api: api).status == 503)
        api.offer = { _, _ in throw CocoaError(.fileNoSuchFile) }
        let broken = try await send(body: offer(), api: api)
        #expect(broken.status == 500)
        #expect(broken.body == Data(#"{"error":"failed"}"#.utf8))
    }

    @Test func onlyThePageIsServed() async throws {
        let page = try await send("GET", "/")
        #expect(page.status == 200)
        #expect(page.headers["Content-Type"]?.hasPrefix("text/html") == true)
        #expect(try await send("GET", "/js/main.js").status == 200)
        for path in ["/package.json", "/test/page.test.js", "/../README.md", "/js/../../README.md", "/js"] {
            #expect(try await send("GET", path).status == 404)
        }
        #expect(try await send("POST", "/").status == 405)
    }

    @Test func theHomeScreenIconIsServed() throws {
        let icon = try #require(try WebPage(directory: webDirectory).files["/icon.png"])
        #expect(icon.type == "image/png" && icon.data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
    }

    @Test func thePageIDChangesWithAnyFile() throws {
        let copy = FileManager.default.temporaryDirectory.appending(path: "page-\(UUID())")
        defer { try? FileManager.default.removeItem(at: copy) }
        try FileManager.default.copyItem(at: webDirectory, to: copy)
        let id = try WebPage(directory: webDirectory).id
        #expect(id.count == 16)
        #expect(try WebPage(directory: copy).id == id)
        try Data("// new".utf8).write(to: copy.appending(path: "js/mouse.js"))
        #expect(try WebPage(directory: copy).id != id)
    }

    @MainActor @Test func theServerFollowsTheAddressesAndKeepsItsPort() async throws {
        let page = try WebPage(directory: webDirectory)
        let make = { RequestHandler(page: page, host: $0, limit: FailureLimit(), api: api) }
        let first = WebServer(preferredPort: 48_765, makeHandler: make)
        first.listen(on: ["127.0.0.1"])
        let port = try #require(first.port)
        // The port is taken on this address, so another one is used.
        let second = WebServer(preferredPort: port, makeHandler: make)
        second.listen(on: ["127.0.0.1"])
        #expect(second.port != port)

        let url = URL(string: "http://127.0.0.1:\(port)/")!
        let (_, response) = try await URLSession.shared.data(from: url)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        first.listen(on: [])
        #expect(first.addresses.isEmpty)
        await #expect(throws: (any Error).self) {
            try await URLSession(configuration: .ephemeral).data(from: url)
        }
        // All the usual ports are taken.
        let blockers = try (0..<5).map { try HTTPServer(address: "127.0.0.1", port: 48_865 + $0) { _ in HTTPResponse(status: 200) } }
        let third = WebServer(preferredPort: 48_865, makeHandler: make)
        third.listen(on: ["127.0.0.1"])
        let other = try #require(third.port)
        let (_, answer) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(other)/")!)
        #expect((answer as? HTTPURLResponse)?.statusCode == 200)
        third.stop()
        blockers.forEach { $0.stop() }
        first.listen(on: ["127.0.0.1", "203.0.113.7"])
        #expect(first.port == port && first.addresses == ["127.0.0.1"])
        first.stop()
        second.stop()
    }

    @Test func onlyPrivateAddressesAreUsed() {
        typealias Interface = LocalAddress.Interface
        let all = [
            Interface(name: "lo0", ip: "127.0.0.1"), Interface(name: "utun3", ip: "100.64.0.1", isTailscale: true),
            Interface(name: "utun9", ip: "100.96.0.5"),
            Interface(name: "utun4", ip: "10.8.0.2"), Interface(name: "bridge100", ip: "192.168.64.1"),
            Interface(name: "en5", ip: "169.254.1.1"), Interface(name: "en7", ip: "10.0.0.7"),
            Interface(name: "en0", ip: "192.168.1.5"), Interface(name: "en8", ip: "8.8.8.8"),
            Interface(name: "en9", ip: "100.64.0.2"),
        ]
        #expect(LocalAddress.home(all).map(\.ip) == ["192.168.1.5", "10.0.0.7"])
        #expect(LocalAddress.tailscale(all).map(\.ip) == ["100.64.0.1"])
        #expect(LocalAddress.isTailscale6("fd7a:115c:a1e0::1") && !LocalAddress.isTailscale6("fd00::1"))
        for ip in ["172.16.0.1", "172.31.255.1"] { #expect(LocalAddress.isPrivate(ip)) }
        for ip in ["172.15.0.1", "172.32.0.1", "192.169.0.1", "11.0.0.1", "10.0.0", "10.0.0.256", ""] {
            #expect(!LocalAddress.isPrivate(ip))
        }
        #expect(LocalAddress.isTailscale("100.127.1.1") && !LocalAddress.isTailscale("100.128.0.1"))
    }

    @Test func aStillPictureIsSentOftenAtFirstThenOnceASecond() {
        let ms: Int64 = 1_000_000
        #expect(FrameSender.shouldResend(now: 100 * ms, lastSent: 0, hurryUntil: 3000 * ms))
        #expect(!FrameSender.shouldResend(now: 50 * ms, lastSent: 0, hurryUntil: 3000 * ms))
        #expect(!FrameSender.shouldResend(now: 5500 * ms, lastSent: 5000 * ms, hurryUntil: 3000 * ms))
        #expect(FrameSender.shouldResend(now: 6000 * ms, lastSent: 5000 * ms, hurryUntil: 3000 * ms))
    }
}
