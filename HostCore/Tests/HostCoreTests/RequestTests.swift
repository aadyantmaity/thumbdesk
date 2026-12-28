import FlyingFox
import Foundation
import Testing

@testable import HostCore

private let webDirectory = URL(filePath: #filePath)
    .deletingLastPathComponent().appending(path: "../../../Web").standardizedFileURL
private let sdp = "v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\n"
private let host = "192.168.1.5:8765"
private let goodKey = "good"

private let api = PhoneAPI(
    pair: { code, _ in
        guard code == goodKey else { throw RequestError.wrongCode }
        return PhoneAPI.Ticket(ticket: "t", number: "0042")
    },
    decision: { _ in PhoneAPI.Decision(state: "waiting") },
    offer: { key, _ in
        guard key == goodKey else { throw RequestError.wrongKey }
        return "answer"
    })

struct RequestTests {
    private let limit = FailureLimit()

    private func send(
        _ method: HTTPMethod = .POST, _ path: String = "/api/offer", body: Data = Data(),
        headers: [String: String?] = [:], from ip: String = "192.168.1.9", api: PhoneAPI = api
    ) async throws -> HTTPResponse {
        let handler = RequestHandler(
            page: try WebPage(directory: webDirectory), host: host, limit: limit, api: api)
        var all: [String: String?] = [
            "Host": host, "Origin": "http://\(host)", "Content-Type": "application/json",
        ]
        all.merge(headers) { $1 }
        var fields = HTTPHeaders()
        for (name, value) in all { fields[HTTPHeader(name)] = value }
        return await handler.handleRequest(
            HTTPRequest(
                method: method, version: .http11, path: path, query: [], headers: fields,
                body: HTTPBodySequence(data: body),
                remoteAddress: .ip4(ip, port: 5000)))
    }

    private func offer(key: String = goodKey, sdp: String = sdp) throws -> Data {
        try JSONEncoder().encode(["key": key, "sdp": sdp])
    }

    @Test func aGoodOfferGetsTheAnswer() async throws {
        let response = try await send(body: offer())
        #expect(response.statusCode == .ok)
        let body = try await JSONDecoder().decode([String: String].self, from: response.bodyData)
        #expect(body == ["sdp": "answer"])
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
            for path in ["/api/pair", "/api/decision", "/api/offer"] {
                #expect(try await send(.POST, path, body: offer(), headers: headers).statusCode == .forbidden)
            }
        }
        #expect(try await send(.GET, "/", headers: ["Host": "evil.example"]).statusCode == .forbidden)
        #expect(try await send(.GET, "/api/offer").statusCode == .forbidden)
    }

    @Test func tooManyWrongTriesBlockOnlyThatAddress() async throws {
        for _ in 0..<FailureLimit.allowed {
            #expect(try await send(body: offer(key: "bad")).statusCode == .forbidden)
        }
        #expect(try await send(body: offer(key: "bad")).statusCode == .tooManyRequests)
        // Even the right key is refused now, or the limit could be used to test keys.
        #expect(try await send(body: offer()).statusCode == .tooManyRequests)
        let code = Data(#"{"code":"good","name":"x"}"#.utf8)
        #expect(try await send(.POST, "/api/pair", body: code).statusCode == .tooManyRequests)
        #expect(try await send(body: offer(), from: "192.168.1.10").statusCode == .ok)
    }

    @Test func theLimitEndsAndStaysSmall() {
        let limit = FailureLimit(), start = Date.now
        for _ in 0..<20 { limit.recordFailure("a", now: start) }
        #expect(limit.isBlocked("a", now: start + 299))
        #expect(!limit.isBlocked("a", now: start + 301))
        for number in 0..<2000 { limit.recordFailure("\(number)", now: start + 1) }
        #expect(!limit.isBlocked("a", now: start + 2), "the oldest address is forgotten")
        for _ in 0..<9 { limit.recordFailure("b", now: start) }
        limit.recordSuccess("b")
        limit.recordFailure("b", now: start)
        #expect(!limit.isBlocked("b", now: start))
    }

    @Test func malformedRequestsAreRefused() async throws {
        let bodies = try [
            Data(), Data("nonsense".utf8), Data("{}".utf8), Data(#"{"key":1,"sdp":2}"#.utf8),
            offer(sdp: ""), offer(sdp: "hello"), offer(sdp: "v=0\r\nm=audio 9 X 0\r\n"),
        ]
        for body in bodies { #expect(try await send(body: body).statusCode == .badRequest) }
        #expect(try await send(.POST, "/api/pair", body: Data("{}".utf8)).statusCode == .badRequest)
        #expect(try await send(.POST, "/api/other", body: offer()).statusCode == .badRequest)
        let big = Data(repeating: 65, count: RequestHandler.maxBody + 1)
        #expect(try await send(body: big).statusCode == .payloadTooLarge)
    }

    @Test func theReasonIsPassedOnButNotTheDetails() async throws {
        var api = api
        api.offer = { _, _ in throw RequestError.permission }
        #expect(try await send(body: offer(), api: api).statusCode == .serviceUnavailable)
        api.offer = { _, _ in throw CocoaError(.fileNoSuchFile) }
        let broken = try await send(body: offer(), api: api)
        #expect(broken.statusCode == .internalServerError)
        #expect(try await broken.bodyData == Data(#"{"error":"failed"}"#.utf8))
    }

    @Test func onlyThePageIsServed() async throws {
        let page = try await send(.GET, "/")
        #expect(page.statusCode == .ok)
        #expect(page.headers[.contentType]?.hasPrefix("text/html") == true)
        #expect(try await send(.GET, "/js/main.js").statusCode == .ok)
        for path in ["/package.json", "/test/page.test.js", "/../PLAN.md", "/js/../../PLAN.md", "/js"] {
            #expect(try await send(.GET, path).statusCode == .notFound)
        }
        #expect(try await send(.POST, "/").statusCode == .methodNotAllowed)
    }

    @MainActor @Test func theServerFollowsTheAddressesAndKeepsItsPort() async throws {
        let page = try WebPage(directory: webDirectory)
        let make = { RequestHandler(page: page, host: $0, limit: FailureLimit(), api: api) }
        let first = WebServer(preferredPort: 48_765, makeHandler: make)
        await first.listen(on: ["127.0.0.1"])
        let port = try #require(first.port)
        // The port is taken on this address, so another one is used.
        let second = WebServer(preferredPort: port, makeHandler: make)
        await second.listen(on: ["127.0.0.1"])
        #expect(second.port != port)

        let url = URL(string: "http://127.0.0.1:\(port)/")!
        let (_, response) = try await URLSession.shared.data(from: url)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        await first.listen(on: [])
        #expect(first.addresses.isEmpty)
        await #expect(throws: (any Error).self) {
            try await URLSession(configuration: .ephemeral).data(from: url)
        }
        await first.listen(on: ["127.0.0.1", "203.0.113.7"])
        #expect(first.port == port && first.addresses == ["127.0.0.1"])
        await first.stop()
        await second.stop()
    }

    @Test func onlyPrivateAddressesAreUsed() {
        typealias Interface = LocalAddress.Interface
        #expect(LocalAddress.usable([
            Interface(name: "lo0", ip: "127.0.0.1"), Interface(name: "utun3", ip: "100.64.0.1"),
            Interface(name: "utun4", ip: "10.8.0.2"), Interface(name: "bridge100", ip: "192.168.64.1"),
            Interface(name: "en5", ip: "169.254.1.1"), Interface(name: "en7", ip: "10.0.0.7"),
            Interface(name: "en0", ip: "192.168.1.5"), Interface(name: "en8", ip: "8.8.8.8"),
            Interface(name: "en9", ip: "100.64.0.2"),
        ]) == ["192.168.1.5", "10.0.0.7", "100.64.0.1"])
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
