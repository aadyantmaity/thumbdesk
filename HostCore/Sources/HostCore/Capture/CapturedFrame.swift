import CoreMedia
import CoreVideo

public struct PixelSize: Equatable, Sendable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

public struct CaptureQuality: Equatable, Sendable {
    public var maxLongSide: Int
    public var fps: Int
    /// The part the phone shows. Capture takes in a little more around it.
    public var region: CaptureRegion

    public init(maxLongSide: Int = 1920, fps: Int = 60, region: CaptureRegion = .full) {
        self.maxLongSide = maxLongSide
        self.fps = fps
        self.region = region
    }
}

/// One NV12 picture of the screen. The buffer is never written after capture.
public struct CapturedFrame: @unchecked Sendable {
    public let pixelBuffer: CVPixelBuffer
    public let timestamp: CMTime
    /// The part of the display this picture shows.
    public let region: CaptureRegion
    /// Width divided by height of the whole display.
    public let displayShape: Double
    public let display: UInt32

    public init(
        pixelBuffer: CVPixelBuffer, timestamp: CMTime, region: CaptureRegion = .full,
        displayShape: Double? = nil, display: UInt32 = 0
    ) {
        self.pixelBuffer = pixelBuffer
        self.timestamp = timestamp
        self.region = region
        self.display = display
        self.displayShape =
            displayShape
            ?? Double(CVPixelBufferGetWidth(pixelBuffer)) / Double(CVPixelBufferGetHeight(pixelBuffer))
    }
}
