import CoreGraphics
import Foundation
import IOKit.ps
import IOKit.pwr_mgt
import Observation
import os

/// Keeps the Mac reachable: all the time while it is plugged in, if the person wants that, and its
/// screen on while a phone shows it. A page can not wake a sleeping Mac.
@MainActor
@Observable
public final class KeepAwake {
    enum Need: Hashable { case reachable, screen }

    /// Everything it asks of macOS, so tests change nothing.
    @MainActor struct System {
        var isPluggedIn: () -> Bool
        /// Returns nil if macOS refuses.
        var hold: (Need) -> UInt32?
        var release: (UInt32) -> Void
        var turnScreenOn: () -> Void
        /// Calls back on every power change until the returned object is released.
        var watchPower: @MainActor (@escaping @MainActor () -> Void) -> AnyObject?
    }

    public var isOn: Bool {
        didSet {
            defaults.set(isOn, forKey: Self.name)
            update()
        }
    }
    public private(set) var isPluggedIn = false
    @ObservationIgnored var isPhoneWatching = false { didSet { update() } }

    private static let name = "keepAwake"
    @ObservationIgnored private let system: System
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var held: [Need: UInt32] = [:]
    @ObservationIgnored private var watcher: AnyObject?

    init(system: System, defaults: UserDefaults) {
        self.system = system
        self.defaults = defaults
        isOn = defaults.bool(forKey: Self.name)
        watcher = system.watchPower { [weak self] in self?.update() }
        update()
    }

    /// Someone wants to see the screen now.
    func turnScreenOn() { system.turnScreenOn() }

    private func update() {
        let isPluggedIn = system.isPluggedIn()
        if self.isPluggedIn != isPluggedIn { self.isPluggedIn = isPluggedIn }
        set(.reachable, isOn && isPluggedIn)
        set(.screen, isPhoneWatching)
    }

    private func set(_ need: Need, _ isNeeded: Bool) {
        if isNeeded, held[need] == nil {
            held[need] = system.hold(need)
        } else if !isNeeded, let id = held.removeValue(forKey: need) {
            system.release(id)
        }
    }
}

extension KeepAwake.System {
    static let real = KeepAwake.System(
        isPluggedIn: {
            let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
            let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
            return source == kIOPSACPowerValue
        },
        hold: { need in
            // These stop only sleep from being idle. Closing the lid and choosing Sleep still work.
            let (type, reason) =
                switch need {
                case .reachable: (kIOPMAssertPreventUserIdleSystemSleep, "Ready for your iPhone")
                case .screen: (kIOPMAssertPreventUserIdleDisplaySleep, "Your iPhone shows this screen")
                }
            var id = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(
                type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), reason as CFString, &id)
            if result != kIOReturnSuccess {
                Logger(subsystem: "app.thumbdesk.mac", category: "power").error("macOS refused to stay awake")
            }
            return result == kIOReturnSuccess ? id : nil
        },
        release: { IOPMAssertionRelease($0) },
        turnScreenOn: {
            var id = IOPMAssertionID(0)
            IOPMAssertionDeclareUserActivity("Your iPhone shows this screen" as CFString, kIOPMUserActiveLocal, &id)
        },
        watchPower: { PowerWatcher($0) })

    static let pretend = KeepAwake.System(
        isPluggedIn: { true }, hold: { _ in nil }, release: { _ in }, turnScreenOn: {}, watchPower: { _ in nil })
}

/// Not main-actor isolated, so `deinit` can clean up.
private final class PowerWatcher {
    private let action: @MainActor () -> Void
    private var source: CFRunLoopSource?

    @MainActor init(_ action: @escaping @MainActor () -> Void) {
        self.action = action
        let me = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ me in
            guard let me else { return }
            let watcher = Unmanaged<PowerWatcher>.fromOpaque(me).takeUnretainedValue()
            // It is delivered by the main run loop, where it was added.
            let action = watcher.action
            MainActor.assumeIsolated { action() }
        }, me)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }
    }

    deinit {
        if let source { CFRunLoopSourceInvalidate(source) }
    }
}

/// What the phone has to know about the Mac when the picture alone does not explain itself.
struct MacStatus: Equatable, Encodable {
    var v = 1, t = "status"
    var locked = false
    /// The Mac's screen is asleep or there is none, so there is no new picture.
    var dark = false

    static func isLocked() -> Bool {
        // macOS adds this only while the screen is locked.
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
}
