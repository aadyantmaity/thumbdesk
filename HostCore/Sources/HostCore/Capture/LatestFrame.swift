import os

/// Keeps only the newest frame, so a slow reader skips frames instead of falling behind.
public final class LatestFrame: Sendable {
    public typealias Handler = @Sendable (CapturedFrame) -> Void

    private struct Contents {
        var frame: CapturedFrame?
        var handler: Handler?
    }

    private let contents = OSAllocatedUnfairLock(initialState: Contents())

    public init() {}

    /// The last picture. It stays available while the screen is not changing.
    public var current: CapturedFrame? { contents.withLock { $0.frame } }

    /// Called on the capture queue for each new frame. It must return quickly.
    public func setHandler(_ handler: Handler?) {
        contents.withLock { $0.handler = handler }
    }

    func publish(_ frame: CapturedFrame) {
        let handler = contents.withLock { contents in
            contents.frame = frame
            return contents.handler
        }
        handler?(frame)
    }

    func clear() {
        contents.withLock { $0.frame = nil }
    }
}
