import AppKit
import Foundation
import Testing

@testable import HostCore

@MainActor
struct DesktopTests {
    @MainActor
    final class FakeMac {
        var front = OpenApp(id: 1, bundleID: "a.one", name: "One \"1\"")
        var icons: [Int32] = []
        var sent: [String] = []
        let (stream, change) = AsyncStream<Void>.makeStream()

        func reporter() -> AppReporter {
            let desktop = Desktop(
                front: { self.front },
                apps: { [self.front, OpenApp(id: 2, bundleID: "", name: "Two")] },
                icon: { app in
                    self.icons.append(app.id)
                    return Data([app.id == 2 ? 2 : 1])
                },
                activate: { _ in }, run: { _ in }, changes: { self.stream })
            return AppReporter(desktop: desktop) { data in
                let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                self.sent.append("\(message?["t"] ?? "?") \(message?["name"] ?? message?["png"] ?? "")")
            }
        }

        func wait(for count: Int) async {
            for _ in 0..<200 where sent.count < count { try? await Task.sleep(for: .milliseconds(5)) }
            try? await Task.sleep(for: .milliseconds(30))
        }
    }

    @Test func thePhoneHearsAboutAppsAndEachIconOnce() async {
        let mac = FakeMac()
        let reporter = mac.reporter()
        reporter.report()
        await mac.wait(for: 4)
        #expect(mac.sent == ["front One \"1\"", "apps ", "icon AQ==", "icon Ag=="])
        mac.change.yield()
        await mac.wait(for: 5)
        #expect(mac.sent.count == 4, "the same app is still in front")
        mac.front = OpenApp(id: 3, bundleID: "a.three", name: "Three")
        mac.change.yield()
        await mac.wait(for: 6)
        #expect(mac.sent.suffix(2) == ["front Three", "icon AQ=="])
        reporter.report()
        await mac.wait(for: 8)
        #expect(mac.icons == [1, 2, 3])
        reporter.stop()
        mac.front.name = "Four"
        mac.change.yield()
        await mac.wait(for: 9)
        #expect(mac.sent.count == 8, "nothing after the phone left")
    }

    @Test func thisMacsAppsCanBeListed() throws {
        let apps = Desktop.openApps()
        let finder = try #require(apps.first { $0.bundleID == "com.apple.finder" })
        #expect(Set(apps.map(\.id)).count == apps.count)
        let icon = try #require(Desktop.icon(of: finder))
        #expect(NSBitmapImageRep(data: icon)?.pixelsWide == 96 && icon.count < 100_000)
    }

    @Test func mediaKeysArePressedAndLetGo() throws {
        let events = Desktop.mediaEvents(for: try #require(MacAction.play.mediaKey)).compactMap(NSEvent.init)
        #expect(events.map(\.data1) == [16 << 16 | 0xA00, 16 << 16 | 0xB00])
        #expect(events.allSatisfy { $0.type == .systemDefined && $0.subtype.rawValue == 8 })
    }

    @Test func onlyKnownRequestsAreAccepted() throws {
        func read(_ text: String) throws -> PhoneMessage {
            try PhoneMessage(Data(#"{"v":1,"t":\#(text)}"#.utf8))
        }
        #expect(try read(#""apps""#) == .apps)
        #expect(try read(#""activate","id":42"#) == .activate(app: 42))
        #expect(try read(#""mac","do":"mission-control""#) == .mac(.missionControl))
        for bad in [
            #""activate""#, #""activate","id":"42""#, #""activate","id":99999999999"#, #""activate","id":1.5"#,
            #""mac""#, #""mac","do":"restart""#, #""mac","do":"""#,
        ] {
            #expect(throws: (any Error).self, "\(bad)") { try read(bad) }
        }
    }
}
