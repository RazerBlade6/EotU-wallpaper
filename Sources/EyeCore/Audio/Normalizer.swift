import Foundation

/// One hop's features after normalisation: each value is 0 ... 1.
public struct NormalizedFeatures: Sendable, Equatable {
    public var level: Float
    /// The pulse band against the loudness of the whole track: how strong the low end is in the music.
    public var bass: Float
    /// The bass against its own peak: where the bass is in its own range, however weak it is.
    public var ownBass: Float
    public var mid: Float
    public var high: Float
    public var isSilent: Bool

    public init(level: Float, bass: Float, ownBass: Float, mid: Float, high: Float, isSilent: Bool) {
        self.level = level
        self.bass = bass
        self.ownBass = ownBass
        self.mid = mid
        self.high = high
        self.isSilent = isSilent
    }
}

/// Maps each hop's loudness and band powers to 0 ... 1 against slowly adapting references, gates
/// silence, and smooths the result with an attack and release envelope.
///
/// Each feature is read against a running peak of itself, in dB: the peak jumps up at once and
/// falls slowly, and a feature at its peak reads 1. A quiet track and a loud one therefore move
/// through the same range, and the Mac's volume setting has no effect. The references move only on
/// hops that are not quiet, so a pause between tracks loses no adaptation and noise is never
/// amplified.
///
/// The low end is read a second way, from the pulse band, which leaves out what strummed strings
/// spill into the bass band, and against the loudness's running peak instead of its own, over a
/// range of its own. Read against itself, the faint bass of an acoustic guitar would fill the range
/// as the bass of a dance track does. Both peaks move with the volume, so this reading does
/// not depend on it either.
///
/// A pure value type: `process` does not allocate.
public struct Normalizer: Sendable {
    public struct Configuration: Sendable, Equatable {
        /// Seconds. A reference falls 6.0206 dB per half-life. `.infinity` means it never falls.
        public var referenceHalfLife: Double
        /// dB. A feature at its reference reads 1; one this far below reads 0.
        public var window: Float
        /// dB. A band's reference is never more than this far under the loudness reference.
        public var weakBandLimit: Float
        /// dB. A pulse band this far under the loudness reference, or less, reads 1.
        public var bassFullAt: Float
        /// dB. A pulse band this far under the loudness reference, or more, reads 0.
        public var bassNoneAt: Float
        /// dBFS. A hop whose loudness is below this is quiet.
        public var silenceThreshold: Float
        /// Seconds of quiet hops in a row before the output is flagged silent.
        public var silenceHold: Double
        /// Seconds, as time constants. 0 means instant.
        public var attack: Double
        public var release: Double

        public init(
            referenceHalfLife: Double = 10,
            window: Float = 30,
            weakBandLimit: Float = 15,
            bassFullAt: Float = 2,
            bassNoneAt: Float = 14,
            silenceThreshold: Float = -65,
            silenceHold: Double = 0.5,
            attack: Double = 0.015,
            release: Double = 0.25
        ) {
            self.referenceHalfLife = referenceHalfLife
            self.window = window
            self.weakBandLimit = weakBandLimit
            self.bassFullAt = bassFullAt
            self.bassNoneAt = bassNoneAt
            self.silenceThreshold = silenceThreshold
            self.silenceHold = silenceHold
            self.attack = attack
            self.release = release
        }
    }

    /// The four running peaks, in dB.
    public struct References: Sendable, Equatable {
        public var level: Float
        public var bass: Float
        public var mid: Float
        public var high: Float
    }

    public let hopDuration: Double
    public let configuration: Configuration
    public private(set) var references: References
    public private(set) var isSilent: Bool
    /// The last hop's `bass` before the envelope: how strong the low end is at this moment.
    public private(set) var bassTarget: Float = 0

    /// `silenceThreshold + window`: the loudness reference never falls below this, so a sound just
    /// above the silence threshold reads 0 instead of being stretched to fill the range.
    public var loudnessFloor: Float { configuration.silenceThreshold + configuration.window }

    /// No input reads above this many dB. Real audio cannot reach it; it stops one garbage buffer
    /// from pinning a reference for minutes.
    private static let ceiling: Float = 6

    /// How far each reference falls per hop, in dB.
    private let decay: Float
    /// Quiet hops in a row needed before the output is flagged silent.
    private let holdHops: Int
    /// The fraction of the gap to its target an envelope closes in one hop, rising and falling.
    private let attackGain: Float
    private let releaseGain: Float

    /// Quiet hops in a row so far, capped at `holdHops`.
    private var quietHops: Int
    /// The envelope values, the last output.
    private var level: Float = 0
    private var bass: Float = 0
    private var ownBass: Float = 0
    private var mid: Float = 0
    private var high: Float = 0

