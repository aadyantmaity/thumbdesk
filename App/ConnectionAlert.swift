import AppKit
import SwiftUI

/// Says in the corner of the screen that an iPhone connected.
///
/// Not a notification: macOS can hold those back while the screen is shared, and here it always is.
@MainActor
final class ConnectionAlert {
    static let time: Duration = .seconds(12)
    private var panel: NSPanel?
    private var timer: Task<Void, Never>?

    func show(name: String, canControl: Bool, isLocked: @escaping () -> Bool,
        disconnect: @escaping () -> Void, remove: @escaping () -> Void) {
        close()
        let content = AlertContent(
            name: name, canControl: canControl,
            disconnect: { [weak self] in
                self?.close()
                disconnect()
            },
            remove: { [weak self] in
                self?.close()
                remove()
            }, close: { [weak self] in self?.close() })
        let view = NSHostingView(rootView: content)
        // Does not take the keyboard away from what the person at the Mac is doing.
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: view.fittingSize),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = view
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        if let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: area.maxX - view.fittingSize.width - 12, y: area.maxY - 12))
        }
        panel.orderFrontRegardless()
        self.panel = panel
        NSAccessibility.post(
            element: NSApplication.shared, notification: .announcementRequested,
            userInfo: [.announcement: "\(name) connected to this Mac"])
        timer = Task { [weak self] in
            // Nobody can see it on a locked Mac, so it waits for them.
            while !Task.isCancelled, isLocked() { try? await Task.sleep(for: .seconds(1)) }
            try? await Task.sleep(for: Self.time)
            if !Task.isCancelled { self?.close() }
        }
    }

    func close() {
        timer?.cancel()
        timer = nil
        panel?.close()
        panel = nil
    }
}

struct AlertContent: View {
    let name: String
    let canControl: Bool
    let disconnect: () -> Void
    /// A disconnected iPhone can come back. A removed one needs a new code.
    let remove: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(name) connected").font(.headline)
                Text(canControl ? "It can see and control this Mac." : "It can see this Mac.").foregroundStyle(.secondary)
            }
            HStack {
                Button("Remove", action: remove)
                Spacer()
                Button("OK", action: close)
                Button("Disconnect", action: disconnect)
            }
        }
        .padding(16)
        .frame(width: 300)
        .background(.regularMaterial, in: .rect(cornerRadius: 14))
    }
}
