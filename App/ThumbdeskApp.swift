import AppKit
import HostCore
import SwiftUI

@main
struct ThumbdeskApp: App {
    private let info = AppInfo(infoDictionary: Bundle.main.infoDictionary ?? [:])

    var body: some Scene {
        MenuBarExtra("Thumbdesk", systemImage: "rectangle.and.hand.point.up.left") {
            Text(info.title)
            Divider()
            Button("Quit Thumbdesk") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
    }
}
