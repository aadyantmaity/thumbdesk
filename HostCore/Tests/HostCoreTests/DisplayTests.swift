import CoreGraphics
import Foundation
import Testing

@testable import HostCore

/// A main display, one to the left of it and a little higher, and one above without a name.
@MainActor
final class FakeDisplays {
    var connected: [CGDirectDisplayID] = [3, 1, 2]
    let bounds: [CGDirectDisplayID: CGRect] = [
        1: CGRect(x: 0, y: 0, width: 1470, height: 956),
        2: CGRect(x: -1920, y: -300, width: 1920, height: 1080),
        3: CGRect(x: 100, y: -1440, width: 2560, height: 1440),
    ]
    lazy var choice = DisplayChoice(
        system: DisplayChoice.System(
            all: { self.connected }, main: { 1 }, bounds: { self.bounds[$0] ?? .zero },
            name: { [1: "Main", 2: "Left"][$0] }))
}

@MainActor
struct DisplayTests {
    private let displays = FakeDisplays()

    @Test func theMainDisplayIsUsedUntilAnotherIsChosenAndWhenItIsGone() {
        #expect(displays.choice.current == 1)
        #expect(displays.choice.items.map(\.id) == [1, 2, 3], "main first, then from left to right")
        #expect(displays.choice.choose(2) && displays.choice.current == 2)
        #expect(!displays.choice.choose(9) && displays.choice.current == 2)
        displays.connected = [1, 3]
        #expect(displays.choice.current == 1 && displays.choice.bounds.origin == .zero)
        // Displays can vanish for a moment while the Mac wakes up.
        displays.connected = [1, 2, 3]
        #expect(displays.choice.current == 2)
    }

    @Test func thisMacsDisplaysCanBeRead() {
        let choice = DisplayChoice.live()
        #expect(choice.current == CGMainDisplayID())
        #expect(choice.items.isEmpty || choice.items.contains { $0.id == choice.current })
    }

    @Test(arguments: [CGDirectDisplayID(1), 2, 3])
    func touchesLandOnTheChosenDisplay(id: CGDirectDisplayID) throws {
        let mac = MouseTests.FakeMac()
        let area = try #require(displays.bounds[id])
        mac.display = area
        func place(of position: CGPoint) -> CGPoint? {
            mac.events = []
            mac.mouse.handle(.click(.left, count: 1, at: position))
            guard case .down(_, let point, _, _) = mac.events.dropFirst().first else { return nil }
            return point
        }
        #expect(place(of: .zero) == area.origin)
        #expect(place(of: CGPoint(x: 1, y: 1)) == CGPoint(x: area.maxX - 1, y: area.maxY - 1))
        let middle = try #require(place(of: CGPoint(x: 0.5, y: 0.5)))
        #expect(abs(middle.x - area.midX) <= 1 && abs(middle.y - area.midY) <= 1)
        #expect(abs(mac.mouse.position.x - 0.5) < 0.001 && abs(mac.mouse.position.y - 0.5) < 0.001)

        // Far beyond every edge, the pointer stays on this display.
        for (x, y) in [(-1.0, -1.0), (1, 1), (-1, 1), (1, -1)] {
            for _ in 0..<3 { mac.mouse.handle(.moveBy(CGVector(dx: x, dy: y))) }
            guard case .move(let point, _) = mac.events.last else { return #expect(Bool(false)) }
            #expect(point.x == (x < 0 ? area.minX : area.maxX - 1) && point.y == (y < 0 ? area.minY : area.maxY - 1))
        }
    }

    @Test func aTextFieldIsFoundOnTheChosenDisplayOnly() throws {
        let field = TextField(number: 1, frame: CGRect(x: -960, y: 240, width: 192, height: 108), caret: nil)
        func message(_ id: CGDirectDisplayID) throws -> [String: Any] {
            let message = FocusMessage(field: field, display: displays.bounds[id]!, pointer: .zero)
            return try #require(try JSONSerialization.jsonObject(with: message.data) as? [String: Any])
        }
        let left = try message(2)
        #expect(left["editing"] as? Bool == true && left["x"] as? Double == 0.5 && left["y"] as? Double == 0.5)
        #expect(left["w"] as? Double == 0.1 && left["h"] as? Double == 0.1)
        #expect(try message(1)["editing"] as? Bool == false)
    }

    @Test func eachScaleKeepsItsOwnPixels() throws {
        for (scale, width) in [(1.0, 1920), (2.0, 1920)] {
            let plan = try #require(CapturePlan(points: CGSize(width: 1920, height: 1080), scale: scale, quality: CaptureQuality()))
            #expect(plan.size == PixelSize(width: width, height: 1080) && plan.source.origin == .zero)
        }
        // Zoomed in on a quarter, only the finer display has more detail to show.
        let part = CaptureQuality(region: CaptureRegion(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
        let coarse = try #require(CapturePlan(points: CGSize(width: 1920, height: 1080), scale: 1, quality: part))
        let fine = try #require(CapturePlan(points: CGSize(width: 1920, height: 1080), scale: 2, quality: part))
        #expect(coarse.region == .full && fine.region != .full && fine.source.minX > 0)
    }
}
