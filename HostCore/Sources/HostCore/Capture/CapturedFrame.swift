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

    public init(maxLongSide: Int = 1920, fps: Int = 60) {
        self.maxLongSide = maxLongSide
        self.fps = fps
    }
}

/// One NV12 picture of the screen. The buffer is never written after capture.
public struct CapturedFrame: @unchecked Sendable {
    public let pixelBuffer: CVPixelBuffer
    public let timestamp: CMTime

    public init(pixelBuffer: CVPixelBuffer, timestamp: CMTime) {
        self.pixelBuffer = pixelBuffer
        self.timestamp = timestamp
    }
}
