import CoreMedia
import ScreenCaptureKit

/// One ScreenCaptureKit stream, used once. It reports what happens and makes no decisions.
@MainActor
final class StreamSession: NSObject, CaptureSession {
    private let display: CGDirectDisplayID
    private let queue: DispatchQueue
    private let onFrame: @Sendable (CapturedFrame) -> Void
    private let onEvent: @MainActor @Sendable (CaptureSessionEvent) -> Void
    private var stream: SCStream?
    private var hasStarted = false
    private var isStopped = false
    private var wantedExclusions: [CGWindowID] = []
    private var appliedExclusions: [CGWindowID] = []
    private var isUpdatingFilter = false
    private var wantedQuality = CaptureQuality()
    private var appliedQuality = CaptureQuality()
    private var isUpdatingQuality = false
    private var pixels = PixelSize(width: 0, height: 0)

    init(
        display: CGDirectDisplayID, queue: DispatchQueue,
        onFrame: @escaping @Sendable (CapturedFrame) -> Void,
        onEvent: @escaping @MainActor @Sendable (CaptureSessionEvent) -> Void
    ) {
        self.display = display
        self.queue = queue
        self.onFrame = onFrame
        self.onEvent = onEvent
    }

    func start() {
        Task {
            do {
                let size = try await open()
                hasStarted = true
                if isStopped {
                    await close()
                } else {
                    onEvent(.started(size))
                    updateFilterIfNeeded()
                    updateQualityIfNeeded()
                }
            } catch {
                stream = nil  // The stream may hold this object, so do not keep both alive.
                onEvent(.failed(StreamFailure(error)))
            }
        }
    }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        // A stream that is still starting is closed by `start()` once it can be.
        if hasStarted { Task { await close() } }
    }

    func exclude(_ windows: [CGWindowID]) {
        wantedExclusions = windows
        updateFilterIfNeeded()
    }

    func use(_ quality: CaptureQuality) {
        wantedQuality = quality
        updateQualityIfNeeded()
    }

    private func updateQualityIfNeeded() {
        guard hasStarted, !isStopped, !isUpdatingQuality, wantedQuality != appliedQuality
        else { return }
        isUpdatingQuality = true
        Task {
            while !isStopped, wantedQuality != appliedQuality {
                // If this fails, the old size stays, which is no reason to end the stream.
                let quality = wantedQuality
                appliedQuality = quality
                if let size = pixels.scaledForCapture(maxLongSide: quality.maxLongSide),
                    let stream, !isStopped,
                    (try? await stream.updateConfiguration(
                        Self.configuration(for: size, fps: quality.fps))) != nil
                {
                    if !isStopped { onEvent(.resized(size)) }
                }
            }
            isUpdatingQuality = false
        }
    }

    /// Runs one update at a time. Changes made during an update, or during the start, are applied after it.
    private func updateFilterIfNeeded() {
        guard hasStarted, !isStopped, !isUpdatingFilter, wantedExclusions != appliedExclusions
        else { return }
        isUpdatingFilter = true
        Task {
            // A window that has just opened may not be listed yet, so try a few times. If it never
            // works, the window stays visible, which is no reason to end the stream.
            var triesLeft = 5
            while !isStopped, wantedExclusions != appliedExclusions, triesLeft > 0 {
                let wanted = wantedExclusions
                if let result = try? await makeFilter(excluding: wanted), result.foundAll, !isStopped,
                    let stream, (try? await stream.updateContentFilter(result.filter)) != nil
                {
                    appliedExclusions = wanted
                    triesLeft = 5
                } else {
                    triesLeft -= 1
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
            isUpdatingFilter = false
        }
    }

    /// `pixels` is the size of the display in real pixels.
    private func makeFilter(
        excluding ids: [CGWindowID]
    ) async throws -> (filter: SCContentFilter, pixels: PixelSize, foundAll: Bool) {
        let ids = Set(ids)
        // Includes off-screen windows, so one that is just opening can be left out.
        let content = try await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: false)
        guard let source = content.displays.first(where: { $0.displayID == display })
        else { throw StreamFailure.other }
        let windows = content.windows.filter { ids.contains($0.windowID) }
        let filter = SCContentFilter(display: source, excludingWindows: windows)
        // The filter reports points. The scale turns them into real pixels.
        let scale = CGFloat(filter.pointPixelScale)
        let pixels = PixelSize(
            width: Int((filter.contentRect.width * scale).rounded()),
            height: Int((filter.contentRect.height * scale).rounded()))
        return (filter, pixels, windows.count == ids.count)
    }

    private func open() async throws -> PixelSize {
        let wanted = wantedExclusions
        let (filter, pixels, foundAll) = try await makeFilter(excluding: wanted)
        if foundAll { appliedExclusions = wanted }
        let quality = wantedQuality
        guard !isStopped, let size = pixels.scaledForCapture(maxLongSide: quality.maxLongSide)
        else { throw StreamFailure.other }
        self.pixels = pixels
        appliedQuality = quality

        let stream = SCStream(
            filter: filter, configuration: Self.configuration(for: size, fps: quality.fps), delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        self.stream = stream
        try await stream.startCapture()
        return size
    }

    private func close() async {
        // This fails if the stream has already ended, which is fine.
        try? await stream?.stopCapture()
        stream = nil
    }

    static func configuration(for size: PixelSize, fps: Int) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = size.width
        configuration.height = size.height
        configuration.captureResolution = .best
        // The size already has the right shape to within a pixel. Filling it avoids a thin bar.
        configuration.preservesAspectRatio = false
        configuration.showsCursor = true
        configuration.capturesAudio = false
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        configuration.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        configuration.colorMatrix = kCVImageBufferYCbCrMatrix_ITU_R_709_2
        configuration.colorSpaceName = CGColorSpace.sRGB
        // One buffer for `LatestFrame`, two for the preview, one for another reader and two for
        // macOS to draw into. The header allows at most 8. These are spare buffers, not a
        // backlog: `LatestFrame` still keeps only the newest.
        configuration.queueDepth = 6
        return configuration
    }
}

extension StreamSession: SCStreamOutput, SCStreamDelegate {
    nonisolated func stream(
        _ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .screen, sampleBuffer.isValid, sampleBuffer.isCompleteFrame,
            let pixelBuffer = sampleBuffer.imageBuffer
        else { return }
        onFrame(
            CapturedFrame(
                pixelBuffer: pixelBuffer, timestamp: sampleBuffer.presentationTimeStamp))
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) {
        let failure = StreamFailure(error)
        Task { @MainActor in onEvent(.failed(failure)) }
    }
}

extension CMSampleBuffer {
    /// Other statuses, such as idle or blank, carry no new picture.
    var isCompleteFrame: Bool {
        guard
            let attachments = CMSampleBufferGetSampleAttachmentsArray(
                self, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
            let status = attachments.first?[.status] as? Int
        else { return false }
        return SCFrameStatus(rawValue: status) == .complete
    }
}

extension StreamFailure {
    init(_ error: any Error) {
        switch (error as? SCStreamError)?.code {
        case .userStopped: self = .stoppedByUser
        case .userDeclined: self = .refused
        default: self = .other
        }
    }
}
