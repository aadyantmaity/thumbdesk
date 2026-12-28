import HostCore
import SwiftUI

struct PermissionView: View {
    let capturer: ScreenCapturer
    let showPreview: () -> Void
    let close: () -> Void
    @State private var couldNotReopen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch capturer.state {
            case .needsPermission: needsPermission
            case .needsRestart: needsRestart
            case .stopped: notChecked
            case .starting, .running, .paused, .retrying: allowed
            }
        }
        .padding(20)
        .frame(width: 440, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .alert("Thumbdesk could not reopen itself", isPresented: $couldNotReopen) {
        } message: {
            Text("Quit Thumbdesk from the menu bar, then open it again.")
        }
    }

    @ViewBuilder private var needsPermission: some View {
        Text("Allow Screen Recording").font(.headline)
        Text("Thumbdesk needs this permission to show your Mac’s screen. Turn on Thumbdesk in System Settings, under Privacy & Security.")
        HStack {
            Spacer()
            Button("Open System Settings", action: openSettings)
            Button("Ask for Permission") { capturer.requestPermission() }
                .keyboardShortcut(.defaultAction)
        }
    }

    @ViewBuilder private var needsRestart: some View {
        Text("Reopen Thumbdesk").font(.headline)
        Text("Screen Recording is turned on. It starts working after Thumbdesk quits and opens again.")
        HStack {
            Spacer()
            Button("Quit and Reopen") {
                do { try Relauncher.relaunch() } catch { couldNotReopen = true }
            }
            .keyboardShortcut(.defaultAction)
        }
    }

    /// Capture has not run, so this does not claim that access works.
    @ViewBuilder private var notChecked: some View {
        Text("Check Screen Recording").font(.headline)
        Text("Open the screen preview to check that Thumbdesk can show your Mac’s screen.")
        HStack {
            Spacer()
            Button("Show Screen Preview", action: showPreview)
                .keyboardShortcut(.defaultAction)
        }
    }

    @ViewBuilder private var allowed: some View {
        Text("Screen Recording is on").font(.headline)
        Text("Thumbdesk can now show your Mac’s screen.")
        HStack {
            Spacer()
            Button("Done", action: close)
                .keyboardShortcut(.defaultAction)
        }
    }

    private func openSettings() {
        let pane = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        if let url = URL(string: pane) { NSWorkspace.shared.open(url) }
    }
}
