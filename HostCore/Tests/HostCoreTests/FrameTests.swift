import CoreMedia
import ScreenCaptureKit
import Testing
import os

@testable import HostCore

func makeFrame(_ number: Int64 = 0) -> CapturedFrame {
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(
        nil, 16, 16, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil, &buffer)
    return CapturedFrame(pixelBuffer: buffer!, timestamp: CMTime(value: number, timescale: 1))
}

struct LatestFrameTests {
    @Test func keepsOnlyTheNewestFrame() {
        let frames = LatestFrame()
        frames.accept(source: 1)
        frames.publish(makeFrame(1), from: 1)
        frames.publish(makeFrame(2), from: 1)
        #expect(frames.current?.timestamp.value == 2)
    }

    @Test func ignoresFramesFromAnOldStream() {
        let frames = LatestFrame()
        let handled = OSAllocatedUnfairLock(initialState: 0)
        _ = frames.addHandler { _ in handled.withLock { $0 += 1 } }
        frames.accept(source: 1)
        #expect(frames.publish(makeFrame(1), from: 1))
        frames.accept(source: 2)
        #expect(frames.current?.timestamp.value == 1)
        #expect(!frames.publish(makeFrame(2), from: 1))
        #expect(frames.current?.timestamp.value == 1)
        frames.accept(source: nil)
        #expect(!frames.publish(makeFrame(3), from: 2))
        #expect(handled.withLock { $0 } == 1)
    }

    @Test func handlerCanReadTheCurrentFrame() {
        let frames = LatestFrame()
        let seen = OSAllocatedUnfairLock<Int64?>(initialState: nil)
        _ = frames.addHandler { [unowned frames] _ in
            let value = frames.current?.timestamp.value
            seen.withLock { $0 = value }
        }
        frames.accept(source: 1)
        frames.publish(makeFrame(7), from: 1)
        #expect(seen.withLock { $0 } == 7)
    }

    @Test func clearForgetsThePicture() {
        let frames = LatestFrame()
        frames.accept(source: 1)
        frames.publish(makeFrame(), from: 1)
        frames.clear()
        #expect(frames.current == nil)
    }
}

struct FrameRateCounterTests {
    private let start = ContinuousClock.now

    @Test func countsTheLastSecond() {
        var counter = FrameRateCounter()
        #expect(counter.framesPerSecond(at: start) == 0)
        for frame in 0..<120 { counter.record(at: start + .seconds(1) * frame / 60) }
        #expect(counter.framesPerSecond(at: start + .seconds(1) * 119 / 60) == 60)
    }

    @Test func fallsToZeroWhenStill() {
        var counter = FrameRateCounter()
        for frame in 0..<10 { counter.record(at: start + .milliseconds(100 * frame)) }
        #expect(counter.framesPerSecond(at: start + .milliseconds(1450)) == 5)
        #expect(counter.framesPerSecond(at: start + .milliseconds(1900)) == 0)
    }
}

@MainActor
struct StreamSessionTests {
    @Test func configurationMatchesThePlan() throws {
        let configuration = StreamSession.configuration(
            for: try #require(
                CapturePlan(points: CGSize(width: 1470, height: 956), scale: 2, quality: CaptureQuality())),
            fps: 60)
        #expect(configuration.width == 1920 && configuration.height == 1248)
        #expect(configuration.sourceRect == CGRect(x: 0, y: 0, width: 1470, height: 956))
        #expect(configuration.pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        #expect(configuration.showsCursor)
        #expect(!configuration.capturesAudio)
        #expect(configuration.minimumFrameInterval.seconds == 1.0 / 60)
        #expect(configuration.queueDepth == 6)
    }

    @Test func mapsScreenCaptureKitErrors() {
        func failure(_ code: SCStreamError.Code) -> StreamFailure {
            StreamFailure(NSError(domain: SCStreamErrorDomain, code: code.rawValue))
        }
        #expect(failure(.userStopped) == .stoppedByUser)
        #expect(failure(.userDeclined) == .refused)
        #expect(failure(.internalError) == .other)
        #expect(StreamFailure(NSError(domain: NSCocoaErrorDomain, code: -3817)) == .other)
    }

    @Test func onlyCompleteFramesCount() throws {
        func sample(_ status: SCFrameStatus?) throws -> CMSampleBuffer {
            let buffer = makeFrame().pixelBuffer
            let sample = try CMSampleBuffer(
                imageBuffer: buffer,
                formatDescription: CMVideoFormatDescription(imageBuffer: buffer),
                sampleTiming: CMSampleTimingInfo(
                    duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid))
            if let status {
                let list = try #require(
                    CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true)
                        as? [NSMutableDictionary])
                list[0][SCStreamFrameInfo.status.rawValue] = status.rawValue
            }
            return sample
        }
        #expect(try sample(.complete).isCompleteFrame)
        for status in [SCFrameStatus.idle, .blank, .suspended, .started, .stopped] {
            #expect(try !sample(status).isCompleteFrame)
        }
        #expect(try !sample(nil).isCompleteFrame)
    }
}
