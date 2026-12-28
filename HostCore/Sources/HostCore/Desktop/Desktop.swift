import AppKit
import os

struct OpenApp: Equatable, Sendable {
    /// The process, which tells two copies of one app apart.
    var id: Int32
    var bundleID: String
    var name: String
}

/// What the phone's Mac controls can do. Nothing else can be asked for.
enum MacAction: String, CaseIterable {
    case louder, quieter, mute, play, next, previous
    case missionControl = "mission-control"
    case lock, sleep

    /// Codes of the media keys on a real keyboard.
    var mediaKey: Int? {
        switch self {
        case .louder: 0
        case .quieter: 1
        case .mute: 7
        case .play: 16
        case .next: 17
        case .previous: 18
        case .missionControl, .lock, .sleep: nil
        }
    }
}

/// The Mac's apps, as closures, so that tests never switch apps or put the Mac to sleep.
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
    /// Says when another app comes to the front.
    var changes: () -> AsyncStream<Void>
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
            changes: changes)
    }

    private static func describe(_ app: NSRunningApplication) -> OpenApp {
        OpenApp(
            id: app.processIdentifier, bundleID: app.bundleIdentifier ?? "",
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

    static func mediaEvents(for key: Int) -> [CGEvent] {
        [0xA, 0xB].compactMap { state in
            NSEvent.otherEvent(
                with: .systemDefined, location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)), timestamp: 0,
                windowNumber: 0, context: nil, subtype: 8, data1: key << 16 | state << 8, data2: -1)?.cgEvent
        }
    }

    private static func perform(_ action: MacAction) {
        if let key = action.mediaKey {
            for event in mediaEvents(for: key) { event.post(tap: .cghidEventTap) }
        } else if action == .missionControl {
            NSWorkspace.shared.openApplication(
                at: URL(filePath: "/System/Applications/Mission Control.app"),
                configuration: NSWorkspace.OpenConfiguration())
        } else if action == .sleep {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/pmset")
            process.arguments = ["sleepnow"]
            process.standardOutput = FileHandle.nullDevice
            do { try process.run() } catch { log.error("The Mac could not be put to sleep") }
        }
    }

    private static func changes() -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { stream in
            let center = NSWorkspace.shared.notificationCenter
            nonisolated(unsafe) let observer = center.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { _ in stream.yield() }
            stream.onTermination = { _ in
                NSWorkspace.shared.notificationCenter.removeObserver(observer)
            }
        }
    }
}

/// Tells one phone about the Mac's apps. Icons are large, so each goes once per connection.
@MainActor
final class AppReporter {
    private let desktop: Desktop
    private let send: (Data) -> Void
    private var sentIcons: Set<Int32> = []
    private var lastFront: OpenApp?
    private var watch: Task<Void, Never>?
    private var icons: Task<Void, Never>?

    init(desktop: Desktop, send: @escaping (Data) -> Void) {
        self.desktop = desktop
        self.send = send
    }

    /// Sends everything now, and the front app whenever it changes.
    func report() {
        lastFront = nil
        reportFront()
        let apps = desktop.apps()
        send(ListMessage(apps: apps.map { .init(id: $0.id, name: $0.name) }))
        sendIcons(of: apps)
        guard watch == nil else { return }
        watch = Task { [weak self, changes = desktop.changes()] in
            for await _ in changes { self?.reportFront() }
        }
    }

    func stop() {
        watch?.cancel()
        icons?.cancel()
    }

    private func reportFront() {
        guard let app = desktop.front(), app != lastFront else { return }
        lastFront = app
        send(FrontMessage(id: app.id, bundleId: app.bundleID, name: app.name))
        if icons == nil { sendIcons(of: [app]) }
    }

    private func sendIcons(of apps: [OpenApp]) {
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
            icons = nil
        }
    }

    private func send(_ message: some Encodable) {
        if let data = try? JSONEncoder().encode(message) { send(data) }
    }

    private struct FrontMessage: Encodable {
        var v = 1, t = "front"
        var id: Int32, bundleId, name: String
    }
    private struct ListMessage: Encodable {
        struct App: Encodable { var id: Int32, name: String }
        var v = 1, t = "apps"
        var apps: [App]
    }
    private struct IconMessage: Encodable {
        var v = 1, t = "icon"
        var id: Int32, png: Data
    }
}
