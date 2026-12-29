import Foundation
import Observation
import Security

public struct ApprovedPhone: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    /// The phone has the same key. Neither ever sends it.
    let key: Data
    public let added: Date
    public internal(set) var lastUsed: Date
}

/// Where the list is kept. Nil means that nothing was saved yet.
struct PhoneStore: Sendable {
    var load: @Sendable () throws -> Data?
    var save: @Sendable (Data) throws -> Void

    struct Failed: Error { var status: OSStatus }

    static func keychain(service: String = "app.thumbdesk.mac.phones") -> PhoneStore {
        let item: @Sendable () -> [CFString: Any] = {
            [
                kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                kSecAttrAccount: "approved-phones", kSecAttrSynchronizable: false,
            ]
        }
        return PhoneStore(
            load: {
                var query = item()
                query[kSecReturnData] = true
                var result: CFTypeRef?
                let status = SecItemCopyMatching(query as CFDictionary, &result)
                if status == errSecItemNotFound { return nil }
                guard status == errSecSuccess, let data = result as? Data else {
                    throw Failed(status: status)
                }
                return data
            },
            save: { data in
                let change = [kSecValueData: data] as CFDictionary
                var status = SecItemUpdate(item() as CFDictionary, change)
                if status == errSecItemNotFound {
                    var new = item()
                    new[kSecValueData] = data
                    new[kSecAttrLabel] = "Thumbdesk approved phones"
                    status = SecItemAdd(new as CFDictionary, nil)
                }
                guard status == errSecSuccess else { throw Failed(status: status) }
            })
    }
}

/// The phones that may connect without a new code.
@MainActor
@Observable
public final class PhoneList {
    public private(set) var phones: [ApprovedPhone] = []
    /// Phones from an older version were left out, and somebody should hear about it once.
    public private(set) var needsPhonesAgain = false
    /// True if the last change could not be saved.
    public private(set) var hasSaveProblem = false

    @ObservationIgnored private let store: PhoneStore
    @ObservationIgnored private var isLoaded = false

    init(store: PhoneStore) {
        self.store = store
        try? load()
    }

    /// If the Keychain can not be read, nothing may be saved, or the old list would be lost.
    private func load() throws {
        guard !isLoaded else { return }
        if let data = try store.load() {
            let saved = try JSONDecoder().decode([Saved].self, from: data)
            phones = saved.compactMap(\.phone)
            if phones.count < saved.count {
                needsPhonesAgain = true
                try? save(phones)
            }
        }
        isLoaded = true
    }

    /// Phones from before version 0.4 sent their key over the network, so they have to be added again.
    private struct Saved: Decodable {
        var phone: ApprovedPhone?
        init(from decoder: any Decoder) { phone = try? ApprovedPhone(from: decoder) }
    }

    private func save(_ new: [ApprovedPhone]) throws {
        do {
            try store.save(try JSONEncoder().encode(new))
            hasSaveProblem = false
        } catch {
            hasSaveProblem = true
            throw error
        }
    }

    func add(name: String, key: Data, now: Date = .now) throws -> ApprovedPhone {
        try load()
        let phone = ApprovedPhone(
            id: UUID(), name: freeName(for: name), key: key, added: now, lastUsed: now)
        try save(phones + [phone])
        phones.append(phone)
        return phone
    }

    /// False while the Keychain gives an error. Then nobody can say that a key is wrong.
    public var canBeRead: Bool {
        try? load()
        return isLoaded
    }

    func phone(withID id: String) -> ApprovedPhone? {
        try? load()
        return phones.first { $0.id.uuidString == id }
    }

    func contains(_ id: UUID) -> Bool { phones.contains { $0.id == id } }

    func markUsed(_ id: UUID, now: Date = .now) {
        guard let index = phones.firstIndex(where: { $0.id == id }) else { return }
        phones[index].lastUsed = now
        try? save(phones)
    }

    /// Takes effect at once, even if saving fails.
    func remove(_ id: UUID) {
        phones.removeAll { $0.id == id }
        try? save(phones)
    }

    /// Safari does not say what the owner calls the phone, so several would all be "iPhone".
    private func freeName(for name: String) -> String {
        let taken = Set(phones.map(\.name))
        guard taken.contains(name) else { return name }
        return (2...).lazy.map { "\(name) \($0)" }.first { !taken.contains($0) }!
    }
}
