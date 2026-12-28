import HostCore
import SwiftUI

struct PreviewWindowContent: View {
    let capturer: ScreenCapturer
    let preview: PreviewView
    let showPermission: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                PreviewRepresentable(view: preview)
                    .accessibilityLabel("Live picture of your screen")
                if capturer.state.isMissingAccess {
                    missingAccess
                } else if capturer.state == .stopped {
                    // Covers the last picture, which would look like capture was still on.
                    stopped
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 24) {
                Text(capturer.state.summary)
                Spacer()
                LabeledContent("Frames per second", value: framesPerSecond)
                LabeledContent("Picture size", value: pictureSize)
            }
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(minWidth: 640, minHeight: 420)
    }

    private var missingAccess: some View {
        VStack(spacing: 12) {
            Text(capturer.state.summary).font(.headline)
            Button(
                capturer.state == .needsRestart ? "Reopen Thumbdesk…" : "Allow Screen Recording…",
                action: showPermission
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var stopped: some View {
        VStack(spacing: 12) {
            Text(capturer.state.summary).font(.headline)
            Button("Start Again") { capturer.start() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var framesPerSecond: String {
        capturer.framesPerSecond.formatted(.number.precision(.fractionLength(0)))
    }

    private var pictureSize: String {
        capturer.captureSize.map { "\($0.width) × \($0.height)" } ?? "None"
    }
}

/// The window's owner creates and stops the view, so closing never depends on SwiftUI's timing.
private struct PreviewRepresentable: NSViewRepresentable {
    let view: PreviewView

    func makeNSView(context: Context) -> PreviewView { view }
    func updateNSView(_ nsView: PreviewView, context: Context) {}
}
