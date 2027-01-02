import Foundation
@preconcurrency import WebRTC

/// One connection to one phone. It is used once.
@MainActor
final class PeerSession: NSObject {
    /// Why the Mac ends a connection. The phone decides from this whether to come back by itself.
    enum Goodbye: String { case ended, asleep, replaced, removed, permission }
    enum Event { case connected, message(PhoneMessage), ended }

    /// For tests: starts at this rate, in Mbps, whatever is known about the connection.
    static var forcedStart: Double?
    /// Needed even though the video has its own limit. Without it WebRTC guesses the speed of the
    /// connection far too low, and the delay grows from about 80 to 300 ms.
    static let connectionLimit = 20_000_000
    static let gatheringLimit: Duration = .seconds(2)
    static let connectLimit: Duration = .seconds(15)
    /// Wi-Fi can drop out for a moment, so wait before giving up.
    static let disconnectLimit: Duration = .seconds(6)

    private static let factory: RTCPeerConnectionFactory = {
        let options: any WebRTCOptions.Type = PinnedWebRTCOptions.self
        options.showPicturesImmediately()
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(
            encoderFactory: EncoderFactory(),
            decoderFactory: RTCDefaultVideoDecoderFactory())
    }()

    /// Which page the Mac has now. See `WebPage.id`.
    private let pageID: String
    private let onEvent: @MainActor (PeerSession, Event) -> Void
    private let sender: FrameSender
    private let track: RTCVideoTrack
    private var connection: RTCPeerConnection?
    private var deadline: Task<Void, Never>?
    private var control: RTCDataChannel?
    private var pictures: Task<Void, Never>?
    private var picture: PictureInfo?
    /// Whether the phone may use the mouse. The phone is told now and on every change.
    var isControlAllowed = false {
        didSet { if isControlAllowed != oldValue { sendControl() } }
    }
    var status = MacStatus() { didSet { if status != oldValue { sendStatus() } } }
    private var messageLimit = RateLimit(perSecond: 300)
    private var settings: StreamSettings
    private let startMbps: Double
    private var lastReport: (time: Double, frames: Double, bytes: Double, quality: Double, offered: Double)?

    init(
        frames: LatestFrame, settings: StreamSettings = .standard, startMbps: Double = StartRate.unknown,
        pageID: String = "",
        onEvent: @escaping @MainActor (PeerSession, Event) -> Void
    ) {
        self.settings = settings
        self.startMbps = Self.forcedStart ?? startMbps
        self.pageID = pageID
        self.onEvent = onEvent
        let source = Self.factory.videoSource(forScreenCast: true)
        track = Self.factory.videoTrack(with: source, trackId: "screen")
        let changes = AsyncStream.makeStream(of: PictureInfo.self)
        sender = FrameSender(frames: frames, source: source) { changes.continuation.yield($0) }
        super.init()
        pictures = Task { [weak self] in
            for await info in changes.stream { self?.announce(info) }
        }
    }

    func answer(_ offer: String) async throws -> String {
        let configuration = RTCConfiguration()
        configuration.sdpSemantics = .unifiedPlan
        configuration.iceServers = []  // Home network only: no public servers.
        configuration.bundlePolicy = .maxBundle
        configuration.tcpCandidatePolicy = .disabled
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let connection = Self.factory.peerConnection(
            with: configuration, constraints: constraints, delegate: self)
        else { throw RequestError.failed }
        self.connection = connection
        startDeadline(Self.connectLimit)

        do {
            try await connection.setRemoteDescription(RTCSessionDescription(type: .offer, sdp: offer))
        } catch { throw RequestError.malformed }
        guard connection.add(track, streamIds: ["screen"]) != nil,
            let transceiver = connection.transceivers.first(where: { $0.mediaType == .video }),
            transceiver.sender.track != nil
        else { throw RequestError.malformed }
        applySettings()

        connection.setBweMinBitrateBps(
            nil, currentBitrateBps: NSNumber(value: Int(startMbps * 1_000_000)),
            maxBitrateBps: NSNumber(value: Self.connectionLimit))

        let answer = try await connection.answer(for: constraints)
        try await connection.setLocalDescription(answer)
        await waitForGathering(connection)
        guard self.connection != nil, let sdp = connection.localDescription?.sdp else {
            throw RequestError.failed
        }
        return sdp
    }

