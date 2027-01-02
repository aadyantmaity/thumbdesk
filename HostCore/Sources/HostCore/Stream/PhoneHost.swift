import AppKit
import Network
import Observation
import os

/// Shows things on the Mac's screen for the speed test.
@MainActor
public protocol SpeedTestScreen: AnyObject {
    /// Changes the color of a small square and says where it is. Odd is magenta, even is green.
    func flash(isOdd: Bool, display: CGDirectDisplayID) -> MarkerPosition?
    func showTestPage(display: CGDirectDisplayID)
    func hideAll()
}

/// Lets one phone at a time see the screen.
@MainActor
@Observable
public final class PhoneHost {
    public enum State: Equatable, Sendable { case off, starting, ready, failed }

    public private(set) var state: State = .off
    public private(set) var isPhoneConnected = false
    public var connectedPhone: ApprovedPhone? {
        isPhoneConnected ? phones.phones.first { $0.id == phoneID } : nil
    }
    /// The phone opened the Tailscale address, so it can also connect away from home.
    public var isConnectedThroughTailscale: Bool { isPhoneConnected && isOnTailscale }
    private var isOnTailscale = false
    /// What to open on the phone. Nil unless this network is allowed.
    public var address: String? { url(ips.first { !LocalAddress.isTailscale($0) }) }
    /// The same for anywhere, if the Mac uses Tailscale. The phone needs it too.
    public var tailscaleAddress: String? { url(ips.first(where: LocalAddress.isTailscale)) }

    private func url(_ ip: String?) -> String? {
        guard let port, let ip else { return nil }
        return "http://\(ip):\(port)"
    }

    public let pairing = PairingDesk()
    public let phones: PhoneList
    @ObservationIgnored public weak var testScreen: (any SpeedTestScreen)?

    private var port: UInt16?
    /// The addresses in use, best first.
    private var ips: [String] = []
    @ObservationIgnored private let capturer: ScreenCapturer
    public let controlPermission: ControlPermission
    public let keepAwake: KeepAwake
    @ObservationIgnored private let isLocked: () -> Bool
    @ObservationIgnored private var sleepWatch: Task<Void, Never>?
    /// Called when a phone connects but can not use the mouse yet.
    @ObservationIgnored public var onMissingControl: (() -> Void)?
    @ObservationIgnored private let mouse: MouseController
    @ObservationIgnored private let keyboard: KeyboardController
    @ObservationIgnored private let findField: @MainActor () async -> TextField?
    @ObservationIgnored private let desktop: Desktop
    @ObservationIgnored private var menu: MenuReporter?
    @ObservationIgnored private var focusWatch: Task<Void, Never>?
    @ObservationIgnored private var server: WebServer?
    @ObservationIgnored private var pageID = ""
    private var phoneID: UUID?
    @ObservationIgnored private var phoneAddress = ""
    /// The phone that was connected last, from where, and until when.
    @ObservationIgnored private var lastPhone: (id: UUID, address: String, seen: ContinuousClock.Instant)?
    static let quietTime: Duration = .seconds(5 * 60)
    /// Called when a phone connects, so the Mac can show that someone sees its screen.
    @ObservationIgnored public var onConnected: ((ApprovedPhone) -> Void)?
    @ObservationIgnored private var handshake = Handshake()
    public let networks: NetworkAccess
    @ObservationIgnored private var networkWatch: NetworkWatch?
    @ObservationIgnored private var codeTimer: Task<Void, Never>?
    @ObservationIgnored private(set) var session: PeerSession?
    /// Counts connection attempts and disconnects, so an attempt can tell that it is out of date.
    @ObservationIgnored private var attempt = 0
    @ObservationIgnored private(set) var choice = PictureChoice()
    @ObservationIgnored private var startRate = StartRate()
    /// The speed test compares fixed settings.
    @ObservationIgnored private var isComparing = false
    @ObservationIgnored private var network: NWPathMonitor?
    @ObservationIgnored private let log = Logger(subsystem: "app.thumbdesk.mac", category: "stream")

