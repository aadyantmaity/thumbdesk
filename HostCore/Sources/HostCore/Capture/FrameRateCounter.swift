import os

/// Counts new pictures over the last second.
struct FrameRateCounter {
    private var arrivals: [ContinuousClock.Instant] = []

    mutating func record(at now: ContinuousClock.Instant) {
        dropOld(at: now)
        arrivals.append(now)
    }

    mutating func framesPerSecond(at now: ContinuousClock.Instant) -> Double {
        dropOld(at: now)
        return Double(arrivals.count)
    }

    private mutating func dropOld(at now: ContinuousClock.Instant) {
        arrivals.removeAll { $0.duration(to: now) >= .seconds(1) }
    }
}

/// A counter written on the capture queue and read on the main actor.
final class FrameMeter: Sendable {
    private let counter = OSAllocatedUnfairLock(initialState: FrameRateCounter())

    func record() {
        counter.withLock { $0.record(at: .now) }
    }

    func framesPerSecond() -> Double {
        counter.withLock { $0.framesPerSecond(at: .now) }
    }

    func reset() {
        counter.withLock { $0 = FrameRateCounter() }
    }
}
