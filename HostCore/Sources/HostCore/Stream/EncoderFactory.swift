import WebRTC

/// Makes hardware H.264 encoders that can handle a whole screen.
///
/// Browsers offer H.264 at level 3.1, which covers about 1280 x 720. WebRTC's encoder takes that
/// literally: a larger picture is limited to a few frames a second, then fails, and WebRTC quietly
/// changes to slow software VP8. The two sides may use different levels, so ours is raised.
final class EncoderFactory: NSObject, RTCVideoEncoderFactory {
    /// Level 5.2: up to 4096 x 2160 at 60 frames a second.
    private static let level = "34"

    func createEncoder(_ info: RTCVideoCodecInfo) -> (any RTCVideoEncoder)? {
        RecoveringEncoder(
            RTCVideoEncoderH264(
                codecInfo: RTCVideoCodecInfo(
                    name: info.name, parameters: Self.raisingLevel(in: info.parameters))))
    }

    /// Only H.264. WebRTC sends the first codec in the browser's list that we support, whatever our
    /// answer prefers, and Chrome lists VP8 first.
    func supportedCodecs() -> [RTCVideoCodecInfo] { RTCVideoEncoderH264.supportedCodecs() }

    /// The last two digits of the ID are the level. The rest is the profile, which must not change.
    static func raisingLevel(in parameters: [String: String]) -> [String: String] {
        var parameters = parameters
        if let id = parameters["profile-level-id"], id.count == 6 {
            parameters["profile-level-id"] = id.dropLast(2) + level
        }
        return parameters
    }
}
