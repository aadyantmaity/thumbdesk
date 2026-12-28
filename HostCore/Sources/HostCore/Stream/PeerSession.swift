import Foundation
@preconcurrency import WebRTC

/// One connection to one phone. It is used once.
@MainActor
final class PeerSession: NSObject {
    enum Event { case connected, ended }

    static var maxBitrate = 20_000_000
    /// WebRTC would start at 0.3 Mbps. The Mac's encoder then stays near that rate even after the
    /// connection allows far more, and everything that moves turns to blocks.
    static var startBitrate = 6_000_000
    static let gatheringLimit: Duration = .seconds(2)
    static let connectLimit: Duration = .seconds(15)
    /// Wi-Fi can drop out for a moment, so wait before giving up.
    static let disconnectLimit: Duration = .seconds(6)

    private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(
            encoderFactory: EncoderFactory(),
            decoderFactory: RTCDefaultVideoDecoderFactory())
    }()

    private let onEvent: @MainActor (PeerSession, Event) -> Void
    private let sender: FrameSender
    private let track: RTCVideoTrack
    private var connection: RTCPeerConnection?
    private var deadline: Task<Void, Never>?
    private var lastReport: (time: Double, frames: Double, bytes: Double, quality: Double)?

    init(frames: LatestFrame, onEvent: @escaping @MainActor (PeerSession, Event) -> Void) {
        self.onEvent = onEvent
        let source = Self.factory.videoSource(forScreenCast: true)
        track = Self.factory.videoTrack(with: source, trackId: "screen")
        sender = FrameSender(frames: frames, source: source)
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
        else { throw OfferError.failed }
        self.connection = connection
        startDeadline(Self.connectLimit)

        do {
            try await connection.setRemoteDescription(RTCSessionDescription(type: .offer, sdp: offer))
        } catch { throw OfferError.malformed }
        guard connection.add(track, streamIds: ["screen"]) != nil,
            let transceiver = connection.transceivers.first(where: { $0.mediaType == .video }),
            transceiver.sender.track != nil
        else { throw OfferError.malformed }
        limitBitrate(of: transceiver.sender)

        connection.setBweMinBitrateBps(
            nil, currentBitrateBps: NSNumber(value: Self.startBitrate),
            maxBitrateBps: NSNumber(value: Self.maxBitrate))

        let answer = try await connection.answer(for: constraints)
        try await connection.setLocalDescription(answer)
        await waitForGathering(connection)
        guard self.connection != nil, let sdp = connection.localDescription?.sdp else {
            throw OfferError.failed
        }
        sender.start()
        return sdp
    }

    func close() {
        deadline?.cancel()
        sender.stop()
        connection?.delegate = nil
        connection?.close()
        connection = nil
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
    func report() async -> String? {
        guard let items = await connection?.statistics().statistics.values else { return nil }
        func number(_ item: RTCStatistics?, _ key: String) -> Double {
            (item?.values[key] as? NSNumber)?.doubleValue ?? 0
        }
        guard let video = items.first(where: { $0.type == "outbound-rtp" }) else { return nil }
        let remote = items.first { $0.type == "remote-inbound-rtp" }
        let route = items.first { $0.type == "candidate-pair" && number($0, "nominated") == 1 }
        let frames = number(video, "framesEncoded"), bytes = number(video, "bytesSent")
        let quality = number(video, "qpSum")
        defer { lastReport = (video.timestamp_us, frames, bytes, quality) }
        guard let last = lastReport else { return nil }
        let seconds = max(0.001, (video.timestamp_us - last.time) / 1_000_000)
        let newFrames = frames - last.frames
        return String(
            format: "%.0f fps, sent %.2f Mbps, target %.2f, available %.2f, qp %.0f, rtt %.0f ms, "
                + "lost %.1f%%, resent %.0f, keyframes %.0f, limited by %@",
            newFrames / seconds, (bytes - last.bytes) * 8 / seconds / 1_000_000,
            number(video, "targetBitrate") / 1_000_000,
            number(route, "availableOutgoingBitrate") / 1_000_000,
            newFrames > 0 ? (quality - last.quality) / newFrames : 0,
            number(route, "currentRoundTripTime") * 1000, number(remote, "fractionLost") * 100,
            number(video, "retransmittedPacketsSent"), number(video, "keyFramesEncoded"),
            video.values["qualityLimitationReason"] as? String ?? "?")
    }

    private func limitBitrate(of sender: RTCRtpSender) {
        let parameters = sender.parameters
        for encoding in parameters.encodings {
            encoding.maxBitrateBps = NSNumber(value: Self.maxBitrate)
            encoding.maxFramerate = 60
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
        Task { @MainActor in changed(to: newState) }
    }

    nonisolated func peerConnection(_: RTCPeerConnection, didChange _: RTCSignalingState) {}
    nonisolated func peerConnection(_: RTCPeerConnection, didAdd _: RTCMediaStream) {}
    nonisolated func peerConnection(_: RTCPeerConnection, didRemove _: RTCMediaStream) {}
    nonisolated func peerConnectionShouldNegotiate(_: RTCPeerConnection) {}
    nonisolated func peerConnection(_: RTCPeerConnection, didChange _: RTCIceConnectionState) {}
    nonisolated func peerConnection(_: RTCPeerConnection, didChange _: RTCIceGatheringState) {}
    nonisolated func peerConnection(_: RTCPeerConnection, didGenerate _: RTCIceCandidate) {}
    nonisolated func peerConnection(_: RTCPeerConnection, didRemove _: [RTCIceCandidate]) {}
    nonisolated func peerConnection(_: RTCPeerConnection, didOpen _: RTCDataChannel) {}
}
