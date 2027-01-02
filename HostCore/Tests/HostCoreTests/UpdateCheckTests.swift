import Foundation
import os
import Testing

@testable import HostCore

@MainActor
struct UpdateCheckTests {
    private let defaults: UserDefaults

    init() throws {
        let name = "UpdateCheckTests-\(UUID())"
        defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
    }

    /// Waits for the background check, but not for real days.
    private func eventually(_ isTrue: () -> Bool) async {
        for _ in 0..<500 where !isTrue() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test(arguments: [
        ("v0.4.5", "0.4.4", "0.4.5"), ("v0.4.10", "0.4.9", "0.4.10"), ("1.0", "0.9.9", "1.0"),
        ("v0.4.4", "0.4.4", nil), ("v0.4.3", "0.4.4", nil), ("v1.0", "1.0.0", nil),
        ("v9.9 Click here", "0.4.4", nil), ("", "0.4.4", nil), ("v1", "0.4.4", nil), ("v9.9", "", nil),
    ] as [(String, String, String?)])
    func onlyNewerVersionsCount(tag: String, current: String, expected: String?) {
        #expect(UpdateCheck.newer(tag, than: current) == expected)
    }

    @Test func offersTheNewVersionUntilItIsTurnedOff() async {
        let asked = OSAllocatedUnfairLock(initialState: 0)
        let check = UpdateCheck(
            current: "0.4.4", defaults: defaults,
            fetch: {
                asked.withLock { $0 += 1 }
                return Data(#"{"tag_name":"v0.5.0","html_url":"https://example.com"}"#.utf8)
            }, wait: { _ in try await Task.sleep(for: .seconds(1000)) })
        #expect(check.isOn && check.newVersion == nil)
        check.start()
        await eventually { check.newVersion != nil }
        #expect(check.newVersion == "0.5.0")
        check.isOn = false
        #expect(check.newVersion == nil)
        check.start()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(asked.withLock { $0 } == 1, "nothing is asked while it is off")
        #expect(!UpdateCheck(current: "0.4.4", defaults: defaults, fetch: { Data() }, wait: { _ in }).isOn)
    }

    @Test func triesAgainSoonerWithoutInternet() async {
        let asked = OSAllocatedUnfairLock(initialState: 0), waits = OSAllocatedUnfairLock<[Duration]>(initialState: [])
        let check = UpdateCheck(
            current: "0.4.4", defaults: defaults,
            fetch: {
                if asked.withLock({ $0 += 1; return $0 }) == 1 { throw URLError(.notConnectedToInternet) }
                return Data(#"{"tag_name":"v0.4.4"}"#.utf8)
            },
            wait: { pause in
                if waits.withLock({ $0.append(pause); return $0.count }) == 2 { throw CancellationError() }
            })
        check.start()
        await eventually { waits.withLock { $0.count } == 2 }
        #expect(waits.withLock { $0 } == [UpdateCheck.retry, UpdateCheck.day])
        #expect(check.newVersion == nil)
    }
}
