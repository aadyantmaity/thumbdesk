import HostCore
import SwiftUI

@main
struct LapkiteApp: App {
    @NSApplicationDelegateAdaptor private var controller: AppController
    private let info = AppInfo(infoDictionary: Bundle.main.infoDictionary ?? [:])

    var body: some Scene {
        MenuBarExtra {
            MenuContent(title: info.title, capturer: controller.capturer, controller: controller)
        } label: {
            // The filled icon shows that a phone can see the screen.
            Image(
                systemName: controller.host.isPhoneConnected
                    ? "rectangle.and.hand.point.up.left.fill" : "rectangle.and.hand.point.up.left"
            )
            .accessibilityLabel(
                controller.host.isPhoneConnected ? "Lapkite, iPhone connected" : "Lapkite")
        }
    }
}

private struct MenuContent: View {
    let title: String
    let capturer: ScreenCapturer
    let controller: AppController

    var body: some View {
        Text(title)
        if let version = controller.updates.newVersion {
            Button("Get Lapkite \(version)…") { NSWorkspace.shared.open(UpdateCheck.page) }
        }
        Text(controller.host.connectedPhone.map { "\($0.name) connected" } ?? capturer.state.summary)
        Divider()
        if capturer.state.isMissingAccess {
            Button("Allow Screen Recording…") { controller.showPermissionWindow() }
        }
        if !controller.host.controlPermission.isAllowed {
            Button("Allow Mouse and Keyboard…") { controller.showControlWindow() }
        }
        if controller.host.isPhoneConnected {
            Button("Disconnect iPhone") { controller.host.disconnect() }
        } else {
            Button("Connect iPhone…") { controller.showConnectWindow() }
        }
        Button("Set Up Tailscale…") { controller.showTailscaleWindow() }
        Button("Show Screen Preview") { controller.showPreviewWindow() }
        Button("How to Use…") { controller.showGuideWindow() }
        Button("Settings…") { controller.showSettingsWindow() }
            .keyboardShortcut(",")
        Divider()
        Button("Quit Lapkite") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }
}
