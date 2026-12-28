import CoreMedia
import Foundation
import Testing

@testable import HostCore

/// Serves a made-up picture through the real server and WebRTC, so a browser can be checked without
/// capturing the screen. It runs only when asked:
///
///     THUMBDESK_DEMO=/tmp/link.txt swift test --package-path HostCore --filter BrowserDemo
///
/// The link is written to that file. The picture moves for 8 seconds of every 16, then stays still.
@MainActor
struct BrowserDemo {
    nonisolated static let linkFile = ProcessInfo.processInfo.environment["THUMBDESK_DEMO"]

    @Test(.enabled(if: linkFile != nil), .timeLimit(.minutes(5)))
    func serve() async throws {
        let environment = ProcessInfo.processInfo.environment
        let size = PixelSize(width: 1920, height: 1248)
        let system = CaptureSystem(
            permission: { PermissionSignals(preflight: true, seesOtherWindowTitles: true) },
            requestAccess: {}, display: { DisplaySnapshot(id: 1, points: size, pixels: size) },
            displayIsAsleep: { false },
            makeSession: { _, onFrame, onEvent in
                Painter(size: size, onFrame: onFrame) { onEvent(.started(size)) }
            },
            schedule: { delay, action in
                Task {
                    try? await Task.sleep(for: delay)
                    if !Task.isCancelled { action() }
                }
            },
            observe: { _ in nil })
        let capturer = ScreenCapturer(system: system)
        let host = PhoneHost(capturer: capturer)
        let web = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../Web")
        await host.start(webDirectory: web.standardizedFileURL)
        let link = try #require(host.link)
        try link.absoluteString.write(toFile: Self.linkFile!, atomically: true, encoding: .utf8)

        let end = ContinuousClock.now + .seconds(Int(environment["THUMBDESK_DEMO_SECONDS"] ?? "") ?? 60)
        var last = ""
        while ContinuousClock.now < end {
            let status = "phone: \(host.isPhoneConnected), capture: \(capturer.state)"
            if status != last { print("DEMO \(status)") }
            last = status
            try await Task.sleep(for: .milliseconds(100))
        }
    }
}

@MainActor
private final class Painter: CaptureSession {
    private let size: PixelSize
    private let onFrame: @Sendable (CapturedFrame) -> Void
    private let onStart: () -> Void
    private var task: Task<Void, Never>?

    init(
        size: PixelSize, onFrame: @escaping @Sendable (CapturedFrame) -> Void,
        onStart: @escaping () -> Void
    ) {
        self.size = size
        self.onFrame = onFrame
        self.onStart = onStart
    }

    func start() {
        onStart()
        task = Task.detached { [size, onFrame] in
            var number = 0
            while !Task.isCancelled {
                if number / 480 % 2 == 0 { onFrame(paint(number, size)) }
                number += 1
                try? await Task.sleep(for: .microseconds(16_000))
            }
        }
    }

    func stop() { task?.cancel() }
    func exclude(_ windows: [CGWindowID]) {}
}

/// Gray, with a bright bar that moves.
private func paint(_ number: Int, _ size: PixelSize) -> CapturedFrame {
    var made: CVPixelBuffer?
    let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
    CVPixelBufferCreate(
        nil, size.width, size.height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attributes, &made)
    let buffer = made!
    CVPixelBufferLockBaseAddress(buffer, [])
    for plane in 0...1 {
        let row = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
        let height = CVPixelBufferGetHeightOfPlane(buffer, plane)
        let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane)!
        memset(base, plane == 0 ? 90 : 128, row * height)
        if plane == 0 {
            let x = number * 8 % (size.width - 200)
            for y in 0..<height { memset(base + y * row + x, 230, 200) }
        }
    }
    CVPixelBufferUnlockBaseAddress(buffer, [])
    return CapturedFrame(pixelBuffer: buffer, timestamp: CMClockGetTime(CMClockGetHostTimeClock()))
}