    public init(hopDuration: Double, configuration: Configuration = Configuration()) {
        precondition(hopDuration.isFinite && hopDuration > 0, "hopDuration must be finite and positive")
        precondition(configuration.window > 0, "window must be positive")
        precondition(configuration.weakBandLimit >= 0, "weakBandLimit must not be negative")
        precondition(configuration.bassNoneAt > configuration.bassFullAt, "bassNoneAt must exceed bassFullAt")
        precondition(configuration.referenceHalfLife > 0, "referenceHalfLife must be positive")
        precondition(
            configuration.silenceHold.isFinite && configuration.silenceHold >= 0,
            "silenceHold must be finite and not negative"
        )
        precondition(
            configuration.attack.isFinite && configuration.attack >= 0,
            "attack must be finite and not negative"
        )
        precondition(
            configuration.release.isFinite && configuration.release >= 0,
            "release must be finite and not negative"
        )

        self.hopDuration = hopDuration
        self.configuration = configuration

        decay = Float(6.0206 * hopDuration / configuration.referenceHalfLife)
        holdHops = max(1, Int((configuration.silenceHold / hopDuration).rounded(.up)))

        func gain(_ timeConstant: Double) -> Float {
            timeConstant > 0 ? Float(1 - exp(-hopDuration / timeConstant)) : 1
        }
        attackGain = gain(configuration.attack)
        releaseGain = gain(configuration.release)

        let floor = configuration.silenceThreshold + configuration.window
        let bandFloor = floor - configuration.weakBandLimit
        references = References(level: floor, bass: bandFloor, mid: bandFloor, high: bandFloor)
        // Start as if a long silence had just ended, so nothing reads until the first sound.
        quietHops = holdHops
        isSilent = true
    }

    /// Normalises one hop's features and advances the gate and the envelopes by one hop.
    public mutating func process(_ features: SpectrumFeatures) -> NormalizedFeatures {
        let levelDB = Self.decibels(features.power)
        let bassDB = Self.decibels(features.bass)
        let pulseDB = Self.decibels(features.pulse)
        let midDB = Self.decibels(features.mid)
        let highDB = Self.decibels(features.high)

        // Negative infinity compares below every threshold, so silence is quiet.
        if levelDB < configuration.silenceThreshold {
            // The references stay put, so a pause loses no adaptation.
            quietHops = min(quietHops + 1, holdHops)
            if quietHops >= holdHops { isSilent = true }
        } else {
            quietHops = 0
            isSilent = false
            references.level = max(max(references.level - decay, loudnessFloor), levelDB)
            // A band is never read against a reference far under the loudness, so a band that is
            // only a trace of the sound does not swell to fill the range.
            let bandFloor = references.level - configuration.weakBandLimit
            references.bass = max(max(references.bass - decay, bandFloor), bassDB)
            references.mid = max(max(references.mid - decay, bandFloor), midDB)
            references.high = max(max(references.high - decay, bandFloor), highDB)
        }

        follow(&level, target(levelDB, references.level))
        bassTarget = target(
            pulseDB,
            references.level - configuration.bassFullAt,
            window: configuration.bassNoneAt - configuration.bassFullAt
        )
        follow(&bass, bassTarget)
        follow(&ownBass, target(bassDB, references.bass))
        follow(&mid, target(midDB, references.mid))
        follow(&high, target(highDB, references.high))

        return NormalizedFeatures(
            level: level, bass: bass, ownBass: ownBass, mid: mid, high: high, isSilent: isSilent
        )
    }

    /// Where a feature is mapped against its reference: 1 at the reference, 0 a window below it.
    private func target(_ decibels: Float, _ reference: Float) -> Float {
        target(decibels, reference, window: configuration.window)
    }

    private func target(_ decibels: Float, _ reference: Float, window: Float) -> Float {
        guard !isSilent, decibels != -.infinity else { return 0 }
        return min(max((decibels - (reference - window)) / window, 0), 1)
    }

    /// Moves `value` one hop toward `target`, fast on the way up and slow on the way down.
    private func follow(_ value: inout Float, _ target: Float) {
        let gain = target > value ? attackGain : releaseGain
        value += (target - value) * gain
        value = min(max(value, 0), 1)
    }

    /// A power in dB, capped at the ceiling. A power that is not finite or is negative counts as 0,
    /// which is negative infinity.
    private static func decibels(_ power: Float) -> Float {
        guard power.isFinite, power > 0 else { return -.infinity }
        return min(10 * log10(power), ceiling)
    }
}
