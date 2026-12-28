import AppKit
import HostCore
import SwiftUI

/// Owns the capturer, the phone connection and the app's windows. Capture runs only while the preview
/// window is open or a phone is connected.
@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let capturer: ScreenCapturer
    let host: PhoneHost
    private let login = LoginItem()
    private let speedTest = SpeedTestOverlay()
    private var connectWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var controlWindow: NSWindow?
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
        // The window can be behind others when the phone sends the code.
        // Once per launch, so it does not get in the way of someone who only wants to watch.
        host.onMissingControl = { [weak self] in
            guard let self, !hasOfferedControl else { return }
            hasOfferedControl = true
            showControlWindow()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        capturer.refreshPermission()
        if let web = Bundle.main.url(forResource: "Web", withExtension: nil) {
            Task { await host.start(webDirectory: web) }
        }
        if CommandLine.arguments.contains(LoginItem.turnOnArgument) { login.isOn = true }
        if CommandLine.arguments.contains(Relauncher.showPermissionArgument) {
            showPermissionWindow()
        }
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
                title: "Connect iPhone", style: [.titled, .closable], content: ConnectView(host: host))
        }
        host.startPairing()
        bringToFront(connectWindow)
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
                title: "Thumbdesk Settings", style: [.titled, .closable],
                content: SettingsView(
                    awake: host.keepAwake, login: login, host: host, addPhone: { [weak self] in self?.showConnectWindow() }))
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
