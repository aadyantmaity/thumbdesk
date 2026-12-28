import CoreGraphics
import os

/// A part of the shared display, from 0 to 1 across and down. Never relative to another region.
public struct CaptureRegion: Equatable, Sendable {
    public var x, y, width, height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public static let full = CaptureRegion(x: 0, y: 0, width: 1, height: 1)
}

/// What to capture so that the part the phone shows is as sharp as it can be.
struct CapturePlan: Equatable {
    /// In points, from the top left of the display, as ScreenCaptureKit wants it.
    var source: CGRect
    var region: CaptureRegion
    var size: PixelSize

    /// Extra on each side, so a small drag stays inside the picture.
    static let margin = 0.2
    static let maxPixels = 3_000_000.0

    /// `points` is the size of the display in points, and `scale` its pixels per point.
    init?(points: CGSize, scale: Double, quality: CaptureQuality) {
        let display = PixelSize(
            width: Int((points.width * scale).rounded()), height: Int((points.height * scale).rounded()))
        guard let fullSize = display.scaledForCapture(maxLongSide: quality.maxLongSide) else { return nil }
        source = CGRect(origin: .zero, size: points)
        region = .full
        size = fullSize
        guard quality.region != .full else { return }

        // Whole points, so that pixels are copied and not blended.
        func span(_ start: Double, _ length: Double, _ side: Double) -> (Double, Double) {
            let from = max(0, ((start - length * Self.margin) * side).rounded(.down))
            let to = min(side, ((start + length * (1 + Self.margin)) * side).rounded(.up))
            return (from, to - from)
        }
        let (x, width) = span(quality.region.x, quality.region.width, points.width)
        let (y, height) = span(quality.region.y, quality.region.height, points.height)
        guard width >= 16, height >= 16 else { return }

        let pixels = (width: width * scale, height: height * scale)
        let shrink = min(
            1, Double(quality.maxLongSide) / max(pixels.width, pixels.height),
            (Self.maxPixels / (pixels.width * pixels.height)).squareRoot())
        // Changing the region costs a whole new picture, so it has to be worth it.
        guard shrink > Double(fullSize.width) / Double(display.width) * 1.1 else { return }

        func even(_ value: Double) -> Int { max(2, Int((value * shrink / 2).rounded()) * 2) }
        source = CGRect(x: x, y: y, width: width, height: height)
        region = CaptureRegion(
            x: x / points.width, y: y / points.height, width: width / points.width,
            height: height / points.height)
        size = PixelSize(width: even(pixels.width), height: even(pixels.height))
    }
}

/// Remembers which region each picture size belongs to.
///
/// Neither ScreenCaptureKit nor Safari says which part of the screen a picture shows, and a change
/// takes effect some pictures later. So every region gets a size of its own, and the size tells.
final class RegionTable: Sendable {
    private struct Entry { var size: PixelSize; var region: CaptureRegion }
    private let entries = OSAllocatedUnfairLock(initialState: [Entry]())
    static let limit = 8

    /// Returns the size to use, up to a few pixels narrower than asked.
    func claim(_ size: PixelSize, for region: CaptureRegion) -> PixelSize {
        entries.withLock { entries in
            var free = size
            while let taken = entries.first(where: { $0.size == free }), taken.region != region,
                free.width > 34
            {
                free.width -= 4
            }
            let claimed = free
            entries.removeAll { $0.size == claimed }
            entries.append(Entry(size: claimed, region: region))
            if entries.count > Self.limit { entries.removeFirst() }
            return claimed
        }
    }

    func region(for size: PixelSize) -> CaptureRegion {
        entries.withLock { $0.last { $0.size == size }?.region ?? .full }
    }
}
