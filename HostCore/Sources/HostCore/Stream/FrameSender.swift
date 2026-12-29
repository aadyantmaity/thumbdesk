import CoreMedia
import QuartzCore
import os
@preconcurrency import WebRTC

/// Feeds the newest captured picture to WebRTC.
///
/// ScreenCaptureKit is silent while the screen is still, and a phone that has just connected needs
/// a picture to start from. So the last one is sent again: often at first, then once a second.
final class FrameSender: @unchecked Sendable {
    // Everything below is used only on `queue`, which is what makes the class safe to share.
    private let queue = DispatchQueue(label: "app.thumbdesk.send", qos: .userInteractive)
    private let frames: LatestFrame
    private let source: RTCVideoSource
    private let capturer: RTCVideoCapturer
    private var timer: (any DispatchSourceTimer)?
    private var handler: LatestFrame.HandlerID?
    private var lastSent: Int64 = 0
    private var hurryUntil: Int64 = 0
    private var lastInfo: PictureInfo?
    /// Called just before the first picture of a new size or region.
    private let onChange: @Sendable (PictureInfo) -> Void

    static let hurryInterval: Int64 = 100_000_000
    static let idleInterval: Int64 = 1_000_000_000
    static let hurryTime: Int64 = 3_000_000_000

    init(
        frames: LatestFrame, source: RTCVideoSource,
        onChange: @escaping @Sendable (PictureInfo) -> Void
    ) {
        self.onChange = onChange
        self.frames = frames
        self.source = source
        capturer = RTCVideoCapturer(delegate: source)
    }

    var isRunning: Bool { queue.sync { timer != nil } }

    func start() {
        let isWaiting = OSAllocatedUnfairLock(initialState: false)
        queue.async { [self] in
            guard handler == nil else { return }
            hurryUntil = Self.now() + Self.hurryTime
            // At most one send waits. It takes the newest picture when it runs, so none pile up.
            handler = frames.addHandler { [weak self] _ in
                guard let self else { return }
                let already = isWaiting.withLock { waiting in
                    defer { waiting = true }
                    return waiting
                }
                guard !already else { return }
                queue.async {
                    isWaiting.withLock { $0 = false }
                    self.send()
                }
            }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(100), leeway: .milliseconds(10))
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                if Self.shouldResend(now: Self.now(), lastSent: lastSent, hurryUntil: hurryUntil) {
                    send()
                }
            }
            timer.resume()
            self.timer = timer
        }
    }

    /// The phone can now receive, so give it a picture without delay.
    func hurry() {
        queue.async { [self] in hurryUntil = Self.now() + Self.hurryTime }
    }

    func stop() {
        queue.async { [self] in
            if let handler { frames.removeHandler(handler) }
            handler = nil
            timer?.cancel()
            timer = nil
        }
    }

    static func shouldResend(now: Int64, lastSent: Int64, hurryUntil: Int64) -> Bool {
        // The timer can fire slightly early, so allow a little slack.
        now - lastSent >= (now < hurryUntil ? hurryInterval : idleInterval) - 10_000_000
    }

    private func send() {
        guard handler != nil, let frame = frames.current else { return }
        let info = PictureInfo(frame)
        if info != lastInfo {
            lastInfo = info
            onChange(info)
        }
        // Times must always increase, also when a picture is sent twice.
        let time = max(Self.now(), lastSent + 1_000_000)
        lastSent = time
        let picture = RTCVideoFrame(
            buffer: RTCCVPixelBuffer(pixelBuffer: frame.pixelBuffer), rotation: ._0, timeStampNs: time)
        source.capturer(capturer, didCapture: picture)
    }

    private static func now() -> Int64 { Int64(CACurrentMediaTime() * 1_000_000_000) }
}
