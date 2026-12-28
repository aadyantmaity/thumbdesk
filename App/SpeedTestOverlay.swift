import AppKit
import HostCore

/// The colored square and moving page that the phone's speed test looks at.
@MainActor
final class SpeedTestOverlay: SpeedTestScreen {
    private var marker: NSWindow?
    private var page: NSWindow?
    private var hideTimer: Task<Void, Never>?
    private static let markerSize: CGFloat = 72

    func flash(isOdd: Bool) -> MarkerPosition? {
        // The shared display is the first screen, the one with the menu bar.
        guard let screen = NSScreen.screens.first?.frame else { return nil }
        let frame = NSRect(
            x: screen.minX + 24, y: screen.midY - Self.markerSize / 2,
            width: Self.markerSize, height: Self.markerSize)
        let window = marker ?? makeWindow(frame)
        marker = window
        window.setFrame(frame, display: false)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        window.contentView?.layer?.backgroundColor =
            isOdd ? CGColor(red: 1, green: 0, blue: 1, alpha: 1) : CGColor(red: 0, green: 1, blue: 0, alpha: 1)
        CATransaction.commit()
        window.orderFrontRegardless()
        CATransaction.flush()

        // The phone can vanish in the middle of a test.
        hideTimer?.cancel()
        hideTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { self?.hideAll() }
        }
        return MarkerPosition(
            x: (frame.midX - screen.minX) / screen.width, y: (screen.maxY - frame.midY) / screen.height)
    }

    func setTestPage(visible: Bool) {
        page?.close()
        page = nil
        guard visible, let screen = NSScreen.screens.first?.visibleFrame else { return }
        let left = Self.markerSize + 60
        let window = makeWindow(
            NSRect(
                x: screen.minX + left, y: screen.minY + 20, width: screen.width - left - 40,
                height: screen.height - 40))
        window.contentView = ScrollingPage(frame: window.contentLayoutRect)
        window.orderFrontRegardless()
        page = window
    }

    func hideAll() {
        hideTimer?.cancel()
        marker?.close()
        page?.close()
        marker = nil
        page = nil
    }

    private func makeWindow(_ frame: NSRect) -> NSWindow {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = .statusBar
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.contentView?.wantsLayer = true
        return window
    }
}

/// Small text that scrolls, and changes completely every two seconds, like real use.
private final class ScrollingPage: NSView {
    private let text = CALayer()
    private var link: CADisplayLink?
    private var start: CFTimeInterval = 0
    private static let pageHeight: CGFloat = 4000

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = CGColor(gray: 0.12, alpha: 1)
        layer?.masksToBounds = true
        layer?.addSublayer(text)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard let window else { return }
        text.contentsScale = window.backingScaleFactor
        text.contents = Self.picture(width: bounds.width).layerContents(
            forContentsScale: window.backingScaleFactor)
        start = CACurrentMediaTime()
        let link = displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        let time = link.targetTimestamp - start
        let range = Self.pageHeight - bounds.height
        let top = (time * 500 + (time / 2).rounded(.down) * 1733).truncatingRemainder(dividingBy: range)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        text.frame = CGRect(
            x: 0, y: bounds.height - Self.pageHeight + top, width: bounds.width, height: Self.pageHeight)
        CATransaction.commit()
    }

    private static func picture(width: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: width, height: pageHeight), flipped: true) { _ in
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                .foregroundColor: NSColor(white: 0.88, alpha: 1),
            ]
            for line in 0..<Int(pageHeight / 17) {
                let words = "\(line)  Thumbdesk speed test  \(line * 7919 % 100_003)  "
                    + "let value = items[\(line * 31 % 97)] // The quick brown fox jumps over the lazy dog  "
                    + "\(line * 104_729)  0O1lI|{}[]()"
                (words as NSString).draw(at: NSPoint(x: 12, y: CGFloat(line) * 17), withAttributes: attributes)
            }
            return true
        }
    }
}
