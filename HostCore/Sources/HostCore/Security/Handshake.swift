import CryptoKit
import Foundation

/// What the phone and the Mac send each other to connect. Nothing in it helps a listener: the code
/// and the phone's key are never sent, only proofs that work once.
struct Hello: Codable, Sendable {
    /// Random, signed and dated by the Mac.
    var challenge: String
    /// The Mac's half of a new secret, for adding a phone.
    var key: String
}

struct PairRequest: Codable, Sendable { var challenge, key, name, proof: String }
struct PairAnswer: Codable, Sendable { var id, proof: String }
struct OfferRequest: Codable, Sendable { var challenge, id, sdp, proof: String }
struct OfferAnswer: Codable, Sendable { var sdp, proof: String }

/// Checks those proofs. `Web/js/proof.js` is the phone's side.
///
/// Someone who can change the page on its way to the phone can still get in. Only an encrypted way,
/// like Tailscale, prevents that.
struct Handshake {
    static let life: TimeInterval = 30
    /// Seconds since the Mac started, also counting sleep. Setting the date does not change it.
    static var clock: TimeInterval { TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }

    /// Challenges are signed instead of remembered, so asking for many uses no memory.
    private let secret = SymmetricKey(size: .bits256)
    /// When the challenge was made that each phone last got in with. Only newer ones count, so a copied
    /// request is worth nothing, and one that arrives late does not replace a newer connection.
    private var newest: [String: TimeInterval] = [:]

    func hello(now: TimeInterval = clock) throws -> Hello {
        let body = "\(Int(now * 1000)).\(Secret.random(bytes: 16))"
        let challenge = "\(body).\(Self.proof(secret, ["challenge", body]))"
        return Hello(challenge: challenge, key: try macKey(for: challenge).publicKey.rawRepresentation.base64URL)
    }

    /// Returns when the challenge was made, in milliseconds.
    @discardableResult
    private func check(_ challenge: String, now: TimeInterval) throws -> TimeInterval {
        let parts = challenge.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3,
            Secret.isSame(Self.proof(secret, ["challenge", "\(parts[0]).\(parts[1])"]).utf8, parts[2].utf8),
            let made = Double(parts[0]), abs(now - made / 1000) < Self.life
        else { throw RequestError.stale }
        return made
    }

    /// Every challenge has its own key pair. It can be made again from the challenge.
    private func macKey(for challenge: String) throws -> Curve25519.KeyAgreement.PrivateKey {
        try .init(rawRepresentation: Self.mac(secret, ["mac key", challenge]))
    }

    /// The secret that the phone and the Mac have in common while a phone is added.
    func pairing(_ request: PairRequest, host: String, now: TimeInterval = clock) throws -> Pairing {
        try check(request.challenge, now: now)
        let mine = try macKey(for: request.challenge)
        guard let theirs = Data(base64URL: request.key),
            let key = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: theirs),
            let shared = try? mine.sharedSecretFromKeyAgreement(with: key)
        else { throw RequestError.malformed }
        let macKey = mine.publicKey.rawRepresentation.base64URL
        let link = Self.mac(
            SymmetricKey(data: shared), ["pair", host, request.challenge, macKey, request.key])
        return Pairing(link: SymmetricKey(data: link), request: request)
    }

    struct Pairing {
        fileprivate let link: SymmetricKey
        fileprivate let request: PairRequest

        func isRight(code: String) -> Bool {
            Secret.isSame(proof(link, ["code", code, request.name]).utf8, request.proof.utf8)
        }
        /// What the phone proves itself with from now on.
        var phoneKey: Data { mac(link, ["key"]) }
        func answer(id: UUID) -> PairAnswer {
            PairAnswer(id: id.uuidString, proof: proof(link, ["added", id.uuidString]))
        }
    }

    /// Lets each challenge in only once, so a copied request is worth nothing.
    mutating func accept(_ request: OfferRequest, key: Data?, host: String, now: TimeInterval = clock) throws {
        let made = try check(request.challenge, now: now)
        let right = Self.proof(
            SymmetricKey(data: key ?? Data(count: 32)),
            ["offer", host, request.challenge, request.id, request.sdp])
        guard Secret.isSame(right.utf8, request.proof.utf8), key != nil else { throw RequestError.wrongKey }
        guard made > newest[request.id] ?? 0 else { throw RequestError.stale }
        newest[request.id] = made
    }

    /// Shows the phone that this is the Mac it was added to.
    static func answer(_ sdp: String, to request: OfferRequest, key: Data) -> OfferAnswer {
        OfferAnswer(
            sdp: sdp, proof: proof(SymmetricKey(data: key), ["answer", request.challenge, sdp]))
    }

    /// Each part has its length in front, so parts can not be shifted into each other.
    static func mac(_ key: SymmetricKey, _ parts: [String]) -> Data {
        var text = Data()
        for part in parts { text += Data("\(part.utf8.count):\(part)".utf8) }
        return Data(HMAC<SHA256>.authenticationCode(for: text, using: key))
    }

    static func proof(_ key: SymmetricKey, _ parts: [String]) -> String { mac(key, parts).base64URL }
}

private func mac(_ key: SymmetricKey, _ parts: [String]) -> Data { Handshake.mac(key, parts) }
private func proof(_ key: SymmetricKey, _ parts: [String]) -> String { Handshake.proof(key, parts) }

extension Data {
    /// Without characters that need care in links or JSON.
    var base64URL: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init?(base64URL text: String) {
        let plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
    }
}
