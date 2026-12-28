import Foundation
import Testing
import os

@testable import HostCore

@MainActor
struct PairingTests {
    private let desk = PairingDesk()
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func code() throws -> String {
        guard case .showing(let code, _) = desk.stage else { throw CancellationError() }
        return code
    }

    @Test func aPhoneIsApprovedOnce() throws {
        desk.showCode(now: start)
        #expect(try code().count == 22)
        let request = try desk.submit(code: code(), name: "iPhone", now: start + 10)
        #expect(request.number.count == 4 && Int(request.number) != nil)
        #expect(try desk.collect(ticket: request.ticket, now: start + 11) == .waiting)
        desk.allow(request, now: start + 12)
        #expect(try desk.collect(ticket: request.ticket, now: start + 13) == .allowed(name: "iPhone"))
        #expect(throws: RequestError.wrongCode) { try desk.collect(ticket: request.ticket, now: start + 14) }
        #expect(desk.stage == .closed)
    }

    @Test func aCodeWorksOnlyOnce() throws {
        desk.showCode(now: start)
        let used = try code()
        let request = try desk.submit(code: used, name: "a", now: start)
        #expect(throws: RequestError.wrongCode) { try desk.submit(code: used, name: "b", now: start) }
        desk.deny(request, now: start)
        #expect(try code() != used)
        #expect(throws: RequestError.wrongCode) { try desk.submit(code: used, name: "b", now: start) }
    }

    @Test func aCodeExpiresAfterFiveMinutes() throws {
        desk.showCode(now: start)
        let old = try code()
        #expect(throws: RequestError.wrongCode) { try desk.submit(code: old, name: "a", now: start + 300) }
        desk.tick(now: start + 299)
        #expect(try code() == old)
        desk.tick(now: start + 300)
        #expect(try code() != old)
    }

    @Test func wrongCodesAndTicketsAreRefused() throws {
        #expect(throws: RequestError.wrongCode) { try desk.submit(code: "", name: "a", now: start) }
        desk.showCode(now: start)
        for wrong in ["", "x", try code() + "x", String(try code().dropLast())] {
            #expect(throws: RequestError.wrongCode) { try desk.submit(code: wrong, name: "a", now: start) }
        }
        let request = try desk.submit(code: code(), name: "a", now: start)
        desk.allow(request, now: start)
        #expect(throws: RequestError.wrongCode) { try desk.collect(ticket: "x", now: start) }
        #expect(try desk.collect(ticket: request.ticket, now: start) == .allowed(name: "a"))
    }

    @Test func nothingIsAllowedWithoutAClickInTime() throws {
        desk.showCode(now: start)
        let late = try desk.submit(code: code(), name: "a", now: start)
        desk.allow(late, now: start + 120)
        #expect(throws: RequestError.wrongCode) { try desk.collect(ticket: late.ticket, now: start + 120) }
        desk.tick(now: start + 120)

        let denied = try desk.submit(code: code(), name: "a", now: start + 121)
        // A click meant for the earlier question changes nothing.
        desk.allow(late, now: start + 122)
        #expect(try desk.collect(ticket: denied.ticket, now: start + 122) == .waiting)
        desk.deny(denied, now: start + 123)
        desk.allow(denied, now: start + 124)
        #expect(try desk.collect(ticket: denied.ticket, now: start + 124) == .denied)
    }

    @Test func closingTheWindowEndsEverything() throws {
        desk.showCode(now: start)
        let unused = try code()
        desk.close()
        #expect(throws: RequestError.wrongCode) { try desk.submit(code: unused, name: "a", now: start) }
        desk.showCode(now: start)
        let request = try desk.submit(code: code(), name: "a", now: start)
        desk.close()
        #expect(try desk.collect(ticket: request.ticket, now: start) == .denied)
    }

