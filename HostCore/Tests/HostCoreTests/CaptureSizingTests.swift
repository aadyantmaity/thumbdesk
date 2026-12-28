import Testing

@testable import HostCore

@Test(arguments: [
    // Retina MacBook displays
    (PixelSize(width: 2940, height: 1912), PixelSize(width: 1920, height: 1248)),
    (PixelSize(width: 3456, height: 2234), PixelSize(width: 1920, height: 1242)),
    // 5K and ultrawide
    (PixelSize(width: 5120, height: 2880), PixelSize(width: 1920, height: 1080)),
    (PixelSize(width: 5120, height: 1440), PixelSize(width: 1920, height: 540)),
    // Portrait
    (PixelSize(width: 2160, height: 3840), PixelSize(width: 1080, height: 1920)),
    // Already small enough
    (PixelSize(width: 1920, height: 1080), PixelSize(width: 1920, height: 1080)),
    (PixelSize(width: 1280, height: 720), PixelSize(width: 1280, height: 720)),
    // Odd sizes
    (PixelSize(width: 1367, height: 769), PixelSize(width: 1366, height: 768)),
    (PixelSize(width: 1921, height: 1081), PixelSize(width: 1920, height: 1080)),
    // Extremely thin
    (PixelSize(width: 8000, height: 2), PixelSize(width: 1920, height: 2)),
])
func scalesForCapture(source: PixelSize, expected: PixelSize) {
    #expect(source.scaledForCapture() == expected)
}

@Test func scaledSizesKeepTheRules() throws {
    for width in stride(from: 2, through: 7000, by: 233) {
        for height in stride(from: 2, through: 7000, by: 241) {
            let size = try #require(PixelSize(width: width, height: height).scaledForCapture())
            #expect(size.width % 2 == 0 && size.height % 2 == 0)
            #expect(size.width <= min(width, 1920) && size.height <= min(height, 1920))
            #expect(size.width >= 2 && size.height >= 2)
            // Within one even step of the exact size, plus one step of clamping.
            let scale = min(1, 1920 / Double(max(width, height)))
            #expect(abs(Double(size.width) - max(2, Double(width) * scale)) <= 2)
            #expect(abs(Double(size.height) - max(2, Double(height) * scale)) <= 2)
        }
    }
}

@Test func unusableSizeHasNoCaptureSize() {
    #expect(PixelSize(width: 0, height: 0).scaledForCapture() == nil)
    #expect(PixelSize(width: 1920, height: 1).scaledForCapture() == nil)
}
