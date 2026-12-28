import Foundation
import Testing

@testable import HostCore

struct PictureChoiceTests {
    private func run(_ choice: inout PictureChoice, _ target: Double, seconds: Int, coarseness: Double = 48, moving: Bool = true) {
        for _ in 0..<seconds {
            _ = choice.update(PictureSample(target: target, coarseness: coarseness, offered: moving ? 30 : 1, sent: moving ? 30 : 1))
        }
    }
    private func settings(_ choice: PictureChoice) -> [Int] { [choice.settings.size, choice.settings.fps] }

    @Test func autoSendsFewerPicturesBeforeSmallerOnes() {
        for (target, expected) in [(12.0, [1920, 60]), (2, [1920, 30]), (0.8, [1280, 30]), (0.3, [960, 30])] {
            var choice = PictureChoice()
            run(&choice, target, seconds: 3)
            #expect(settings(choice) == expected, "\(target) Mbps")
        }
    }

    @Test func sharpKeepsTheSizeAndSmoothKeepsTheMovement() {
        for target in [4.0, 2, 1, 0.4, 0.1] {
            var sharp = PictureChoice(mode: .sharp), smooth = PictureChoice(mode: .smooth)
            run(&sharp, target, seconds: 10)
            run(&smooth, target, seconds: 10)
            #expect(sharp.settings.size == 1920 && smooth.settings.fps >= 30)
        }
    }

    @Test func aStillOrGoodPictureIsLeftAlone() {
        var choice = PictureChoice()
        run(&choice, 0.5, seconds: 60, moving: false)
        run(&choice, 1, seconds: 60, coarseness: 25)
        #expect(settings(choice) == [1920, 60])
        let hasChanged = choice.update(PictureSample(target: 0.1, coarseness: 51, offered: 30, sent: 30))
        #expect(!hasChanged, "one bad second is nothing")
    }

    @Test func itComesBackButDoesNotFlicker() {
        var choice = PictureChoice()
        run(&choice, 0.3, seconds: 3)
        run(&choice, 12, seconds: 40, coarseness: 25)
        #expect(settings(choice) == [1920, 60])

        // A connection that looks good only until it is used.
        var changes = 0
        choice = PictureChoice()
        for _ in 0..<120 {
            let target = choice.settings.fps == 60 ? 3.0 : 5.0
            if choice.update(PictureSample(target: target, coarseness: 48, offered: 60, sent: 60)) { changes += 1 }
        }
        #expect(changes <= 11, "\(changes) changes in two minutes")
    }

    @Test func theStartIsGentleAndRemembers() {
        var rate = StartRate()
        let now = Date.now
        #expect(rate.mbps(now: now) == 2.5)
        rate.remember(12, now: now)
        #expect(rate.mbps(now: now + 60) == 2.5, "the phone may be on mobile data by now")
        rate.remember(1, now: now)
        #expect(rate.mbps(now: now + 60) == 0.8)
        rate.remember(0.1, now: now)
        #expect(rate.mbps(now: now + 60) == 0.6)
        #expect(rate.mbps(now: now + 601) == 2.5)
    }
}
