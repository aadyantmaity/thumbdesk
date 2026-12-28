import FlyingFox
import Foundation

/// Why the Mac turned a phone away. The page turns these into plain sentences.
enum OfferError: String, Error {
    case malformed, tooLarge = "too-large", wrongKey = "wrong-key"
    case permission, failed

    var status: HTTPStatusCode {
        switch self {
        case .malformed: .badRequest
        case .tooLarge: .payloadTooLarge
        case .wrongKey: .forbidden
        case .permission: .serviceUnavailable
        case .failed: .internalServerError
        }
    }
}

/// Answers every web request. Nothing here logs a request, because an offer contains the key.
struct RequestHandler: HTTPHandler {
    static let maxBody = 64 * 1024

    var page: WebPage
    var key: ViewKey
    /// Takes the phone's offer and returns the Mac's answer.
    var answer: @Sendable (_ offer: String) async throws -> String

    private struct Offer: Decodable {
        var key: String
        var sdp: String
    }

    func handleRequest(_ request: HTTPRequest) async -> HTTPResponse {
        if request.path == "/api/offer" {
            guard request.method == .POST else { return respond(.methodNotAllowed) }
            do {
                let sdp = try await answer(try await offer(in: request))
                return respond(.ok, json: ["sdp": sdp])
            } catch {
                let error = error as? OfferError ?? .failed
                return respond(error.status, json: ["error": error.rawValue])
            }
        }
        guard request.method == .GET else { return respond(.methodNotAllowed) }
        guard let file = page.files[request.path] else { return respond(.notFound) }
        return respond(.ok, type: file.type, body: file.data)
    }

    private func offer(in request: HTTPRequest) async throws -> String {
        if let count = request.bodySequence.count, count > Self.maxBody { throw OfferError.tooLarge }
        var body = Data()
        // The stated length can be missing, so also count what arrives.
        for try await part in request.bodySequence {
            body.append(part)
            if body.count > Self.maxBody { throw OfferError.tooLarge }
        }
        guard let offer = try? JSONDecoder().decode(Offer.self, from: body) else {
            throw OfferError.malformed
        }
        guard key.matches(offer.key) else { throw OfferError.wrongKey }
        // Compared line by line, because Swift counts "\r\n" as one character.
        guard offer.sdp.hasPrefix("v=0"),
            offer.sdp.split(whereSeparator: \.isNewline).contains(where: { $0.hasPrefix("m=video ") })
        else {
            throw OfferError.malformed
        }
        return offer.sdp
    }

    private func respond(_ status: HTTPStatusCode, json: [String: String]) -> HTTPResponse {
        respond(status, type: "application/json", body: (try? JSONEncoder().encode(json)) ?? Data())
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
                    "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; "
                    + "media-src 'self' blob: mediastream:; base-uri 'none'; form-action 'none'; "
                    + "frame-ancestors 'none'",
            ],
            body: body)
    }
}
