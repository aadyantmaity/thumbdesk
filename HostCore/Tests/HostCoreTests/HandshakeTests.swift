import CryptoKit
import Foundation
import Testing

@testable import HostCore

let address = "192.168.1.5:8765"

/// A pretend phone's side of the handshake.
struct PhoneKey {
    var id: String
    var key: Data

    static func request(_ hello: Hello, code: String, name: String = "iPhone", host: String = address) throws -> (PairRequest, SymmetricKey) {
        let mine = Curve25519.KeyAgreement.PrivateKey()
        let mac = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: try #require(Data(base64URL: hello.key)))
        let key = mine.publicKey.rawRepresentation.base64URL
        let link = SymmetricKey(data: Handshake.mac(
            SymmetricKey(data: try mine.sharedSecretFromKeyAgreement(with: mac)),
            ["pair", host, hello.challenge, hello.key, key]))
        let proof = Handshake.proof(link, ["code", code, name])
        return (PairRequest(challenge: hello.challenge, key: key, name: name, proof: proof), link)
    }

    static func pair(with hello: Hello, code: String, send: (PairRequest) throws -> PairAnswer) throws -> PhoneKey {
        let (request, link) = try request(hello, code: code)
        let answer = try send(request)
        #expect(answer.proof == Handshake.proof(link, ["added", answer.id]))
        return PhoneKey(id: answer.id, key: Handshake.mac(link, ["key"]))
    }

    func sign(_ sdp: String, challenge: String, host: String = address) -> OfferRequest {
        OfferRequest(
            challenge: challenge, id: id, sdp: sdp,
            proof: Handshake.proof(SymmetricKey(data: key), ["offer", host, challenge, id, sdp]))
    }

    @MainActor func sign(_ sdp: String, for host: PhoneHost) throws -> OfferRequest {
        sign(sdp, challenge: try host.hello().challenge)
    }
}

struct HandshakeTests {
    private let now: TimeInterval = 5000
    private let phone = PhoneKey(id: "a", key: Data(repeating: 1, count: 32))

    @Test func theCodeIsProvenButNeverSent() throws {
        let handshake = Handshake(), hello = try handshake.hello(now: now)
        let (request, link) = try PhoneKey.request(hello, code: "0429")
        let pairing = try handshake.pairing(request, host: address, now: now)
        #expect(pairing.isRight(code: "0429") && !pairing.isRight(code: "0428") && !pairing.isRight(code: ""))
        #expect(pairing.phoneKey == Handshake.mac(link, ["key"]))
        #expect(try handshake.pairing(request, host: "192.168.1.6:8765", now: now).isRight(code: "0429") == false)
        var renamed = request
        renamed.name = "Other"
        #expect(try !handshake.pairing(renamed, host: address, now: now).isRight(code: "0429"))
    }

    @Test func aCopiedOfferIsWorthNothing() throws {
        var handshake = Handshake()
        let offer = phone.sign("v=0", challenge: try handshake.hello(now: now).challenge)
        try handshake.accept(offer, key: phone.key, host: address, now: now)
        #expect(throws: RequestError.stale) { try handshake.accept(offer, key: phone.key, host: address, now: now + 1) }
        #expect(throws: RequestError.stale) { try handshake.accept(offer, key: phone.key, host: address, now: now + 60) }
        var restarted = Handshake()
        #expect(throws: RequestError.stale) { try restarted.accept(offer, key: phone.key, host: address, now: now) }
    }

    @Test func aChangedOfferIsRefused() throws {
        var handshake = Handshake()
        let offer = phone.sign("v=0", challenge: try handshake.hello(now: now).challenge)
        var other = offer
        other.sdp = "v=0\r\na=fingerprint:theirs"
        #expect(throws: RequestError.wrongKey) { try handshake.accept(other, key: phone.key, host: address, now: now) }
        #expect(throws: RequestError.wrongKey) { try handshake.accept(offer, key: phone.key, host: "10.0.0.1:8765", now: now) }
        #expect(throws: RequestError.wrongKey) { try handshake.accept(offer, key: Data(count: 32), host: address, now: now) }
        // A wrong try does not use up the real phone's challenge.
        try handshake.accept(offer, key: phone.key, host: address, now: now)
    }

    /// Nobody may get in as a phone that does not exist, with the key that stands in for it.
    @Test func anUnknownPhoneIsRefusedWhateverItProves() throws {
        var handshake = Handshake()
        let nobody = PhoneKey(id: "x", key: Data(count: 32))
        let offer = nobody.sign("v=0", challenge: try handshake.hello(now: now).challenge)
        #expect(throws: RequestError.wrongKey) { try handshake.accept(offer, key: nil, host: address, now: now) }
    }

