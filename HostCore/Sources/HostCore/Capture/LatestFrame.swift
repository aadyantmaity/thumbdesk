import os

/// Keeps only the newest frame, so a slow reader skips frames instead of falling behind.
public final class LatestFrame: Sendable {
    public typealias Handler = @Sendable (CapturedFrame) -> Void

    public struct HandlerID: Hashable, Sendable {
        fileprivate let number: Int
    }

    private struct Contents {
        var frame: CapturedFrame?
        var handlers: [HandlerID: Handler] = [:]
        var lastID = 0
        var source: Int?
    }

    private let contents = OSAllocatedUnfairLock(initialState: Contents())

    public init() {}

    /// The last picture. It stays available while the screen is not changing.
    public var current: CapturedFrame? { contents.withLock { $0.frame } }

    /// The handler is called on the capture queue for each new frame. It must return quickly.
    public func addHandler(_ handler: @escaping Handler) -> HandlerID {
        contents.withLock { contents in
            contents.lastID += 1
            let id = HandlerID(number: contents.lastID)
            contents.handlers[id] = handler
            return id
        }
    }

    public func removeHandler(_ id: HandlerID) {
        _ = contents.withLock { $0.handlers.removeValue(forKey: id) }
    }

    /// Accepts frames only from this stream from now on. The last picture stays. Nil accepts none.
    func accept(source: Int?) {
        contents.withLock { $0.source = source }
    }

    /// Returns false, and changes nothing, if the frame is a late one from an old stream.
    @discardableResult
    func publish(_ frame: CapturedFrame, from source: Int) -> Bool {
        let handlers = contents.withLock { contents -> [Handler]? in
            guard contents.source == source else { return nil }
            contents.frame = frame
            return Array(contents.handlers.values)
        }
        // Outside the lock, so the handler may read `current`.
        handlers?.forEach { $0(frame) }
        return handlers != nil
    }

    func clear() {
        contents.withLock { $0.frame = nil }
    }
}
