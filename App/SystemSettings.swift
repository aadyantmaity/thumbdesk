import AppKit

/// Opens a page of System Settings where the person turns Thumbdesk on.
@MainActor
enum SystemSettings {
    enum Page: String {
        case screenRecording = "Privacy_ScreenCapture"
        case accessibility = "Privacy_Accessibility"
    }

    static func open(_ page: Page) {
        let link = "x-apple.systempreferences:com.apple.preference.security?\(page.rawValue)"
        if let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }
}
