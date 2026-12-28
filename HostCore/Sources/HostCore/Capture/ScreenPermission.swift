import CoreGraphics
import Foundation

/// Whether this process can capture the screen now.
enum ScreenPermission: Equatable, Sendable {
    case allowed
    case missing
    /// Allowed in System Settings, but this process still gets the old answer.
    case restartNeeded
}

/// What macOS says about permission without showing a prompt.
struct PermissionSignals: Equatable, Sendable {
    /// `CGPreflightScreenCaptureAccess`. The process may keep getting the answer from its launch.
    var preflight: Bool
    /// macOS hides the window titles of other apps from a process without Screen Recording, so
    /// seeing one shows that access is allowed. Seeing none proves nothing.
    var seesOtherWindowTitles: Bool

    /// `refused` means ScreenCaptureKit turned us away, so a positive preflight answer is out of date.
    func permission(refused: Bool) -> ScreenPermission {
        switch (preflight, seesOtherWindowTitles) {
        case (true, _): refused ? .missing : .allowed
        case (false, true): .restartNeeded
        case (false, false): .missing
        }
    }

    /// Whether macOS now shows a sign of access that it did not show before.
    func showsNewAccess(since old: PermissionSignals) -> Bool {
        (preflight && !old.preflight) || (seesOtherWindowTitles && !old.seesOtherWindowTitles)
    }
}

extension PermissionSignals {
    /// Reads the signals. Window titles are only checked for being present, never kept.
    static func current() -> PermissionSignals {
        PermissionSignals(
            preflight: CGPreflightScreenCaptureAccess(),
            seesOtherWindowTitles: canSeeOtherWindowTitles())
    }

    private static func canSeeOtherWindowTitles() -> Bool {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        let ownProcess = ProcessInfo.processInfo.processIdentifier
        return windows.contains { window in
            // Layer 0 holds normal app windows. System items on other layers can have a
            // visible name even without permission.
            guard window[kCGWindowLayer as String] as? Int == 0,
                let owner = window[kCGWindowOwnerPID as String] as? pid_t, owner != ownProcess,
                let title = window[kCGWindowName as String] as? String
            else { return false }
            return !title.isEmpty
        }
    }
}
