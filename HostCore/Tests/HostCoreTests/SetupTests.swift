import Foundation
import Testing
@testable import HostCore

@MainActor struct SetupTests {
    private func empty() throws -> UserDefaults {
        let name = "setup-tests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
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

    @Test func neverWelcomesSomeoneWhoHasAPhone() throws {
        let record = WelcomeRecord(defaults: try empty())
        let phones = PhoneList(store: PhoneStore(load: { nil }, save: { _ in }))
        _ = try phones.add(name: "iPhone")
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
