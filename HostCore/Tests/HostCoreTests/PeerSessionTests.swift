import Testing
@preconcurrency import WebRTC

@testable import HostCore

@MainActor
struct PeerSessionTests {
    /// Uses the same library as the phone's side, so no browser is needed.
    @Test func answersWithOnlyH264AndOnlySends() async throws {
        let factory = RTCPeerConnectionFactory(
            encoderFactory: RTCDefaultVideoEncoderFactory(),
            decoderFactory: RTCDefaultVideoDecoderFactory())
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let configuration = RTCConfiguration()
        configuration.sdpSemantics = .unifiedPlan
        let phone = try #require(
            factory.peerConnection(with: configuration, constraints: constraints, delegate: nil))
        defer { phone.close() }
        let receive = RTCRtpTransceiverInit()
        receive.direction = .recvOnly
        phone.addTransceiver(of: .video, init: receive)
        let offer = try await phone.offer(for: constraints)

        let session = PeerSession(frames: LatestFrame()) { _, _ in }
        defer { session.close() }
        let answer = try await session.answer(offer.sdp)
        let lines = answer.split(whereSeparator: \.isNewline).map(String.init)
        let media = try #require(lines.first { $0.hasPrefix("m=video ") })
        #expect(!media.hasPrefix("m=video 0 "))
        let codecs = lines.filter { $0.hasPrefix("a=rtpmap:") }.compactMap { $0.split(separator: " ").last }
        #expect(codecs.contains("H264/90000"))
        #expect(!codecs.contains { $0.hasPrefix("VP") || $0.hasPrefix("AV1") || $0.hasPrefix("H265") })
        #expect(lines.contains("a=sendonly"))
        #expect(lines.contains { $0.hasPrefix("a=candidate:") })
    }

    @Test func theEncoderLevelFitsAWholeScreenAndKeepsTheProfile() {
        let raised = EncoderFactory.raisingLevel(in: ["profile-level-id": "640c1f", "packetization-mode": "1"])
        #expect(raised == ["profile-level-id": "640c34", "packetization-mode": "1"])
        #expect(EncoderFactory.raisingLevel(in: [:]).isEmpty)
    }

    @Test func theEncoderRestartsOnlyForAWorthwhileRise() {
        var recovery = BitrateRecovery(bitrate: 6000, now: 0)
        #expect(!step(&recovery, 8000, 10))  // Too small a rise.
        #expect(!step(&recovery, 1000, 11))  // Falling works without a restart.
        #expect(!step(&recovery, 0, 12))
        #expect(!step(&recovery, 1400, 13))
        #expect(step(&recovery, 5000, 14))  // Back from the dip.
        #expect(!step(&recovery, 9000, 15))  // Too soon after the last restart.
        #expect(step(&recovery, 9000, 16.5))
        #expect(recovery.stuckAt == 9000)
    }

    private func step(_ recovery: inout BitrateRecovery, _ bitrate: UInt32, _ now: Double) -> Bool {
        recovery.needsRestart(for: bitrate, now: now)
    }
}
