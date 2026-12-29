import Accelerate
import CoreMedia
import CoreText
import Foundation
import Testing
import os

@testable import HostCore

/// Serves a made-up picture through the real server and WebRTC, so a browser can be checked without
/// capturing the screen. It runs only when asked:
///
///     THUMBDESK_DEMO=/tmp/link.txt swift test --package-path HostCore --filter BrowserDemo
///
/// The link is written to that file. The picture moves for 8 seconds of every 16, then stays still.
/// With THUMBDESK_DEMO_TEXT=1 it is a page of small text that stays still for 4 seconds and then
/// scrolls for 8, over and over, to judge sharpness.
@MainActor
struct BrowserDemo {
    nonisolated static let linkFile = ProcessInfo.processInfo.environment["THUMBDESK_DEMO"]

    nonisolated static let showsZoom =
        ProcessInfo.processInfo.environment["THUMBDESK_DEMO_TEXT"]?.hasPrefix("zoom") == true
    /// With "zoom-moving" the whole display scrolls.
    nonisolated static let zoomMoves =
        ProcessInfo.processInfo.environment["THUMBDESK_DEMO_TEXT"] == "zoom-moving"
    nonisolated static let textJumps =
        ProcessInfo.processInfo.environment["THUMBDESK_DEMO_TEXT"] == "jump"
    nonisolated static let showsText =
        ProcessInfo.processInfo.environment["THUMBDESK_DEMO_TEXT"] != nil

    @Test(.enabled(if: linkFile != nil), .timeLimit(.minutes(5)))
    func serve() async throws {
        let environment = ProcessInfo.processInfo.environment
        let size = PixelSize(width: 1920, height: 1248)
        let displays = FakeDisplays()
        if environment["THUMBDESK_DEMO_DISPLAYS"] == nil { displays.connected = [1] }
        var sendEvent: ((CaptureMachine.Event) -> Void)?
        let system = CaptureSystem(
            permission: { PermissionSignals(preflight: true, seesOtherWindowTitles: true) },
            requestAccess: {},
            display: {
                let size = displays.choice.current == 1 ? size : PixelSize(width: 1920, height: 1080)
                return DisplaySnapshot(id: displays.choice.current, points: size, pixels: size)
            },
            displayIsAsleep: { false },
            makeSession: { display, onFrame, onEvent in
                print("DEMO captures display \(display)")
                let size = display == 1 ? size : PixelSize(width: 1920, height: 1080)
                let onDisplay: @Sendable (CapturedFrame) -> Void = {
                    onFrame(
                        CapturedFrame(
                            pixelBuffer: $0.pixelBuffer, timestamp: $0.timestamp, region: $0.region,
                            displayShape: $0.displayShape, display: display))
                }
                return Painter(size: size, onFrame: onDisplay) { onEvent(.started(size)) }
            },
            schedule: { delay, action in
                Task {
                    try? await Task.sleep(for: delay)
                    if !Task.isCancelled { action() }
                }
            },
            observe: { report in
                sendEvent = report
                return nil
            })
        if let start = environment["START_MBPS"].flatMap(Double.init) {
            PeerSession.forcedStart = start
        }
        let capturer = ScreenCapturer(system: system, displays: displays.choice)
        let started = ContinuousClock.now
        var pretendCursor = CGPoint(x: 700, y: 400)
        let host = PhoneHost(
            capturer: capturer, store: FakeStore().store,
            // Only prints what would happen, so the demo never moves the real mouse.
            mouse: MouseController(
                system: MouseController.System(
                    post: { event in
                        print("INPUT \(event)", ContinuousClock.now - started)
                        fflush(stdout)
                        switch event {
                        case .move(let place, _), .drag(let place, _): pretendCursor = place
                        default: break
                        }
                    },
                    display: { displays.choice.bounds }, cursor: { pretendCursor },
                    schedule: system.schedule)),
            // The demo's text is not private, so it is printed.
            keyboard: KeyboardController(
                system: KeyboardController.System(
                    post: { event in
                        print("KEY \(event)")
                        fflush(stdout)
                    },
                    find: KeyLayout.stroke,
                    pause: { try? await Task.sleep(for: .milliseconds(8)) })),
            findField: {
                environment["THUMBDESK_DEMO_FIELD"] == "0"
                    ? nil
                    : TextField(
                        number: 1, frame: CGRect(x: 900, y: 600, width: 400, height: 60),
                        caret: CGRect(x: 960, y: 610, width: 1, height: 17))
            },
            desktop: {
                // The real list of apps, but nothing is switched or run.
                var desktop = Desktop.real(isDryRun: true)
                desktop.activate = { _ in print("SWITCH") }
                desktop.run = { print("MAC \($0)") }
                desktop.setVolume = { print("VOLUME \($0)") }
                return desktop
            }(),
            controlPermission: ControlPermission(check: {
                environment["THUMBDESK_DEMO_CONTROL"] != "0"
            }),
            keepAwake: KeepAwake(system: .pretend, defaults: UserDefaults(suiteName: "demo")!),
            networks: .pretend(interfaces: LocalAddress.interfaces()),
            isLocked: { FileManager.default.fileExists(atPath: Self.linkFile! + ".locked") })
        let screen = PretendScreen()
        host.testScreen = screen
        let web = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../Web")
        await host.start(webDirectory: web.standardizedFileURL)
        host.allowNetwork(true)
        host.startPairing()
        guard case .showing(let code, _) = host.pairing.stage else { return }
        // The script types the code, like a person would.
        try "\(try #require(host.address))/ \(code)".write(
            toFile: Self.linkFile!, atomically: true, encoding: .utf8)

        let end = ContinuousClock.now + .seconds(Int(environment["THUMBDESK_DEMO_SECONDS"] ?? "") ?? 60)
        var last = ""
        while ContinuousClock.now < end {
            let status = "phone: \(host.isPhoneConnected), capture: \(capturer.state)"
            if status != last { print("DEMO \(status)") }
            last = status
            if FileManager.default.fileExists(atPath: Self.linkFile! + ".stop") {
                try? FileManager.default.removeItem(atPath: Self.linkFile! + ".stop")
                host.disconnect()
            }
            if displays.connected.count > 1, FileManager.default.fileExists(atPath: Self.linkFile! + ".unplug") {
                displays.connected = [1]
                sendEvent?(.displaysChanged)
            }
            if FileManager.default.fileExists(atPath: Self.linkFile! + ".remove"), let phone = host.phones.phones.first {
                print("DEMO removes \(phone.name)")
                host.remove(phone)
            }
            try await Task.sleep(for: .milliseconds(100))
        }
    }
}

