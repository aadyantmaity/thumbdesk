import CoreGraphics
import os

/// Sends mouse events to macOS.
@MainActor
enum MousePoster {
    private static let source: CGEventSource? = {
        let source = CGEventSource(stateID: .hidSystemState)
        // Otherwise the Mac's own mouse and keyboard stop for a moment after each of our events.
        source?.localEventsSuppressionInterval = 0
        return source
    }()

    static func event(for event: MouseEvent) -> CGEvent? {
        func mouse(_ type: CGEventType, _ point: CGPoint, _ button: CGMouseButton = .left) -> CGEvent? {
            let event = CGEvent(
                mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button)
            // Keys held on the Mac must not turn a tap into a Command-click.
            event?.flags = []
            return event
        }
        func moving(_ type: CGEventType, _ point: CGPoint, _ distance: CGVector) -> CGEvent? {
            let event = mouse(type, point)
            event?.setIntegerValueField(.mouseEventDeltaX, value: Int64(distance.dx.rounded()))
            event?.setIntegerValueField(.mouseEventDeltaY, value: Int64(distance.dy.rounded()))
            return event
        }
        func button(_ type: CGEventType, _ point: CGPoint, _ button: CGMouseButton, _ count: Int) -> CGEvent? {
            let event = mouse(type, point, button)
            // Without this, apps see two single clicks instead of a double-click.
            event?.setIntegerValueField(.mouseEventClickState, value: Int64(count))
            return event
        }
        switch event {
        case .move(let point, let distance): return moving(.mouseMoved, point, distance)
        case .drag(let point, let distance): return moving(.leftMouseDragged, point, distance)
        case .down(.left, let point, let count): return button(.leftMouseDown, point, .left, count)
        case .up(.left, let point, let count): return button(.leftMouseUp, point, .left, count)
        case .down(.right, let point, let count): return button(.rightMouseDown, point, .right, count)
        case .up(.right, let point, let count): return button(.rightMouseUp, point, .right, count)
        case .scroll(let x, let y):
            // The vertical wheel comes first. Positive moves the content down and to the right.
            let event = CGEvent(
                scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x,
                wheel3: 0)
            event?.flags = []
            return event
        }
    }

    private static let log = Logger(subsystem: "app.thumbdesk.mac", category: "input")

    /// With `isDryRun`, nothing happens on the Mac. The log gets the kind of event, never the place.
    static func system(isDryRun: Bool) -> MouseController.System {
        MouseController.System(
            post: { event in
                if isDryRun {
                    log.notice("Dry run: \(event.name, privacy: .public)")
                } else {
                    Self.event(for: event)?.post(tap: .cghidEventTap)
                }
            },
            display: { CGDisplayBounds(CGMainDisplayID()) },
            cursor: { CGEvent(source: nil)?.location ?? .zero },
            schedule: { delay, action in
                Task {
                    try? await Task.sleep(for: delay)
                    if !Task.isCancelled { action() }
                }
            })
    }
}
