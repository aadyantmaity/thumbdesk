import AppKit

enum CaptureSessionEvent: Sendable {
    case started(PixelSize)
    case resized(PixelSize)
    case failed(StreamFailure)
}

@MainActor
protocol CaptureSession: AnyObject {
    func start()
    /// May be called at any time, including while the stream is starting.
    func stop()
    /// Leaves these windows out of the picture. May be called before or after `start()`.
    func exclude(_ windows: [CGWindowID])
    /// Changes the size, frame rate and region. May be called before or after `start()`.
    func use(_ quality: CaptureQuality)
}

/// Everything `ScreenCapturer` asks of macOS, so tests can run without the real screen.
@MainActor
struct CaptureSystem {
    typealias MakeSession = (
        _ display: CGDirectDisplayID,
        _ onFrame: @escaping @Sendable (CapturedFrame) -> Void,
        _ onEvent: @escaping @MainActor @Sendable (CaptureSessionEvent) -> Void
    ) -> any CaptureSession

    var permission: () -> PermissionSignals
    var requestAccess: () -> Void
    var display: () -> DisplaySnapshot?
    var displayIsAsleep: () -> Bool
    var makeSession: MakeSession
    /// Runs the action after the delay, unless the returned task is cancelled first.
    var schedule: (Duration, @escaping @MainActor @Sendable () -> Void) -> Task<Void, Never>
    /// Reports sleep, wake and display changes until the returned object is released.
    var observe: (@escaping @MainActor @Sendable (CaptureMachine.Event) -> Void) -> AnyObject?

    static func live() -> CaptureSystem {
        // One queue for all streams keeps frames in order across a restart.
        let queue = DispatchQueue(label: "app.thumbdesk.capture", qos: .userInteractive)
        return CaptureSystem(
            permission: PermissionSignals.current,
            requestAccess: { _ = CGRequestScreenCaptureAccess() },
            display: { DisplaySnapshot.main },
            displayIsAsleep: { CGDisplayIsAsleep(CGMainDisplayID()) != 0 },
            makeSession: { display, onFrame, onEvent in
                StreamSession(display: display, queue: queue, onFrame: onFrame, onEvent: onEvent)
            },
            schedule: { delay, action in
                Task {
                    try? await Task.sleep(for: delay)
                    if !Task.isCancelled { action() }
                }
            },
            observe: SystemObserver.init)
    }
}

extension DisplaySnapshot {
    static var main: DisplaySnapshot? {
        let id = CGMainDisplayID()
        guard id != kCGNullDirectDisplay, CGDisplayIsOnline(id) != 0,
            let mode = CGDisplayCopyDisplayMode(id)
        else { return nil }
        let bounds = CGDisplayBounds(id)
        return DisplaySnapshot(
            id: id,
            points: PixelSize(width: Int(bounds.width), height: Int(bounds.height)),
            pixels: PixelSize(width: mode.pixelWidth, height: mode.pixelHeight))
    }
}

/// Turns macOS notifications into events. Not main-actor isolated, so `deinit` can clean up.
private final class SystemObserver {
    private var tokens: [(NotificationCenter, any NSObjectProtocol)] = []

    init(_ send: @escaping @MainActor @Sendable (CaptureMachine.Event) -> Void) {
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.willSleepNotification) { send(.slept(.system)) }
        observe(workspace, NSWorkspace.didWakeNotification) { send(.woke(.system)) }
        observe(workspace, NSWorkspace.screensDidSleepNotification) { send(.slept(.display)) }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { send(.woke(.display)) }
        // Capture can fail while another user is logged in. Try again when this one is back.
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) {
            send(.permissionRefreshed)
        }
        observe(.default, NSApplication.didChangeScreenParametersNotification) {
            send(.displaysChanged)
        }
    }

    private func observe(
        _ center: NotificationCenter, _ name: Notification.Name,
        _ action: @escaping @MainActor @Sendable () -> Void
    ) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
            // The main queue is the main actor's queue.
            MainActor.assumeIsolated(action)
        }
        tokens.append((center, token))
    }

    deinit {
        for (center, token) in tokens { center.removeObserver(token) }
    }
}
