/// The shared display as last seen. Any difference means the stream must be rebuilt.
struct DisplaySnapshot: Equatable, Sendable {
    var id: UInt32
    var points: PixelSize
    var pixels: PixelSize
}

enum StreamFailure: Error, Equatable, Sendable {
    /// Stopped from the macOS menu bar control.
    case stoppedByUser
    /// Screen Recording is not allowed.
    case refused
    case other
}

/// Decides what capture does next. It knows nothing about ScreenCaptureKit: events go in, and
/// the caller carries out the returned effects.
struct CaptureMachine {
    enum SleepSource { case system, display }

    enum Event {
        case startRequested
        case stopRequested
        /// The user asked for permission, so an earlier refusal may be out of date.
        case permissionRequested
        case permissionRefreshed
        case streamStarted(id: Int, size: PixelSize)
        case streamResized(id: Int, size: PixelSize)
        case streamFailed(id: Int, StreamFailure)
        case timerFired(id: Int)
        case slept(SleepSource)
        case woke(SleepSource)
        case displaysChanged
    }

    enum Effect: Equatable {
        case startStream(id: Int, display: UInt32)
        /// Also sent for a stream that is still starting or has already failed.
        case stopStream(id: Int)
        /// Replaces any earlier timer.
        case setTimer(id: Int, after: Duration)
        case cancelTimer
        case forgetPicture
    }

    /// Facts about the Mac, read only when a decision needs them.
    struct Context {
        var now: ContinuousClock.Instant
        var permission: () -> PermissionSignals
        var display: () -> DisplaySnapshot?
        var displayIsAsleep: () -> Bool
    }

    static let retryDelays: [Duration] = [
        .milliseconds(500), .seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(15),
        .seconds(30),
    ]
    /// A stream that ran this long was healthy, so its failure starts the delays from the beginning.
    static let healthyAfter: Duration = .seconds(10)
    /// ScreenCaptureKit reports starts through a callback. If none comes, treat it as a failure.
    static let startTimeout: Duration = .seconds(30)

    private enum Phase {
        case stopped
        case blocked(needsRestart: Bool)
        /// Asleep, or there is no display.
        case paused
        case starting(stream: Int)
        case running(stream: Int, since: ContinuousClock.Instant)
        case waiting
    }

    private(set) var captureSize: PixelSize?
    private var phase = Phase.stopped
    /// Whether `start()` was called and is still wanted, even if permission is missing.
    private var isWanted = false
    private var asleep: Set<SleepSource> = []
    private var display: DisplaySnapshot?
    private var attempt = 0
    /// What macOS said about permission when ScreenCaptureKit last refused a stream. It is believed
    /// over a positive answer until there is a new sign of access or the user acts, so a refusal
    /// is not retried, and possibly prompted for, again and again.
    private var refusal: PermissionSignals?
    private var timer: Int?
    private var lastID = 0
    private var effects: [Effect] = []

    var state: CaptureState {
        switch phase {
        case .stopped: .stopped
        case .blocked(let needsRestart): needsRestart ? .needsRestart : .needsPermission
        case .paused: .paused
        case .starting: .starting
        case .running: .running
        case .waiting: .retrying(attempt: attempt)
        }
    }

    mutating func handle(_ event: Event, in context: Context) -> [Effect] {
        effects = []
        switch event {
        case .startRequested:
            startRequested(context)
        case .stopRequested:
            stop()
        case .permissionRequested:
            refusal = nil
            refreshPermission(context)
        case .permissionRefreshed:
            refreshPermission(context)
        case .streamStarted(let id, let size):
            guard case .starting(id) = phase else { break }
            cancelTimer()
            refusal = nil
            captureSize = size
            phase = .running(stream: id, since: context.now)
        case .streamResized(let id, let size):
            guard case .running(id, _) = phase else { break }
            captureSize = size
        case .streamFailed(let id, let failure):
            guard id == currentStream else { break }
            streamFailed(failure, context)
        case .timerFired(let id):
            guard id == timer else { break }
            timer = nil
            if case .starting = phase {
                retryLater()
            } else {
                begin(context)
            }
        case .slept(let source):
            asleep.insert(source)
            switch phase {
            case .starting, .running, .waiting: pause()
            case .stopped, .blocked, .paused: break
            }
        case .woke(let source):
            woke(source, context)
        case .displaysChanged:
            displaysChanged(context)
        }
        return effects
    }

    // MARK: Events

