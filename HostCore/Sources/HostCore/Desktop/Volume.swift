import AudioToolbox
import CoreAudio

/// The Mac's sound volume, from 0 to 1. Some outputs, such as many monitors, have none.
enum Volume {
    static func read() -> Double? {
        guard let device = output(), var address = settable(volume, on: device) else { return nil }
        if value(mute, on: device, UInt32(0)) == 1 { return 0 }
        var level = Float32(0), size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &level) == noErr else { return nil }
        return Double(min(1, max(0, level)))
    }

    static func set(_ level: Double) {
        guard let device = output(), var address = settable(volume, on: device) else { return }
        var level = Float32(level)
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &level)
        // Moving the slider on a muted Mac should be heard, like with the volume keys.
        if level > 0, var address = settable(mute, on: device) {
            var isMuted = UInt32(0)
            AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &isMuted)
        }
    }

    private static let volume = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    private static let mute = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain)

    private static func output() -> AudioObjectID? {
        let address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let device = value(address, on: AudioObjectID(kAudioObjectSystemObject), UInt32(0))
        return device == kAudioObjectUnknown ? nil : device
    }

    private static func settable(
        _ address: AudioObjectPropertyAddress, on device: AudioObjectID
    ) -> AudioObjectPropertyAddress? {
        var address = address, canSet = DarwinBoolean(false)
        guard AudioObjectHasProperty(device, &address),
            AudioObjectIsPropertySettable(device, &address, &canSet) == noErr, canSet.boolValue
        else { return nil }
        return address
    }

    private static func value(
        _ address: AudioObjectPropertyAddress, on object: AudioObjectID, _ empty: UInt32
    ) -> UInt32? {
        var address = address, value = empty, size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }
}
