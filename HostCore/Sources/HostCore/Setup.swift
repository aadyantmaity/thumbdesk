import Foundation

/// The steps of the welcome window, in order.
public enum WelcomeStep: Int, CaseIterable, Sendable {
    case screen, control, login, connect

    /// Thumbdesk has to reopen during setup, and then goes on where the person was.
    public static func first(canSeeScreen: Bool, canControl: Bool) -> WelcomeStep {
        if !canSeeScreen { return .screen }
        return canControl ? .login : .control
    }
}

/// The steps for using Thumbdesk away from home, in order.
public enum AwayStep: Int, CaseIterable, Sendable {
    case mac, phone, signIn, connect
}

/// Remembers whether someone went through the welcome window.
@MainActor
public struct WelcomeRecord {
    private static let key = "hasFinishedWelcome"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func finish() { defaults.set(true, forKey: Self.key) }

    public func isNeeded(phones: PhoneList) -> Bool {
        // Someone with a phone knows Thumbdesk, also if all phones are removed later.
        if !phones.phones.isEmpty { finish() }
        return phones.canBeRead && !defaults.bool(forKey: Self.key)
    }
}
