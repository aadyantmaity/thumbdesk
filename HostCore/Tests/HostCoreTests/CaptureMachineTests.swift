import Testing

@testable import HostCore

private let size = PixelSize(width: 1920, height: 1248)
private let allowed = PermissionSignals(preflight: true, seesOtherWindowTitles: true)
private let missing = PermissionSignals(preflight: false, seesOtherWindowTitles: false)

/// Runs the machine against a pretend Mac and remembers the last stream and timer.
private struct Rig {
    var machine = CaptureMachine()
    var now = ContinuousClock.now
    var permission = allowed
    var display: DisplaySnapshot? = DisplaySnapshot(
        id: 1, points: PixelSize(width: 1470, height: 956),
        pixels: PixelSize(width: 2940, height: 1912))
    var displayIsAsleep = false

    var stream = 0
    var timer = 0
    var delay: Duration?
    var openStreams: Set<Int> = []

    var state: CaptureState { machine.state }

    @discardableResult
    mutating func send(_ event: CaptureMachine.Event) -> [CaptureMachine.Effect] {
        let effects = machine.handle(
            event,
            in: .init(
                now: now, permission: { [permission] in permission },
                display: { [display] in display },
                displayIsAsleep: { [displayIsAsleep] in displayIsAsleep }))
        for effect in effects {
            switch effect {
            case .startStream(let id, _):
                stream = id
                openStreams.insert(id)
            case .stopStream(let id): openStreams.remove(id)
            case .setTimer(let id, let after): (timer, delay) = (id, after)
            case .cancelTimer: delay = nil
            case .forgetPicture: break
            }
        }
        return effects
    }

    mutating func run() {
        send(.startRequested)
        send(.streamStarted(id: stream, size: size))
    }

    static func running() -> Rig {
        var rig = Rig()
        rig.run()
        return rig
    }
}

struct CaptureMachineTests {
    @Test func startsAndRuns() {
        var rig = Rig()
        #expect(rig.state == .stopped)
        rig.send(.startRequested)
        #expect(rig.state == .starting)
        #expect(rig.machine.captureSize == nil)
        rig.send(.streamStarted(id: rig.stream, size: size))
        #expect(rig.state == .running)
        #expect(rig.machine.captureSize == size)
        #expect(rig.delay == nil)
        #expect(rig.send(.startRequested).isEmpty)
    }

    @Test func stopEndsTheStreamAndForgetsThePicture() {
        var rig = Rig.running()
        let effects = rig.send(.stopRequested)
        #expect(effects == [.stopStream(id: rig.stream), .forgetPicture])
        #expect(rig.state == .stopped)
        #expect(rig.machine.captureSize == nil)
    }

    // MARK: Late callbacks

    @Test func stopDuringStartIgnoresTheLateStart() {
        var rig = Rig()
        rig.send(.startRequested)
        rig.send(.stopRequested)
        #expect(rig.openStreams.isEmpty)
        #expect(rig.send(.streamStarted(id: rig.stream, size: size)).isEmpty)
        #expect(rig.state == .stopped)
        #expect(rig.machine.captureSize == nil)
    }

    @Test func oldStreamCannotChangeTheNewOne() {
        var rig = Rig()
        rig.send(.startRequested)
        let old = rig.stream
        rig.send(.stopRequested)
        rig.send(.startRequested)
        #expect(rig.stream != old)

        rig.send(.streamStarted(id: old, size: size))
        #expect(rig.state == .starting)
        for failure in [StreamFailure.stoppedByUser, .refused, .other] {
            #expect(rig.send(.streamFailed(id: old, failure)).isEmpty)
        }
        #expect(rig.state == .starting)
        #expect(rig.openStreams == [rig.stream])
    }

    @Test func aStreamFailsOnlyOnce() {
        var rig = Rig.running()
        rig.send(.streamFailed(id: rig.stream, .other))
        #expect(rig.send(.streamFailed(id: rig.stream, .other)).isEmpty)
        #expect(rig.state == .retrying(attempt: 1))
    }