    /// With `isDryRun`, the phone's input is only logged, by kind.
    public convenience init(capturer: ScreenCapturer, isDryRun: Bool = false) {
        let finder = TextFieldFinder()
        self.init(
            capturer: capturer, store: .keychain(),
            mouse: MouseController(system: MousePoster.system(isDryRun: isDryRun) { capturer.displays.bounds }),
            keyboard: KeyboardController(system: KeyboardPoster.system(isDryRun: isDryRun)),
            findField: { await finder.find() }, desktop: .real(isDryRun: isDryRun),
            controlPermission: isDryRun ? ControlPermission(check: { true }) : ControlPermission(),
            keepAwake: KeepAwake(system: .real, defaults: .standard),
            networks: NetworkAccess(system: .real, defaults: .standard), isLocked: MacStatus.isLocked)
    }

    init(
        capturer: ScreenCapturer, store: PhoneStore, mouse: MouseController,
        keyboard: KeyboardController, findField: @escaping @MainActor () async -> TextField?,
        desktop: Desktop,
        controlPermission: ControlPermission, keepAwake: KeepAwake, networks: NetworkAccess,
        isLocked: @escaping () -> Bool
    ) {
        self.capturer = capturer
        self.mouse = mouse
        self.keyboard = keyboard
        self.findField = findField
        self.desktop = desktop
        self.controlPermission = controlPermission
        self.keepAwake = keepAwake
        self.networks = networks
        self.isLocked = isLocked
        phones = PhoneList(store: store)
        capturer.onStoppedByUser = { [weak self] in self?.disconnect() }
    }

    public func start(webDirectory: URL) async {
        guard state == .off || state == .failed else { return }
        state = .starting
        do {
            let page = try WebPage(directory: webDirectory)
            pageID = page.id
            let limit = FailureLimit()
            server = WebServer { [weak self] host in
                let isTailscale = LocalAddress.isTailscale(String(host.prefix { $0 != ":" }))
                let api = PhoneAPI(
                    hello: { [weak self] in try await self.orFail().hello() },
                    pair: { [weak self] in try await self.orFail().pair($0, host: host) },
                    offer: { [weak self] in
                        try await self.orFail().accept($0, host: host, sender: $1, isOnTailscale: isTailscale)
                    })
                return RequestHandler(page: page, host: host, limit: limit, api: api)
            }
            updateAddresses()
            watchNetwork()
            watchSleep()
            state = .ready
        } catch {
            log.error("The phone page could not be read: \(error.localizedDescription, privacy: .public)")
            state = .failed
        }
    }

    public func disconnect() {
        attempt += 1
        disconnect(.ended)
        // Someone at the Mac wanted it gone, so its return is news.
        lastPhone = nil
    }

    private func disconnect(_ reason: PeerSession.Goodbye) {
        // An old connection that ends by itself must not stop the one that replaces it.
        if reason != .ended { attempt += 1 }
        letGo()
        stopReporting()
        rememberPhone()
        session?.close(reason)
        session = nil
        phoneID = nil
        isPhoneConnected = false
        keepAwake.isPhoneWatching = false
        // The preview must not stay as small as a weak connection made it.
        choice = PictureChoice()
        endTest()
        capturer.stop(for: .phone)
    }

    private func rememberPhone() {
        if isPhoneConnected, let phoneID { lastPhone = (phoneID, phoneAddress, .now) }
    }

    /// Returning to the page connects again, and an alert each time would soon be ignored.
    private func announce() {
        guard let phone = connectedPhone else { return }
        if let lastPhone, lastPhone.id == phone.id, lastPhone.address == phoneAddress,
            ContinuousClock.now - lastPhone.seen < Self.quietTime
        { return }
        onConnected?(phone)
    }

    /// Lets phones connect over the network the Mac is on now, or stops that and cuts them off.
    public func allowNetwork(_ isAllowed: Bool) {
        networks.set(isAllowed)
        updateAddresses()
        guard !isAllowed else { return }
        if isOnTailscale { attempt += 1 } else { disconnect() }
    }

