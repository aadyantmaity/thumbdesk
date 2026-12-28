import CoreGraphics
import Testing

@testable import HostCore

@MainActor
private final class FakeSession: CaptureSession {
    let onFrame: @Sendable (CapturedFrame) -> Void
    let onEvent: @MainActor @Sendable (CaptureSessionEvent) -> Void
    var isStarted = false
    var isStopped = false
    var excluded: [[CGWindowID]] = []

    init(
        onFrame: @escaping @Sendable (CapturedFrame) -> Void,
        onEvent: @escaping @MainActor @Sendable (CaptureSessionEvent) -> Void
    ) {
        self.onFrame = onFrame
        self.onEvent = onEvent
    }

    func start() { isStarted = true }
    func stop() { isStopped = true }
    func exclude(_ windows: [CGWindowID]) { excluded.append(windows) }
    func use(_ quality: CaptureQuality) {}
}

@MainActor
private final class FakeMac {
    var permission = PermissionSignals(preflight: true, seesOtherWindowTitles: true)
    var requests = 0
    let displays = FakeDisplays()
    var captured: [CGDirectDisplayID] = []
    var sessions: [FakeSession] = []
    var fireTimer: (@MainActor @Sendable () -> Void)?
    var send: (@MainActor @Sendable (CaptureMachine.Event) -> Void)?

    var system: CaptureSystem {
        CaptureSystem(
            permission: { self.permission },
            requestAccess: { self.requests += 1 },
            display: {
                let size = PixelSize(width: 1920, height: 1080)
                return DisplaySnapshot(id: self.displays.choice.current, points: size, pixels: size)
            },
            displayIsAsleep: { false },
            makeSession: { display, onFrame, onEvent in
                self.captured.append(display)
                let session = FakeSession(onFrame: onFrame, onEvent: onEvent)
                self.sessions.append(session)
                return session
            },
            schedule: { _, action in
                self.fireTimer = action
                return Task {}
            },
            observe: { send in
                self.send = send
                return nil
            })
    }
}

@MainActor
struct ScreenCapturerTests {
    private let mac = FakeMac()
    private let size = PixelSize(width: 1920, height: 1080)

    @Test func anotherDisplayReplacesThePictureAndUnpluggingItGoesBack() {
        let capturer = ScreenCapturer(system: mac.system, displays: mac.displays.choice)
        capturer.start(for: .phone)
        mac.sessions[0].onEvent(.started(size))
        capturer.quality.region = CaptureRegion(x: 0, y: 0, width: 0.5, height: 0.5)
        #expect(!capturer.show(display: 9) && mac.captured == [1], "no such display")
        #expect(capturer.show(display: 2) && mac.captured == [1, 2])
        #expect(mac.sessions[0].isStopped && capturer.quality.region == .full)
        mac.sessions[1].onEvent(.started(size))
        #expect(capturer.show(display: 2) && mac.captured == [1, 2], "already there")
        mac.displays.connected = [1, 3]
        mac.send?(.displaysChanged)
        #expect(mac.captured == [1, 2, 1] && mac.sessions[1].isStopped)
        #expect(capturer.state == .starting)
    }

    @Test func captureRunsWhileAnyoneNeedsIt() {
        let capturer = ScreenCapturer(system: mac.system, displays: mac.displays.choice)
        var stops = 0
        capturer.onStoppedByUser = { stops += 1 }
        capturer.start(for: .preview)
        capturer.start(for: .phone)
        mac.sessions[0].onEvent(.started(size))
        capturer.stop(for: .preview)
        #expect(capturer.state == .running)
        capturer.stop(for: .phone)
        #expect(capturer.state == .stopped)
        #expect(stops == 0)

        capturer.start(for: .phone)
        mac.sessions[1].onEvent(.started(size))
        mac.sessions[1].onEvent(.failed(.stoppedByUser))
        #expect(capturer.state == .stopped)
        #expect(stops == 1)
    }

    @Test func publishesFramesAndKeepsTheLastOne() {
        let capturer = ScreenCapturer(system: mac.system, displays: mac.displays.choice)
        capturer.start()
        #expect(mac.sessions.count == 1 && mac.sessions[0].isStarted)
        mac.sessions[0].onEvent(.started(size))
        mac.sessions[0].onFrame(makeFrame(5))
        #expect(capturer.state == .running)
        #expect(capturer.captureSize == size)

        mac.send?(.slept(.display))
        #expect(capturer.state == .paused)
        #expect(mac.sessions[0].isStopped)
        #expect(capturer.frames.current?.timestamp.value == 5)

        capturer.stop()
        #expect(capturer.frames.current == nil)
        #expect(capturer.captureSize == nil)
    }

    @Test func stopDuringStartIgnoresEverythingLate() {
        let capturer = ScreenCapturer(system: mac.system, displays: mac.displays.choice)
        capturer.start()
        capturer.stop()
        #expect(mac.sessions[0].isStopped)
        mac.sessions[0].onEvent(.started(size))
        mac.sessions[0].onFrame(makeFrame())
        #expect(capturer.state == .stopped)
        #expect(capturer.frames.current == nil)
    }

    @Test func retriesWithANewStream() {
        let capturer = ScreenCapturer(system: mac.system, displays: mac.displays.choice)
        capturer.start()
        mac.sessions[0].onEvent(.failed(.other))
        #expect(capturer.state == .retrying(attempt: 1))
        mac.fireTimer?()
        #expect(capturer.state == .starting)
        #expect(mac.sessions.count == 2)
        mac.sessions[0].onEvent(.failed(.stoppedByUser))
        mac.sessions[1].onEvent(.started(size))
        #expect(capturer.state == .running)
        capturer.stop()
    }

    @Test func excludedWindowsReachRunningAndNewStreams() {
        let capturer = ScreenCapturer(system: mac.system, displays: mac.displays.choice)
        capturer.excludedWindowIDs = [7]
        capturer.start()
        #expect(mac.sessions[0].excluded == [[7]])
        mac.sessions[0].onEvent(.started(size))
        capturer.excludedWindowIDs = [7]
        capturer.excludedWindowIDs = [8]
        #expect(mac.sessions[0].excluded == [[7], [8]])
        #expect(capturer.state == .running && mac.sessions.count == 1)
        mac.sessions[0].onEvent(.failed(.other))
        mac.fireTimer?()
        #expect(mac.sessions[1].excluded == [[8]])
        capturer.stop()
    }

    @Test func onlyRequestPermissionAsksMacOS() {
        mac.permission = PermissionSignals(preflight: false, seesOtherWindowTitles: false)
        let capturer = ScreenCapturer(system: mac.system, displays: mac.displays.choice)
        capturer.start()
        capturer.refreshPermission()
        #expect(capturer.state == .needsPermission)
        #expect(mac.requests == 0 && mac.sessions.isEmpty)
        capturer.requestPermission()
        #expect(mac.requests == 1)
        #expect(capturer.state == .needsPermission)
    }
}
