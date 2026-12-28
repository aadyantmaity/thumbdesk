@preconcurrency import Carbon
import CoreGraphics
import os

/// Sends key events to macOS.
@MainActor
enum KeyboardPoster {
    private static let log = Logger(subsystem: "app.thumbdesk.mac", category: "input")

    static func events(for event: KeyEvent) -> [CGEvent] {
        func key(_ code: CGKeyCode, _ isDown: Bool, _ flags: CGEventFlags) -> CGEvent? {
            let event = CGEvent(keyboardEventSource: EventSource.shared, virtualKey: code, keyDown: isDown)
            event?.flags = flags
            return event
        }
        switch event {
        case .down(let code, let flags): return [key(code, true, flags)].compactMap { $0 }
        case .up(let code, let flags): return [key(code, false, flags)].compactMap { $0 }
        case .text(let text):
            let units = Array(text.utf16)
            return [true, false].compactMap { isDown in
                let event = key(0, isDown, [])
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                return event
            }
        }
    }

    /// With `isDryRun`, nothing is typed. The log gets the kind of event only.
    static func system(isDryRun: Bool) -> KeyboardController.System {
        KeyboardController.System(
            post: { event in
                if isDryRun {
                    log.notice("Dry run: \(event.name, privacy: .public)")
                } else {
                    events(for: event).forEach { $0.post(tap: .cghidEventTap) }
                }
            },
            find: KeyLayout.stroke,
            pause: { try? await Task.sleep(for: .milliseconds(8)) })
    }
}

/// Looks up where characters are on the keyboard layout that the Mac uses now.
@MainActor
enum KeyLayout {
    static func stroke(for character: Character, withCommand: Bool) -> KeyStroke? {
        let current = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()
        // Some layouts change while Command is held, for example to give Latin letters.
        if withCommand, let found = find(character, in: current, state: cmdKey) { return found }
        if let found = find(character, in: current, state: 0) { return found }
        // Greek or Russian layouts have no C. The Mac then uses this one for shortcuts.
        let latin = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()
        return find(character, in: latin, state: 0)
    }

    static func find(_ character: Character, in source: TISInputSource?, state: Int) -> KeyStroke? {
        guard let source, let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        let keyboard = UInt32(LMGetKbdType())
        return bytes.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { layout in
            for shift in [0, shiftKey] {
                for code in UInt16(0)...50 {
                    var dead: UInt32 = 0, length = 0
                    var units = [UniChar](repeating: 0, count: 4)
                    let status = UCKeyTranslate(
                        layout, code, UInt16(kUCKeyActionDisplay), UInt32((state | shift) >> 8), keyboard,
                        OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, units.count, &length, &units)
                    guard status == noErr, length > 0 else { continue }
                    if String(decoding: units.prefix(length), as: UTF16.self) == String(character) {
                        return KeyStroke(code: code, needsShift: shift != 0)
                    }
                }
            }
            return nil
        }
    }
}
