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

    private func expectRefused(_ code: String, as error: RequestError = .wrongCode, at now: Date? = nil) {
        #expect(throws: error) { try desk.submit(code: code, name: "a", now: now ?? start) }
    }

    /// A code that is certainly wrong.
    private func wrong() throws -> String { try code() == "0000" ? "1111" : "0000" }

    @Test func theCodeAddsOnePhone() throws {
        desk.open(now: start)
        let right = try code()
        #expect(right.count == 4 && Int(right) != nil)
        #expect(PairingDesk.cleaned("a" + String(repeating: "\u{301}", count: 8000)).unicodeScalars.count <= 30)
        #expect(try desk.submit(code: right, name: "iPad\n", now: start + 299) == "iPad")
        #expect(desk.stage == .added(name: "iPad"))
        expectRefused(right, at: start + 299)
    }

    @Test func aCodeEndsAfterFiveMinutes() throws {
        desk.open(now: start)
        let old = try code()
        desk.tick(now: start + 299)
        #expect(try code() == old)
        expectRefused(old, at: start + 300)
        desk.tick(now: start + 300)
        guard case .showing(_, let expires) = desk.stage else { return #expect(Bool(false)) }
        #expect(expires == start + 600)
    }

    @Test func onlyTheWholeCodeIsRight() throws {
        expectRefused("")
        desk.open(now: start)
        for almost in ["", try code() + "0", String(try code().dropLast()), " " + (try code())] {
            expectRefused(almost)
        }
        _ = try desk.submit(code: code(), name: "a", now: start)
    }

    @Test func guessingIsStoppedForEveryone() throws {
        desk.open(now: start)
        for _ in 1..<PairingDesk.maxWrongTries { expectRefused(try wrong()) }
        // A new code after 5 minutes gives no new tries.
        desk.tick(now: start + 300)
        let right = try code()
        expectRefused(try wrong(), at: start + 301)
        #expect(desk.stage == .blocked)
        expectRefused(right, as: .tooMany, at: start + 301)
        desk.tick(now: start + 9999)
        #expect(desk.stage == .blocked, "only someone at the Mac can go on")
        desk.open(now: start + 9999)
        _ = try desk.submit(code: code(), name: "a", now: start + 9999)
    }

    @Test func nothingWorksWhileTheWindowIsClosed() throws {
        desk.open(now: start)
        let unused = try code()
        desk.close()
        expectRefused(unused)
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
