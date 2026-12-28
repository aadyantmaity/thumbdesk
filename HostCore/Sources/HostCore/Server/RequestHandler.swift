import FlyingFox
import Foundation

/// Why the Mac turned a phone away. The page turns these into plain sentences.
enum RequestError: String, Error {
    case malformed, tooLarge = "too-large", wrongKey = "wrong-key", wrongCode = "wrong-code"
    case tooMany = "too-many", foreign, permission, failed

    var status: HTTPStatusCode {
        switch self {
        case .malformed: .badRequest
        case .tooLarge: .payloadTooLarge
        case .wrongKey, .wrongCode, .foreign: .forbidden
        case .tooMany: .tooManyRequests
        case .permission: .serviceUnavailable
        case .failed: .internalServerError
        }
    }
}

/// What a phone can ask for over the web server. Everything else goes over the connection itself.
struct PhoneAPI: Sendable {
    struct Ticket: Encodable { var ticket, number: String }
    struct Decision: Encodable { var state: String; var key: String? }

    /// Sends the code from the QR code.
    var pair: @Sendable (_ code: String, _ name: String) async throws -> Ticket
    /// Asks whether someone at the Mac allowed it.
    var decision: @Sendable (_ ticket: String) async throws -> Decision
    /// Takes an approved phone's offer and returns the Mac's answer.
    var offer: @Sendable (_ key: String, _ sdp: String) async throws -> String
}

/// Answers every web request on one address. Nothing here logs a request, because they contain keys.
struct RequestHandler: HTTPHandler {
    static let maxBody = 64 * 1024

    var page: WebPage
    /// The only name this server answers to, such as `192.168.1.5:8765`. Another website that
    /// points its own name at this Mac sends that name, and is refused.
    var host: String
    var limit: FailureLimit
    var api: PhoneAPI

    private struct Pair: Decodable { var code, name: String }
    private struct Ask: Decodable { var ticket: String }
    private struct Offer: Decodable { var key, sdp: String }

    func handleRequest(_ request: HTTPRequest) async -> HTTPResponse {
        guard request.headers[.host] == host else { return refuse(.foreign) }
        if request.path.hasPrefix("/api/") {
            do {
                return respond(.ok, type: "application/json", body: try await callAPI(request))
            } catch {
                return refuse(error as? RequestError ?? .failed)
            }
        }
        guard request.method == .GET else { return respond(.methodNotAllowed) }
        guard let file = page.files[request.path] else { return respond(.notFound) }
        return respond(.ok, type: file.type, body: file.data)
    }

    private func callAPI(_ request: HTTPRequest) async throws -> Data {
        // Browsers always state the origin here, and pages can not change it.
        guard request.method == .POST, request.headers[HTTPHeader("Origin")] == "http://\(host)",
            request.headers[.contentType]?.hasPrefix("application/json") == true
        else { throw RequestError.foreign }
        let address = Self.address(of: request)
        guard !limit.isBlocked(address) else { throw RequestError.tooMany }
        let body = try await body(of: request)
        do {
            let result: any Encodable
            switch request.path {
            case "/api/pair":
                let pair: Pair = try read(body)
                result = try await api.pair(pair.code, pair.name)
            case "/api/decision":
                let ask: Ask = try read(body)
                result = try await api.decision(ask.ticket)
            case "/api/offer":
                let offer: Offer = try read(body)
                // Compared line by line, because Swift counts "\r\n" as one character.
                guard offer.sdp.hasPrefix("v=0"),
                    offer.sdp.split(whereSeparator: \.isNewline)
                        .contains(where: { $0.hasPrefix("m=video ") })
                else { throw RequestError.malformed }
                result = ["sdp": try await api.offer(offer.key, offer.sdp)]
                limit.recordSuccess(address)
            default: throw RequestError.malformed
            }
            return try JSONEncoder().encode(result)
        } catch let error as RequestError where error == .wrongKey || error == .wrongCode {
            limit.recordFailure(address)
            throw error
        }
    }

    private static func address(of request: HTTPRequest) -> String {
        switch request.remoteAddress {
        case .ip4(let ip, _), .ip6(let ip, _): ip
        default: "unknown"
        }
    }

    private func read<Value: Decodable>(_ body: Data) throws -> Value {
        guard let value = try? JSONDecoder().decode(Value.self, from: body) else {
            throw RequestError.malformed
        }
        return value
    }

    private func body(of request: HTTPRequest) async throws -> Data {
        if let count = request.bodySequence.count, count > Self.maxBody { throw RequestError.tooLarge }
        var body = Data()
        // The stated length can be missing, so also count what arrives.
        for try await part in request.bodySequence {
            body.append(part)
            if body.count > Self.maxBody { throw RequestError.tooLarge }
        }
        return body
    }

    private func refuse(_ error: RequestError) -> HTTPResponse {
        respond(
            error.status, type: "application/json",
            body: (try? JSONEncoder().encode(["error": error.rawValue])) ?? Data())
    }

    private func respond(
        _ status: HTTPStatusCode, type: String = "text/plain", body: Data = Data()
    ) -> HTTPResponse {
        HTTPResponse(
            statusCode: status,
            headers: [
                .contentType: type,
                HTTPHeader("Cache-Control"): "no-store",
                HTTPHeader("Referrer-Policy"): "no-referrer",
                HTTPHeader("X-Content-Type-Options"): "nosniff",
                HTTPHeader("Content-Security-Policy"):
                    "default-src 'none'; script-src 'self'; style-src 'self'; img-src data:; connect-src 'self'; "
                    + "media-src 'self' blob: mediastream:; base-uri 'none'; form-action 'none'; "
                    + "frame-ancestors 'none'",
            ],
            body: body)
    }
}