/// What the speed test asked for, read by the painter.
private let marker = OSAllocatedUnfairLock<Bool?>(initialState: nil)

@MainActor
private final class PretendScreen: SpeedTestScreen {
    func flash(isOdd: Bool, display: CGDirectDisplayID) -> MarkerPosition? {
        marker.withLock { $0 = isOdd }
        return MarkerPosition(x: 0.04, y: 0.5)
    }
    func showTestPage(display: CGDirectDisplayID) {}
    func hideAll() { marker.withLock { $0 = nil } }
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
            var next = ContinuousClock.now
            while !Task.isCancelled {
                next += .microseconds(16_667)
                if BrowserDemo.showsZoom {
                    let moves = BrowserDemo.zoomMoves
                    // Like ScreenCaptureKit, it keeps to the frame rate it was given.
                    let step = max(1, 60 / wanted.withLock { $0.quality.fps })
                    if moves && number % step == 0 || number % 60 == 0 || wanted.withLock({ $0.changed }) {
                        onFrame(paintDisplay(movedBy: moves ? number * 6 % 1880 : 0))
                    }
                    number += 1
                    try? await Task.sleep(until: next, tolerance: .zero)
                    continue
                }
                if BrowserDemo.showsText {
                    if number % 720 >= 240 || number % 60 == 0 || marker.withLock({ $0 }) != nil { onFrame(paintText(number, size)) }
                } else if number / 480 % 2 == 0 {
                    onFrame(paint(number, size))
                }
                number += 1
                try? await Task.sleep(until: next, tolerance: .zero)
            }
        }
    }

    func stop() { task?.cancel() }
    func exclude(_ windows: [CGWindowID]) {}
    func use(_ quality: CaptureQuality) {
        wanted.withLock { $0 = (quality, true) }
    }
}

/// With THUMBDESK_DEMO_TEXT=zoom: a still display of 2940 x 1912 pixels that follows the phone's zoom.
private let wanted = OSAllocatedUnfairLock(initialState: (quality: CaptureQuality(), changed: true))
private let regions = RegionTable()

