import os

/// Keeps only the newest frame, so a slow reader skips frames instead of falling behind.
public final class LatestFrame: Sendable {
    public typealias Handler = @Sendable (CapturedFrame) -> Void

    private struct Contents {
        var frame: CapturedFrame?
        var handler: Handler?
        var source: Int?
    }

    private let contents = OSAllocatedUnfairLock(initialState: Contents())

    public init() {}

    /// The last picture. It stays available while the screen is not changing.
    public var current: CapturedFrame? { contents.withLock { $0.frame } }

    /// Called on the capture queue for each new frame. It must return quickly.
    public func setHandler(_ handler: Handler?) {
        contents.withLock { $0.handler = handler }
    }

    /// Accepts frames only from this stream from now on. The last picture stays. Nil accepts none.
    func accept(source: Int?) {
        contents.withLock { $0.source = source }
    }

    /// Returns false, and changes nothing, if the frame is a late one from an old stream.
    @discardableResult
    func publish(_ frame: CapturedFrame, from source: Int) -> Bool {
        let (isCurrent, handler) = contents.withLock { contents -> (Bool, Handler?) in
            guard contents.source == source else { return (false, nil) }
            contents.frame = frame
            return (true, contents.handler)
        }
        // Outside the lock, so the handler may read `current`.
        handler?(frame)
        return isCurrent
    }

    func clear() {
        contents.withLock { $0.frame = nil }
    }
}
