import CoreVideo
import Foundation

/// Picture settings the speed test can compare.
public struct StreamSettings: Equatable, Sendable {
    /// The longer side of the picture, in pixels.
    public var size: Int
    public var fps: Int
    public var mbps: Int

    public init(size: Int, fps: Int, mbps: Int) {
        self.size = size
        self.fps = fps
        self.mbps = mbps
    }

    /// Less than the connection allows. Filling it makes pictures wait in line and arrive unevenly.
    public static let standard = StreamSettings(size: 1920, fps: 60, mbps: 12)
}

/// What a phone may ask for. Anything that does not fit exactly is refused.
enum PhoneMessage: Equatable {
    static let maxSize = 1024

    /// Change the color of the test square, so the phone can time how long it takes to see it.
    case flash(number: Int)
    /// Show or hide the moving test page.
    case test(isOn: Bool)
    case tune(StreamSettings)
    /// What matters most when the connection is weak.
    case mode(PictureMode)
    /// The part of the display the phone shows now.
    case view(CaptureRegion)
    case mouse(MouseCommand)
    case key(KeyCommand)
    /// The phone's keyboard opened or closed.
    case typing(isOn: Bool)
    /// Is the Mac still there?
    case ping
    /// Send the open apps and the volume.
    case menu
    case volume(Double)
    case activate(app: Int32)
    case display(UInt32)
    case mac(MacAction)
    /// One measurement, for the log. All of it is numbers except the name of the setting.
    case result(SpeedResult)

    struct SpeedResult: Equatable, Decodable {
        var label: String
        var middle, worst, fps, mbps, rtt, uneven: Double
        var missed, dropped: Int
    }

    struct Refused: Error {}

    init(_ data: Data) throws {
        guard data.count <= Self.maxSize else { throw Refused() }
        let decoder = JSONDecoder()
        let head = try decoder.decode(Head.self, from: data)
        guard head.v == 1 else { throw Refused() }
        switch head.t {
        case "flash":
            let body = try decoder.decode(Flash.self, from: data)
            guard (0...1_000_000).contains(body.n) else { throw Refused() }
            self = .flash(number: body.n)
        case "test":
            self = .test(isOn: try decoder.decode(Test.self, from: data).on)
        case "tune":
            let body = try decoder.decode(Tune.self, from: data)
            guard (640...1920).contains(body.size), (10...60).contains(body.fps),
                (1...50).contains(body.mbps)
            else { throw Refused() }
            self = .tune(StreamSettings(size: body.size, fps: body.fps, mbps: body.mbps))
        case "mode":
            guard let mode = PictureMode(rawValue: try decoder.decode(Mode.self, from: data).mode) else {
                throw Refused()
            }
            self = .mode(mode)
        case "view":
            let body = try decoder.decode(View.self, from: data)
            // A little slack, because the phone rounds.
            guard (0...1).contains(body.x), (0...1).contains(body.y), (0.01...1).contains(body.w),
                (0.01...1).contains(body.h), body.x + body.w <= 1.001, body.y + body.h <= 1.001
            else { throw Refused() }
            self = .view(CaptureRegion(x: body.x, y: body.y, width: body.w, height: body.h))
        case "to":
            self = .mouse(.moveTo(try Self.position(in: data)))
        case "by":
            self = .mouse(.moveBy(try Self.distance(in: data)))
        case "scroll":
            self = .mouse(.scroll(try Self.distance(in: data, limit: 2000)))
        case "click":
            let body = try decoder.decode(Click.self, from: data)
            guard (1...3).contains(body.n) else { throw Refused() }
            self = .mouse(
                .click(
                    body.b, count: body.n, at: try Self.optionalPosition(in: data),
                    try Self.modifiers(body.mods ?? [])))
        case "press":
            self = .mouse(.press(at: try Self.optionalPosition(in: data)))
        case "release": self = .mouse(.release)
        case "ping": self = .ping
        case "alive": self = .mouse(.stillHere)
        case "key":
            let body = try decoder.decode(Key.self, from: data)
            let modifiers = try Self.modifiers(body.mods)
            if let special = KeyCommand.Special(rawValue: body.key) {
                self = .key(.special(special, modifiers))
            } else {
                guard body.key.count == 1, let character = body.key.first, Self.isTypable(body.key) else {
                    throw Refused()
                }
                self = .key(.character(character, modifiers))
            }
        case "edit":
            let body = try decoder.decode(Edit.self, from: data)
            guard (0...1000).contains(body.delete), Self.isTypable(body.s.filter { $0 != "\n" && $0 != "\t" })
            else { throw Refused() }
            self = .key(.edit(delete: body.delete, text: body.s))
        case "typing":
            self = .typing(isOn: try decoder.decode(Test.self, from: data).on)
        case "menu": self = .menu
        case "volume":
            let level = try decoder.decode(Level.self, from: data).level
            guard (0...1).contains(level) else { throw Refused() }
            self = .volume(level)
        case "activate":
            self = .activate(app: try decoder.decode(Activate.self, from: data).id)
        case "display":
            self = .display(try decoder.decode(Display.self, from: data).id)
        case "mac":
            guard let action = MacAction(rawValue: try decoder.decode(Do.self, from: data).do) else {
                throw Refused()
            }
            self = .mac(action)
        case "result":
            let body = try decoder.decode(SpeedResult.self, from: data)
            // The label goes into the log, so it must not be able to hold anything else.
            guard body.label.wholeMatch(of: /[A-Za-z0-9 .,]{1,40}/) != nil,
                [body.middle, body.worst, body.fps, body.mbps, body.rtt, body.uneven].allSatisfy({
                    (0...100_000).contains($0)
                }),
                (0...1000).contains(body.missed), (0...1_000_000).contains(body.dropped)
            else { throw Refused() }
            self = .result(body)
        default: throw Refused()
        }
    }