    public func forgetOtherNetworks() {
        networks.forgetOthers()
        updateAddresses()
    }

    public var isMacLocked: Bool { isLocked() }

    /// Shows a new code, and replaces it when it expires, until `stopPairing()`.
    public func startPairing() {
        pairing.open()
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
        if phoneID == phone.id { disconnect(.removed) }
    }

    /// A request can still be on its way in when its network is turned off.
    private func isServed(_ host: String) -> Bool {
        server == nil || ips.contains(String(host.prefix { $0 != ":" }))
    }

    func hello() throws -> Hello { try handshake.hello() }

    func pair(_ request: PairRequest, host: String) throws -> PairAnswer {
        guard isServed(host) else { throw RequestError.failed }
        let link = try handshake.pairing(request, host: host)
        let name = try pairing.submit(name: request.name, isRight: link.isRight(code:))
        do {
            return link.answer(id: try phones.add(name: name, key: link.phoneKey).id)
        } catch {
            // Otherwise the Mac would say that the phone was added.
            pairing.close()
            throw error
        }
    }

    /// A new phone replaces the old one only if it can be answered.
    func accept(_ request: OfferRequest, host: String, sender: String = "", isOnTailscale: Bool = false) async throws -> OfferAnswer {
        guard isServed(host) else { throw RequestError.failed }
        // Saying that the key is wrong would make the phone ask for a new code.
        guard phones.canBeRead else { throw RequestError.failed }
        let known = phones.phone(withID: request.id)
        try handshake.accept(request, key: known?.key, host: host)
        guard let phone = known else { throw RequestError.wrongKey }
        capturer.refreshPermission()
        guard !capturer.state.isMissingAccess else { throw RequestError.permission }
        let new = PeerSession(frames: capturer.frames, startMbps: startRate.mbps(), pageID: pageID) { [weak self] session, event in
            self?.handle(event, from: session)
        }
        do {
            attempt += 1
            let mine = attempt
            let answer = try await new.answer(request.sdp)
            guard mine == attempt else { throw RequestError.failed }
            // The phone may have been removed in the meantime.
            guard phones.contains(phone.id) else { throw RequestError.wrongKey }
            session?.close(.replaced)
            letGo()
            stopReporting()
            rememberPhone()
            choice = PictureChoice()
            endTest()
            session = new
            phoneID = phone.id
            phoneAddress = sender
            self.isOnTailscale = isOnTailscale
            isPhoneConnected = false
            phones.markUsed(phone.id)
            keepAwake.turnScreenOn()
            capturer.start(for: .phone)
            return Handshake.answer(answer, to: request, key: phone.key)
        } catch {
            new.close()
            throw error
        }
    }

