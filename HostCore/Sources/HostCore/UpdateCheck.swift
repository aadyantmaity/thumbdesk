import Foundation
import Observation

/// Asks GitHub once a day which version is the newest, so the menu can offer it. It never downloads or
/// installs anything.
@MainActor
@Observable
public final class UpdateCheck {
    /// Always this page, whatever the answer says.
    public static let page = URL(string: "https://github.com/aadyantmaity/lapkite/releases/latest")!
    static let day: Duration = .seconds(24 * 60 * 60)
    /// Without internet, for example right after login.
    static let retry: Duration = .seconds(60 * 60)

    /// On unless somebody turns it off.
    public var isOn: Bool {
        didSet {
            defaults.set(!isOn, forKey: Self.key)
            restart()
        }
    }
    /// The newer version, such as "0.5.0". Nil if this is the newest, or if nobody knows.
    public private(set) var newVersion: String?

    private static let key = "skipsUpdateCheck"
    @ObservationIgnored private let current: String
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let fetch: @Sendable () async throws -> Data
    @ObservationIgnored private let wait: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var loop: Task<Void, Never>?

    public convenience init(info: AppInfo) {
        self.init(
            current: info.version ?? "", defaults: .standard, fetch: Self.askGitHub,
            wait: { try await Task.sleep(for: $0) })
    }

    init(
        current: String, defaults: UserDefaults, fetch: @escaping @Sendable () async throws -> Data,
        wait: @escaping @Sendable (Duration) async throws -> Void
    ) {
        self.current = current
        self.defaults = defaults
        self.fetch = fetch
        self.wait = wait
        isOn = !defaults.bool(forKey: Self.key)
    }

    public func start() { restart() }

    private func restart() {
        loop?.cancel()
        loop = nil
        guard isOn else { return newVersion = nil }
        loop = Task { [weak self, wait] in
            while !Task.isCancelled {
                guard let pause = await self?.check() else { return }
                do { try await wait(pause) } catch { return }
            }
        }
    }

    /// Returns how long to wait before the next time.
    private func check() async -> Duration {
        do {
            let release = try JSONDecoder().decode(Release.self, from: try await fetch())
            // It may have been turned off meanwhile.
            guard !Task.isCancelled else { return Self.day }
            newVersion = Self.newer(release.tag_name, than: current)
            return Self.day
        } catch {
            return Self.retry
        }
    }

    private struct Release: Decodable { var tag_name: String }

    /// The version in a tag such as "v0.5.0", if it is newer. The text goes into the menu, so nothing
    /// but numbers is accepted.
    static func newer(_ tag: String, than current: String) -> String? {
        let name = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard let new = numbers(name), let old = numbers(current) else { return nil }
        let length = max(new.count, old.count)
        func filled(_ numbers: [Int]) -> [Int] { numbers + Array(repeating: 0, count: length - numbers.count) }
        return filled(old).lexicographicallyPrecedes(filled(new)) ? name : nil
    }

    private static func numbers(_ version: String) -> [Int]? {
        guard version.wholeMatch(of: /[0-9]{1,5}(\.[0-9]{1,5}){1,3}/) != nil else { return nil }
        return version.split(separator: ".").compactMap { Int($0) }
    }

    private static func askGitHub() async throws -> Data {
        // Keeps no cookies and no cache.
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/aadyantmaity/lapkite/releases/latest")!)
        request.timeoutInterval = 20
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}
