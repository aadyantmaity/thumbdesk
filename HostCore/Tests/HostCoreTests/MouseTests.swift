import AppKit
import CoreGraphics
import Foundation
import Testing

@testable import HostCore

@MainActor
struct MouseTests {
    @MainActor
    final class FakeMac {
        var events: [MouseEvent] = []
        var display = CGRect(x: 0, y: 0, width: 1001, height: 501)
        var cursor = CGPoint(x: 100, y: 100)
        var timer: (@MainActor @Sendable () -> Void)?
        var timers = 0

        lazy var mouse = MouseController(
            system: MouseController.System(
                post: { self.events.append($0) }, display: { self.display }, cursor: { self.cursor },
                schedule: { delay, action in
                    #expect(delay == .seconds(3))
                    self.timers += 1
                    self.timer = action
                    return Task {}
                }))

        var names: [String] { events.map(\.name) }
    }

    private let mac = FakeMac()

    @Test func aTapClicksInTheRightPlace() {
        mac.mouse.handle(.click(.left, count: 1, at: CGPoint(x: 0.5, y: 1)))
        let place = CGPoint(x: 500, y: 500)
        #expect(mac.events == [
            .move(place, by: CGVector(dx: 400, dy: 400)), .down(.left, place, count: 1),
            .up(.left, place, count: 1),
        ])
    }

    @Test func aDoubleClickAndARightClick() {
        mac.mouse.handle(.click(.left, count: 1, at: nil))
        mac.mouse.handle(.click(.left, count: 2, at: nil))
        mac.mouse.handle(.click(.right, count: 1, at: nil))
        #expect(mac.names == [
            "left down 1", "left up 1", "left down 2", "left up 2", "right down 1", "right up 1",
        ])
        #expect(mac.timers == 0, "nothing is held")
    }

    @Test func aDragHoldsTheButton() {
        mac.mouse.handle(.press(at: CGPoint(x: 0.1, y: 0.1)))
        mac.mouse.handle(.moveTo(CGPoint(x: 0.2, y: 0.2)))
        mac.mouse.handle(.release)
        mac.mouse.handle(.moveTo(CGPoint(x: 0.3, y: 0.3)))
        mac.mouse.handle(.release)
        #expect(mac.names == ["move", "left down 1", "drag", "left up 1", "move"])
    }

    @Test func aSilentPhoneLetsGo() throws {
        mac.mouse.handle(.press(at: nil))
        mac.mouse.handle(.stillHere)
        #expect(mac.timers == 2, "every message starts the wait again")
        #expect(mac.mouse.isHolding)
        let timeIsUp = try #require(mac.timer)
        timeIsUp()
        #expect(!mac.mouse.isHolding)
        #expect(mac.names == ["left down 1", "left up 1"])
    }

    @Test func nothingIsHeldAfterADisconnect() {
        mac.mouse.handle(.press(at: nil))
        mac.mouse.release()
        mac.mouse.release()
        #expect(mac.names == ["left down 1", "left up 1"])
    }

    @Test func aClickDuringADragEndsTheDragFirst() {
        mac.mouse.handle(.press(at: nil))
        mac.mouse.handle(.click(.right, count: 1, at: nil))
        #expect(mac.names == ["left down 1", "left up 1", "right down 1", "right up 1"])
    }

    @Test func theCursorStaysOnTheSharedDisplay() {
        mac.display = CGRect(x: -1001, y: -200, width: 1001, height: 501)
        mac.cursor = CGPoint(x: -500, y: 0)
        mac.mouse.handle(.moveBy(CGVector(dx: 1, dy: -1)))
        #expect(mac.events == [.move(CGPoint(x: -1, y: -200), by: CGVector(dx: 499, dy: -200))])
        #expect(mac.mouse.position == CGPoint(x: 1, y: 0))
        mac.mouse.handle(.moveTo(.zero))
        #expect(mac.mouse.position == .zero)
    }

    @Test func slowScrollingAddsUp() {
        // A quarter of a point at a time.
        for _ in 0..<8 { mac.mouse.handle(.scroll(CGVector(dx: 0, dy: -0.25))) }
        #expect(mac.events == [.scroll(x: 0, y: -1), .scroll(x: 0, y: -1)])
    }

    @Test func macOSGetsTheRightEvents() throws {
        let place = CGPoint(x: 12, y: 34)
        let double = try #require(MousePoster.event(for: .down(.left, place, count: 2)))
        #expect(double.type == .leftMouseDown && double.location == place)
        #expect(double.getIntegerValueField(.mouseEventClickState) == 2)
        #expect(double.flags.isDisjoint(with: [.maskCommand, .maskShift, .maskControl, .maskAlternate]))
        let right = try #require(MousePoster.event(for: .up(.right, place, count: 1)))
        #expect(right.type == .rightMouseUp)
        #expect(right.getIntegerValueField(.mouseEventButtonNumber) == 1)
        let drag = try #require(MousePoster.event(for: .drag(place, by: CGVector(dx: 3, dy: -4))))
        #expect(drag.type == .leftMouseDragged && drag.getIntegerValueField(.mouseEventDeltaY) == -4)
        let scroll = try #require(MousePoster.event(for: .scroll(x: 5, y: -7)))
        #expect(scroll.type == .scrollWheel)
        #expect(scroll.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == -7)
        #expect(scroll.getIntegerValueField(.scrollWheelEventPointDeltaAxis2) == 5)
    }

    /// The page decides the direction for the fingers. This is what the Mac does with it.
    @Test func aPositiveScrollMovesThePageDown() async throws {
        final class Page: NSView { override var isFlipped: Bool { true } }
        let view = NSScrollView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        view.documentView = Page(frame: NSRect(x: 0, y: 0, width: 1000, height: 1000))
        // A scroll view only moves inside a window. This one is never shown.
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.contentView.scroll(to: NSPoint(x: 500, y: 500))
        let downAndRight = try #require(MousePoster.event(for: .scroll(x: 30, y: 40)))
        let event = try #require(NSEvent(cgEvent: downAndRight))
        #expect(event.scrollingDeltaY > 0 && event.scrollingDeltaX > 0)
        // On a busy Mac, a scroll view that is not shown sometimes ignores an event.
        for attempt in 0..<1000 where view.contentView.bounds.origin.y == 500 {
            if attempt % 50 == 0 { view.scrollWheel(with: event) }
            try await Task.sleep(for: .milliseconds(10))
        }
        // Nearer to the top of the page, so its content moved down.
        #expect(view.contentView.bounds.origin.y < 500)
    }

    /// The names are all that a dry run may write to the log.
    @Test func aDryRunSaysNothingAboutPlaces() {
        let place = CGPoint(x: 123, y: 456), by = CGVector(dx: 7, dy: 8)
        let events: [MouseEvent] = [
            .move(place, by: by), .drag(place, by: by), .down(.left, place, count: 2),
            .up(.right, place, count: 1), .scroll(x: 123, y: 456),
        ]
        let system = MousePoster.system(isDryRun: true) { CGRect(x: 0, y: 0, width: 100, height: 100) }
        for event in events { system.post(event) }
        #expect(events.map(\.name) == ["move", "drag", "left down 2", "right up 1", "scroll"])
    }

    @Test func goodMessagesAreRead() throws {
        func read(_ text: String) throws -> PhoneMessage {
            try PhoneMessage(Data(#"{"v":1,"t":\#(text)}"#.utf8))
        }
        #expect(try read(#""to","x":0.5,"y":1"#) == .mouse(.moveTo(CGPoint(x: 0.5, y: 1))))
        #expect(try read(#""by","x":-0.5,"y":0.25"#) == .mouse(.moveBy(CGVector(dx: -0.5, dy: 0.25))))
        #expect(try read(#""scroll","x":0,"y":40.5"#) == .mouse(.scroll(CGVector(dx: 0, dy: 40.5))))
        #expect(try read(#""click","b":"right","n":1"#) == .mouse(.click(.right, count: 1, at: nil)))
        #expect(
            try read(#""click","b":"left","n":2,"x":0,"y":0"#)
                == .mouse(.click(.left, count: 2, at: .zero)))
        #expect(try read(#""press","x":1,"y":1"#) == .mouse(.press(at: CGPoint(x: 1, y: 1))))
        #expect(try read(#""release""#) == .mouse(.release))
        #expect(try read(#""alive""#) == .mouse(.stillHere))
        for bad in [
            #""to""#, #""to","x":0.5"#, #""to","x":1.1,"y":0"#, #""to","x":"0","y":0"#,
            #""by","x":2,"y":0"#, #""by","x":1e999,"y":0"#, #""scroll","x":0,"y":-2001"#,
            #""click""#, #""click","b":"middle","n":1"#, #""click","b":"left","n":0"#,
            #""click","b":"left","n":4"#, #""click","b":"left","n":1,"x":0.5"#,
            #""press","x":-0.1,"y":0"#,
        ] {
            #expect(throws: (any Error).self, "\(bad)") { try read(bad) }
        }
    }
}
