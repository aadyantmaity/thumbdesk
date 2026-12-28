import CoreGraphics
import Foundation

/// What the phone wants the mouse to do. Positions go from 0 to 1 across the whole shared display,
/// and distances are parts of its width and height.
enum MouseCommand: Equatable {
    enum Button: String, Decodable { case left, right }

    case moveTo(CGPoint)
    case moveBy(CGVector)
    /// `count` is 2 for the second click of a double-click. Without a position, it clicks at the cursor.
    case click(Button, count: Int, at: CGPoint?, KeyModifiers = [])
    case press(at: CGPoint?)
    case release
    /// Content follows the finger: positive is right and down.
    case scroll(CGVector)
    /// The finger holds still during a drag.
    case stillHere
}

/// One mouse event, in global screen points.
enum MouseEvent: Equatable {
    case move(CGPoint, by: CGVector)
    case drag(CGPoint, by: CGVector)
    case down(MouseCommand.Button, CGPoint, count: Int, KeyModifiers = [])
    case up(MouseCommand.Button, CGPoint, count: Int, KeyModifiers = [])
    case scroll(x: Int32, y: Int32)

    /// For the log. Says nothing about where or what.
    var name: String {
        switch self {
        case .move: "move"
        case .drag: "drag"
        case .down(let button, _, let count, _): "\(button.rawValue) down \(count)"
        case .up(let button, _, let count, _): "\(button.rawValue) up \(count)"
        case .scroll: "scroll"
        }
    }
}

/// Turns commands into mouse events, and never leaves a button held down.
///
/// Based on the input code of Couchpad for Mac. See THIRD_PARTY.md.
@MainActor
final class MouseController {
    /// If the phone is silent this long during a drag, the button is released.
    static let silenceLimit: Duration = .seconds(3)

    struct System {
        var post: (MouseEvent) -> Void
        /// The shared display, in global screen points.
        var display: () -> CGRect
        var cursor: () -> CGPoint
        var schedule: (Duration, @escaping @MainActor @Sendable () -> Void) -> Task<Void, Never>
    }

    private(set) var isHolding = false
    private let system: System
    private var silence: Task<Void, Never>?
    /// Where we last put the cursor. macOS needs a moment to report it.
    private var lastPlace: (point: CGPoint, time: ContinuousClock.Instant)?
    private var restOfScroll = CGVector.zero

    init(system: System) { self.system = system }

    func handle(_ command: MouseCommand) {
        switch command {
        case .moveTo(let position): move(to: point(position))
        case .moveBy(let distance):
            let size = system.display().size, from = cursor
            move(to: CGPoint(x: from.x + distance.dx * size.width, y: from.y + distance.dy * size.height))
        case .click(let button, let count, let position, let modifiers):
            release()
            if let position { move(to: point(position)) }
            let place = keepOnDisplay(cursor)
            system.post(.down(button, place, count: count, modifiers))
            system.post(.up(button, place, count: count, modifiers))
        case .press(let position):
            release()
            if let position { move(to: point(position)) }
            isHolding = true
            system.post(.down(.left, keepOnDisplay(cursor), count: 1))
        case .release: release()
        case .scroll(let distance): scroll(distance)
        case .stillHere: break
        }
        watchForSilence()
    }

    /// Call when the phone is gone, for whatever reason.
    func release() {
        silence?.cancel()
        silence = nil
        guard isHolding else { return }
        isHolding = false
        system.post(.up(.left, cursor, count: 1))
    }

    /// For the phone, when no text field is known.
    var pointer: CGPoint { cursor }
    var display: CGRect { system.display() }

    /// The cursor on the shared display, from 0 to 1.
    var position: CGPoint {
        let display = system.display(), place = keepOnDisplay(cursor)
        return CGPoint(
            x: (place.x - display.minX) / max(1, display.width - 1),
            y: (place.y - display.minY) / max(1, display.height - 1))
    }

    private var cursor: CGPoint {
        if let lastPlace, lastPlace.time.duration(to: .now) < .milliseconds(200) { return lastPlace.point }
        return system.cursor()
    }

    private func point(_ position: CGPoint) -> CGPoint {
        let display = system.display()
        return CGPoint(
            x: display.minX + position.x * (display.width - 1),
            y: display.minY + position.y * (display.height - 1))
    }

    /// The phone sees one display, so the cursor must not get lost on another.
    private func keepOnDisplay(_ point: CGPoint) -> CGPoint {
        let display = system.display()
        return CGPoint(
            x: min(max(point.x, display.minX), display.maxX - 1),
            y: min(max(point.y, display.minY), display.maxY - 1))
    }

    private func move(to target: CGPoint) {
        let from = cursor, place = keepOnDisplay(target)
        let distance = CGVector(dx: place.x - from.x, dy: place.y - from.y)
        lastPlace = (place, .now)
        system.post(isHolding ? .drag(place, by: distance) : .move(place, by: distance))
    }

    private func scroll(_ distance: CGVector) {
        let size = system.display().size
        // Scrolling counts in whole pixels, so keep the rest for the next time.
        restOfScroll.dx += distance.dx * size.width
        restOfScroll.dy += distance.dy * size.height
        let x = restOfScroll.dx.rounded(.towardZero), y = restOfScroll.dy.rounded(.towardZero)
        guard x != 0 || y != 0 else { return }
        restOfScroll.dx -= x
        restOfScroll.dy -= y
        system.post(.scroll(x: Int32(x), y: Int32(y)))
    }

    private func watchForSilence() {
        silence?.cancel()
        silence = nil
        guard isHolding else { return }
        silence = system.schedule(Self.silenceLimit) { [weak self] in self?.release() }
    }
}