    @Test func namesFromThePhoneArePlainAndShort() {
        #expect(PairingDesk.cleaned("Sam’s iPhone 17") == "Sam’s iPhone 17")
        #expect(PairingDesk.cleaned("a\n\u{202E}<b>\u{0}") == "ab")
        #expect(PairingDesk.cleaned(" \n") == "iPhone")
        #expect(PairingDesk.cleaned(String(repeating: "x", count: 999)).count == 30)
    }
}

/// Stands in for the Keychain.
final class FakeStore: Sendable {
    struct State {
        var data: Data?
        var fails = false
    }
    let state = OSAllocatedUnfairLock(initialState: State())

    var store: PhoneStore {
        PhoneStore(
            load: { [state] in
                try state.withLock {
                    if $0.fails { throw PhoneStore.Failed(status: -1) }
                    return $0.data
                }
            },
            save: { [state] data in
                try state.withLock {
                    if $0.fails { throw PhoneStore.Failed(status: -1) }
                    $0.data = data
                }
            })
    }
}

@MainActor
struct PhoneListTests {
    private let fake = FakeStore()

    @Test func aPhoneIsRememberedAfterARestart() throws {
        let key = try PhoneList(store: fake.store).add(name: "iPhone")
        #expect(key.count == 43)
        let list = PhoneList(store: fake.store)
        #expect(list.phone(withKey: key)?.name == "iPhone")
        for wrong in ["", key + "x", String(key.dropLast()), Secret.random(bytes: 32)] {
            #expect(list.phone(withKey: wrong) == nil)
        }
    }

    @Test func theKeyItselfIsNeverStored() throws {
        let key = try PhoneList(store: fake.store).add(name: "iPhone")
        let saved = try #require(fake.state.withLock { $0.data })
        let text = String(decoding: saved, as: UTF8.self)
        #expect(!text.contains(key))
        #expect(!text.contains(Data(key.utf8).base64EncodedString()))
        #expect(text.contains(Secret.hash(key).base64EncodedString().replacingOccurrences(of: "/", with: "\\/")))
    }

    @Test func aRemovedPhoneStaysOut() throws {
        let list = PhoneList(store: fake.store)
        let first = try list.add(name: "iPhone"), second = try list.add(name: "iPhone")
        #expect(list.phones.map(\.name) == ["iPhone", "iPhone 2"])
        list.remove(try #require(list.phone(withKey: first)).id)
        #expect(list.phone(withKey: first) == nil && list.phone(withKey: second) != nil)
        let later = PhoneList(store: fake.store)
        #expect(later.phone(withKey: first) == nil && later.phones.count == 1)
    }

    @Test func aLockedKeychainNeverLosesTheList() throws {
        let key = try PhoneList(store: fake.store).add(name: "iPhone")
        fake.state.withLock { $0.fails = true }
        let list = PhoneList(store: fake.store)
        #expect(list.phone(withKey: key) == nil)
        #expect(throws: (any Error).self) { try list.add(name: "iPad") }
        fake.state.withLock { $0.fails = false }
        #expect(list.phone(withKey: key) != nil)
        _ = try list.add(name: "iPad")
        #expect(PhoneList(store: fake.store).phones.map(\.name) == ["iPhone", "iPad"])
    }

    @Test func removingWorksAtOnceEvenIfItCanNotBeSaved() throws {
        let list = PhoneList(store: fake.store)
        let key = try list.add(name: "iPhone")
        fake.state.withLock { $0.fails = true }
        list.remove(list.phones[0].id)
        #expect(list.phone(withKey: key) == nil && list.hasSaveProblem)
    }

    /// Uses its own Keychain item and deletes it again.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["THUMBDESK_REAL_KEYCHAIN"] == "1"))
    func theRealKeychainWorks() throws {
        let service = "app.thumbdesk.test.\(UUID().uuidString)"
        defer {
            SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: service] as CFDictionary)
        }
        let store = PhoneStore.keychain(service: service)
        #expect(try store.load() == nil)
        let key = try PhoneList(store: store).add(name: "iPhone")
        _ = try PhoneList(store: store).add(name: "iPad")
        #expect(PhoneList(store: store).phone(withKey: key)?.name == "iPhone")
    }
}
