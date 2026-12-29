import AppKit
import Foundation
import Testing

@testable import HostCore

@MainActor
struct DesktopTests {
    @Test func theMenuIsFilledAndEachIconGoesOnce() async throws {
        var apps = [OpenApp(id: 1, name: "One \"1\""), OpenApp(id: 2, name: "Two")]
        var volume: Double? = 0.25
        var sent: [[String: Any]] = []
        let desktop = Desktop(
            front: { apps[0] }, apps: { apps }, icon: { Data([UInt8($0.id)]) }, activate: { _ in },
            run: { _ in }, volume: { volume }, setVolume: { _ in })
        let displays = FakeDisplays()
        let reporter = MenuReporter(desktop: desktop, displays: displays.choice) { data in
            sent.append((try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:])
        }
        func wait(for count: Int) async {
            for _ in 0..<200 where sent.count < count { try? await Task.sleep(for: .milliseconds(5)) }
            try? await Task.sleep(for: .milliseconds(30))
        }
        reporter.report()
        await wait(for: 3)
        #expect(sent.map { $0["t"] as? String } == ["menu", "icon", "icon"])
        #expect((sent[0]["apps"] as? [[String: Any]])?.map { $0["name"] as? String } == ["One \"1\"", "Two"])
        #expect(sent[0]["front"] as? Int == 1 && sent[0]["volume"] as? Double == 0.25)
        #expect((sent[0]["displays"] as? [[String: Any]])?.map { $0["name"] as? String } == ["Main", "Left", "Display 3"])
        #expect(sent[0]["display"] as? Int == 1)
        #expect(sent[1]["png"] as? String == "AQ==")
        apps.append(OpenApp(id: 3, name: "Three"))
        volume = nil
        reporter.report()
        await wait(for: 5)
        #expect(sent.count == 5 && sent[3]["volume"] == nil && sent[4]["id"] as? Int == 3)

        // Nothing changed, one is unplugged, another is chosen.
        reporter.reportDisplays()
        #expect(sent.count == 5)
        displays.connected = [1, 2]
        for _ in 0..<2 { reporter.reportDisplays() }
        #expect(sent.count == 6 && sent[5]["t"] as? String == "displays")
        #expect((sent[5]["displays"] as? [[String: Any]])?.count == 2)
        #expect(displays.choice.choose(2))
        reporter.reportDisplays()
        #expect(sent.count == 7 && sent[6]["display"] as? Int == 2)
    }

    @Test func thisMacsMenuCanBeRead() throws {
        let apps = Desktop.openApps()
        #expect(!apps.isEmpty && Set(apps.map(\.id)).count == apps.count)
        let icon = try #require(Desktop.icon(of: apps[0]))
        #expect(NSBitmapImageRep(data: icon)?.pixelsWide == 96 && icon.count < 100_000)
        // Nil is fine too: not every output has a volume.
        if let level = Volume.read() { #expect((0...1).contains(level)) }
    }

    @Test func onlyKnownRequestsAreAccepted() throws {
        func read(_ text: String) throws -> PhoneMessage {
            try PhoneMessage(Data(#"{"v":1,"t":\#(text)}"#.utf8))
        }
        #expect(try read(#""menu""#) == .menu)
        #expect(try read(#""ping""#) == .ping)
        #expect(try read(#""volume","level":0.5"#) == .volume(0.5))
        #expect(try read(#""activate","id":42"#) == .activate(app: 42))
        #expect(try read(#""display","id":2"#) == .display(2))
        #expect(try read(#""mac","do":"mission-control""#) == .mac(.missionControl))
        for bad in [
            #""display""#, #""display","id":-1"#, #""display","id":"2""#,
            #""activate""#, #""activate","id":"42""#, #""activate","id":99999999999"#, #""activate","id":1.5"#,
            #""mac""#, #""volume""#, #""volume","level":1.1"#, #""volume","level":-1"#, #""mac","do":"restart""#, #""mac","do":"""#,
        ] {
            #expect(throws: (any Error).self, "\(bad)") { try read(bad) }
        }
    }
}
