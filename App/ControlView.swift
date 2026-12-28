import HostCore
import SwiftUI

/// Explains the Accessibility permission, which macOS needs before a phone can use the mouse and keyboard.
struct ControlView: View {
    let permission: ControlPermission
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if permission.isAllowed {
                Text("Control is on").font(.headline)
                Text("iPhones you allowed can now click, scroll and type on this Mac.")
                HStack {
                    Spacer()
                    Button("Done", action: close).keyboardShortcut(.defaultAction)
                }
            } else {
                Text("Let your iPhone control this Mac").font(.headline)
                Text("macOS calls this permission Accessibility. With it, iPhones you allowed can click, scroll and type on this Mac. Without it, they can only see the screen.")
                Text("Turn on Thumbdesk in System Settings, under Privacy & Security, then Accessibility.")
                HStack {
                    Button("Not Now", action: close).keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Open System Settings", action: openSettings)
                    Button("Ask for Permission") { permission.request() }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 480, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .task {
            while !Task.isCancelled {
                permission.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func openSettings() {
        let pane = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        if let url = URL(string: pane) { NSWorkspace.shared.open(url) }
    }
}
