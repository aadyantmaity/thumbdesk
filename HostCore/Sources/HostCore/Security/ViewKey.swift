import Foundation
import Security

/// Lets a phone see the screen. It is random, new on every launch, and never written anywhere.
struct ViewKey: Sendable {
    let text: String

    init() {
        var bytes = [UInt8](repeating: 0, count: 16)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "macOS could not provide random bytes")
        text = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Takes the same time wherever the first difference is.
    func matches(_ other: String) -> Bool {
        let a = Array(text.utf8), b = Array(other.utf8)
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}
