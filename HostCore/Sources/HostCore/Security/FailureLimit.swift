import Foundation
import os

/// Stops an address that keeps sending wrong codes or keys.
final class FailureLimit: Sendable {
    /// Fewer than the wrong tries that all addresses share, so one can not stop the owner.
    static let allowed = 5
    static let period: TimeInterval = 5 * 60
    static let maxAddresses = 500

    private let failures = OSAllocatedUnfairLock(initialState: [String: [Date]]())

    /// Counts a try as wrong before it is checked, so many at once can not get past the limit.
    /// False if the address has to wait.
    func begin(_ address: String, now: Date = .now) -> Bool {
        failures.withLock { failures in
            let recent = (failures[address] ?? []).filter { now.timeIntervalSince($0) < Self.period }
            guard recent.count < Self.allowed else { return false }
            failures[address] = recent + [now]
            if failures.count > Self.maxAddresses,
                // Forgets the address that has been quiet the longest, to keep the list small.
                let oldest = failures.min(by: { ($0.value.last ?? now) < ($1.value.last ?? now) })
            {
                failures[oldest.key] = nil
            }
            return true
        }
    }

    /// The try was not a wrong code or key after all.
    func takeBack(_ address: String) {
        failures.withLock { _ = $0[address]?.popLast() }
    }

    func recordSuccess(_ address: String) {
        failures.withLock { $0[address] = nil }
    }
}
