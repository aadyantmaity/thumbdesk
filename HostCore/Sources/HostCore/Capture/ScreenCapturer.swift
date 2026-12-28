import CoreGraphics
import Observation

/// Who needs the picture. Capture runs while there is at least one.
public enum CaptureUser: Sendable { case preview, phone }

/// Captures one display. The interface reads `state` and never touches ScreenCaptureKit.
///
/// `CaptureMachine` makes the decisions. This class passes it events and carries out its effects.
@MainActor
@Observable
public final class ScreenCapturer {
    public private(set) var state: CaptureState = .stopped
    /// New pictures in the last second. It is 0 when the screen is not changing.
    public private(set) var framesPerSecond: Double = 0
    /// Size of the captured picture, once running.
    public private(set) var captureSize: PixelSize?
    public let frames = LatestFrame()
    public let displays: DisplayChoice
    /// Windows left out of the picture, such as a preview that would otherwise show itself.
    /// Set it once a window exists. A running stream is updated without a restart.
    @ObservationIgnored public var excludedWindowIDs: [CGWindowID] = [] {
        didSet {
            if excludedWindowIDs != oldValue { session?.stream.exclude(excludedWindowIDs) }
        }
    }

    public var quality = CaptureQuality() {
        didSet { if quality != oldValue { session?.stream.use(quality) } }
    }

    /// Called when someone stops capture from the macOS menu bar control.
    @ObservationIgnored var onStoppedByUser: (() -> Void)?
    @ObservationIgnored private var users: Set<CaptureUser> = []
    @ObservationIgnored private var machine = CaptureMachine()
    @ObservationIgnored private let system: CaptureSystem
    @ObservationIgnored private let meter = FrameMeter()
    @ObservationIgnored private var session: (id: Int, stream: any CaptureSession)?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var meterReader: Task<Void, Never>?
    @ObservationIgnored private var observer: AnyObject?

    public convenience init() {
        let displays = DisplayChoice.live()
        self.init(system: .live(displays), displays: displays)
    }

    init(system: CaptureSystem, displays: DisplayChoice) {
        self.system = system
        self.displays = displays
        observer = system.observe { [weak self] event in self?.send(event) }
    }

    /// Starts capture, or moves to `needsPermission` without showing a system prompt.
    public func start(for user: CaptureUser = .preview) {
        users.insert(user)
        send(.startRequested)
    }

    /// Stops capture when nobody else needs it.
    public func stop(for user: CaptureUser = .preview) {
        users.remove(user)
        if users.isEmpty { send(.stopRequested) }
    }

    /// Captures another display from now on. Returns false if it is not connected.
    func show(display id: CGDirectDisplayID) -> Bool {
        let old = displays.current
        guard displays.choose(id) else { return false }
        // A zoomed part of the old display means nothing on the new one.
        if id != old { quality.region = .full }
        send(.displaysChanged)
        return true
    }

    /// Shows the macOS prompt the first time. Later calls have no visible effect.
    public func requestPermission() {
        system.requestAccess()
        send(.permissionRequested)
    }

    /// Checks permission again. Call when the app becomes active.
    public func refreshPermission() { send(.permissionRefreshed) }

    private func send(_ event: CaptureMachine.Event) {
        let context = CaptureMachine.Context(
            now: .now, permission: system.permission, display: system.display,
            displayIsAsleep: system.displayIsAsleep)
        for effect in machine.handle(event, in: context) { perform(effect) }

        if state != machine.state { state = machine.state }
        if captureSize != machine.captureSize { captureSize = machine.captureSize }
        updateMeterReader()
        if case .streamFailed(_, .stoppedByUser) = event, state == .stopped { onStoppedByUser?() }
    }

    private func perform(_ effect: CaptureMachine.Effect) {
        switch effect {
        case .startStream(let id, let display):
            let stream = system.makeSession(
                display,
                { [frames, meter] frame in
                    if frames.publish(frame, from: id) { meter.record() }
                },
                { [weak self] event in
                    switch event {
                    case .started(let size): self?.send(.streamStarted(id: id, size: size))
                    case .resized(let size): self?.send(.streamResized(id: id, size: size))
                    case .failed(let failure): self?.send(.streamFailed(id: id, failure))
                    }
                })
            session = (id, stream)
            frames.accept(source: id)
            stream.exclude(excludedWindowIDs)
            stream.use(quality)
            stream.start()
        case .stopStream(let id):
            guard let session, session.id == id else { return }
            frames.accept(source: nil)
            session.stream.stop()
            self.session = nil
        case .setTimer(let id, let delay):
            timer?.cancel()
            timer = system.schedule(delay) { [weak self] in self?.send(.timerFired(id: id)) }
        case .cancelTimer:
            timer?.cancel()
            timer = nil
        case .forgetPicture:
            frames.clear()
        }
    }

    /// Nothing arrives when the screen is still, so the rate has to be read on a timer to reach 0.
    private func updateMeterReader() {
        guard state == .running else {
            meterReader?.cancel()
            meterReader = nil
            meter.reset()
            if framesPerSecond != 0 { framesPerSecond = 0 }
            return
        }
        guard meterReader == nil else { return }
        meterReader = Task { [weak self] in
            while !Task.isCancelled {
                self?.readMeter()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private func readMeter() {
        let rate = meter.framesPerSecond()
        if framesPerSecond != rate { framesPerSecond = rate }
    }
}
