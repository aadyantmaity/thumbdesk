import Foundation
import Observation

/// Handles one phone at a time that wants to be approved.
///
/// Showing a code → the phone sends it, which destroys it → someone at the Mac compares the number
/// and allows it → the phone collects its key once.
@MainActor
@Observable
public final class PairingDesk {
    public struct Request: Equatable, Sendable {
        public let phoneName: String
        /// The phone shows the same number.
        public let number: String
        let ticket: String
        let expires: Date
    }

    public enum Stage: Equatable, Sendable {
        case closed
        case showing(code: String, expires: Date)
        case asking(Request)
        /// Allowed, but the phone has not collected its key yet.
        case allowed(Request)
    }

    enum Outcome: Equatable { case waiting, denied, allowed(name: String) }

    static let codeLife: TimeInterval = 5 * 60
    static let requestLife: TimeInterval = 2 * 60

    public private(set) var stage: Stage = .closed
    /// Lets the phone find out that it was denied.
    @ObservationIgnored private var deniedTicket: String?

    func showCode(now: Date = .now) {
        stage = .showing(code: Secret.random(bytes: 16), expires: now + Self.codeLife)
    }

    func close() {
        if case .asking(let request) = stage { deniedTicket = request.ticket }
        stage = .closed
    }

    /// Replaces what has expired. Call about once a second while a code is on screen.
    func tick(now: Date = .now) {
        switch stage {
        case .closed: break
        case .showing(_, let expires): if now >= expires { showCode(now: now) }
        case .asking(let request), .allowed(let request):
            if now >= request.expires { showCode(now: now) }
        }
    }

    /// The code works once: the right one is destroyed here, whatever happens next.
    func submit(code: String, name: String, now: Date = .now) throws -> Request {
        guard case .showing(let right, let expires) = stage, now < expires,
            Secret.isSame(right.utf8, code.utf8)
        else { throw RequestError.wrongCode }
        var random = SystemRandomNumberGenerator()
        let request = Request(
            phoneName: Self.cleaned(name),
            number: String(format: "%04d", Int.random(in: 0...9999, using: &random)),
            ticket: Secret.random(bytes: 16), expires: now + Self.requestLife)
        stage = .asking(request)
        return request
    }

    public func allow(_ request: Request, now: Date = .now) {
        // The question may have changed between the look and the click.
        guard stage == .asking(request), now < request.expires else { return }
        stage = .allowed(request)
    }

    public func deny(_ request: Request, now: Date = .now) {
        guard stage == .asking(request) else { return }
        deniedTicket = request.ticket
        showCode(now: now)
    }

    /// Says how it went. An approval can be collected only once.
    func collect(ticket: String, now: Date = .now) throws -> Outcome {
        if let deniedTicket, Secret.isSame(deniedTicket.utf8, ticket.utf8) { return .denied }
        switch stage {
        case .asking(let request)
        where Secret.isSame(request.ticket.utf8, ticket.utf8) && now < request.expires:
            return .waiting
        case .allowed(let request)
        where Secret.isSame(request.ticket.utf8, ticket.utf8) && now < request.expires:
            stage = .closed
            return .allowed(name: request.phoneName)
        default: throw RequestError.wrongCode
        }
    }

    /// The phone chooses this text and it appears on the Mac, so it must stay short and plain.
    static func cleaned(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -'’."))
        let plain = String(String.UnicodeScalarView(name.unicodeScalars.filter(allowed.contains)))
            .trimmingCharacters(in: .whitespaces)
        return plain.isEmpty ? "iPhone" : String(plain.prefix(30))
    }
}
