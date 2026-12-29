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

extension PairingDesk {
    fileprivate func submit(code: String, name: String, now: Date) throws -> String {
        try submit(name: name, now: now) { $0 == code }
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

    private let key = Data(repeating: 7, count: 32)

    @Test func aPhoneIsRememberedAfterARestart() throws {
        let id = try PhoneList(store: fake.store).add(name: "iPhone", key: key).id.uuidString
        let list = PhoneList(store: fake.store)
        #expect(list.phone(withID: id)?.name == "iPhone" && list.phone(withID: id)?.key == key)
        for wrong in ["", id + "x", UUID().uuidString] { #expect(list.phone(withID: wrong) == nil) }
    }

    /// Their keys were sent over the network, so someone may have copied them.
    @Test func phonesFromBefore04HaveToBeAddedAgain() throws {
        let old = #"[{"id":"\#(UUID())","name":"iPhone","keyHash":"AAAA","added":1,"lastUsed":2}]"#
        fake.state.withLock { $0.data = Data(old.utf8) }
        let list = PhoneList(store: fake.store)
        #expect(list.canBeRead && list.phones.isEmpty && list.needsPhonesAgain)
        #expect(PhoneList(store: fake.store).needsPhonesAgain, "nobody may have seen it yet")
        _ = try list.add(name: "iPhone", key: key)
        let later = PhoneList(store: fake.store)
        #expect(later.phones.count == 1 && !later.needsPhonesAgain)
    }

    @Test func aRemovedPhoneStaysOut() throws {
        let list = PhoneList(store: fake.store)
        let first = try list.add(name: "iPhone", key: key).id, second = try list.add(name: "iPhone", key: key).id
        #expect(list.phones.map(\.name) == ["iPhone", "iPhone 2"])
        list.remove(first)
        #expect(list.phone(withID: first.uuidString) == nil && list.phone(withID: second.uuidString) != nil)
        #expect(PhoneList(store: fake.store).phones.map(\.id) == [second])
    }

    @Test func aLockedKeychainNeverLosesTheList() throws {
        let id = try PhoneList(store: fake.store).add(name: "iPhone", key: key).id.uuidString
        fake.state.withLock { $0.fails = true }
        let list = PhoneList(store: fake.store)
        #expect(list.phone(withID: id) == nil)
        #expect(throws: (any Error).self) { try list.add(name: "iPad", key: key) }
        fake.state.withLock { $0.fails = false }
        #expect(list.phone(withID: id) != nil)
        _ = try list.add(name: "iPad", key: key)
        #expect(PhoneList(store: fake.store).phones.map(\.name) == ["iPhone", "iPad"])
    }

    @Test func removingWorksAtOnceEvenIfItCanNotBeSaved() throws {
        let list = PhoneList(store: fake.store)
        let id = try list.add(name: "iPhone", key: key).id
        fake.state.withLock { $0.fails = true }
        list.remove(id)
        #expect(list.phones.isEmpty && list.hasSaveProblem)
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
        let id = try PhoneList(store: store).add(name: "iPhone", key: key).id
        _ = try PhoneList(store: store).add(name: "iPad", key: key)
        #expect(PhoneList(store: store).phone(withID: id.uuidString)?.name == "iPhone")
    }
}