    @Test func madeUpAndOldChallengesAreRefused() throws {
        var handshake = Handshake()
        let real = try handshake.hello(now: now).challenge
        let ms = Int(now * 1000)
        for bad in ["", "..", "1.2.3", real + "x", real + ".x", "\(ms + 1)" + real.dropFirst("\(ms)".count)] {
            let offer = phone.sign("v=0", challenge: bad)
            #expect(throws: RequestError.stale) { try handshake.accept(offer, key: phone.key, host: address, now: now) }
        }
        let offer = phone.sign("v=0", challenge: real)
        #expect(throws: RequestError.stale) { try handshake.accept(offer, key: phone.key, host: address, now: now + 31) }
    }

    /// These would give a secret that everyone knows.
    @Test func weakKeysAreRefused() throws {
        let handshake = Handshake(), hello = try handshake.hello(now: now)
        for key in ["", "x", Data(count: 32).base64URL, (Data([1]) + Data(count: 31)).base64URL] {
            let request = PairRequest(challenge: hello.challenge, key: key, name: "a", proof: "")
            #expect(throws: RequestError.malformed) { try handshake.pairing(request, host: address, now: now) }
        }
    }

    /// `proof.test.js` expects the same, so the page and the Mac agree.
    @Test func thePageGetsTheSameResults() {
        #expect(Handshake.proof(SymmetricKey(data: Data(repeating: 1, count: 32)), ["offer", "é\r\n", ""]) == samePieces)
    }
}
private let samePieces = "PERhh-5TmkZvIIgE_JkZ8GblN8zliAw5Zs422zwIV38"

@MainActor struct NetworkAccessTests {
    private final class Place {
        var interfaces = [LocalAddress.Interface(name: "en0", ip: "192.168.1.5"), .init(name: "utun3", ip: "100.64.0.1", isTailscale: true)]
        var networks = ["en0": "home"]
    }
    private func make(_ place: Place, _ defaults: UserDefaults) -> NetworkAccess {
        NetworkAccess(system: NetworkSystem(interfaces: { place.interfaces }, networks: { place.networks }), defaults: defaults)
    }

    @Test func onlyAllowedNetworksAreAnswered() throws {
        let place = Place(), defaults = try #require(UserDefaults(suiteName: "networks-\(UUID())"))
        let access = make(place, defaults)
        #expect(access.addresses() == ["100.64.0.1"] && access.state == .off)
        access.set(true)
        #expect(access.addresses() == ["192.168.1.5", "100.64.0.1"] && access.state == .on)
        // A café that gives the same address.
        place.networks = ["en0": "café"]
        #expect(access.addresses() == ["100.64.0.1"] && access.state == .off && access.others == 1)
        place.networks = [:]
        #expect(access.addresses() == ["100.64.0.1"] && access.state == .unknown)
        access.set(true)
        #expect(access.addresses() == ["100.64.0.1"], "a network that can not be recognized is never allowed")
        place.networks = ["en0": "home"]
        #expect(make(place, defaults).addresses().count == 2, "remembered after a restart")
        access.set(false)
        #expect(access.addresses() == ["100.64.0.1"] && access.state == .off)
        place.interfaces = []
        #expect(access.addresses().isEmpty && access.state == .none)
    }

    @Test func onlyOneOfTwoNetworksIsAllowed() throws {
        let place = Place(), access = make(place, try #require(UserDefaults(suiteName: "networks-\(UUID())")))
        place.interfaces.append(.init(name: "en7", ip: "10.0.0.7"))
        place.networks["en7"] = "office"
        access.set(true)
        #expect(access.addresses() == ["192.168.1.5", "100.64.0.1"] && access.state == .on)
        access.set(false)
        #expect(access.addresses() == ["100.64.0.1"] && access.state == .off)
    }

    @Test func otherNetworksCanBeForgotten() throws {
        let place = Place(), access = make(place, try #require(UserDefaults(suiteName: "networks-\(UUID())")))
        access.set(true)
        place.networks = ["en0": "work"]
        access.set(true)
        access.forgetOthers()
        #expect(access.addresses().count == 2 && access.others == 0)
        place.networks = ["en0": "home"]
        #expect(access.addresses() == ["100.64.0.1"])
    }

    @Test func aNetworkIsRecognizedByItsRouterOnly() {
        #expect(NetworkSystem.identity("IPv4.Router=192.168.1.1") == nil)
        let one = NetworkSystem.identity("IPv4.Router=192.168.1.1;IPv4.RouterHardwareAddress=aa:bb:cc:dd:ee:ff")
        let two = NetworkSystem.identity("IPv4.Router=192.168.1.1;IPv4.RouterHardwareAddress=aa:bb:cc:dd:ee:fe")
        #expect(one != nil && one != two && one?.contains("aa:bb") == false)
    }
}

extension NetworkAccess {
    static func pretend(interfaces: [LocalAddress.Interface] = []) -> NetworkAccess {
        let networks = Dictionary(interfaces.map { ($0.name, $0.name) }) { first, _ in first }
        return NetworkAccess(
            system: NetworkSystem(interfaces: { interfaces }, networks: { networks }),
            defaults: UserDefaults(suiteName: "networks-\(UUID())")!)
    }
}
