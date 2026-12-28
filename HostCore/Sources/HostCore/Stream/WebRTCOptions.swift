import WebRTC

/// Exists so that the one deprecated call below is made without a build warning.
protocol WebRTCOptions {
    static func allowShortBuffer()
}

enum PinnedWebRTCOptions: WebRTCOptions {
    /// Lets the phone show each picture as soon as it arrives, or hold it for up to 100 ms if the
    /// page asks for that with `jitterBufferTarget`. Without this, Safari ignores a target of 0 and
    /// holds pictures for about 120 ms with our uneven picture sizes.
    ///
    /// The deprecation message says to pass this to the factory, but WebRTC 159 has no public way
    /// to do that in Objective-C. Check again, and measure the delay, when updating WebRTC.
    @available(*, deprecated)
    static func allowShortBuffer() {
        RTCInitFieldTrialDictionary(["WebRTC-ForceSendPlayoutDelay": "min_ms:0,max_ms:100"])
    }
}
