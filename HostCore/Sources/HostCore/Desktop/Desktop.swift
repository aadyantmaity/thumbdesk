import AppKit
import os

struct OpenApp: Equatable, Sendable {
    /// The process, which tells two copies of one app apart.
    var id: Int32
    var name: String
}

/// What the phone's menu can do. Nothing else can be asked for.
enum MacAction: String, CaseIterable {
    case missionControl = "mission-control"
    case lock, sleep
}

/// What the phone's menu shows and does, as closures, so that tests never change the Mac.
@MainActor
struct Desktop {
    var front: () -> OpenApp?
    /// Open apps, most recently used first.
    var apps: () -> [OpenApp]
    /// A small PNG.
    var icon: (OpenApp) -> Data?
    var activate: (OpenApp) -> Void
    /// Locking goes through the keyboard instead.
    var run: (MacAction) -> Void
    /// From 0 to 1, or nil if this output has no volume.
    var volume: () -> Double?
    var setVolume: (Double) -> Void
}

extension Desktop {
    private static let log = Logger(subsystem: "app.thumbdesk.mac", category: "input")

    static func real(isDryRun: Bool) -> Desktop {
        Desktop(
            front: { NSWorkspace.shared.frontmostApplication.map(describe) },
            apps: openApps, icon: icon,
            activate: { app in
                if isDryRun { log.notice("Dry run: switch app") } else { bringForward(app) }
            },
            run: { action in
                if isDryRun {
                    log.notice("Dry run: \(action.rawValue, privacy: .public)")
                } else {
                    perform(action)
                }
            },
            volume: Volume.read,
            setVolume: { level in
                if isDryRun { log.notice("Dry run: volume") } else { Volume.set(level) }
            })
    }

    private static func describe(_ app: NSRunningApplication) -> OpenApp {
        OpenApp(
            id: app.processIdentifier,
            name: String((app.localizedName ?? "App").prefix(60)))
    }

    static func openApps() -> [OpenApp] {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        // Windows come from front to back, which is close to "most recently used".
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        var order = [NSWorkspace.shared.frontmostApplication?.processIdentifier].compactMap { $0 }
        order += windows.compactMap { window in
            guard window[kCGWindowLayer as String] as? Int == 0 else { return nil }
            return window[kCGWindowOwnerPID as String] as? Int32
        }
        func rank(_ app: NSRunningApplication) -> Int {
            order.firstIndex(of: app.processIdentifier) ?? order.count
        }
        return running.map { (rank($0), describe($0)) }
            .sorted { ($0.0, $0.1.name) < ($1.0, $1.1.name) }
            .prefix(40).map(\.1)
    }

    static func icon(of app: OpenApp) -> Data? {
        guard let image = NSRunningApplication(processIdentifier: app.id)?.icon else { return nil }
        let side = 96
        guard
            let picture = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        return picture.representation(using: .png, properties: [:])
    }

    /// Like a click in the Dock: also opens a window if the app has none.
    private static func bringForward(_ app: OpenApp) {
        guard let running = NSRunningApplication(processIdentifier: app.id) else { return }
        if running.isHidden { running.unhide() }
        // macOS often ignores activate() from an app that is not in front itself.
        let element = AXUIElementCreateApplication(app.id)
        AXUIElementSetMessagingTimeout(element, 0.25)
        AXUIElementSetAttributeValue(element, "AXFrontmost" as CFString, kCFBooleanTrue)
        if let url = running.bundleURL, url.pathExtension == "app" {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    private static func perform(_ action: MacAction) {
        switch action {
        case .missionControl:
            NSWorkspace.shared.openApplication(
                at: URL(filePath: "/System/Applications/Mission Control.app"),
                configuration: NSWorkspace.OpenConfiguration())
        case .sleep:
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/pmset")
            process.arguments = ["sleepnow"]
            process.standardOutput = FileHandle.nullDevice
            do { try process.run() } catch { log.error("The Mac could not be put to sleep") }
        case .lock: break
        }
    }
}

/// Fills one phone's menu. Icons are large, so each goes once per connection.
@MainActor
final class MenuReporter {
    private let desktop: Desktop
    private let displays: DisplayChoice
    private let send: (Data) -> Void
    private var sentIcons: Set<Int32> = []
    private var icons: Task<Void, Never>?
    private var sentDisplays: DisplaysMessage?

    init(desktop: Desktop, displays: DisplayChoice, send: @escaping (Data) -> Void) {
        self.desktop = desktop
        self.displays = displays
        self.send = send
    }

    /// Tells the phone when a display comes, goes or is switched. Its button depends on that.
    func reportDisplays() {
        let message = DisplaysMessage(displays: displays.items, display: displays.current)
        guard message != sentDisplays else { return }
        sentDisplays = message
        send(message)
    }

    func report() {
        let apps = desktop.apps()
        let shown = DisplaysMessage(displays: displays.items, display: displays.current)
        sentDisplays = shown
        send(
            MenuMessage(
                apps: apps.map { .init(id: $0.id, name: $0.name) }, front: desktop.front()?.id,
                volume: desktop.volume(),
                displays: shown.displays, display: shown.display))
        icons?.cancel()
        icons = Task {
            for app in apps where !sentIcons.contains(app.id) {
                // A break after each one, so the picture and the mouse do not wait for all of them.
                try? await Task.sleep(for: .milliseconds(10))
                guard !Task.isCancelled else { return }
                sentIcons.insert(app.id)
                if let png = desktop.icon(app), png.count < 100_000 {
                    send(IconMessage(id: app.id, png: png))
                }
            }
        }
    }

    func stop() { icons?.cancel() }

    private func send(_ message: some Encodable) {
        if let data = try? JSONEncoder().encode(message) { send(data) }
    }

    private struct MenuMessage: Encodable {
        struct App: Encodable { var id: Int32, name: String }
        var v = 1, t = "menu"
        var apps: [App]
        var front: Int32?
        /// Missing if the Mac's output has no volume.
        var volume: Double?
        var displays: [DisplayChoice.Item]
        var display: UInt32
    }
    private struct DisplaysMessage: Encodable, Equatable {
        var v = 1, t = "displays"
        var displays: [DisplayChoice.Item]
        var display: UInt32
    }
    private struct IconMessage: Encodable {
        var v = 1, t = "icon"
        var id: Int32, png: Data
    }
}
