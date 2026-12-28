import Foundation

/// What the person prefers when the connection is weak.
enum PictureMode: String, Sendable {
    /// Fewer pictures first, then smaller ones.
    case auto
    /// Never smaller, so text stays readable.
    case sharp
    /// Smaller first, so movement stays smooth.
    case smooth
}

/// What the last second looked like.
struct PictureSample: Equatable {
    /// What WebRTC thinks the connection can carry for the picture, in Mbps.
    var target: Double
    /// How coarse the picture is, from 0 to 51. Text gets hard to read above about 42.
    var coarseness: Double
    /// Pictures a second.
    var offered, sent: Double
}

/// Chooses the size and number of pictures that a connection can carry.
///
/// WebRTC already lowers the bitrate, but keeps 60 large pictures a second, which turns text to mush.
struct PictureChoice {
    struct Step: Equatable {
        var size, fps: Int
        /// Below this many Mbps the next step looks better.
        var needs: Double
    }

    /// Measured at 2 and 1 Mbps: fewer than 30 pictures a second make each one so big that many are
    /// dropped or late, and the delay doubles. So only Sharp goes lower.
    static func steps(for mode: PictureMode) -> [Step] {
        switch mode {
        case .auto:
            [
                Step(size: 1920, fps: 60, needs: 3.5), Step(size: 1920, fps: 30, needs: 1.4),
                Step(size: 1280, fps: 30, needs: 0.6), Step(size: 960, fps: 30, needs: 0),
            ]
        case .sharp:
            [
                Step(size: 1920, fps: 60, needs: 6), Step(size: 1920, fps: 30, needs: 1.4),
                Step(size: 1920, fps: 15, needs: 0),
            ]
        case .smooth:
            [
                Step(size: 1920, fps: 60, needs: 3.5), Step(size: 1280, fps: 60, needs: 1.6),
                Step(size: 1280, fps: 30, needs: 0.6), Step(size: 960, fps: 30, needs: 0),
            ]
        }
    }

    static let secondsToGoDown = 2
    static let secondsToGoUp = 4
    static let longestWait = 32

    let mode: PictureMode
    private(set) var index = 0
    private var badSeconds = 0
    private var goodSeconds = 0
    private var secondsSinceUp = Int.max
    private var wait = secondsToGoUp

    init(mode: PictureMode = .auto) { self.mode = mode }

    var settings: StreamSettings {
        let step = Self.steps(for: mode)[index]
        return StreamSettings(size: step.size, fps: step.fps, mbps: StreamSettings.standard.mbps)
    }

    /// Call once a second. Returns true if the settings changed.
    mutating func update(_ sample: PictureSample) -> Bool {
        let steps = Self.steps(for: mode)
        if secondsSinceUp < Int.max { secondsSinceUp += 1 }

        // A still screen is always sharp in the end, so only movement can show a problem.
        let isMoving = sample.offered >= 4
        let isPoor = sample.coarseness > 42 || sample.sent < sample.offered * 0.7
        let isBad = isMoving && isPoor && sample.target < steps[index].needs
        badSeconds = isBad ? badSeconds + 1 : 0
        if badSeconds >= Self.secondsToGoDown, index < steps.count - 1 {
            let fitting = steps.firstIndex { $0.needs <= sample.target } ?? steps.count - 1
            // The last step up was a mistake, so wait longer before the next one.
            wait = secondsSinceUp <= 10 ? min(Self.longestWait, wait * 2) : Self.secondsToGoUp
            return go(to: max(index + 1, fitting))
        }

        let isGood = index > 0 && sample.target >= steps[index - 1].needs * 1.4
        goodSeconds = isGood ? goodSeconds + 1 : 0
        if goodSeconds >= wait {
            secondsSinceUp = 0
            return go(to: index - 1)
        }
        return false
    }

    private mutating func go(to new: Int) -> Bool {
        index = new
        badSeconds = 0
        goodSeconds = 0
        return true
    }
}

/// How fast to start sending. Too fast floods a weak connection, and it can take 20 seconds to recover.
/// A good connection reaches full speed within about a second anyway.
struct StartRate {
    static let unknown = 2.5
    static let slowest = 0.6
    static let memory: TimeInterval = 10 * 60
    private var last: (target: Double, time: Date)?

    mutating func remember(_ target: Double, now: Date = .now) {
        if target > 0 { last = (target, now) }
    }

    /// In Mbps. A connection that was weak a moment ago is probably still weak.
    func mbps(now: Date = .now) -> Double {
        guard let last, now.timeIntervalSince(last.time) < Self.memory else { return Self.unknown }
        return min(Self.unknown, max(Self.slowest, last.target * 0.8))
    }
}
