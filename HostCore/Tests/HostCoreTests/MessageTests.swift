import Foundation
import Testing

@testable import HostCore

struct MessageTests {
    private func read(_ text: String) throws -> PhoneMessage { try PhoneMessage(Data(text.utf8)) }

    @Test func goodMessagesAreRead() throws {
        #expect(try read(#"{"v":1,"t":"flash","n":3}"#) == .flash(number: 3))
        #expect(try read(#"{"v":1,"t":"test","on":true}"#) == .test(isOn: true))
        #expect(
            try read(#"{"v":1,"t":"tune","size":1280,"fps":30,"mbps":4}"#)
                == .tune(StreamSettings(size: 1280, fps: 30, mbps: 4)))
        #expect(
            try read(#"{"v":1,"t":"view","x":0.25,"y":0,"w":0.5,"h":1}"#)
                == .view(CaptureRegion(x: 0.25, y: 0, width: 0.5, height: 1)))
        #expect(try read(#"{"v":1,"t":"mode","mode":"sharp"}"#) == .mode(.sharp))
        let result = #"{"v":1,"t":"result","label":"1280 30fps 4Mbps low buffer","middle":80.5,"worst":120,"missed":0,"fps":29.9,"mbps":3.2,"rtt":6,"uneven":9.5,"dropped":1}"#
        guard case .result(let value) = try read(result) else { return #expect(Bool(false)) }
        #expect(value.middle == 80.5)
    }

    @Test func everythingElseIsRefused() {
        let bad = [
            "", "[]", "nonsense", #"{"v":1,"t":"mode","mode":"best"}"#, #"{"v":1,"t":"mode"}"#, #"{"t":"flash","n":1}"#, #"{"v":2,"t":"flash","n":1}"#,
            #"{"v":1,"t":"click"}"#, #"{"v":1,"t":"flash"}"#, #"{"v":1,"t":"flash","n":"1"}"#,
            #"{"v":1,"t":"flash","n":-1}"#, #"{"v":1,"t":"test","on":1}"#,
            #"{"v":1,"t":"tune","size":99999,"fps":60,"mbps":8}"#,
            #"{"v":1,"t":"tune","size":1920,"fps":0,"mbps":8}"#,
            #"{"v":1,"t":"tune","size":1920,"fps":60,"mbps":900}"#,
            #"{"v":1,"t":"result","label":"a\nb","middle":1,"worst":1,"missed":0,"fps":1,"mbps":1,"rtt":1,"uneven":1,"dropped":0}"#,
            #"{"v":1,"t":"result","label":"a","middle":-1,"worst":1,"missed":0,"fps":1,"mbps":1,"rtt":1,"uneven":1,"dropped":0}"#,
            #"{"v":1,"t":"view","x":0.6,"y":0,"w":0.5,"h":1}"#,
            #"{"v":1,"t":"view","x":-0.1,"y":0,"w":0.5,"h":1}"#,
            #"{"v":1,"t":"view","x":0,"y":0,"w":0,"h":1}"#,
            #"{"v":1,"t":"flash","n":1,"x":""# + String(repeating: "a", count: 1100) + #""}"#,
        ]
        for text in bad { #expect(throws: (any Error).self, "\(text.prefix(60))") { try read(text) } }
    }

    @Test func tooManyMessagesAreDropped() {
        var limit = RateLimit(perSecond: 3)
        let now = ContinuousClock.now
        let answers = (0..<5).map { _ in limit.allows(at: now) }
        #expect(answers == [true, true, true, false, false])
        let later = limit.allows(at: now + .seconds(1))
        #expect(later)
    }

    @Test func theMarkerMessageIsValid() throws {
        let object = try JSONSerialization.jsonObject(with: MarkerPosition(x: 0.04, y: 0.5).message)
        let message = try #require(object as? [String: Any])
        #expect(message["t"] as? String == "marker" && message["y"] as? Double == 0.5)
    }
}
