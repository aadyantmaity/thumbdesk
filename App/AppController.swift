import AppKit
import HostCore
import SwiftUI

/// Owns the capturer, the phone connection and the app's windows. Capture runs only while the preview
/// window is open or a phone is connected.
@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let capturer: ScreenCapturer
    let host: PhoneHost
    let updates = UpdateCheck(info: AppInfo(infoDictionary: Bundle.main.infoDictionary ?? [:]))
    private let login = LoginItem()
    private let connectionAlert = ConnectionAlert()
    private let speedTest = SpeedTestOverlay()
    private var connectWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var controlWindow: NSWindow?
    private var welcomeWindow: NSWindow?
    private var tailscaleWindow: NSWindow?
    private var guideWindow: NSWindow?
    private let welcome = WelcomeRecord()
    /// Shows the welcome window again, for testing.
    private static let welcomeArgument = "--welcome"
    private var hasOfferedControl = false
    private var permissionWindow: NSWindow?
    private var previewWindow: NSWindow?
    private var preview: PreviewView?

    override init() {
        capturer = ScreenCapturer()
        host = PhoneHost(
            capturer: capturer, isDryRun: CommandLine.arguments.contains("--dry-run-input"))
        super.init()
        host.testScreen = speedTest
        host.onConnected = { [weak self] phone in
            self?.connectionAlert.show(
                name: phone.name, canControl: self?.host.controlPermission.isAllowed ?? false,
                isLocked: { self?.host.isMacLocked ?? false },
                disconnect: { self?.host.disconnect() }, remove: { self?.host.remove(phone) })
        }
        // The window can be behind others when the phone sends the code.
        // Once per launch, so it does not get in the way of someone who only wants to watch.
        host.onMissingControl = { [weak self] in
            guard let self, !hasOfferedControl, welcomeWindow == nil else { return }
            hasOfferedControl = true
            showControlWindow()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !AppPlace.isTemporary(Bundle.main.bundlePath) else { return askToMove() }
        updates.start()
        capturer.refreshPermission()
        if let web = Bundle.main.url(forResource: "Web", withExtension: nil) {
            Task { await host.start(webDirectory: web) }
        }
        if CommandLine.arguments.contains(LoginItem.turnOnArgument) { login.isOn = true }
        if CommandLine.arguments.contains(Self.welcomeArgument) || welcome.isNeeded(phones: host.phones) {
            showWelcomeWindow()
        } else if host.phones.needsPhonesAgain {
            showConnectWindow()
        } else if CommandLine.arguments.contains(Relauncher.showPermissionArgument) {
            showPermissionWindow()
        }
    }

    private func askToMove() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Move Lapkite to Applications first"
        alert.informativeText = "Drag Lapkite into your Applications folder, then open it from there."
        alert.addButton(withTitle: "Quit")
        alert.runModal()
        NSApplication.shared.terminate(nil)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        capturer.refreshPermission()
        host.controlPermission.refresh()
        login.refresh()
    }

    /// Also lets go of a mouse button that the phone holds.
    func applicationWillTerminate(_ notification: Notification) {
        host.disconnect()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func showPermissionWindow() {
        capturer.refreshPermission()
        if permissionWindow == nil {
            permissionWindow = makeWindow(
                title: "Screen Recording",
                style: [.titled, .closable],
                content: PermissionView(
                    capturer: capturer,
                    showPreview: { [weak self] in
                        self?.permissionWindow?.close()
                        self?.showPreviewWindow()
                    },
                    close: { [weak self] in self?.permissionWindow?.close() }
                )
            )
        }
        bringToFront(permissionWindow)
    }

    func showConnectWindow() {
        capturer.refreshPermission()
        guard !capturer.state.isMissingAccess else { return showPermissionWindow() }
        if connectWindow == nil {
            connectWindow = makeWindow(
                title: "Connect iPhone", style: [.titled, .closable], content: ConnectView(host: host, setUpTailscale: { [weak self] in
                    self?.connectWindow?.close()
                    self?.showTailscaleWindow()
                }).padding(24))
        }
        tailscaleWindow?.close()
        host.startPairing()
        bringToFront(connectWindow)
    }

    func showWelcomeWindow() {
        if welcomeWindow == nil {
            let first = WelcomeStep.first(
                canSeeScreen: !capturer.state.isMissingAccess, canControl: host.controlPermission.isAllowed)
            welcomeWindow = makeWindow(
                title: "Welcome to Lapkite", style: [.titled, .closable],
                content: WelcomeView(
                    capturer: capturer, host: host, login: login, finish: { [welcome] in welcome.finish() },
                    setUpTailscale: { [weak self] in
                        self?.welcomeWindow?.close()
                        self?.showTailscaleWindow()
                    },
                    showGuide: { [weak self] in
                        self?.welcomeWindow?.close()
                        self?.showGuideWindow()
                    },
                    close: { [weak self] in self?.welcomeWindow?.close() },
                    step: CommandLine.arguments.contains(Self.welcomeArgument) ? .screen : first))
        }
        bringToFront(welcomeWindow)
    }

    func showTailscaleWindow() {
        // Both would show a code, and closing one would end it for the other.
        connectWindow?.close()
        if tailscaleWindow == nil {
            tailscaleWindow = makeWindow(
                title: "Set Up Tailscale", style: [.titled, .closable],
                content: TailscaleView(
                    host: host, awake: host.keepAwake, isNew: !welcome.hasSeenGuide,
                    showGuide: { [weak self] in
                        self?.tailscaleWindow?.close()
                        self?.showGuideWindow()
                    },
                    close: { [weak self] in self?.tailscaleWindow?.close() }))
        }
        bringToFront(tailscaleWindow)
    }

    func showGuideWindow() {
        welcome.sawGuide()
        if guideWindow == nil {
            guideWindow = makeWindow(
                title: "How to Use Lapkite", style: [.titled, .closable],
                content: GuideView(close: { [weak self] in self?.guideWindow?.close() }))
        }
        bringToFront(guideWindow)
    }

    func showControlWindow() {
        host.controlPermission.refresh()
        if controlWindow == nil {
            controlWindow = makeWindow(
                title: "Mouse and Keyboard", style: [.titled, .closable],
                content: ControlView(
                    permission: host.controlPermission,
                    close: { [weak self] in self?.controlWindow?.close() }))
        }
        bringToFront(controlWindow)
    }

    func showSettingsWindow() {
        login.refresh()
        if settingsWindow == nil {
            settingsWindow = makeWindow(
                title: "Lapkite Settings", style: [.titled, .closable],
                content: SettingsView(
                    awake: host.keepAwake, login: login, updates: updates, host: host, addPhone: { [weak self] in self?.showConnectWindow() }))
        }
        bringToFront(settingsWindow)
    }

    func showPreviewWindow() {
        if previewWindow == nil {
            let preview = PreviewView(frames: capturer.frames)
            let window = makeWindow(
                title: "Screen Preview",
                style: [.titled, .closable, .miniaturizable, .resizable],
                content: PreviewWindowContent(
                    capturer: capturer,
                    preview: preview,
                    showPermission: { [weak self] in self?.showPermissionWindow() }
                )
            )
            window.setContentSize(NSSize(width: 960, height: 660))
            window.center()
            self.preview = preview
            previewWindow = window
            preview.start()
        }
        bringToFront(previewWindow)
        if let previewWindow {
            // The preview would otherwise capture itself, and the screen would never be still.
            capturer.excludedWindowIDs = [CGWindowID(previewWindow.windowNumber)]
        }
        // Does nothing if capture is already running. Without permission, the capturer remembers
        // the request. This is also how to start again after stopping from the macOS menu bar.
        capturer.start()
    }

    /// The steps of a guide have different heights.
    func windowDidResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window !== previewWindow else { return }
        window.moveUpOntoScreen()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === previewWindow {
            preview?.stop()
            capturer.stop()
            capturer.excludedWindowIDs = []
            // Keeps the menu's permission item if access is still missing.
            capturer.refreshPermission()
            preview = nil
            previewWindow = nil
        } else if window === permissionWindow {
            permissionWindow = nil
        } else if window === connectWindow {
            host.stopPairing()
            connectWindow = nil
        } else if window === welcomeWindow {
            host.stopPairing()
            welcomeWindow = nil
        } else if window === tailscaleWindow {
            host.stopPairing()
            tailscaleWindow = nil
        } else if window === guideWindow {
            guideWindow = nil
        } else if window === settingsWindow {
            settingsWindow = nil
        } else if window === controlWindow {
            controlWindow = nil
        }
    }

    private func makeWindow(title: String, style: NSWindow.StyleMask, content: some View) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: content))
        window.title = title
        window.styleMask = style
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.delegate = self
        window.center()
        return window
    }

    /// A menu bar app is not active when its menu is used, so its windows would open behind others.
    private func bringToFront(_ window: NSWindow?) {
        NSApplication.shared.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }
}

extension NSWindow {
    /// A window that grew can end below the screen, where its buttons are out of reach.
    func moveUpOntoScreen() {
        guard let area = screen?.visibleFrame, frame.minY < area.minY else { return }
        setFrameOrigin(NSPoint(x: frame.minX, y: min(area.minY, area.maxY - frame.height)))
    }
}
