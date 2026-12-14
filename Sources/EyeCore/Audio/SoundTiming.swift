/// When the sound behind the latest analysis arrived, and how far the analysis lags the sound.
///
/// Every time is in seconds on the clock that the audio's host times, the display link's timestamps
/// and a drawable's presented time share.
public struct SoundTiming: Sendable, Equatable {
    /// When the newest sample of the last analysed hop arrived.
    public var soundTime: Double
    /// Half the analysis window, in seconds: a frame of analysis describes the middle of its window.
    public var windowCentre: Double
    /// One hop, in seconds: a beat is confirmed one hop after it happens.
    public var hop: Double

    public init(soundTime: Double, windowCentre: Double, hop: Double) {
        self.soundTime = soundTime
        self.windowCentre = windowCentre
        self.hop = hop
    }

    /// The delays from the sound to a frame built from it that was shown at `shown`: `steady` for
    /// the level and the bands, and `beat` for a beat, one hop longer. `nil` unless the time from the
    /// newest sample to `shown` is finite and between 0 and 2 seconds.
    public func delays(shownAt shown: Double) -> (steady: Double, beat: Double)? {
        let elapsed = shown - soundTime
        guard elapsed.isFinite, (0 ... 2).contains(elapsed) else { return nil }
        let steady = elapsed + windowCentre
        return (steady, steady + hop)
    }
}