    private mutating func startRequested(_ context: Context) {
        switch phase {
        case .starting, .running: return
        case .stopped, .blocked, .paused, .waiting: break
        }
        isWanted = true
        // The app may have launched, or missed a wake, while the display was asleep.
        asleep = context.displayIsAsleep() ? [.display] : []
        refusal = nil
        if case .waiting = phase {} else { attempt = 0 }
        begin(context)
    }

    private mutating func stop() {
        isWanted = false
        // Still blocked, so do not look as if access works.
        if case .blocked = phase { return }
        leaveStream()
        cancelTimer()
        attempt = 0
        forgetPicture()
        phase = .stopped
    }

    private mutating func refreshPermission(_ context: Context) {
        switch phase {
        case .paused:
            break  // Permission is checked before every start.
        case .waiting:
            begin(context)  // The user is back, so do not make them wait for the timer.
        case .blocked where isWanted:
            begin(context)
        case .stopped, .blocked, .starting, .running:
            let permission = currentPermission(context)
            if permission != .allowed {
                block(permission)
            } else if case .blocked = phase {
                phase = .stopped  // Allowed now, but nobody asked for capture.
            }
        }
    }

    private mutating func streamFailed(_ failure: StreamFailure, _ context: Context) {
        switch failure {
        case .stoppedByUser:
            stop()
        case .refused:
            let signals = context.permission()
            refusal = signals
            block(signals.permission(refused: true))
        case .other:
            if case .running(_, let since) = phase,
                since.duration(to: context.now) >= Self.healthyAfter
            {
                attempt = 0
            }
            retryLater()
        }
    }

    private mutating func woke(_ source: SleepSource, _ context: Context) {
        switch source {
        case .display:
            asleep = []  // An awake display means the Mac is awake too.
        case .system:
            // The Mac can wake with its display off. A display wake then follows.
            asleep = context.displayIsAsleep() ? [.display] : []
        }
        guard case .paused = phase, asleep.isEmpty else { return }
        attempt = 0
        begin(context)
    }

    private mutating func displaysChanged(_ context: Context) {
        switch phase {
        case .stopped, .blocked:
            break
        case .paused:
            if asleep.isEmpty { begin(context) }
        case .starting, .running, .waiting:
            // macOS also sends this for changes that do not matter here, such as the Dock moving.
            if context.display() != display { begin(context) }
        }
    }

    // MARK: Steps

    /// Starts a new stream if everything needed is there. Otherwise moves to the state that says why not.
    private mutating func begin(_ context: Context) {
        let permission = currentPermission(context)
        guard permission == .allowed else { return block(permission) }
        guard asleep.isEmpty else { return pause() }
        guard let display = context.display() else { return pause() }

        leaveStream()
        self.display = display
        let id = newID()
        phase = .starting(stream: id)
        effects.append(.startStream(id: id, display: display.id))
        setTimer(after: Self.startTimeout)
    }

    private mutating func currentPermission(_ context: Context) -> ScreenPermission {
        let signals = context.permission()
        if let old = refusal, signals.showsNewAccess(since: old) { refusal = nil }
        return signals.permission(refused: refusal != nil)
    }

    private mutating func pause() {
        leaveStream()
        cancelTimer()
        phase = .paused
    }

    private mutating func block(_ permission: ScreenPermission) {
        leaveStream()
        cancelTimer()
        attempt = 0
        forgetPicture()
        phase = .blocked(needsRestart: permission == .restartNeeded)
    }

    private mutating func retryLater() {
        leaveStream()
        attempt += 1
        phase = .waiting
        setTimer(after: Self.retryDelays[min(attempt, Self.retryDelays.count) - 1])
    }

    private var currentStream: Int? {
        switch phase {
        case .starting(let id), .running(let id, _): id
        case .stopped, .blocked, .paused, .waiting: nil
        }
    }

    private mutating func leaveStream() {
        if let id = currentStream { effects.append(.stopStream(id: id)) }
    }

    private mutating func setTimer(after delay: Duration) {
        let id = newID()
        timer = id
        effects.append(.setTimer(id: id, after: delay))
    }

    private mutating func cancelTimer() {
        guard timer != nil else { return }
        timer = nil
        effects.append(.cancelTimer)
    }

    private mutating func forgetPicture() {
        captureSize = nil
        effects.append(.forgetPicture)
    }

    private mutating func newID() -> Int {
        lastID += 1
        return lastID
    }
}
