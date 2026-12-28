import HostCore

extension CaptureState {
    /// The state in plain words, for the menu and the preview window.
    var summary: String {
        switch self {
        case .stopped: "Screen capture is off"
        case .needsPermission: "Screen Recording is not allowed"
        case .needsRestart: "Thumbdesk needs to reopen"
        case .starting: "Starting screen capture"
        case .running: "Capturing your screen"
        case .paused: "Paused while the screen is asleep"
        case .retrying: "Screen capture stopped. Trying again"
        }
    }

    var isMissingAccess: Bool {
        self == .needsPermission || self == .needsRestart
    }
}
