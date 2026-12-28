import AVFoundation
import AppKit
import HostCore
import os

/// Draws the newest captured frame. The GPU reads the NV12 buffer directly, so nothing is copied.
final class PreviewView: NSView {
    private let frames: LatestFrame
    private let displayLayer = AVSampleBufferDisplayLayer()
    private var format: CMVideoFormatDescription?
    private var isActive = false
    private var handler: LatestFrame.HandlerID?
    private var retry: Task<Void, Never>?
    private var statusObservation: NSKeyValueObservation?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    private var renderer: AVSampleBufferVideoRenderer { displayLayer.sampleBufferRenderer }

    init(frames: LatestFrame) {
        self.frames = frames
        super.init(frame: .zero)
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = .black
        displayLayer.preventsDisplaySleepDuringVideoPlayback = false
        layer = displayLayer
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func start() {
        guard !isActive else { return }
        isActive = true

        // At most one draw waits for the main thread. It reads the newest frame when it runs,
        // so frames that arrive in between are skipped.
        let drawIsWaiting = OSAllocatedUnfairLock(initialState: false)
        handler = frames.addHandler { [weak self] _ in
            let alreadyWaiting = drawIsWaiting.withLock { waiting in
                defer { waiting = true }
                return waiting
            }
            guard !alreadyWaiting else { return }
            DispatchQueue.main.async {
                drawIsWaiting.withLock { $0 = false }
                self?.draw()
            }
        }

        // A still screen sends no new frames, so failures must trigger a redraw themselves.
        statusObservation = renderer.observe(\.status) { [weak self] renderer, _ in
            guard renderer.status == .failed else { return }
            DispatchQueue.main.async { self?.retrySoon() }
        }
        observe(.default, AVSampleBufferVideoRenderer.didFailToDecodeNotification, renderer) { $0.retrySoon() }
        observe(.default, AVSampleBufferVideoRenderer.requiresFlushToResumeDecodingDidChangeNotification, renderer) {
            $0.retrySoon()
        }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.didWakeNotification, nil) { $0.resetAndDraw() }
        observe(workspace, NSWorkspace.screensDidWakeNotification, nil) { $0.resetAndDraw() }
        observe(.default, NSWindow.didChangeOcclusionStateNotification, nil) { $0.draw() }
        draw()
    }

    func stop() {
        guard isActive else { return }
        isActive = false
        if let handler { frames.removeHandler(handler) }
        handler = nil
        retry?.cancel()
        retry = nil
        statusObservation = nil
        for (center, token) in observers { center.removeObserver(token) }
        observers = []
        renderer.flush(removingDisplayedImage: true, completionHandler: nil)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        draw()
    }

    private func draw() {
        guard isActive, let window, window.occlusionState.contains(.visible),
            let frame = frames.current, let sample = makeSample(frame)
        else { return }
        // Flushing keeps the picture on screen. It clears a failure and drops anything still queued.
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding
            || !renderer.isReadyForMoreMediaData
        {
            renderer.flush()
        }
        renderer.enqueue(sample)
    }

    private func resetAndDraw() {
        renderer.flush()
        draw()
    }

    /// Waits a moment, so a failure that keeps happening does not become a busy loop.
    private func retrySoon() {
        guard isActive, retry == nil else { return }
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.retry = nil
            self?.resetAndDraw()
        }
    }

    private func makeSample(_ frame: CapturedFrame) -> CMSampleBuffer? {
        if format.map({ !CMVideoFormatDescriptionMatchesImageBuffer($0, imageBuffer: frame.pixelBuffer) }) ?? true {
            format = try? CMVideoFormatDescription(imageBuffer: frame.pixelBuffer)
        }
        guard let format else { return nil }
        let timing = CMSampleTimingInfo(
            duration: .invalid, presentationTimeStamp: frame.timestamp, decodeTimeStamp: .invalid)
        let sample = try? CMSampleBuffer(
            imageBuffer: frame.pixelBuffer, formatDescription: format, sampleTiming: timing)
        sample?.sampleAttachments[0][.displayImmediately] = true
        return sample
    }

    private func observe(
        _ center: NotificationCenter, _ name: Notification.Name, _ object: Any?,
        _ action: @escaping @MainActor @Sendable (PreviewView) -> Void
    ) {
        let token = center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { action(self) }
            }
        }
        observers.append((center, token))
    }
}
