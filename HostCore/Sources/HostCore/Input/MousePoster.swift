import CoreGraphics
import os

/// Marks our events, so macOS can tell them from the Mac's own mouse and keyboard.
@MainActor
enum EventSource {
    static let shared: CGEventSource? = {
        let source = CGEventSource(stateID: .hidSystemState)
        // Otherwise the Mac's own mouse and keyboard stop for a moment after each of our events.
        source?.localEventsSuppressionInterval = 0
        return source
    }()
}

/// Sends mouse events to macOS.
@MainActor
enum MousePoster {
    static func event(for event: MouseEvent) -> CGEvent? {
        func mouse(_ type: CGEventType, _ point: CGPoint, _ button: CGMouseButton = .left) -> CGEvent? {
            let event = CGEvent(
                mouseEventSource: EventSource.shared, mouseType: type, mouseCursorPosition: point, mouseButton: button)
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
        func button(
            _ type: CGEventType, _ point: CGPoint, _ button: CGMouseButton, _ count: Int, _ modifiers: KeyModifiers
        ) -> CGEvent? {
            let event = mouse(type, point, button)
            // Without this, apps see two single clicks instead of a double-click.
            event?.setIntegerValueField(.mouseEventClickState, value: Int64(count))
            event?.flags = modifiers.flags
            return event
        }
        switch event {
        case .move(let point, let distance): return moving(.mouseMoved, point, distance)
        case .drag(let point, let distance): return moving(.leftMouseDragged, point, distance)
        case .down(.left, let point, let count, let modifiers):
            return button(.leftMouseDown, point, .left, count, modifiers)
        case .up(.left, let point, let count, let modifiers):
            return button(.leftMouseUp, point, .left, count, modifiers)
        case .down(.right, let point, let count, let modifiers):
            return button(.rightMouseDown, point, .right, count, modifiers)
        case .up(.right, let point, let count, let modifiers):
            return button(.rightMouseUp, point, .right, count, modifiers)
        case .scroll(let x, let y):
            // The vertical wheel comes first. Positive moves the content down and to the right.
            let event = CGEvent(
                scrollWheelEvent2Source: EventSource.shared, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x,
                wheel3: 0)
            event?.flags = []
            return event
        }
    }

    private static let log = Logger(subsystem: "app.thumbdesk.mac", category: "input")

    /// With `isDryRun`, nothing happens on the Mac. The log gets the kind of event, never the place.
    static func system(isDryRun: Bool, display: @escaping () -> CGRect) -> MouseController.System {
        MouseController.System(
            post: { event in
                if isDryRun {
                    log.notice("Dry run: \(event.name, privacy: .public)")
                } else {
                    Self.event(for: event)?.post(tap: .cghidEventTap)
                }
            },
            display: display,
            cursor: { CGEvent(source: nil)?.location ?? .zero },
            schedule: { delay, action in
                Task {
                    try? await Task.sleep(for: delay)
                    if !Task.isCancelled { action() }
                }
            })
    }
}
