import Foundation

/// Where the app was opened from.
public enum AppPlace {
    /// On the downloaded disk, or in the hidden folder where macOS runs a download that was not
    /// moved yet. From there, permissions and opening at login would not last.
    public static func isTemporary(_ path: String) -> Bool {
        path.hasPrefix("/Volumes/Thumbdesk") || path.contains("/AppTranslocation/")
    }
}

/// The steps of the welcome window, in order.
public enum WelcomeStep: Int, CaseIterable, Sendable {
    case screen, control, login, connect

    /// Thumbdesk has to reopen during setup, and then goes on where the person was.
    public static func first(canSeeScreen: Bool, canControl: Bool) -> WelcomeStep {
        if !canSeeScreen { return .screen }
        return canControl ? .login : .control
    }
}

/// The steps for setting up Tailscale, in order.
public enum TailscaleStep: Int, CaseIterable, Sendable {
    case mac, phone, signIn, connect
}

/// Remembers whether someone went through the welcome window, and saw how to use Thumbdesk.
@MainActor
public struct WelcomeRecord {
    private static let key = "hasFinishedWelcome"
    private static let guideKey = "hasSeenGuide"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func finish() { defaults.set(true, forKey: Self.key) }

    public var hasSeenGuide: Bool { defaults.bool(forKey: Self.guideKey) }
    public func sawGuide() { defaults.set(true, forKey: Self.guideKey) }

    public func isNeeded(phones: PhoneList) -> Bool {
        // Someone with a phone knows Thumbdesk, also if all phones are removed later.
        if !phones.phones.isEmpty { finish() }
        return phones.canBeRead && !defaults.bool(forKey: Self.key)
    }
}
