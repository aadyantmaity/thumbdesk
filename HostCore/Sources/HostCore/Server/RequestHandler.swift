import Foundation

/// Why the Mac turned a phone away. The page turns these into plain sentences.
enum RequestError: String, Error {
    case malformed, tooLarge = "too-large", wrongKey = "wrong-key", wrongCode = "wrong-code"
    /// The challenge is too old or was used before. A new one helps.
    case stale
    case tooMany = "too-many", foreign, permission, failed

    var status: Int {
        switch self {
        case .malformed: 400
        case .tooLarge: 413
        case .wrongKey, .wrongCode, .foreign: 403
        case .stale: 409
        case .tooMany: 429
        case .permission: 503
        case .failed: 500
        }
    }
}

/// What a phone can ask for over the web server. Everything else goes over the connection itself.
struct PhoneAPI: Sendable {
    var hello: @Sendable () async throws -> Hello
    /// Adds a phone that proves it knows the code on the Mac's screen.
    var pair: @Sendable (PairRequest) async throws -> PairAnswer
    /// Takes an approved phone's offer and returns the Mac's answer.
    var offer: @Sendable (OfferRequest, _ sender: String) async throws -> OfferAnswer
}

/// Answers every web request on one address. Nothing here logs a request, because they say who connects.
struct RequestHandler: Sendable {
    var page: WebPage
    /// The only name this server answers to, such as `192.168.1.5:8765`. Another website that
    /// points its own name at this Mac sends that name, and is refused.
    var host: String
    var limit: FailureLimit
    var api: PhoneAPI

    func handle(_ request: HTTPRequest) async -> HTTPResponse {
        guard request.headers["host"] == host else { return refuse(.foreign) }
        if request.path.hasPrefix("/api/") {
            do {
                return respond(200, type: "application/json", body: try await callAPI(request))
            } catch {
                return refuse(error as? RequestError ?? .failed)
            }
        }
        guard request.method == "GET" else { return respond(405) }
        guard let file = page.files[request.path] else { return respond(404) }
        return respond(200, type: file.type, body: file.data)
    }

    private func callAPI(_ request: HTTPRequest) async throws -> Data {
        // Browsers always state the origin here, and pages can not change it.
        guard request.method == "POST", request.headers["origin"] == "http://\(host)",
            request.headers["content-type"]?.hasPrefix("application/json") == true
        else { throw RequestError.foreign }
        let address = request.sender
        guard limit.begin(address) else { throw RequestError.tooMany }
        var isWrong = false
        defer { if !isWrong { limit.takeBack(address) } }
        guard request.body.count <= HTTPReader.maxBody else { throw RequestError.tooLarge }
        let body = request.body
        do {
            let result: any Encodable
            switch request.path {
            case "/api/hello": result = try await api.hello()
            case "/api/pair": result = try await api.pair(try read(body))
            case "/api/offer":
                let offer: OfferRequest = try read(body)
                // Compared line by line, because Swift counts "\r\n" as one character.
                guard offer.sdp.hasPrefix("v=0"),
                    offer.sdp.split(whereSeparator: \.isNewline)
                        .contains(where: { $0.hasPrefix("m=video ") })
                else { throw RequestError.malformed }
                result = try await api.offer(offer, address)
                limit.recordSuccess(address)
            default: throw RequestError.malformed
            }
            return try JSONEncoder().encode(result)
        } catch let error as RequestError where error == .wrongKey || error == .wrongCode {
            isWrong = true
            throw error
        }
    }

    private func read<Value: Decodable>(_ body: Data) throws -> Value {
        guard let value = try? JSONDecoder().decode(Value.self, from: body) else {
            throw RequestError.malformed
        }
        return value
    }

    private func refuse(_ error: RequestError) -> HTTPResponse {
        respond(
            error.status, type: "application/json",
            body: (try? JSONEncoder().encode(["error": error.rawValue])) ?? Data())
    }

    private func respond(
        _ status: Int, type: String = "text/plain", body: Data = Data()
    ) -> HTTPResponse {
        HTTPResponse(
            status: status,
            headers: [
                "Content-Type": type,
                "Cache-Control": "no-store",
                "Referrer-Policy": "no-referrer",
                "X-Content-Type-Options": "nosniff",
                "Content-Security-Policy":
                    "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; connect-src 'self'; "
                    + "media-src 'self' blob: mediastream:; base-uri 'none'; form-action 'none'; "
                    + "frame-ancestors 'none'",
            ],
            body: body)
    }
}
