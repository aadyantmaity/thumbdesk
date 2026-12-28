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
    /// What the QR code holds. The code comes after `#`, which browsers never send to a server.
    public var link: URL? {
        guard case .showing(let code, _) = pairing.stage, let port, let address else { return nil }
        return URL(string: "http://\(address):\(port)/#c=\(code)")
    }

    /// False if there is no private network, for example without Wi-Fi.
    public var isReachable: Bool { address != nil }
    public let pairing = PairingDesk()
    public let phones: PhoneList
    /// Called when a phone sent the right code and someone has to decide.
    @ObservationIgnored public var onRequest: (() -> Void)?
    @ObservationIgnored public weak var testScreen: (any SpeedTestScreen)?

    private var port: UInt16?
    private var address: String?
    @ObservationIgnored private let capturer: ScreenCapturer
    public let controlPermission: ControlPermission
    /// Called when a phone connects but can not use the mouse yet.
    @ObservationIgnored public var onMissingControl: (() -> Void)?
    @ObservationIgnored private let mouse: MouseController
    @ObservationIgnored private let keyboard: KeyboardController
    @ObservationIgnored private let findField: @MainActor () async -> TextField?
    @ObservationIgnored private let desktop: Desktop
    @ObservationIgnored private var apps: AppReporter?
    @ObservationIgnored private var focusWatch: Task<Void, Never>?
    @ObservationIgnored private var server: WebServer?
    @ObservationIgnored private var phoneID: UUID?
    @ObservationIgnored private var codeTimer: Task<Void, Never>?
    @ObservationIgnored private var isUpdatingAddresses = false
    @ObservationIgnored private var needsAddressUpdate = false
    @ObservationIgnored private var session: PeerSession?
    @ObservationIgnored private var network: NWPathMonitor?
    @ObservationIgnored private let log = Logger(subsystem: "app.thumbdesk.mac", category: "stream")

    /// With `isDryRun`, the phone's input is only logged, by kind.
    public convenience init(capturer: ScreenCapturer, isDryRun: Bool = false) {
        let finder = TextFieldFinder()
        self.init(
            capturer: capturer, store: .keychain(),
            mouse: MouseController(system: MousePoster.system(isDryRun: isDryRun)),
            keyboard: KeyboardController(system: KeyboardPoster.system(isDryRun: isDryRun)),
            findField: { await finder.find() }, desktop: .real(isDryRun: isDryRun),
            controlPermission: isDryRun ? ControlPermission(check: { true }) : ControlPermission())
    }

    init(
        capturer: ScreenCapturer, store: PhoneStore, mouse: MouseController,
        keyboard: KeyboardController, findField: @escaping @MainActor () async -> TextField?,
        desktop: Desktop,
        controlPermission: ControlPermission
    ) {
        self.capturer = capturer
        self.mouse = mouse
        self.keyboard = keyboard
        self.findField = findField
        self.desktop = desktop
        self.controlPermission = controlPermission
        phones = PhoneList(store: store)
        capturer.onStoppedByUser = { [weak self] in self?.disconnect() }
    }

    public func start(webDirectory: URL) async {
        guard state == .off || state == .failed else { return }
        state = .starting
        do {
            let page = try WebPage(directory: webDirectory)
            let limit = FailureLimit()
            let api = PhoneAPI(
                pair: { [weak self] in try await self.orFail().pair(code: $0, name: $1) },
                decision: { [weak self] in try await self.orFail().decision(ticket: $0) },
                offer: { [weak self] in try await self.orFail().accept(key: $0, offer: $1) })
            server = WebServer { RequestHandler(page: page, host: $0, limit: limit, api: api) }
            await updateAddresses()
            watchNetwork()
            state = .ready
        } catch {
            log.error("The phone page could not be read: \(error.localizedDescription, privacy: .public)")
            state = .failed
        }
    }

    public func disconnect() {
        letGo()
        stopReporting()
        session?.close()
        session = nil
        phoneID = nil
        isPhoneConnected = false
        endTest()
        capturer.stop(for: .phone)
    }

    /// Shows a new code, and replaces it when it expires, until `stopPairing()`.
    public func startPairing() {
        if pairing.stage == .closed { pairing.showCode() }
        codeTimer?.cancel()
        codeTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.pairing.tick()
            }
        }
    }

    /// Destroys the code, so nobody can use one that is no longer on screen.
    public func stopPairing() {
        codeTimer?.cancel()
        codeTimer = nil
        pairing.close()
    }

    /// Cuts the phone off at once. It needs a new code to come back.
    public func remove(_ phone: ApprovedPhone) {
        phones.remove(phone.id)
        if phoneID == phone.id { disconnect() }
    }

    private func pair(code: String, name: String) throws -> PhoneAPI.Ticket {
        let request = try pairing.submit(code: code, name: name)
        onRequest?()
        return PhoneAPI.Ticket(ticket: request.ticket, number: request.number)
    }

    private func decision(ticket: String) throws -> PhoneAPI.Decision {
        switch try pairing.collect(ticket: ticket) {
        case .waiting: return PhoneAPI.Decision(state: "waiting")
        case .denied: return PhoneAPI.Decision(state: "denied")
        case .allowed(let name):
            return PhoneAPI.Decision(state: "allowed", key: try phones.add(name: name))
        }
    }

    /// A new phone replaces the old one only if it can be answered.
    private func accept(key: String, offer: String) async throws -> String {
        guard let phone = phones.phone(withKey: key) else { throw RequestError.wrongKey }
        capturer.refreshPermission()
        guard !capturer.state.isMissingAccess else { throw RequestError.permission }
        let new = PeerSession(frames: capturer.frames) { [weak self] session, event in
            self?.handle(event, from: session)
        }
        do {
            let answer = try await new.answer(offer)
            // The phone may have been removed in the meantime.
            guard phones.contains(phone.id) else { throw RequestError.wrongKey }
            session?.close()
            letGo()
            stopReporting()
            endTest()
            session = new
            phoneID = phone.id
            isPhoneConnected = false
            phones.markUsed(phone.id)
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
            // Nobody is about to scan the code any more.
            if case .showing = pairing.stage { pairing.close() }
            updateControl(of: session)
            if !controlPermission.isAllowed { onMissingControl?() }
            Task { await logEncoder(of: session) }
            Task { await logNumbers(of: session) }
        case .message(let message): handle(message, from: session)
        case .ended: disconnect()
        }
    }

    private func handle(_ message: PhoneMessage, from session: PeerSession) {
        switch message {
        case .mouse(let command):
            guard isPhoneConnected, controlPermission.isAllowed else { return }
            mouse.handle(command)
            // The phone keeps the cursor in view.
            if case .moveBy = command {
                let place = mouse.position
                session.send(Data(#"{"v":1,"t":"cursor","x":\#(place.x),"y":\#(place.y)}"#.utf8))
            }
        case .key(let command):
            guard isPhoneConnected, controlPermission.isAllowed else { return }
            keyboard.handle(command)
        case .typing(let isOn):
            focusWatch?.cancel()
            focusWatch = isOn ? Task { await watchFocus(for: session) } : nil
        case .apps:
            guard isPhoneConnected else { return }
            if apps == nil { apps = AppReporter(desktop: desktop) { [weak session] in session?.send($0) } }
            apps?.report()
        case .activate(let id):
            guard isPhoneConnected, controlPermission.isAllowed,
                let app = desktop.apps().first(where: { $0.id == id })
            else { return }
            desktop.activate(app)
        case .mac(let action):
            guard isPhoneConnected, controlPermission.isAllowed else { return }
            run(action)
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

    /// Nothing may stay pressed, or be typed later, when the phone is gone.
    private func letGo() {
        mouse.release()
        keyboard.stop()
        focusWatch?.cancel()
        focusWatch = nil
    }

    private func stopReporting() {
        apps?.stop()
        apps = nil
    }

    private func run(_ action: MacAction) {
        switch action {
        case .lock: keyboard.handle(.character("q", [.control, .command]))
        case .sleep:
            // Says goodbye first. Otherwise the phone waits for a Mac that does not answer.
            disconnect()
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                desktop.run(.sleep)
            }
        default: desktop.run(action)
        }
    }

    /// While the phone's keyboard is open, says where the text goes, so the phone can show it.
    private func watchFocus(for session: PeerSession) async {
        var last: FocusMessage?
        while !Task.isCancelled, session === self.session {
            if controlPermission.isAllowed {
                let field = await findField()
                guard !Task.isCancelled, session === self.session else { return }
                let message = FocusMessage(field: field, display: mouse.display, pointer: mouse.pointer)
                if message != last { session.send(message.data) }
                last = message
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    private func use(_ settings: StreamSettings) {
        capturer.quality = CaptureQuality(maxLongSide: settings.size, fps: settings.fps)
        session?.use(settings)
    }

    private func updateControl(of session: PeerSession) {
        controlPermission.refresh()
        session.isControlAllowed = controlPermission.isAllowed
        if !controlPermission.isAllowed { letGo() }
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
            updateControl(of: session)
            if let report = await session.report() { log.notice("\(report, privacy: .public)") }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// The Mac's address changes when it joins another network.
    private func watchNetwork() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor in await self?.updateAddresses() }
        }
        monitor.start(queue: .main)
        network = monitor
    }

    private func updateAddresses() async {
        needsAddressUpdate = true
        guard !isUpdatingAddresses, let server else { return }
        isUpdatingAddresses = true
        while needsAddressUpdate {
            needsAddressUpdate = false
            let wanted = LocalAddress.current()
            await server.listen(on: wanted)
            address = wanted.first { server.addresses.contains($0) }
            port = server.port
        }
        isUpdatingAddresses = false
    }
}

extension Optional where Wrapped == PhoneHost {
    fileprivate func orFail() throws -> PhoneHost {
        guard let self else { throw RequestError.failed }
        return self
    }
}
