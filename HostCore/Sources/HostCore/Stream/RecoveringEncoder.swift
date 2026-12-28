import QuartzCore
import WebRTC

/// Decides when an encoder has to be restarted to use a higher bitrate.
///
/// The Mac's hardware encoder follows a falling bitrate but not a rising one. Without this, one
/// second of bad Wi-Fi would leave the picture blocky for the rest of the connection.
struct BitrateRecovery {
    /// A restart sends a whole new picture, so small rises are not worth one.
    static let worthwhileRise = 1.5
    static let shortestGap = 2.0

    /// The lowest bitrate asked for since the last start, which is where the encoder stays.
    private(set) var stuckAt: UInt32
    private var lastStart: Double

    init(bitrate: UInt32, now: Double) {
        stuckAt = bitrate
        lastStart = now
    }

    /// Returns true if the encoder must be restarted now with this bitrate.
    mutating func needsRestart(for bitrate: UInt32, now: Double) -> Bool {
        // Zero means "send nothing for now".
        guard bitrate > 0 else { return false }
        if Double(bitrate) >= Double(stuckAt) * Self.worthwhileRise, now - lastStart >= Self.shortestGap {
            self = BitrateRecovery(bitrate: bitrate, now: now)
            return true
        }
        stuckAt = min(stuckAt, bitrate)
        return false
    }
}

/// Passes everything on to the hardware encoder, and restarts it when it is stuck at a low bitrate.
/// WebRTC calls an encoder from one queue only.
final class RecoveringEncoder: NSObject, RTCVideoEncoder {
    private let encoder: any RTCVideoEncoder
    private var callback: RTCVideoEncoderCallback?
    private var settings: RTCVideoEncoderSettings?
    private var cores: Int32 = 1
    private var recovery: BitrateRecovery?
    private var wanted: (kilobits: UInt32, framerate: UInt32)?

    init(_ encoder: any RTCVideoEncoder) { self.encoder = encoder }

    func setCallback(_ callback: RTCVideoEncoderCallback?) {
        self.callback = callback
        encoder.setCallback(callback)
    }

    func startEncode(with settings: RTCVideoEncoderSettings, numberOfCores cores: Int32) -> Int {
        self.settings = settings
        self.cores = cores
        recovery = BitrateRecovery(bitrate: settings.startBitrate, now: CACurrentMediaTime())
        return encoder.startEncode(with: settings, numberOfCores: cores)
    }

    func release() -> Int {
        recovery = nil
        settings = nil
        wanted = nil
        return encoder.release()
    }

    func encode(
        _ frame: RTCVideoFrame, codecSpecificInfo info: (any RTCCodecSpecificInfo)?,
        frameTypes: [NSNumber]
    ) -> Int {
        // The rise may have been announced only once, too soon after the last restart to act on.
        restartIfStuck()
        return encoder.encode(frame, codecSpecificInfo: info, frameTypes: frameTypes)
    }

    func setBitrate(_ kilobits: UInt32, framerate: UInt32) -> Int32 {
        wanted = (kilobits, framerate)
        restartIfStuck()
        return encoder.setBitrate(kilobits, framerate: framerate)
    }

    private func restartIfStuck() {
        guard let settings, let wanted,
            recovery?.needsRestart(for: wanted.kilobits, now: CACurrentMediaTime()) == true
        else { return }
        settings.startBitrate = wanted.kilobits
        _ = encoder.release()
        encoder.setCallback(callback)
        _ = encoder.startEncode(with: settings, numberOfCores: cores)
        _ = encoder.setBitrate(wanted.kilobits, framerate: wanted.framerate)
    }

    func implementationName() -> String { encoder.implementationName() }
    func scalingSettings() -> RTCVideoEncoderQpThresholds? { encoder.scalingSettings() }
    var resolutionAlignment: Int { encoder.resolutionAlignment }
    var applyAlignmentToAllSimulcastLayers: Bool { encoder.applyAlignmentToAllSimulcastLayers }
    var supportsNativeHandle: Bool { encoder.supportsNativeHandle }
}
