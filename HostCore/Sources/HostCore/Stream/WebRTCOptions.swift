import WebRTC

/// Exists so that the one deprecated call below is made without a build warning.
protocol WebRTCOptions {
    static func showPicturesImmediately()
}

enum PinnedWebRTCOptions: WebRTCOptions {
    /// Tells the phone to show each picture as soon as it arrives. Otherwise Safari holds pictures
    /// back to even out the motion, for about 120 ms with our uneven picture sizes.
    ///
    /// The deprecation message says to pass this to the factory, but WebRTC 159 has no public way
    /// to do that in Objective-C. Check again, and measure the delay, when updating WebRTC.
    @available(*, deprecated)
    static func showPicturesImmediately() {
        RTCInitFieldTrialDictionary(["WebRTC-ForceSendPlayoutDelay": "min_ms:0,max_ms:0"])
    }
}