    var isSending: Bool { sender.isRunning }

    func close(_ reason: Goodbye = .ended) {
        deadline?.cancel()
        sender.stop()
        pictures?.cancel()
        connection?.delegate = nil
        if let connection {
            // Nothing more is shown or accepted from here on. The connection lives a moment longer
            // only to deliver the goodbye, or the phone would keep its last picture for seconds.
            track.isEnabled = false
            send(Data(#"{"v":1,"t":"bye","why":"\#(reason.rawValue)"}"#.utf8))
            Task {
                try? await Task.sleep(for: .milliseconds(250))
                connection.close()
            }
        }
        connection = nil
        control?.delegate = nil
        control = nil
    }

    /// What the encoder says about itself, once pictures are flowing.
    func encoder() async -> (name: String, isHardware: Bool?)? {
        guard let report = await connection?.statistics() else { return nil }
        for item in report.statistics.values where item.type == "outbound-rtp" {
            if let name = item.values["encoderImplementation"] as? String {
                return (name, (item.values["powerEfficientEncoder"] as? NSNumber)?.boolValue)
            }
        }
        return nil
    }

    /// Numbers about the connection, for finding out why a picture is slow or blurry.
    func report() async -> (text: String, sample: PictureSample)? {
        guard let items = await connection?.statistics().statistics.values else { return nil }
        func number(_ item: RTCStatistics?, _ key: String) -> Double {
            (item?.values[key] as? NSNumber)?.doubleValue ?? 0
        }
        guard let video = items.first(where: { $0.type == "outbound-rtp" }) else { return nil }
        let source = items.first { $0.type == "media-source" }
        let remote = items.first { $0.type == "remote-inbound-rtp" }
        let route = items.first { $0.type == "candidate-pair" && number($0, "nominated") == 1 }
        let own = items.first { $0.type == "local-candidate" && $0.id == route?.values["localCandidateId"] as? String }
        let ip = (own?.values["address"] ?? own?.values["ip"]) as? String ?? ""
        let frames = number(video, "framesEncoded"), bytes = number(video, "bytesSent")
        let quality = number(video, "qpSum"), offered = number(source, "frames")
        defer { lastReport = (video.timestamp_us, frames, bytes, quality, offered) }
        guard let last = lastReport else { return nil }
        let seconds = max(0.001, (video.timestamp_us - last.time) / 1_000_000)
        let newFrames = frames - last.frames
        let sample = PictureSample(
            target: number(video, "targetBitrate") / 1_000_000,
            coarseness: newFrames > 0 ? (quality - last.quality) / newFrames : 0,
            offered: (offered - last.offered) / seconds, sent: newFrames / seconds)
        let text = String(
            format: "%.0f of %.0f fps, sent %.2f Mbps, target %.2f, available %.2f, qp %.0f, rtt %.0f ms, "
                + "lost %.1f%%, resent %.0f, keyframes %.0f, limited by %@, route %@",
            sample.sent, sample.offered, (bytes - last.bytes) * 8 / seconds / 1_000_000,
            sample.target,
            number(route, "availableOutgoingBitrate") / 1_000_000,
            sample.coarseness,
            number(route, "currentRoundTripTime") * 1000, number(remote, "fractionLost") * 100,
            number(video, "retransmittedPacketsSent"), number(video, "keyFramesEncoded"),
            video.values["qualityLimitationReason"] as? String ?? "?",
            // Only the kind. The address itself does not belong in a log.
            ip.isEmpty ? "?" : LocalAddress.isTailscale(ip) ? "Tailscale" : "home")
        return (text, sample)
    }

    func use(_ settings: StreamSettings) {
        self.settings = settings
        applySettings()
    }

    func send(_ message: Data) {
        guard let control, control.readyState == .open else { return }
        control.sendData(RTCDataBuffer(data: message, isBinary: false))
    }

    fileprivate func received(_ data: Data, on channel: RTCDataChannel) {
        guard connection != nil, channel === control, messageLimit.allows(), let message = try? PhoneMessage(data)
        else { return }
        onEvent(self, .message(message))
    }

    fileprivate func opened(_ channel: RTCDataChannel) {
        guard connection != nil, control == nil, channel.label == "control" else {
            return channel.close()
        }
        control = channel
        channel.delegate = self
        becameReady()
    }

    fileprivate func becameReady() {
        // First, because an old page should not start anything.
        send(Data(#"{"v":1,"t":"page","id":"\#(pageID)"}"#.utf8))
        if let picture { send(picture.message) }
        sendControl()
        sendStatus()
    }

    private func sendStatus() {
        if let data = try? JSONEncoder().encode(status) { send(data) }
    }

    private func sendControl() {
        send(Data(#"{"v":1,"t":"control","allowed":\#(isControlAllowed)}"#.utf8))
    }

    /// Tells the phone which part of the display the next pictures show.
    private func announce(_ info: PictureInfo) {
        picture = info
        send(info.message)
    }

    private func applySettings() {
        guard let sender = connection?.senders.first(where: { $0.track?.kind == "video" }) else { return }
        let parameters = sender.parameters
        for encoding in parameters.encodings {
            encoding.maxBitrateBps = NSNumber(value: settings.mbps * 1_000_000)
            encoding.maxFramerate = NSNumber(value: settings.fps)
        }
        // Small text must stay readable, so drop pictures before dropping detail.
        parameters.degradationPreference =
            NSNumber(value: RTCDegradationPreference.maintainResolution.rawValue)
        sender.parameters = parameters
    }

    private func waitForGathering(_ connection: RTCPeerConnection) async {
        let end = ContinuousClock.now + Self.gatheringLimit
        while connection.iceGatheringState != .complete, ContinuousClock.now < end {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func startDeadline(_ limit: Duration) {
        deadline?.cancel()
        deadline = Task { [weak self] in
            try? await Task.sleep(for: limit)
            if !Task.isCancelled { self?.end() }
        }
    }

    private func changed(to state: RTCPeerConnectionState) {
        guard connection != nil else { return }
        switch state {
        case .connected:
            deadline?.cancel()
            // Not earlier: only now does the Mac say that someone is watching.
            sender.start()
            sender.hurry()
            onEvent(self, .connected)
        case .disconnected: startDeadline(Self.disconnectLimit)
        case .failed, .closed: end()
        default: break
        }
    }

    private func end() {
        guard connection != nil else { return }
        close()
        onEvent(self, .ended)
    }
}

extension PeerSession: RTCPeerConnectionDelegate {
    nonisolated func peerConnection(
        _ peerConnection: RTCPeerConnection, didChange newState: RTCPeerConnectionState
    ) {
        // The main queue keeps the order. A late "disconnected" would end a good connection.
        DispatchQueue.main.async { MainActor.assumeIsolated { self.changed(to: newState) } }
    }

    nonisolated func peerConnection(_: RTCPeerConnection, didChange _: RTCSignalingState) {}
    nonisolated func peerConnection(_: RTCPeerConnection, didAdd _: RTCMediaStream) {}
    nonisolated func peerConnection(_: RTCPeerConnection, didRemove _: RTCMediaStream) {}
    nonisolated func peerConnectionShouldNegotiate(_: RTCPeerConnection) {}
    nonisolated func peerConnection(_: RTCPeerConnection, didChange _: RTCIceConnectionState) {}
    nonisolated func peerConnection(_: RTCPeerConnection, didChange _: RTCIceGatheringState) {}
    nonisolated func peerConnection(_: RTCPeerConnection, didGenerate _: RTCIceCandidate) {}
    nonisolated func peerConnection(_: RTCPeerConnection, didRemove _: [RTCIceCandidate]) {}
    nonisolated func peerConnection(_: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
        // At once: a message that arrives before there is a delegate is lost.
        dataChannel.delegate = self
        // The main queue, unlike separate tasks, promises to keep the order.
        DispatchQueue.main.async { MainActor.assumeIsolated { self.opened(dataChannel) } }
    }
}

extension PeerSession: RTCDataChannelDelegate {
    nonisolated func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        guard dataChannel.readyState == .open else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { self.becameReady() } }
    }

    nonisolated func dataChannel(
        _ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer
    ) {
        let data = buffer.data
        DispatchQueue.main.async { MainActor.assumeIsolated { self.received(data, on: dataChannel) } }
    }
}