    @Test func lateTimerIsIgnored() {
        var rig = Rig.running()
        rig.send(.streamFailed(id: rig.stream, .other))
        let timer = rig.timer
        rig.send(.stopRequested)
        #expect(rig.send(.timerFired(id: timer)).isEmpty)
        rig.run()
        #expect(rig.send(.timerFired(id: timer)).isEmpty)
        #expect(rig.state == .running)
    }

    // MARK: Errors

    @Test func retryDelaysGrowToALimit() {
        var rig = Rig()
        rig.send(.startRequested)
        var delays: [Duration] = []
        for attempt in 1...9 {
            rig.send(.streamFailed(id: rig.stream, .other))
            #expect(rig.state == .retrying(attempt: attempt))
            #expect(rig.openStreams.isEmpty)
            delays.append(rig.delay!)
            rig.send(.timerFired(id: rig.timer))
            #expect(rig.state == .starting)
        }
        #expect(
            delays == [
                .milliseconds(500), .seconds(1), .seconds(2), .seconds(4), .seconds(8),
                .seconds(15), .seconds(30), .seconds(30), .seconds(30),
            ])
    }

    @Test func quickFailuresKeepBackingOffButHealthyStreamsStartOver() {
        var rig = Rig.running()
        rig.send(.streamFailed(id: rig.stream, .other))
        rig.send(.timerFired(id: rig.timer))
        rig.send(.streamStarted(id: rig.stream, size: size))
        rig.now += .seconds(1)
        rig.send(.streamFailed(id: rig.stream, .other))
        #expect(rig.state == .retrying(attempt: 2))

        rig.send(.timerFired(id: rig.timer))
        rig.send(.streamStarted(id: rig.stream, size: size))
        rig.now += CaptureMachine.healthyAfter
        rig.send(.streamFailed(id: rig.stream, .other))
        #expect(rig.state == .retrying(attempt: 1))
    }

    @Test func aStartThatNeverAnswersIsRetried() {
        var rig = Rig()
        rig.send(.startRequested)
        #expect(rig.delay == CaptureMachine.startTimeout)
        rig.send(.timerFired(id: rig.timer))
        #expect(rig.state == .retrying(attempt: 1))
        #expect(rig.openStreams.isEmpty)
    }

    @Test func startDuringRetryTriesNow() {
        var rig = Rig.running()
        rig.send(.streamFailed(id: rig.stream, .other))
        rig.send(.startRequested)
        #expect(rig.state == .starting)
        rig.send(.streamFailed(id: rig.stream, .other))
        #expect(rig.state == .retrying(attempt: 2))
    }

    @Test func stoppingFromTheMenuBarIsRespected() {
        var rig = Rig.running()
        rig.send(.streamFailed(id: rig.stream, .stoppedByUser))
        #expect(rig.state == .stopped)
        #expect(rig.delay == nil)
        rig.send(.slept(.display))
        rig.send(.woke(.display))
        rig.send(.displaysChanged)
        rig.send(.permissionRefreshed)
        #expect(rig.state == .stopped)
        #expect(rig.openStreams.isEmpty)
    }

    // MARK: Sleep

    @Test func sleepDuringStartPausesAndWakeStartsAgain() {
        var rig = Rig()
        rig.send(.startRequested)
        let old = rig.stream
        rig.send(.slept(.system))
        #expect(rig.state == .paused)
        #expect(rig.openStreams.isEmpty)
        rig.send(.streamStarted(id: old, size: size))
        rig.send(.streamFailed(id: old, .other))
        #expect(rig.state == .paused)
        rig.send(.woke(.system))
        #expect(rig.state == .starting)
        #expect(rig.stream != old)
    }

    @Test func sleepKeepsThePicture() {
        var rig = Rig.running()
        #expect(!rig.send(.slept(.display)).contains(.forgetPicture))
        #expect(!rig.send(.woke(.display)).contains(.forgetPicture))
        #expect(rig.machine.captureSize == size)
    }

    @Test func waitsForTheDisplayAfterTheSystemWakes() {
        var rig = Rig.running()
        rig.send(.slept(.display))
        rig.send(.slept(.system))
        rig.displayIsAsleep = true
        rig.send(.woke(.system))
        rig.send(.displaysChanged)
        #expect(rig.state == .paused)
        rig.displayIsAsleep = false
        rig.send(.woke(.display))
        #expect(rig.state == .starting)
        #expect(rig.send(.woke(.system)).isEmpty)
    }

    @Test func missedDisplayWakeDoesNotLeaveItPaused() {
        var rig = Rig.running()
        rig.send(.slept(.display))
        rig.send(.slept(.system))
        rig.send(.woke(.system))
        #expect(rig.state == .starting)
    }

    @Test func sleepCancelsARetryAndWakeResetsTheCount() {
        var rig = Rig.running()
        rig.send(.streamFailed(id: rig.stream, .other))
        rig.send(.slept(.system))
        #expect(rig.delay == nil)
        rig.send(.woke(.system))
        rig.send(.streamFailed(id: rig.stream, .other))
        #expect(rig.state == .retrying(attempt: 1))
    }

    @Test func startingWhileTheDisplaySleepsWaits() {
        var rig = Rig()
        rig.displayIsAsleep = true
        rig.send(.startRequested)
        #expect(rig.state == .paused)
        rig.displayIsAsleep = false
        rig.send(.woke(.display))
        #expect(rig.state == .starting)
    }

    @Test func stopWhileAsleepStaysStoppedAfterWake() {
        var rig = Rig.running()
        rig.send(.slept(.system))
        rig.send(.stopRequested)
        rig.send(.woke(.system))
        #expect(rig.state == .stopped)
    }

    // MARK: Displays

    @Test func aDifferentMainDisplayRestartsTheStream() {
        var rig = Rig.running()
        let old = rig.stream
        rig.display?.id = 2
        let effects = rig.send(.displaysChanged)
        #expect(effects.prefix(2) == [.stopStream(id: old), .startStream(id: rig.stream, display: 2)])
        #expect(rig.state == .starting)
    }

    @Test func aNewResolutionRestartsTheStream() {
        var rig = Rig.running()
        let old = rig.stream
        rig.display?.pixels.width = 3000
        rig.send(.displaysChanged)
        #expect(rig.stream != old)
        #expect(rig.openStreams == [rig.stream])
    }

    @Test func unrelatedDisplayChangesAreIgnored() {
        var rig = Rig.running()
        #expect(rig.send(.displaysChanged).isEmpty)
        #expect(rig.state == .running)
    }

    @Test func waitsWhenNoDisplayIsLeft() {
        var rig = Rig.running()
        let display = rig.display
        rig.display = nil
        rig.send(.displaysChanged)
        #expect(rig.state == .paused)
        #expect(rig.openStreams.isEmpty)
        rig.display = display
        rig.send(.displaysChanged)
        #expect(rig.state == .starting)
    }

    @Test func aDisplayChangeEndsTheRetryWait() {
        var rig = Rig.running()
        rig.send(.streamFailed(id: rig.stream, .other))
        rig.send(.displaysChanged)
        #expect(rig.state == .retrying(attempt: 1))
        rig.display?.id = 2
        rig.send(.displaysChanged)
        #expect(rig.state == .starting)
    }

    // MARK: Permission

    @Test func missingPermissionStartsNothing() {
        var rig = Rig()
        rig.permission = missing
        rig.send(.startRequested)
        #expect(rig.state == .needsPermission)
        #expect(rig.stream == 0)
        rig.send(.permissionRefreshed)
        #expect(rig.state == .needsPermission)
    }

    @Test func missingPermissionShowsEvenWhileTheDisplaySleeps() {
        var rig = Rig()
        rig.permission = missing
        rig.displayIsAsleep = true
        rig.send(.startRequested)
        #expect(rig.state == .needsPermission)
    }

    @Test func startsOnceAllowedOrAsksForARestart() {
        var rig = Rig()
        rig.permission = missing
        rig.send(.startRequested)
        rig.permission.seesOtherWindowTitles = true
        rig.send(.permissionRefreshed)
        #expect(rig.state == .needsRestart)
        rig.permission.preflight = true
        rig.send(.permissionRefreshed)
        #expect(rig.state == .starting)
    }

    @Test func refreshDoesNotStartWhatNobodyAskedFor() {
        var rig = Rig()
        rig.send(.permissionRefreshed)
        rig.send(.permissionRequested)
        #expect(rig.state == .stopped)
    }

    @Test func refreshShowsMissingAccessWithoutStarting() {
        var rig = Rig()
        rig.permission = missing
        rig.send(.permissionRefreshed)
        #expect(rig.state == .needsPermission)
        rig.permission.seesOtherWindowTitles = true
        rig.send(.permissionRefreshed)
        #expect(rig.state == .needsRestart)
        rig.permission.preflight = true
        rig.send(.permissionRefreshed)
        #expect(rig.state == .stopped)
        #expect(rig.stream == 0)
    }

    @Test func stopWhileBlockedCancelsTheWishToStart() {
        var rig = Rig()
        rig.permission = missing
        rig.send(.startRequested)
        rig.send(.stopRequested)
        #expect(rig.state == .needsPermission)
        rig.permission = allowed
        rig.send(.permissionRefreshed)
        #expect(rig.state == .stopped)
        #expect(rig.stream == 0)
    }

    @Test func refreshAfterStopNoticesRemovedAccess() {
        var rig = Rig.running()
        rig.send(.stopRequested)
        rig.permission = missing
        rig.send(.permissionRefreshed)
        #expect(rig.state == .needsPermission)
        rig.permission = allowed
        rig.send(.permissionRefreshed)
        #expect(rig.state == .stopped)
        #expect(rig.openStreams.isEmpty)
    }

    @Test func refusalIsBelievedOverAnOldPreflightAnswer() {
        var rig = Rig.running()
        rig.permission.seesOtherWindowTitles = false  // Preflight still says yes.
        rig.send(.streamFailed(id: rig.stream, .refused))
        #expect(rig.state == .needsPermission)
        rig.send(.permissionRefreshed)
        #expect(rig.state == .needsPermission)
        // The user acting is a reason to try again.
        rig.send(.permissionRequested)
        #expect(rig.state == .starting)
    }

    @Test func permissionRemovedWhileRunningStops() {
        var rig = Rig.running()
        rig.permission = missing
        rig.send(.permissionRefreshed)
        #expect(rig.state == .needsPermission)
        #expect(rig.openStreams.isEmpty)
    }

    @Test func permissionIsCheckedBeforeEachRetry() {
        var rig = Rig.running()
        rig.send(.streamFailed(id: rig.stream, .other))
        rig.permission = missing
        rig.send(.timerFired(id: rig.timer))
        #expect(rig.state == .needsPermission)
        #expect(rig.openStreams.isEmpty)
    }

    @Test func aRefusalIsNotRetriedUntilSomethingChanges() {
        var rig = Rig.running()
        rig.send(.streamFailed(id: rig.stream, .refused))  // Both signals still say yes.
        #expect(rig.state == .needsPermission)
        for _ in 1...3 {
            #expect(!rig.send(.permissionRefreshed).contains { if case .startStream = $0 { true } else { false } })
            #expect(rig.state == .needsPermission)
        }
        rig.permission = missing
        rig.send(.permissionRefreshed)
        #expect(rig.state == .needsPermission)
        rig.send(.startRequested)
        #expect(rig.state == .needsPermission)
        rig.permission = allowed
        rig.send(.permissionRefreshed)
        #expect(rig.state == .starting)
    }

    @Test func aStreamThatRunsClearsAnOldRefusal() {
        var rig = Rig.running()
        rig.permission.seesOtherWindowTitles = false
        rig.send(.streamFailed(id: rig.stream, .refused))
        rig.permission = allowed  // A new sign of access.
        rig.send(.permissionRefreshed)
        rig.send(.streamStarted(id: rig.stream, size: size))
        #expect(rig.state == .running)
        rig.permission.seesOtherWindowTitles = false  // The other windows were closed.
        rig.send(.permissionRefreshed)
        #expect(rig.state == .running)
    }

    @Test func comingBackToTheAppRetriesNow() {
        var rig = Rig.running()
        rig.send(.streamFailed(id: rig.stream, .other))
        #expect(rig.state == .retrying(attempt: 1))
        rig.send(.permissionRefreshed)
        #expect(rig.state == .starting)
    }
}
