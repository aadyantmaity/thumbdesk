import Foundation
import Observation

/// Lets a new phone in with a 4-digit code that is only shown on the Mac's screen.
///
/// Four digits can be guessed, so few wrong tries are allowed, from all phones together.
@MainActor
@Observable
public final class PairingDesk {
    public enum Stage: Equatable, Sendable {
        case closed
        case showing(code: String, expires: Date)
        /// This phone entered the code and connects in a moment.
        case added(name: String)
        /// Too many wrong tries. Only someone at the Mac can show another code.
        case blocked
    }

    static let codeLife: TimeInterval = 5 * 60
    static let maxWrongTries = 10

    public private(set) var stage: Stage = .closed
    @ObservationIgnored private var wrongTries = 0

    /// Someone at the Mac asked for a code.
    func open(now: Date = .now) {
        wrongTries = 0
        showCode(now: now)
    }

    func close() { stage = .closed }

    /// Replaces an expired code. Call about once a second while a code is on screen.
    /// Wrong tries keep counting, or waiting would give more of them.
    func tick(now: Date = .now) {
        if case .showing(_, let expires) = stage, now >= expires { showCode(now: now) }
    }

    /// Returns the name for the new phone. The right code works once. The phone proves that it has the
    /// code without sending it, so `isRight` compares.
    func submit(name: String, now: Date = .now, isRight: (_ code: String) -> Bool) throws -> String {
        if stage == .blocked { throw RequestError.tooMany }
        guard case .showing(let right, let expires) = stage, now < expires else {
            throw RequestError.wrongCode
        }
        guard isRight(right) else {
            wrongTries += 1
            if wrongTries >= Self.maxWrongTries { stage = .blocked }
            throw RequestError.wrongCode
        }
        let name = Self.cleaned(name)
        stage = .added(name: name)
        return name
    }

    private func showCode(now: Date) {
        var random = SystemRandomNumberGenerator()
        stage = .showing(
            code: String(format: "%04d", Int.random(in: 0...9999, using: &random)),
            expires: now + Self.codeLife)
    }

    /// The phone chooses this text and it appears on the Mac, so it must stay short and plain.
    static func cleaned(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -'’."))
        let plain = String(String.UnicodeScalarView(name.unicodeScalars.filter(allowed.contains)))
            .trimmingCharacters(in: .whitespaces)
        // One visible character can hold thousands of accents, so count the parts.
        return plain.isEmpty ? "iPhone" : String(String.UnicodeScalarView(plain.unicodeScalars.prefix(30)))
    }
}
