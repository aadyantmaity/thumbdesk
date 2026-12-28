import Observation

/// Captures the main display. The interface reads `state` and never touches ScreenCaptureKit.
@MainActor
@Observable
public final class ScreenCapturer {
    public private(set) var state: CaptureState = .stopped
    /// New pictures in the last second. It is 0 when the screen is not changing.
    public private(set) var framesPerSecond: Double = 0
    /// Size of the captured picture, once running.
    public private(set) var captureSize: PixelSize?
    public let frames = LatestFrame()

    public init() {}

    /// Starts capture, or moves to `needsPermission` without showing a system prompt.
    public func start() {}
    public func stop() {}
    /// Shows the macOS prompt the first time. Later calls have no visible effect.
    public func requestPermission() {}
    /// Checks permission again. Call when the app becomes active.
    public func refreshPermission() {}
}