private let display: Data = {
    let width = 2940, height = 1912 * 2
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    context.setFillColor(gray: 0.95, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let attributes = [
        kCTFontAttributeName: CTFontCreateWithName("Helvetica" as CFString, 26, nil),
        kCTForegroundColorAttributeName: CGColor(gray: 0.1, alpha: 1),
    ] as CFDictionary
    for row in 0..<95 {
        for column in 0..<10 {
            let string = CFAttributedStringCreate(nil, "r\(row) c\(column) normal-size text" as CFString, attributes)!
            context.textPosition = CGPoint(x: 10 + column * 294, y: height - 40 * (row + 1))
            CTLineDraw(CTLineCreateWithAttributedString(string), context)
        }
    }
    return Data(bytes: context.data!, count: width * height)
}()

private func paintDisplay(movedBy rows: Int) -> CapturedFrame {
    let quality = wanted.withLock { value in
        value.changed = false
        return value.quality
    }
    var plan = CapturePlan(points: CGSize(width: 1470, height: 956), scale: 2, quality: quality)!
    plan.size = regions.claim(plan.size, for: plan.region)
    let frame = makePicture(plan.size) { base, row in
        display.withUnsafeBytes { bytes in
            let start = (Int(plan.source.minY * 2) + rows) * 2940 + Int(plan.source.minX * 2)
            var from = vImage_Buffer(
                data: UnsafeMutableRawPointer(mutating: bytes.baseAddress! + start),
                height: vImagePixelCount(plan.source.height * 2), width: vImagePixelCount(plan.source.width * 2),
                rowBytes: 2940)
            var to = vImage_Buffer(
                data: base, height: vImagePixelCount(plan.size.height),
                width: vImagePixelCount(plan.size.width), rowBytes: row)
            vImageScale_Planar8(&from, &to, nil, vImage_Flags(kvImageNoFlags))
        }
    }
    return CapturedFrame(
        pixelBuffer: frame.pixelBuffer, timestamp: frame.timestamp, region: plan.region,
        displayShape: 1470.0 / 956)
}

/// Light text on dark gray, like a terminal, three screens long.
private let textPage: (data: Data, row: Int, height: Int) = {
    let width = 1920, height = 1248 * 3
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    context.setFillColor(gray: 0.16, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let attributes = [
        kCTFontAttributeName: CTFontCreateWithName("Menlo" as CFString, 15, nil),
        kCTForegroundColorAttributeName: CGColor(gray: 0.85, alpha: 1),
    ] as CFDictionary
    for line in 0..<(height / 20) {
        let text = "\(line) The quick brown fox jumps over the lazy dog. \(line * 7919) "
            + "func start(for user: CaptureUser) { users.insert(user) } // 0O1lI|{}[]() \(line * 104_729) "
        let string = CFAttributedStringCreate(nil, (text + text) as CFString, attributes)!
        context.textPosition = CGPoint(x: 12, y: height - 20 * (line + 1))
        CTLineDraw(CTLineCreateWithAttributedString(string), context)
    }
    return (Data(bytes: context.data!, count: width * height), width, height)
}()

private func paintText(_ number: Int, _ size: PixelSize) -> CapturedFrame {
    let moved = number / 720 * 480 + max(0, number % 720 - 240)
    // With THUMBDESK_DEMO_TEXT=jump the whole page changes 10 times a second, like switching windows.
    let step = BrowserDemo.textJumps ? moved / 6 * 7919 : moved * 12
    let top = step % (textPage.height - size.height)
    return makePicture(size) { base, row in
        textPage.data.withUnsafeBytes { page in
            for y in 0..<size.height {
                memcpy(base + y * row, page.baseAddress! + (top + y) * textPage.row, size.width)
            }
        }
    }
}

/// Gray, with a bright bar that moves.
private func paint(_ number: Int, _ size: PixelSize) -> CapturedFrame {
    makePicture(size) { base, row in
        memset(base, 90, row * size.height)
        let x = number * 8 % (size.width - 200)
        for y in 0..<size.height { memset(base + y * row + x, 230, 200) }
    }
}

private func paintMarker(on buffer: CVPixelBuffer, _ size: PixelSize) {
    guard let isOdd = marker.withLock({ $0 }) else { return }
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    let (y, cb, cr): (UInt8, UInt8, UInt8) = isOdd ? (78, 214, 230) : (173, 42, 26)
    let left = size.width * 4 / 100 - 46, top = size.height / 2 - 46
    for plane in 0...1 {
        let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane)!.assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
        for line in 0..<(92 >> plane) {
            let start = base + ((top >> plane) + line) * row + left / 2 * 2
            for x in 0..<92 { start[x] = plane == 0 ? y : x % 2 == 0 ? cb : cr }
        }
    }
}

/// Makes a picture without color. The closure fills in the brightness.
private func makePicture(
    _ size: PixelSize, _ draw: (_ base: UnsafeMutableRawPointer, _ row: Int) -> Void
) -> CapturedFrame {
    var made: CVPixelBuffer?
    let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
    CVPixelBufferCreate(
        nil, size.width, size.height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attributes, &made)
    let buffer = made!
    CVPixelBufferLockBaseAddress(buffer, [])
    memset(
        CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!, 128,
        CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) * CVPixelBufferGetHeightOfPlane(buffer, 1))
    defer { paintMarker(on: buffer, size) }
    draw(
        CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!, CVPixelBufferGetBytesPerRowOfPlane(buffer, 0))
    CVPixelBufferUnlockBaseAddress(buffer, [])
    return CapturedFrame(pixelBuffer: buffer, timestamp: CMClockGetTime(CMClockGetHostTimeClock()))
}
