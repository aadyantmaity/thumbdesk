import CoreGraphics
import Foundation
import Testing

@testable import HostCore

@MainActor
struct KeyboardTests {
    @MainActor
    final class FakeMac {
        var events: [KeyEvent] = []
        var asked: [Bool] = []
        private(set) var keyboard: KeyboardController!

        init() {
            keyboard = KeyboardController(
                system: KeyboardController.System(
                    post: { [unowned self] in events.append($0) },
                    find: { [unowned self] character, withCommand in
                        asked.append(withCommand)
                        return ["c": KeyStroke(code: 8), "+": KeyStroke(code: 24, needsShift: true)][character]
                    },
                    pause: { await Task.yield() }))
        }

        func finish(_ count: Int) async {
            for _ in 0..<10_000 where events.count < count { await Task.yield() }
            for _ in 0..<20 { await Task.yield() }
        }
    }

    private let mac = FakeMac()

    @Test func aShortcutPressesAndLetsGoOfEverything() {
        mac.keyboard.handle(.character("c", [.command]))
        #expect(mac.events == [
            .down(55, .maskCommand), .down(8, .maskCommand), .up(8, .maskCommand), .up(55, []),
        ])
        #expect(mac.asked == [true])
    }

    @Test func aCharacterThatNeedsShiftGetsIt() {
        mac.keyboard.handle(.character("+", [.command]))
        #expect(mac.events.contains(.down(24, [.maskCommand, .maskShift])))
        #expect(mac.events.count == 6)
    }

    @Test func arrowsLookLikeRealOnes() {
        mac.keyboard.handle(.special(.left, [.option]))
        #expect(mac.events[1] == .down(123, [.maskAlternate, .maskSecondaryFn, .maskNumericPad]))
        #expect(mac.events.last == .up(58, []))
    }

    @Test func anUnknownCharacterDoesNothing() {
        mac.keyboard.handle(.character("é", [.command]))
        #expect(mac.events.isEmpty)
    }

    @Test func anEditDeletesThenTypesInOrder() async {
        mac.keyboard.handle(.edit(delete: 2, text: "the"))
        mac.keyboard.handle(.edit(delete: 0, text: " end"))
        await mac.finish(6)
        #expect(mac.events == [
            .down(51, []), .up(51, []), .down(51, []), .up(51, []), .text("the"), .text(" end"),
        ])
    }

    @Test func textIsCutIntoSmallPartsWithoutBreakingEmoji() async {
        let family = "👨‍👩‍👧‍👦"
        let text = "Grüße an euch " + family + family + " 日本語 und noch mehr Text"
        mac.keyboard.handle(.edit(delete: 0, text: text))
        await mac.finish(6)
        let parts = mac.events.compactMap { event in if case .text(let part) = event { part } else { nil } }
        #expect(parts.joined() == text)
        #expect(parts.allSatisfy { $0.utf16.count <= 20 })
        #expect(parts.filter { $0.contains(family) }.count == 2)
    }

    @Test func newLinesAndTabsAreRealKeys() async {
        mac.keyboard.handle(.edit(delete: 0, text: "a\nb\t"))
        await mac.finish(6)
        #expect(mac.events == [
            .text("a"), .down(36, []), .up(36, []), .text("b"), .down(48, []), .up(48, []),
        ])
    }

    @Test func nothingIsTypedAfterADisconnect() async {
        mac.keyboard.handle(.edit(delete: 0, text: String(repeating: "x", count: 500)))
        mac.keyboard.stop()
        await mac.finish(2)
        #expect(mac.events.count == 1)
        mac.keyboard.handle(.special(.esc, []))
        await mac.finish(3)
        #expect(mac.events.count == 3, "and it still works for the next phone")
    }

    @Test func theLogNeverSaysWhatWasTyped() {
        #expect(KeyEvent.text("secret").name == "text" && KeyEvent.down(8, .maskCommand).name == "key down")
    }

    @Test func macOSGetsTheRightEvents() throws {
        let events = KeyboardPoster.events(for: .text("é👍"))
        #expect(events.map(\.type) == [.keyDown, .keyUp])
        var length = 0
        var units = [UniChar](repeating: 0, count: 20)
        events[0].keyboardGetUnicodeString(maxStringLength: 20, actualStringLength: &length, unicodeString: &units)
        #expect(String(decoding: units.prefix(length), as: UTF16.self) == "é👍")
        let key = try #require(KeyboardPoster.events(for: .down(8, .maskControl)).first)
        #expect(key.getIntegerValueField(.keyboardEventKeycode) == 8 && key.flags.contains(.maskControl))
        let click = MouseEvent.down(.left, .zero, count: 1, [.command])
        #expect(try #require(MousePoster.event(for: click)).flags.contains(.maskCommand))
    }

    @Test func theRealLayoutKnowsTheShortcuts() {
        for character in "cvzas" {
            #expect(KeyLayout.stroke(for: character, withCommand: true) != nil, "\(character)")
        }
        let codes = Set("cvzas".compactMap { KeyLayout.stroke(for: $0, withCommand: true)?.code })
        #expect(codes.count == 5)
    }

    @Test func messagesAreCheckedStrictly() throws {
        func read(_ text: String) throws -> PhoneMessage {
            try PhoneMessage(Data(#"{"v":1,"t":\#(text)}"#.utf8))
        }
        #expect(try read(#""key","key":"c","mods":["cmd"]"#) == .key(.character("c", [.command])))
        #expect(try read(#""key","key":"left","mods":[]"#) == .key(.special(.left, [])))
        #expect(try read(#""edit","delete":3,"s":"é\n👍""#) == .key(.edit(delete: 3, text: "é\n👍")))
        #expect(try read(#""typing","on":true"#) == .typing(isOn: true))
        #expect(
            try read(#""click","b":"left","n":1,"mods":["cmd","shift"]"#)
                == .mouse(.click(.left, count: 1, at: nil, [.command, .shift])))
        for bad in [
            #""key","key":"c""#, #""key","key":"cc","mods":[]"#, #""key","key":"","mods":[]"#,
            #""key","key":"\u0003","mods":[]"#, #""key","key":"c","mods":["fn"]"#,
            #""key","key":"c","mods":["cmd","cmd","cmd","cmd","cmd"]"#, #""edit","s":"a""#,
            #""edit","delete":-1,"s":"""#, #""edit","delete":1001,"s":"""#,
            #""edit","delete":0,"s":"\u001b[A""#, #""typing""#,
        ] {
            #expect(throws: (any Error).self, "\(bad)") { try read(bad) }
        }
    }

    @Test func theFieldIsDescribedByPlaceOnly() throws {
        struct Read: Decodable, Equatable {
            struct Caret: Decodable, Equatable { var x, y, h: Double }
            var editing: Bool
            var x, y, w, h: Double
            var field: Int?
            var caret: Caret?
        }
        func read(_ field: TextField?) throws -> Read {
            let display = CGRect(x: -1000, y: 0, width: 1000, height: 500)
            let message = FocusMessage(field: field, display: display, pointer: CGPoint(x: -500, y: 250))
            return try JSONDecoder().decode(Read.self, from: message.data)
        }
        let frame = CGRect(x: -900, y: 100, width: 200, height: 50)
        let caret = CGRect(x: -800, y: 110, width: 1, height: 20)
        #expect(
            try read(TextField(number: 4, frame: frame, caret: caret))
                == Read(editing: true, x: 0.1, y: 0.2, w: 0.2, h: 0.1, field: 4, caret: .init(x: 0.2, y: 0.22, h: 0.04)))
        let pointer = Read(editing: false, x: 0.5, y: 0.5, w: 0, h: 0)
        #expect(try read(nil) == pointer)
        #expect(try read(TextField(number: 5, frame: frame.offsetBy(dx: 1000, dy: 0))) == pointer)
        #expect(TextFieldFinder.isPlausible(caret, in: frame))
        #expect(!TextFieldFinder.isPlausible(.zero, in: frame))
        #expect(!TextFieldFinder.isPlausible(caret.offsetBy(dx: 500, dy: 0), in: frame))
    }
}