    private func handle(_ event: PeerSession.Event, from session: PeerSession) {
        guard session === self.session else { return }
        switch event {
        case .connected:
            // Also comes after a short break.
            guard !isPhoneConnected else { return }
            isPhoneConnected = true
            announce()
            keepAwake.isPhoneWatching = true
            // Nobody is about to enter the code any more.
            pairing.close()
            updateControl(of: session)
            if !controlPermission.isAllowed { onMissingControl?() }
            Task { await logEncoder(of: session) }
            Task { await logNumbers(of: session) }
        case .message(let message): handle(message, from: session)
        case .ended: disconnect(.ended)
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
        case .ping: session.send(Data(#"{"v":1,"t":"pong"}"#.utf8))
        case .typing(let isOn):
            focusWatch?.cancel()
            focusWatch = isOn ? Task { await watchFocus(for: session) } : nil
        case .menu:
            guard isPhoneConnected else { return }
            if menu == nil { menu = MenuReporter(desktop: desktop, displays: capturer.displays) { [weak session] in session?.send($0) } }
            menu?.report()
        case .volume(let level):
            guard isPhoneConnected, controlPermission.isAllowed else { return }
            desktop.setVolume(level)
        case .activate(let id):
            guard isPhoneConnected, controlPermission.isAllowed,
                let app = desktop.apps().first(where: { $0.id == id })
            else { return }
            desktop.activate(app)
        case .display(let id):
            guard isPhoneConnected, id != capturer.displays.current else { return }
            // A drag must not end on another display.
            mouse.release()
            guard capturer.show(display: id) else { return }
            // Otherwise the phone would not see the pointer at all.
            if controlPermission.isAllowed { mouse.handle(.moveTo(CGPoint(x: 0.5, y: 0.5))) }
            menu?.reportDisplays()
        case .mac(let action):
            guard isPhoneConnected, controlPermission.isAllowed else { return }
            run(action)
        case .flash(let number):
            if let position = testScreen?.flash(
                isOdd: number % 2 == 1, display: capturer.displays.current)
            { session.send(position.message) }
        case .test(let isOn):
            if isOn { testScreen?.showTestPage(display: capturer.displays.current) } else { endTest() }
        case .tune(let settings):
            log.notice(
                "Settings: \(settings.size) wide, \(settings.fps) fps, \(settings.mbps) Mbps")
            isComparing = true
            use(settings)
        case .mode(let mode):
            guard mode != choice.mode else { return }
            choice = PictureChoice(mode: mode)
            if !isComparing { use(choice.settings) }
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
        menu?.stop()
        menu = nil
    }

    private func run(_ action: MacAction) {
        switch action {
        case .lock: keyboard.handle(.character("q", [.control, .command]))
        case .sleep:
            // Says goodbye first. Otherwise the phone waits for a Mac that does not answer.
            disconnect(.asleep)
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
        // Keeps the part that the phone has zoomed in on.
        capturer.quality = CaptureQuality(
            maxLongSide: settings.size, fps: settings.fps, region: capturer.quality.region)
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
        isComparing = false
        capturer.quality.region = .full
        use(choice.settings)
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
        var secondsWithoutScreen = 0
        while session === self.session {
            updateControl(of: session)
            menu?.reportDisplays()
            guard !capturer.state.isMissingAccess else { return disconnect(.permission) }
            // The screen needs a moment to turn on for a phone that just connected.
            secondsWithoutScreen = capturer.state == .paused ? secondsWithoutScreen + 1 : 0
            session.status = MacStatus(locked: isLocked(), dark: secondsWithoutScreen > 3)
            if let report = await session.report(), session === self.session {
                log.notice("\(report.text, privacy: .public)")
                adapt(to: report.sample)
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func adapt(to sample: PictureSample) {
        startRate.remember(sample.target)
        guard !isComparing, choice.update(sample) else { return }
        let settings = choice.settings
        log.notice(
            "Picture: \(settings.size) wide, \(settings.fps) fps, for \(sample.target, format: .fixed(precision: 2)) Mbps")
        use(settings)
    }

    /// The Mac's address changes when it joins another network.
    private func watchNetwork() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor in self?.updateAddresses() }
        }
        monitor.start(queue: .main)
        network = monitor
        networkWatch = NetworkWatch { [weak self] in self?.updateAddresses() }
    }

    /// Says goodbye before the Mac sleeps by itself. The phone could not tell why it went silent.
    private func watchSleep() {
        sleepWatch?.cancel()
        sleepWatch = Task { [weak self] in
            let center = NSWorkspace.shared.notificationCenter
            for await _ in center.notifications(named: NSWorkspace.willSleepNotification).map({ _ in () }) {
                self?.disconnect(.asleep)
            }
        }
    }

    private func updateAddresses() {
        guard let server else { return }
        let wanted = networks.addresses()
        server.listen(on: wanted)
        ips = wanted.filter { server.addresses.contains($0) }
        port = server.port
        // The Mac joined another network. A short break looks different: then no network is known.
        if networks.state == .off, session != nil, !isOnTailscale { disconnect() }
    }
}

extension Optional where Wrapped == PhoneHost {
    fileprivate func orFail() throws -> PhoneHost {
        guard let self else { throw RequestError.failed }
        return self
    }
}
