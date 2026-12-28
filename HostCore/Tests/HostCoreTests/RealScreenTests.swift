import CoreGraphics
import CoreVideo
import Foundation
import Testing

@testable import HostCore

/// Uses the real screen, so it runs only with THUMBDESK_REAL_SCREEN=1 and Screen Recording access
/// for the terminal. It compares brightness in memory and saves nothing.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["THUMBDESK_REAL_SCREEN"] == "1"))
struct RealScreenTests {
    @Test func aRegionShowsTheRightPartOfTheScreen() async throws {
        try #require(CGPreflightScreenCaptureAccess(), "The terminal has no Screen Recording access")
        let capturer = ScreenCapturer()
        capturer.start()
        defer { capturer.stop() }
        let whole = try await frame(from: capturer) { $0.region == .full }

        for (x, y) in [(0.05, 0.05), (0.6, 0.1), (0.35, 0.6)] {
            let start = ContinuousClock.now
            capturer.quality.region = CaptureRegion(x: x, y: y, width: 0.25, height: 0.3)
            let part = try await frame(from: capturer) {
                $0.region != .full && $0.region.x <= x && $0.region.x > x - 0.1 && $0.region.y > y - 0.1
            }
            let time = start.duration(to: .now)
            let right = difference(part, whole, shift: 0)
            let wrong = difference(part, whole, shift: 0.06)
            print("REAL region \(x),\(y): \(PictureInfo(part).size), after \(time), off by \(right), if shifted \(wrong)")
            #expect(right < 12)
        }
    }

    private func frame(
        from capturer: ScreenCapturer, where matches: (CapturedFrame) -> Bool
    ) async throws -> CapturedFrame {
        for _ in 0..<150 {
            if let frame = capturer.frames.current, matches(frame) { return frame }
            try await Task.sleep(for: .milliseconds(20))
        }
        struct NoFrame: Error {}
        throw NoFrame()
    }

    /// Average difference in brightness, from 0 to 255, over a grid of small areas.
    private func difference(_ part: CapturedFrame, _ whole: CapturedFrame, shift: Double) -> Double {
        var sum = 0.0
        for row in 0..<40 {
            for column in 0..<40 {
                let u = (Double(column) + 0.5) / 40, v = (Double(row) + 0.5) / 40
                let x = part.region.x + u * part.region.width + shift
                let y = part.region.y + v * part.region.height + shift
                sum += abs(brightness(part, u, v, part.region.width) - brightness(whole, x, y, 1))
            }
        }
        return sum / 1600
    }

    /// Averages an area of 0.4% of the display's width around a position in the picture.
    private func brightness(_ frame: CapturedFrame, _ u: Double, _ v: Double, _ width: Double) -> Double {
        let buffer = frame.pixelBuffer
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let columns = CVPixelBufferGetWidth(buffer), rows = CVPixelBufferGetHeight(buffer)
        let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let half = max(1, Int(0.002 / width * Double(columns)))
        let middle = (
            x: min(columns - 1, Int(u * Double(columns))), y: min(rows - 1, Int(v * Double(rows))))
        var sum = 0.0, count = 0.0
        for y in max(0, middle.y - half)...min(rows - 1, middle.y + half) {
            for x in max(0, middle.x - half)...min(columns - 1, middle.x + half) {
                sum += Double(base[y * stride + x])
                count += 1
            }
        }
        return sum / max(1, count)
    }
}
