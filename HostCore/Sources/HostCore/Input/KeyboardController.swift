import CoreGraphics
import Foundation

struct KeyModifiers: OptionSet, Hashable, Sendable {
    let rawValue: Int
    static let command = KeyModifiers(rawValue: 1)
    static let option = KeyModifiers(rawValue: 2)
    static let control = KeyModifiers(rawValue: 4)
    static let shift = KeyModifiers(rawValue: 8)

    static let names: [String: KeyModifiers] = [
        "cmd": .command, "opt": .option, "ctrl": .control, "shift": .shift,
    ]

    private static let keys: [(KeyModifiers, CGKeyCode, CGEventFlags)] = [
        (.control, 59, .maskControl), (.option, 58, .maskAlternate), (.shift, 56, .maskShift),
        (.command, 55, .maskCommand),
    ]

    /// The modifier keys to press, in order.
    var held: [(code: CGKeyCode, flag: CGEventFlags)] {
        Self.keys.filter { contains($0.0) }.map { ($0.1, $0.2) }
    }

    var flags: CGEventFlags { held.reduce(into: []) { $0.insert($1.flag) } }
}

/// What the phone wants the keyboard to do.
enum KeyCommand: Equatable {
    /// Keys that sit in the same place on every keyboard.
    enum Special: String {
        case enter, tab, space, delete, esc, left, right, up, down

        var stroke: KeyStroke {
            // A real keyboard adds these to arrows. Control with an arrow does nothing without them.
            let arrow: CGEventFlags = [.maskSecondaryFn, .maskNumericPad]
            return switch self {
            case .enter: KeyStroke(code: 36)
            case .tab: KeyStroke(code: 48)
            case .space: KeyStroke(code: 49)
            case .delete: KeyStroke(code: 51)
            case .esc: KeyStroke(code: 53)
            case .left: KeyStroke(code: 123, extra: arrow)
            case .right: KeyStroke(code: 124, extra: arrow)
            case .down: KeyStroke(code: 125, extra: arrow)
            case .up: KeyStroke(code: 126, extra: arrow)
            }
        }
    }

    case special(Special, KeyModifiers)
    /// A shortcut with a character, such as Command and C.
    case character(Character, KeyModifiers)
    /// Deletes this many characters before the cursor, then types the text.
    case edit(delete: Int, text: String)
}

struct KeyStroke: Equatable {
    var code: CGKeyCode
    var needsShift = false
    var extra: CGEventFlags = []
}

enum KeyEvent: Equatable {
    case down(CGKeyCode, CGEventFlags)
    case up(CGKeyCode, CGEventFlags)
    case text(String)

    /// For the log. Never says which key or what text.
    var name: String {
        switch self {
        case .down: "key down"
        case .up: "key up"
        case .text: "text"
        }
    }
}

/// Turns commands into key events, in order. Every key is let go in the same step that pressed it,
/// so nothing can stay held.
///
/// Based on the input code of Couchpad for Mac. See THIRD_PARTY.md.
@MainActor
final class KeyboardController {
    struct System {
        var post: (KeyEvent) -> Void
        /// Where a character is on the current keyboard layout.
        var find: (Character, _ withCommand: Bool) -> KeyStroke?
        /// Some apps lose text that comes faster than this.
        var pause: @MainActor () async -> Void
    }

    /// More than anybody types. Protects the Mac from a phone that never stops.
    static let maxWaiting = 5000
    /// One event holds at most 20 UTF-16 units.
    private static let chunk = 16

    private let system: System
    private var waiting: [[KeyEvent]] = []
    private var worker: Task<Void, Never>?

    init(system: System) { self.system = system }

    func handle(_ command: KeyCommand) {
        guard waiting.count < Self.maxWaiting else { return }
        switch command {
        case .special(let key, let modifiers): waiting.append(Self.press(key.stroke, modifiers))
        case .character(let character, let modifiers):
            guard let stroke = system.find(character, modifiers.contains(.command)) else { return }
            waiting.append(Self.press(stroke, modifiers))
        case .edit(let count, let text):
            for _ in 0..<count { waiting.append(Self.press(KeyCommand.Special.delete.stroke, [])) }
            waiting += Self.type(text)
        }
        work()
    }

    /// Call when the phone is gone. Forgets what was not typed yet.
    func stop() { waiting = [] }

    private func work() {
        guard worker == nil, !waiting.isEmpty else { return }
        waiting.removeFirst().forEach(system.post)
        worker = Task {
            await system.pause()
            while !waiting.isEmpty {
                waiting.removeFirst().forEach(system.post)
                await system.pause()
            }
            worker = nil
        }
    }

    private static func press(_ stroke: KeyStroke, _ modifiers: KeyModifiers) -> [KeyEvent] {
        let held = (stroke.needsShift ? modifiers.union(.shift) : modifiers).held
        var events: [KeyEvent] = [], flags: CGEventFlags = []
        for key in held {
            flags.insert(key.flag)
            events.append(.down(key.code, flags))
        }
        events.append(.down(stroke.code, flags.union(stroke.extra)))
        events.append(.up(stroke.code, flags.union(stroke.extra)))
        for key in held.reversed() {
            flags.remove(key.flag)
            events.append(.up(key.code, flags))
        }
        return events
    }

    /// Text goes as characters, whatever the layout. Return and Tab have to be real keys.
    private static func type(_ text: String) -> [[KeyEvent]] {
        var steps: [[KeyEvent]] = [], part = ""
        func finish() {
            if !part.isEmpty { steps.append([.text(part)]) }
            part = ""
        }
        for character in text {
            if character.isNewline || character == "\t" {
                finish()
                let key: KeyCommand.Special = character == "\t" ? .tab : .enter
                steps.append(press(key.stroke, []))
                continue
            }
            // Keeps an emoji of several parts together, unless it is too long for one event.
            if part.utf16.count + character.utf16.count > chunk { finish() }
            if character.utf16.count > chunk {
                for scalar in character.unicodeScalars { steps.append([.text(String(scalar))]) }
            } else {
                part.append(character)
            }
        }
        finish()
        return steps
    }
}
