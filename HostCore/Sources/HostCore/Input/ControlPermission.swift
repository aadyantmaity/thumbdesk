import ApplicationServices
import Observation

/// Whether macOS lets Thumbdesk move the mouse. This is the Accessibility permission.
@MainActor
@Observable
public final class ControlPermission {
    public private(set) var isAllowed = false
    @ObservationIgnored private let check: () -> Bool

    public convenience init() { self.init(check: AXIsProcessTrusted) }

    init(check: @escaping () -> Bool) {
        self.check = check
        isAllowed = check()
    }

    /// macOS does not reliably say when this changes, so ask now and then.
    public func refresh() {
        let now = check()
        if now != isAllowed { isAllowed = now }
    }

    /// Shows the macOS prompt, and adds Thumbdesk to the list in System Settings.
    public func request() {
        // The value of kAXTrustedCheckOptionPrompt, which Swift 6 does not let us read safely.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        refresh()
    }
}
