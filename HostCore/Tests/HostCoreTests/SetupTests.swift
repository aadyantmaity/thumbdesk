import Foundation
import Testing
@testable import HostCore

extension UserDefaults {
    /// Empty, and kept in the temporary folder instead of among the person's settings.
    static func forTest() -> UserDefaults {
        UserDefaults(suiteName: FileManager.default.temporaryDirectory.appending(path: "thumbdesk-\(UUID())").path)!
    }
}

@MainActor struct SetupTests {
    private func empty() throws -> UserDefaults { .forTest() }

    @Test func noticesThatItWasNotMovedYet() {
        #expect(AppPlace.isTemporary("/Volumes/Thumbdesk/Thumbdesk.app"))
        #expect(AppPlace.isTemporary("/Volumes/Thumbdesk 1/Thumbdesk.app"))
        #expect(AppPlace.isTemporary("/private/var/folders/x/AppTranslocation/1-2/d/Thumbdesk.app"))
        #expect(!AppPlace.isTemporary("/Applications/Thumbdesk.app"))
        #expect(!AppPlace.isTemporary("/Volumes/Big Disk/Applications/Thumbdesk.app"))
    }

    @Test func goesOnWhereThePersonWas() {
        #expect(WelcomeStep.first(canSeeScreen: false, canControl: false) == .screen)
        #expect(WelcomeStep.first(canSeeScreen: false, canControl: true) == .screen)
        #expect(WelcomeStep.first(canSeeScreen: true, canControl: false) == .control)
        #expect(WelcomeStep.first(canSeeScreen: true, canControl: true) == .login)
    }

    @Test func welcomesNewPeopleUntilTheyFinish() throws {
        let record = WelcomeRecord(defaults: try empty())
        let phones = PhoneList(store: PhoneStore(load: { nil }, save: { _ in }))
        #expect(record.isNeeded(phones: phones))
        record.finish()
        #expect(!record.isNeeded(phones: phones))
    }

    @Test func showsTheGuideOnce() throws {
        let defaults = try empty()
        #expect(!WelcomeRecord(defaults: defaults).hasSeenGuide)
        WelcomeRecord(defaults: defaults).sawGuide()
        #expect(WelcomeRecord(defaults: defaults).hasSeenGuide)
    }

    @Test func neverWelcomesSomeoneWhoHasAPhone() throws {
        let record = WelcomeRecord(defaults: try empty())
        let phones = PhoneList(store: PhoneStore(load: { nil }, save: { _ in }))
        _ = try phones.add(name: "iPhone", key: Data())
        #expect(!record.isNeeded(phones: phones))
        phones.remove(phones.phones[0].id)
        #expect(!record.isNeeded(phones: phones))
    }

    @Test func aKeychainErrorIsNotANewPerson() throws {
        let record = WelcomeRecord(defaults: try empty())
        let phones = PhoneList(store: PhoneStore(load: { throw PhoneStore.Failed(status: -1) }, save: { _ in }))
        #expect(!record.isNeeded(phones: phones))
    }
}
