import CoreGraphics
import Testing

@testable import HostCore

struct CaptureRegionTests {
    private let points = CGSize(width: 1470, height: 956)

    private func plan(_ x: Double, _ y: Double, _ width: Double, _ height: Double, scale: Double = 2)
        throws -> CapturePlan
    {
        let region = CaptureRegion(x: x, y: y, width: width, height: height)
        return try #require(
            CapturePlan(points: points, scale: scale, quality: CaptureQuality(region: region)))
    }

    @Test func aSmallPartIsSentAtFullDetail() throws {
        let plan = try plan(0.4, 0.4, 0.2, 0.2)
        // 0.2 more of the region on each side, on whole points.
        #expect(plan.source == CGRect(x: 529, y: 344, width: 412, height: 268))
        #expect(plan.size == PixelSize(width: 824, height: 536))
        #expect(abs(plan.region.x - 529.0 / 1470) < 1e-9)
        #expect(abs(plan.region.height - 268.0 / 956) < 1e-9)
    }

    @Test func thePartStaysOnTheDisplay() throws {
        for (x, y) in [(0.0, 0.0), (0.7, 0.0), (0.0, 0.7), (0.7, 0.7)] {
            let plan = try plan(x, y, 0.3, 0.3)
            #expect(CGRect(origin: .zero, size: points).contains(plan.source))
            #expect(plan.region.x <= x && plan.region.x + plan.region.width >= x + 0.3 - 1e-9)
            #expect(plan.region.y <= y && plan.region.y + plan.region.height >= y + 0.3 - 1e-9)
        }
    }

    @Test func aPhoneHeldUprightIsWithinTheLimits() throws {
        // At zoom 3 an upright phone shows a third of the width and the full height.
        let plan = try plan(0.3, 0, 0.33, 1)
        #expect(plan.size.width * plan.size.height <= 3_010_000)
        #expect(plan.size.height <= 1920)
        #expect(plan.size.height > 1700)
    }

    @Test func theWholeDisplayIsUsedWhenAPartIsNoSharper() throws {
        #expect(try plan(0, 0, 1, 1).region == .full)
        #expect(try plan(0.1, 0.1, 0.8, 0.8).region == .full)
        // This display already fits without shrinking.
        #expect(try plan(0.4, 0.4, 0.2, 0.2, scale: 1).region == .full)
        #expect(CapturePlan(points: .zero, scale: 2, quality: CaptureQuality()) == nil)
    }

    @Test func everyRegionHasItsOwnSize() {
        let table = RegionTable()
        let size = PixelSize(width: 800, height: 600)
        let a = CaptureRegion(x: 0, y: 0, width: 0.3, height: 0.3)
        let b = CaptureRegion(x: 0.5, y: 0, width: 0.3, height: 0.3)
        let first = table.claim(size, for: a), second = table.claim(size, for: b)
        #expect(first == size && second != size)
        #expect(table.region(for: first) == a && table.region(for: second) == b)
        #expect(table.claim(size, for: a) == first)
        #expect(table.region(for: PixelSize(width: 2, height: 2)) == .full)
    }
}
