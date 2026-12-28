import Foundation
import Testing

@testable import HostCore

@MainActor
struct KeepAwakeTests {
    @MainActor
    final class FakePower {
        var isPluggedIn = true
        var held: [UInt32: KeepAwake.Need] = [:]
        var screenOns = 0
        var changed: () -> Void = {}
        private var last: UInt32 = 0
        var system: KeepAwake.System {
            KeepAwake.System(
                isPluggedIn: { self.isPluggedIn },
                hold: { need in
                    self.last += 1
                    self.held[self.last] = need
                    return self.last
                },
                release: { self.held[$0] = nil }, turnScreenOn: { self.screenOns += 1 },
                watchPower: { action in
                    self.changed = action
                    return nil
                })
        }
    }

    private let power = FakePower()
    private let defaults: UserDefaults

    init() throws {
        let name = "KeepAwakeTests"
        defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
    }

    @Test func staysAwakeOnlyWhenWantedAndPluggedIn() {
        let awake = KeepAwake(system: power.system, defaults: defaults)
        #expect(!awake.isOn && power.held.isEmpty, "off until somebody turns it on")
        awake.isOn = true
        #expect(Array(power.held.values) == [.reachable])
        power.isPluggedIn = false
        power.changed()
        #expect(power.held.isEmpty && !awake.isPluggedIn)
        power.isPluggedIn = true
        power.changed()
        power.changed()
        #expect(Array(power.held.values) == [.reachable])
        #expect(KeepAwake(system: FakePower().system, defaults: defaults).isOn, "the choice is remembered")
        awake.isOn = false
        #expect(power.held.isEmpty)
    }

    @Test func theScreenStaysOnWhileAPhoneShowsIt() {
        let awake = KeepAwake(system: power.system, defaults: defaults)
        power.isPluggedIn = false
        awake.isPhoneWatching = true
        awake.isPhoneWatching = true
        #expect(Array(power.held.values) == [.screen])
        awake.isPhoneWatching = false
        #expect(power.held.isEmpty)
    }

    /// Asks the real macOS, and lets go again at once.
    @Test func macOSAccepts() throws {
        let system = KeepAwake.System.real
        for need in [KeepAwake.Need.reachable, .screen] { system.release(try #require(system.hold(need))) }
        _ = system.isPluggedIn()
        withExtendedLifetime(system.watchPower {}) {}
    }

    @Test func theStatusSaysOnlyWhatThePhoneNeeds() throws {
        let data = try JSONEncoder().encode(MacStatus(locked: true, dark: false))
        let status = try #require(try JSONSerialization.jsonObject(with: data) as? [String: AnyHashable])
        #expect(status == ["v": 1, "t": "status", "locked": true, "dark": false])
    }
}
