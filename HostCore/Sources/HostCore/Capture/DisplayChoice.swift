import AppKit

/// The display that the phone sees. Capture, the mouse and typing all ask here, so they never disagree.
@MainActor
public final class DisplayChoice {
    struct System {
        /// The displays in use. One that only mirrors another is not listed.
        var all: () -> [CGDirectDisplayID]
        var main: () -> CGDirectDisplayID
        /// In global screen points. The main display starts at zero, so others can be negative.
        var bounds: (CGDirectDisplayID) -> CGRect
        var name: (CGDirectDisplayID) -> String?
    }

    struct Item: Codable, Equatable {
        var id: CGDirectDisplayID
        var name: String
    }

    private let system: System
    private var chosen: CGDirectDisplayID?

    init(system: System) { self.system = system }

    /// The chosen display, or the main one while that is not connected.
    public var current: CGDirectDisplayID {
        if let chosen, system.all().contains(chosen) { return chosen }
        return system.main()
    }

    var bounds: CGRect { system.bounds(current) }

    /// The main display comes first, then the others from left to right.
    var items: [Item] {
        let main = system.main()
        return system.all()
            .sorted { ($0 == main ? 0 : 1, system.bounds($0).minX) < ($1 == main ? 0 : 1, system.bounds($1).minX) }
            .prefix(8).enumerated()
            .map { Item(id: $1, name: String((system.name($1) ?? "Display \($0 + 1)").prefix(40))) }
    }

    /// Returns false if there is no such display.
    func choose(_ id: CGDirectDisplayID) -> Bool {
        guard system.all().contains(id) else { return false }
        chosen = id
        return true
    }

    static func live() -> DisplayChoice {
        DisplayChoice(
            system: System(
                all: {
                    var ids = [CGDirectDisplayID](repeating: 0, count: 16)
                    var count: UInt32 = 0
                    guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success else { return [] }
                    return Array(ids.prefix(Int(count)))
                },
                main: { CGMainDisplayID() }, bounds: { CGDisplayBounds($0) },
                name: { NSScreen.with(id: $0)?.localizedName }))
    }
}

extension NSScreen {
    public static func with(id: CGDirectDisplayID) -> NSScreen? {
        screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
        }
    }
}
