import FlyingFox
import Foundation
import Testing

@testable import HostCore

private let webDirectory = URL(filePath: #filePath)
    .deletingLastPathComponent().appending(path: "../../../Web").standardizedFileURL
private let sdp = "v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\n"

struct RequestTests {
    private let key = ViewKey()

    private func send(
        _ method: HTTPMethod = .POST, _ path: String = "/api/offer", body: Data = Data(),
        answer: @escaping @Sendable (String) async throws -> String = { _ in "answer" }
    ) async throws -> HTTPResponse {
        let handler = RequestHandler(page: try WebPage(directory: webDirectory), key: key, answer: answer)
        return await handler.handleRequest(
            HTTPRequest(
                method: method, version: .http11, path: path, query: [], headers: [:], body: body))
    }

    private func offer(key: String, sdp: String = sdp) throws -> Data {
        try JSONEncoder().encode(["key": key, "sdp": sdp])
    }

    @Test func aGoodOfferGetsTheAnswer() async throws {
        let response = try await send(body: offer(key: key.text)) { offer in
            #expect(offer == sdp)
            return "answer"
        }
        #expect(response.statusCode == .ok)
        let body = try await JSONDecoder().decode([String: String].self, from: response.bodyData)
        #expect(body == ["sdp": "answer"])
    }

    @Test func aWrongKeyNeverReachesTheConnection() async throws {
        for wrong in ["", "x", ViewKey().text, key.text + "x", String(key.text.dropLast())] {
            let response = try await send(body: offer(key: wrong)) { _ in
                Issue.record("A wrong key was accepted")
                return ""
            }
            #expect(response.statusCode == .forbidden)
        }
    }

    @Test func malformedOffersAreRefused() async throws {
        let bodies = try [
            Data(), Data("nonsense".utf8), Data("{}".utf8), Data(#"{"key":1,"sdp":2}"#.utf8),
            offer(key: key.text, sdp: ""), offer(key: key.text, sdp: "hello"),
            offer(key: key.text, sdp: "v=0\r\nm=audio 9 X 0\r\n"),
        ]
        for body in bodies {
            let response = try await send(body: body) { _ in
                Issue.record("A malformed offer was accepted")
                return ""
            }
            #expect(response.statusCode == .badRequest)
        }
    }

    @Test func oversizedBodiesAreRefused() async throws {
        let big = Data(repeating: 65, count: RequestHandler.maxBody + 1)
        #expect(try await send(body: big).statusCode == .payloadTooLarge)
    }

    @Test func theReasonIsPassedOnButNotTheDetails() async throws {
        let refused = try await send(body: offer(key: key.text)) { _ in throw OfferError.permission }
        #expect(refused.statusCode == .serviceUnavailable)
        let broken = try await send(body: offer(key: key.text)) { _ in throw CocoaError(.fileNoSuchFile) }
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
        #expect(try await send(.GET, "/api/offer").statusCode == .methodNotAllowed)
        #expect(try await send(.POST, "/").statusCode == .methodNotAllowed)
    }

    @Test func keysAreLongAndDifferent() {
        #expect(key.text.count == 22)
        #expect(ViewKey().text != key.text)
        #expect(key.matches(key.text))
    }

    @MainActor @Test func aTakenPortFallsBackToAnother() async throws {
        let handler = RequestHandler(page: try WebPage(directory: webDirectory), key: key) { _ in "" }
        let first = WebServer(), second = WebServer()
        let port = try await first.start(handler: handler, preferredPort: 48_765)
        let other = try await second.start(handler: handler, preferredPort: port)
        #expect(other != port)
        let (_, response) = try await URLSession.shared.data(
            from: URL(string: "http://127.0.0.1:\(other)/")!)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        await first.stop()
        await second.stop()
    }

    @Test func theAddressIsOneAPhoneCanReach() {
        typealias Interface = LocalAddress.Interface
        #expect(LocalAddress.best(of: [
            Interface(name: "lo0", ip: "127.0.0.1"), Interface(name: "utun3", ip: "100.64.0.1"),
            Interface(name: "bridge100", ip: "192.168.64.1"), Interface(name: "en5", ip: "169.254.1.1"),
            Interface(name: "en7", ip: "10.0.0.7"), Interface(name: "en0", ip: "192.168.1.5"),
        ]) == "192.168.1.5")
        #expect(LocalAddress.best(of: [Interface(name: "utun3", ip: "100.64.0.1")]) == nil)
    }

    @Test func aStillPictureIsSentOftenAtFirstThenOnceASecond() {
        let ms: Int64 = 1_000_000
        #expect(FrameSender.shouldResend(now: 100 * ms, lastSent: 0, hurryUntil: 3000 * ms))
        #expect(!FrameSender.shouldResend(now: 50 * ms, lastSent: 0, hurryUntil: 3000 * ms))
        #expect(!FrameSender.shouldResend(now: 5500 * ms, lastSent: 5000 * ms, hurryUntil: 3000 * ms))
        #expect(FrameSender.shouldResend(now: 6000 * ms, lastSent: 5000 * ms, hurryUntil: 3000 * ms))
    }
}