    private static func position(in data: Data) throws -> CGPoint {
        guard let position = try optionalPosition(in: data) else { throw Refused() }
        return position
    }

    private static func optionalPosition(in data: Data) throws -> CGPoint? {
        let body = try JSONDecoder().decode(Place.self, from: data)
        if body.x == nil, body.y == nil { return nil }
        guard let x = body.x, let y = body.y, (0...1).contains(x), (0...1).contains(y) else {
            throw Refused()
        }
        return CGPoint(x: x, y: y)
    }

    /// In displays, so at most the whole one at once. Scrolling has its own limit, in pixels.
    private static func distance(in data: Data, limit: Double = 1) throws -> CGVector {
        let body = try JSONDecoder().decode(Place.self, from: data)
        guard let x = body.x, let y = body.y, (-limit...limit).contains(x), (-limit...limit).contains(y) else {
            throw Refused()
        }
        return CGVector(dx: x, dy: y)
    }

    private static func modifiers(_ names: [String]) throws -> KeyModifiers {
        guard names.count <= 4 else { throw Refused() }
        return try names.reduce(into: []) { all, name in
            guard let modifier = KeyModifiers.names[name] else { throw Refused() }
            all.insert(modifier)
        }
    }

    /// Control characters do things in some apps that nobody typed.
    private static func isTypable(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { $0.properties.generalCategory != .control }
    }

    private struct Key: Decodable { var key: String; var mods: [String] }
    private struct Edit: Decodable { var delete: Int; var s: String }
    private struct Place: Decodable { var x, y: Double? }
    private struct Click: Decodable { var b: MouseCommand.Button; var n: Int; var mods: [String]? }
    private struct Level: Decodable { var level: Double }
    private struct Activate: Decodable { var id: Int32 }
    private struct Display: Decodable { var id: UInt32 }
    private struct Do: Decodable { var `do`: String }
    private struct Head: Decodable { var v: Int; var t: String }
    private struct Flash: Decodable { var n: Int }
    private struct Mode: Decodable { var mode: String }
    private struct Test: Decodable { var on: Bool }
    private struct View: Decodable { var x, y, w, h: Double }
    private struct Tune: Decodable { var size, fps, mbps: Int }
}

/// Where the middle of the test square is, from 0 to 1 across and down the shared display.
public struct MarkerPosition: Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    var message: Data {
        Data(#"{"v":1,"t":"marker","x":\#(x),"y":\#(y)}"#.utf8)
    }
}

/// Says which part of the display every picture of this size shows.
struct PictureInfo: Equatable {
    var size: PixelSize
    var region: CaptureRegion
    var displayShape: Double
    /// The phone starts with the whole display when this changes.
    var display: UInt32

    init(_ frame: CapturedFrame) {
        size = PixelSize(
            width: CVPixelBufferGetWidth(frame.pixelBuffer),
            height: CVPixelBufferGetHeight(frame.pixelBuffer))
        region = frame.region
        displayShape = frame.displayShape
        display = frame.display
    }

    var message: Data {
        Data(
            (#"{"v":1,"t":"picture","width":\#(size.width),"height":\#(size.height),"#
                + #""x":\#(region.x),"y":\#(region.y),"w":\#(region.width),"h":\#(region.height),"#
                + #""shape":\#(displayShape),"display":\#(display)}"#).utf8)
    }
}

/// Limits how many messages are read in one second.
struct RateLimit {
    var perSecond: Int
    private var second: ContinuousClock.Instant?
    private var count = 0

    init(perSecond: Int) { self.perSecond = perSecond }

    mutating func allows(at now: ContinuousClock.Instant = .now) -> Bool {
        if second.map({ $0.duration(to: now) >= .seconds(1) }) ?? true {
            second = now
            count = 0
        }
        count += 1
        return count <= perSecond
    }
}
