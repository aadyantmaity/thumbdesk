import Foundation
import Network
import Observation
import os

/// Shows things on the Mac's screen for the speed test.
@MainActor
public protocol SpeedTestScreen: AnyObject {
    /// Changes the color of a small square and says where it is. Odd is magenta, even is green.
    func flash(isOdd: Bool) -> MarkerPosition?
    func setTestPage(visible: Bool)
    func hideAll()
}

/// Lets one phone at a time see the screen.
@MainActor
@Observable
public final class PhoneHost {
    public enum State: Equatable, Sendable { case off, starting, ready, failed }

    public private(set) var state: State = .off
    public private(set) var isPhoneConnected = false
    /// What the QR code holds. The key comes after `#`, which browsers never send to a server.
    public var link: URL? {
        guard let port, let address else { return nil }
        return URL(string: "http://\(address):\(port)/#k=\(key.text)")
    }

    @ObservationIgnored public weak var testScreen: (any SpeedTestScreen)?

    private var port: UInt16?
    private var address: String?
    @ObservationIgnored private let capturer: ScreenCapturer
    @ObservationIgnored let key = ViewKey()
    @ObservationIgnored private let server = WebServer()
    @ObservationIgnored private var session: PeerSession?
    @ObservationIgnored private var network: NWPathMonitor?
    @ObservationIgnored private let log = Logger(subsystem: "app.thumbdesk.mac", category: "stream")

    public init(capturer: ScreenCapturer) {
        self.capturer = capturer
        capturer.onStoppedByUser = { [weak self] in self?.disconnect() }
    }

    public func start(webDirectory: URL) async {
        guard state == .off || state == .failed else { return }
        state = .starting
        do {
            let handler = RequestHandler(page: try WebPage(directory: webDirectory), key: key) {
                [weak self] offer in
                guard let self else { throw OfferError.failed }
                return try await self.accept(offer)
            }
            port = try await server.start(handler: handler)
            watchNetwork()
            state = .ready
        } catch {
            log.error("The web server did not start: \(error.localizedDescription, privacy: .public)")
            state = .failed
        }
    }

    public func disconnect() {
        session?.close()
        session = nil
        isPhoneConnected = false
        endTest()
        capturer.stop(for: .phone)
    }

    /// The offer already carried the right key. A new phone replaces the old one only if it can be answered.
    private func accept(_ offer: String) async throws -> String {
        capturer.refreshPermission()
        guard !capturer.state.isMissingAccess else { throw OfferError.permission }
        let new = PeerSession(frames: capturer.frames) { [weak self] session, event in
            self?.handle(event, from: session)
        }
        do {
            let answer = try await new.answer(offer)
            session?.close()
            endTest()
            session = new
            isPhoneConnected = false
            capturer.start(for: .phone)
            return answer
        } catch {
            new.close()
            throw error
        }
    }

    private func handle(_ event: PeerSession.Event, from session: PeerSession) {
        guard session === self.session else { return }
        switch event {
        case .connected:
            isPhoneConnected = true
            Task { await logEncoder(of: session) }
            Task { await logNumbers(of: session) }
        case .message(let message): handle(message, from: session)
        case .ended: disconnect()
        }
    }

    private func handle(_ message: PhoneMessage, from session: PeerSession) {
        switch message {
        case .flash(let number):
            if let position = testScreen?.flash(isOdd: number % 2 == 1) { session.send(position.message) }
        case .test(let isOn):
            if isOn { testScreen?.setTestPage(visible: true) } else { endTest() }
        case .tune(let settings):
            log.notice(
                "Settings: \(settings.size) wide, \(settings.fps) fps, \(settings.mbps) Mbps")
            use(settings)
        case .view(let region): capturer.quality.region = region
        case .result(let result):
            log.notice(
                "Result: \(result.label, privacy: .public): delay \(result.middle, format: .fixed(precision: 0)) ms, worst \(result.worst, format: .fixed(precision: 0)), missed \(result.missed), \(result.fps, format: .fixed(precision: 1)) fps, \(result.mbps, format: .fixed(precision: 1)) Mbps, rtt \(result.rtt, format: .fixed(precision: 0)), dropped \(result.dropped), uneven by \(result.uneven, format: .fixed(precision: 0)) ms")
        }
    }

    private func use(_ settings: StreamSettings) {
        capturer.quality = CaptureQuality(maxLongSide: settings.size, fps: settings.fps)
        session?.use(settings)
    }

    /// Clears the test from the Mac's screen and goes back to the normal settings.
    private func endTest() {
        testScreen?.hideAll()
        use(.standard)
    }

    private func logEncoder(of session: PeerSession) async {
        for _ in 1...10 {
            try? await Task.sleep(for: .seconds(1))
            guard session === self.session else { return }
            if let encoder = await session.encoder() {
                let hardware = encoder.isHardware.map { $0 ? "yes" : "no" } ?? "unknown"
                log.notice(
                    "Encoder: \(encoder.name, privacy: .public), hardware: \(hardware, privacy: .public)")
                return
            }
        }
    }

    private func logNumbers(of session: PeerSession) async {
        while session === self.session {
            if let report = await session.report() { log.notice("\(report, privacy: .public)") }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// The Mac's address changes when it joins another network.
    private func watchNetwork() {
        address = LocalAddress.current()
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor in self?.address = LocalAddress.current() }
        }
        monitor.start(queue: .main)
        network = monitor
    }
}
