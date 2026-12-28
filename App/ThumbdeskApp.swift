import HostCore
import SwiftUI

@main
struct ThumbdeskApp: App {
    @NSApplicationDelegateAdaptor private var controller: AppController
    private let info = AppInfo(infoDictionary: Bundle.main.infoDictionary ?? [:])

    var body: some Scene {
        MenuBarExtra("Thumbdesk", systemImage: "rectangle.and.hand.point.up.left") {
            MenuContent(title: info.title, capturer: controller.capturer, controller: controller)
        }
    }
}

private struct MenuContent: View {
    let title: String
    let capturer: ScreenCapturer
    let controller: AppController

    var body: some View {
        Text(title)
        Text(capturer.state.summary)
        Divider()
        if capturer.state.isMissingAccess {
            Button("Allow Screen Recording…") { controller.showPermissionWindow() }
        }
        Button("Show Screen Preview") { controller.showPreviewWindow() }
        Divider()
        Button("Quit Thumbdesk") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }
}
