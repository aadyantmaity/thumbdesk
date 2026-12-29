import AppKit
import Foundation
import Testing
@preconcurrency import WebRTC
@testable import HostCore

@MainActor private final class Still: CaptureSession {
    let begin: () -> Void
    init(_ begin: @escaping () -> Void) { self.begin = begin }
    func start() { begin() }
    func stop() {}
    func exclude(_ windows: [CGWindowID]) {}
    func use(_ quality: CaptureQuality) {}
}

/// A pretend iPhone: WebRTC inside this process, no browser.
@MainActor private final class Phone: NSObject, RTCDataChannelDelegate {
    /// Sent from WebRTC's own thread as soon as the channel opens, like a browser can.
    nonisolated(unsafe) var firstMessage: String?
    nonisolated func dataChannelDidChangeState(_ channel: RTCDataChannel) {
        guard channel.readyState == .open, let firstMessage else { return }
        channel.sendData(RTCDataBuffer(data: Data(firstMessage.utf8), isBinary: false))
    }
    nonisolated func dataChannel(_: RTCDataChannel, didReceiveMessageWith _: RTCDataBuffer) {}

    static let factory = RTCPeerConnectionFactory(
        encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: RTCDefaultVideoDecoderFactory())
    let pc: RTCPeerConnection, control: RTCDataChannel
    static let none = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
    override init() {
        let c = RTCConfiguration(); c.sdpSemantics = .unifiedPlan
        pc = Self.factory.peerConnection(with: c, constraints: Self.none, delegate: nil)!
        control = pc.dataChannel(forLabel: "control", configuration: RTCDataChannelConfiguration())!
        let r = RTCRtpTransceiverInit(); r.direction = .recvOnly
        pc.addTransceiver(of: .video, init: r)
        super.init()
        control.delegate = self
    }
    func offer() async throws -> String {
        try await pc.setLocalDescription(try await pc.offer(for: Self.none))
        for _ in 0..<150 where pc.iceGatheringState != .complete { try await Task.sleep(for: .milliseconds(20)) }
        return pc.localDescription!.sdp
    }
    func join(_ host: PhoneHost, _ key: PhoneKey, isOnTailscale: Bool = false, from sender: String = "") async throws {
        let request = try key.sign(try await offer(), for: host)
        let answer = try await host.accept(request, host: address, sender: sender, isOnTailscale: isOnTailscale)
        #expect(answer.proof == Handshake.answer(answer.sdp, to: request, key: key.key).proof)
        try await pc.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: answer.sdp))
        for _ in 0..<500 where !(host.isPhoneConnected && control.readyState == .open) { try await Task.sleep(for: .milliseconds(20)) }
        #expect(host.isPhoneConnected && control.readyState == .open)
    }
    func send(_ text: String) { control.sendData(RTCDataBuffer(data: Data(#"{"v":1,"t":\#(text)}"#.utf8), isBinary: false)) }
}

@MainActor @Suite(.serialized)
struct PhoneHostTests {
    @MainActor final class Rig {
        let store = FakeStore(), displays = FakeDisplays()
        var mouse: [MouseEvent] = [], keys: [KeyEvent] = [], lockChecks = 0
        private(set) var host: PhoneHost!
        init(networks: NetworkAccess = .pretend()) {
            let schedule: (Duration, @escaping @MainActor @Sendable () -> Void) -> Task<Void, Never> = { d, a in
                Task { try? await Task.sleep(for: d); if !Task.isCancelled { a() } }
            }
            let size = PixelSize(width: 1470, height: 956)
            let system = CaptureSystem(
                permission: { PermissionSignals(preflight: true, seesOtherWindowTitles: true) }, requestAccess: {},
                display: { [displays] in DisplaySnapshot(id: displays.choice.current, points: size, pixels: size) },
                displayIsAsleep: { false },
                makeSession: { _, _, onEvent in Still { onEvent(.started(size)) } },
                schedule: schedule, observe: { _ in nil })
            let nothing = Desktop(front: { nil }, apps: { [] }, icon: { _ in nil }, activate: { _ in }, run: { _ in }, volume: { nil }, setVolume: { _ in })
            host = PhoneHost(
                capturer: ScreenCapturer(system: system, displays: displays.choice), store: store.store,
                mouse: MouseController(system: .init(post: { [unowned self] in mouse.append($0) }, display: { [displays] in displays.choice.bounds }, cursor: { .zero }, schedule: schedule)),
                keyboard: KeyboardController(system: .init(post: { [unowned self] in keys.append($0) }, find: { _, _ in KeyStroke(code: 8) }, pause: { try? await Task.sleep(for: .milliseconds(8)) })),
                findField: { nil }, desktop: nothing, controlPermission: ControlPermission(check: { true }),
                keepAwake: KeepAwake(system: .pretend, defaults: .forTest()), networks: networks,
                isLocked: { [unowned self] in lockChecks += 1; return false })
        }
        func pair() throws -> PhoneKey {
            host.startPairing()
            guard case .showing(let code, _) = host.pairing.stage else { throw CancellationError() }
            return try PhoneKey.pair(with: host.hello(), code: code) { try host.pair($0, host: address) }
        }
    }

    @Test func aShortWiFiBreakDoesNotAddAnotherLoop() async throws {
        let rig = Rig(), phone = Phone()
        try await phone.join(rig.host, try rig.pair())
        try await Task.sleep(for: .seconds(1))
        rig.lockChecks = 0
        try await Task.sleep(for: .seconds(2.5))
        let before = rig.lockChecks
                // What WebRTC reports when Wi-Fi drops for a moment, three times.
        for _ in 0..<3 {
            rig.host.session?.peerConnection(phone.pc, didChange: RTCPeerConnectionState.disconnected)
            try await Task.sleep(for: .milliseconds(100))
            rig.host.session?.peerConnection(phone.pc, didChange: RTCPeerConnectionState.connected)
            try await Task.sleep(for: .milliseconds(100))
        }
        rig.lockChecks = 0
        try await Task.sleep(for: .seconds(2.5))
        #expect(rig.lockChecks <= before + 1)
        rig.host.disconnect(); phone.pc.close()
    }

    @Test func knowsWhichAddressThePhoneUses() async throws {
        let rig = Rig(), key = try rig.pair(), atHome = Phone(), away = Phone()
        try await atHome.join(rig.host, key)
        #expect(!rig.host.isConnectedThroughTailscale)
        try await away.join(rig.host, key, isOnTailscale: true)
        #expect(rig.host.isConnectedThroughTailscale)
        rig.host.disconnect()
        #expect(!rig.host.isConnectedThroughTailscale)
    }

    @Test func aKeychainThatCanNotBeReadDoesNotSayWrongKey() async throws {
        let first = Rig(), key = try first.pair()
        // The same list after a restart, while the Keychain answers with an error.
        first.store.state.withLock { $0.fails = true }
        let blocked = Rig2(store: first.store)
        do { _ = try await blocked.host.accept(key.sign("v=0", for: blocked.host), host: address) } catch {
            #expect(error as? RequestError != .wrongKey, "the page deletes its key when it hears this")
        }
    }
    @MainActor final class Rig2 {
        let host: PhoneHost
        init(store: FakeStore) {
            let schedule: (Duration, @escaping @MainActor @Sendable () -> Void) -> Task<Void, Never> = { _, _ in Task {} }
            let system = CaptureSystem(permission: { PermissionSignals(preflight: true, seesOtherWindowTitles: true) }, requestAccess: {}, display: { nil }, displayIsAsleep: { false }, makeSession: { _, _, _ in Still {} }, schedule: schedule, observe: { _ in nil })
            host = PhoneHost(
                capturer: ScreenCapturer(system: system, displays: FakeDisplays().choice), store: store.store,
                mouse: MouseController(system: .init(post: { _ in }, display: { .zero }, cursor: { .zero }, schedule: schedule)),
                keyboard: KeyboardController(system: .init(post: { _ in }, find: { _, _ in nil }, pause: {})), findField: { nil },
                desktop: Desktop(front: { nil }, apps: { [] }, icon: { _ in nil }, activate: { _ in }, run: { _ in }, volume: { nil }, setVolume: { _ in }),
                controlPermission: ControlPermission(check: { true }), keepAwake: KeepAwake(system: .pretend, defaults: .forTest()), networks: .pretend(), isLocked: { false })
        }
    }

    @Test func theMacSaysOnceThatAPhoneConnected() async throws {
        let rig = Rig(), key = try rig.pair()
        var names: [String] = []
        rig.host.onConnected = { names.append($0.name) }
        func join() async throws {
            let phone = Phone()
            try await phone.join(rig.host, key)
            phone.pc.close()
        }
        try await join()
        #expect(names == ["iPhone"] && rig.host.connectedPhone?.name == "iPhone")
        try await join()
        #expect(names.count == 1, "the same phone came right back")
        rig.host.disconnect()
        #expect(rig.host.connectedPhone?.name == nil)
        try await join()
        #expect(names.count == 2, "someone at the Mac had cut it off")
        rig.host.disconnect()
    }

    @Test func theSameKeyFromAnotherAddressIsNews() async throws {
        let rig = Rig(), key = try rig.pair(), owner = Phone(), thief = Phone()
        var count = 0
        rig.host.onConnected = { _ in count += 1 }
        try await owner.join(rig.host, key, from: "192.168.1.9")
        try await thief.join(rig.host, key, from: "192.168.1.10")
        #expect(count == 2)
        rig.host.disconnect(); owner.pc.close(); thief.pc.close()
    }

    /// Otherwise a phone could watch for a while before the Mac says so.
    @Test func noPictureIsSentBeforeTheMacSaysSo() async throws {
        let rig = Rig(), key = try rig.pair(), phone = Phone()
        _ = try await rig.host.accept(key.sign(try await phone.offer(), for: rig.host), host: address)
        #expect(rig.host.session?.isSending == false && !rig.host.isPhoneConnected)
        rig.host.disconnect()
        let other = Phone()
        try await other.join(rig.host, key)
        #expect(rig.host.session?.isSending == true)
        other.pc.close()
        rig.host.disconnect(); phone.pc.close()
    }

    @Test func turningWiFiOffCutsOffOnlyPhonesOnWiFi() async throws {
        let rig = Rig(), key = try rig.pair(), home = Phone(), away = Phone()
        try await away.join(rig.host, key, isOnTailscale: true)
        rig.host.allowNetwork(false)
        #expect(rig.host.isPhoneConnected)
        try await home.join(rig.host, key)
        rig.host.allowNetwork(false)
        #expect(!rig.host.isPhoneConnected)
        home.pc.close(); away.pc.close()
    }

    @Test func aPhoneThatCouldNotBeSavedIsNotShownAsAdded() throws {
        let rig = Rig()
        rig.store.state.withLock { $0.fails = true }
        #expect(throws: (any Error).self) { try rig.pair() }
        if case .added = rig.host.pairing.stage { Issue.record("the Mac says added, but nothing was") }
    }

    @Test func aRemovedPhoneControlsNothingAndNothingStaysPressed() async throws {
        let rig = Rig(), phone = Phone(), key = try rig.pair()
        try await phone.join(rig.host, key)
        phone.send(#""press","x":0.5,"y":0.5"#)
        phone.send(#""edit","delete":0,"s":"\#(String(repeating: "x", count: 600))""#)
        for _ in 0..<100 where rig.mouse.count < 2 || rig.keys.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(rig.mouse.last?.name == "left down 1")
        for _ in 0..<50 { phone.send(#""click","b":"left","n":1"#) }
        rig.host.remove(rig.host.phones.phones[0])
        let mouse = rig.mouse.count, keys = rig.keys.count
        #expect(rig.mouse.last?.name == "left up 1")
        for _ in 0..<50 { phone.send(#""click","b":"left","n":1"#) }
        try await Task.sleep(for: .seconds(1))
        #expect(rig.mouse.count == mouse && rig.keys.count == keys)
        await #expect(throws: RequestError.wrongKey) { try await rig.host.accept(key.sign("v=0", for: rig.host), host: address) }
        phone.pc.close()
    }

    @Test func disconnectAlsoStopsAPhoneThatIsStillConnecting() async throws {
        let rig = Rig(), phone = Phone(), key = try rig.pair(), offer = try await phone.offer()
        let joining = Task { try await rig.host.accept(key.sign(offer, for: rig.host), host: address) }
        await Task.yield()
        try await Task.sleep(for: .milliseconds(1))
        rig.host.disconnect()
        _ = try? await joining.value
        #expect(rig.host.session == nil)
        rig.host.disconnect(); phone.pc.close()
    }

    @Test func anOldConnectionThatEndsDoesNotStopTheNewOne() async throws {
        let rig = Rig(), old = Phone(), new = Phone(), key = try rig.pair()
        try await old.join(rig.host, key)
        let offer = try await new.offer(), session = rig.host.session
        let joining = Task { try await rig.host.accept(key.sign(offer, for: rig.host), host: address) }
        try await Task.sleep(for: .milliseconds(1))
        session?.peerConnection(old.pc, didChange: RTCPeerConnectionState.failed)
        _ = try await joining.value
        #expect(rig.host.session != nil && rig.host.session !== session)
        rig.host.disconnect()
        old.pc.close()
        new.pc.close()
    }

    @Test func theModeSentAsSoonAsTheChannelOpensIsKept() async throws {
        for block in [0, 5, 50] {
            let rig = Rig(), phone = Phone()
            phone.firstMessage = #"{"v":1,"t":"mode","mode":"sharp"}"#
            let join = Task { try await phone.join(rig.host, try rig.pair()) }
            // A busy main thread, at the moment when the channel opens.
            for _ in 0..<60 where block > 0 {
                usleep(UInt32(block * 1000))
                try await Task.sleep(for: .milliseconds(1))
            }
            try await join.value
            for _ in 0..<100 where rig.host.choice.mode != .sharp { try await Task.sleep(for: .milliseconds(10)) }
            #expect(rig.host.choice.mode == .sharp, "blocked for \(block) ms")
            rig.host.disconnect()
            #expect(rig.host.choice.mode == .auto, "the preview is not limited by a phone that left")
            phone.pc.close()
        }
    }

    @Test func tappingTheDisplayAlreadyShownChangesNothing() async throws {
        let rig = Rig(), phone = Phone()
        try await phone.join(rig.host, try rig.pair())
        phone.send(#""display","id":1"#)
        try await Task.sleep(for: .milliseconds(200))
        #expect(rig.mouse.isEmpty)
        phone.send(#""display","id":2"#)
        for _ in 0..<100 where rig.mouse.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(rig.mouse.first?.name == "move" && rig.displays.choice.current == 2)
        rig.host.disconnect()
        phone.pc.close()
    }

    @Test func aLateOfferFromTheSamePhoneDoesNotEndTheGoodConnection() async throws {
        let rig = Rig(), key = try rig.pair(), given = Phone(), good = Phone()
        // The phone asked, gave up after 5 seconds, and asked again. The first request arrives last.
        let late = try key.sign(try await given.offer(), for: rig.host)
        given.pc.close()
        try await Task.sleep(for: .milliseconds(20))
        try await good.join(rig.host, key)
        let session = rig.host.session
        _ = try? await rig.host.accept(late, host: address)
        #expect(rig.host.session === session && rig.host.isPhoneConnected)
        rig.host.disconnect(); good.pc.close()
    }

    /// The network is turned off between the answer and the picture.
    @Test func aNetworkThatIsNotAllowedAlsoStopsAPhoneThatIsStillConnecting() async throws {
        let rig = Rig(networks: .pretend(interfaces: [.init(name: "en0", ip: "192.168.1.5")])), key = try rig.pair(), phone = Phone()
        let answer = try await rig.host.accept(key.sign(try await phone.offer(), for: rig.host), host: address)
        let web = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../Web").standardizedFileURL
        await rig.host.start(webDirectory: web)
        #expect(rig.host.state == .ready && rig.host.networks.state == .off)
        try await phone.pc.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: answer.sdp))
        try await Task.sleep(for: .seconds(1))
        #expect(!rig.host.isPhoneConnected)
        rig.host.disconnect(); phone.pc.close()
    }

    @Test func removingAPhoneMidConnect() async throws {
        let rig = Rig(), key = try rig.pair(), phone = Phone(), offer = try await phone.offer()
        let joining = Task { try await rig.host.accept(key.sign(offer, for: rig.host), host: address) }
        try await Task.sleep(for: .milliseconds(2))
        rig.host.remove(rig.host.phones.phones[0])
        await #expect(throws: RequestError.self) { try await joining.value }
        #expect(rig.host.session == nil)
        let other = Rig(), otherKey = try other.pair(), p2 = Phone()
        let answer = try await other.host.accept(otherKey.sign(try await p2.offer(), for: other.host), host: address)
        other.host.remove(other.host.phones.phones[0])
        try await p2.pc.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: answer.sdp))
        try await Task.sleep(for: .seconds(1))
        #expect(other.host.session == nil && !other.host.isPhoneConnected)
        phone.pc.close(); p2.pc.close()
    }
}
