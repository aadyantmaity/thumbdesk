import Foundation
import os

/// Stops an address that keeps sending wrong codes or keys.
final class FailureLimit: Sendable {
    static let allowed = 10
    static let period: TimeInterval = 5 * 60
    static let maxAddresses = 500

    private let failures = OSAllocatedUnfairLock(initialState: [String: [Date]]())

    func isBlocked(_ address: String, now: Date = .now) -> Bool {
        failures.withLock { failures in
            (failures[address] ?? []).filter { now.timeIntervalSince($0) < Self.period }.count
                >= Self.allowed
        }
    }

    func recordFailure(_ address: String, now: Date = .now) {
        failures.withLock { failures in
            let recent = (failures[address] ?? []).filter { now.timeIntervalSince($0) < Self.period }
            failures[address] = (recent + [now]).suffix(Self.allowed)
            guard failures.count > Self.maxAddresses else { return }
            // Forgets the address that has been quiet the longest, to keep the list small.
            if let oldest = failures.min(by: { ($0.value.last ?? now) < ($1.value.last ?? now) }) {
                failures[oldest.key] = nil
            }
        }
    }

    func recordSuccess(_ address: String) {
        failures.withLock { $0[address] = nil }
    }
}
