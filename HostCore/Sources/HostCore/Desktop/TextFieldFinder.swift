import AppKit
import ApplicationServices

/// Where the Mac's active text field is, in global screen points. Never what is in it.
struct TextField: Equatable, Sendable {
    /// Changes when another field becomes active.
    var number: Int
    var frame: CGRect
    /// The insertion point, if the app says where it is.
    var caret: CGRect?
}

/// Asks the app in front for its active text field, through Accessibility.
///
/// It must never read the field's value, title or selected text, only roles and positions.
/// Runs outside the main thread, because a frozen app takes a while to answer.
actor TextFieldFinder {
    private static let roles = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
    private var last: AXUIElement?
    private var number = 0

    /// Finds the field of the app that is in front now.
    @MainActor func find() async -> TextField? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return await find(in: app.processIdentifier)
    }

    private func find(in process: pid_t) -> TextField? {
        let app = AXUIElementCreateApplication(process)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let value = Self.value(of: app, "AXFocusedUIElement"),
            CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        let field = value as! AXUIElement
        AXUIElementSetMessagingTimeout(field, 0.25)
        guard let role = Self.value(of: field, "AXRole") as? String, Self.roles.contains(role),
            let origin: CGPoint = Self.unpack(Self.value(of: field, "AXPosition"), .cgPoint, .zero),
            let size: CGSize = Self.unpack(Self.value(of: field, "AXSize"), .cgSize, .zero),
            size.width > 0, size.height > 0
        else { return nil }
        if last.map({ !CFEqual($0, field) }) ?? true {
            number += 1
            last = field
        }
        let frame = CGRect(origin: origin, size: size)
        return TextField(number: number, frame: frame, caret: Self.caret(in: field, frame: frame))
    }

    private static func caret(in field: AXUIElement, frame: CGRect) -> CGRect? {
        guard
            let range: CFRange = unpack(
                value(of: field, "AXSelectedTextRange"), .cfRange, CFRange(location: 0, length: 0))
        else { return nil }
        let end = range.location + range.length
        if let place = bounds(of: CFRange(location: end, length: 0), in: field, frame: frame) { return place }
        // Some apps only know the place of real characters.
        guard end > 0,
            let before = bounds(of: CFRange(location: end - 1, length: 1), in: field, frame: frame)
        else { return nil }
        return CGRect(x: before.maxX, y: before.minY, width: 0, height: before.height)
    }

    private static func bounds(of range: CFRange, in field: AXUIElement, frame: CGRect) -> CGRect? {
        var range = range
        guard let parameter = AXValueCreate(.cfRange, &range) else { return nil }
        var result: CFTypeRef?
        guard
            AXUIElementCopyParameterizedAttributeValue(
                field, "AXBoundsForRange" as CFString, parameter, &result) == .success,
            let bounds: CGRect = unpack(result, .cgRect, .zero)
        else { return nil }
        return isPlausible(bounds, in: frame) ? bounds : nil
    }

    /// Some apps answer with zeros or with places far away.
    static func isPlausible(_ caret: CGRect, in frame: CGRect) -> Bool {
        (4...300).contains(caret.height)
            && frame.insetBy(dx: -20, dy: -20).contains(CGPoint(x: caret.minX, y: caret.midY))
    }

    private static func value(of element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func unpack<Value: BitwiseCopyable>(_ value: CFTypeRef?, _ type: AXValueType, _ empty: Value) -> Value? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var result = empty
        return AXValueGetValue(value as! AXValue, type, &result) ? result : nil
    }
}

/// Tells the phone where typing happens, from 0 to 1 across the shared display.
struct FocusMessage: Equatable {
    var data: Data

    /// Without a field on this display, it gives the place of the mouse pointer.
    init(field: TextField?, display: CGRect, pointer: CGPoint) {
        func part(_ value: CGFloat, _ start: CGFloat, _ length: CGFloat) -> Double {
            rounded(Double(min(1, max(0, (value - start) / length))))
        }
        // Four digits are finer than a pixel, and avoid messages about nothing.
        func rounded(_ value: Double) -> Double { (value * 10_000).rounded() / 10_000 }
        func x(_ value: CGFloat) -> Double { part(value, display.minX, display.width) }
        func y(_ value: CGFloat) -> Double { part(value, display.minY, display.height) }
        var body = Body(editing: false, x: x(pointer.x), y: y(pointer.y))
        if let field, display.intersects(field.frame) {
            let frame = field.frame
            body = Body(editing: true, x: x(frame.minX), y: y(frame.minY), field: field.number)
            body.w = rounded(x(frame.maxX) - body.x)
            body.h = rounded(y(frame.maxY) - body.y)
            if let caret = field.caret, display.contains(CGPoint(x: caret.minX, y: caret.midY)) {
                body.caret = Body.Caret(
                    x: x(caret.minX), y: y(caret.minY), h: rounded(y(caret.maxY) - y(caret.minY)))
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        data = (try? encoder.encode(body)) ?? Data()
    }

    private struct Body: Encodable {
        struct Caret: Encodable { var x, y, h: Double }
        var v = 1
        var t = "focus"
        var editing: Bool
        var x, y: Double
        var w = 0.0
        var h = 0.0
        var field: Int?
        var caret: Caret?
    }
}
