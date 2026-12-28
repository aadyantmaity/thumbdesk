/// What screen capture is doing, in terms the interface can show.
public enum CaptureState: Equatable, Sendable {
    /// Nobody asked for capture.
    case stopped
    /// Screen Recording is not allowed yet.
    case needsPermission
    /// Screen Recording was allowed, but macOS applies it only after a relaunch.
    case needsRestart
    case starting
    case running
    /// The Mac or its display is asleep. Capture resumes by itself.
    case paused
    /// The stream failed and will be started again. `attempt` counts from 1.
    case retrying(attempt: Int)

    public var isMissingAccess: Bool { self == .needsPermission || self == .needsRestart }
}
