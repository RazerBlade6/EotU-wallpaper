import Foundation

/// Finds the hits in the low end of the music that stand out, one hop at a time: the beats the pulse
/// follows.
///
/// A hop's strength is the product of two shares. The first is how far the low band has jumped, in
/// dB, above its own average over the last moments, so that a held bass note, and the small dips and
/// swells within one, give nothing however loud it is. The second, given by the caller, is how strong
/// the low band is in the music, so that a jump in a band that is only a trace of the sound gives
/// nothing either.
///
/// A hit is given as soon as its strength is known well enough, not once it has peaked, so that what
/// follows it is not late: at once if it is all but full, and otherwise when the band's rise slows,
/// which is about when the hit reaches the middle of the analysis window. Each rise gives one hit at
/// most: there is no other until the strength has fallen back below the least. One that comes within
/// the gap after a hit is dropped, not put off.
///
/// A pure value type: its storage is allocated in `init`, so `process` does not allocate.
public struct HitDetector: Sendable {
    public struct Configuration: Sendable, Equatable {
        /// Seconds the average that a hit must jump above is taken over.
        public var lookBack: Double
        /// dB. A jump of this or less is no hit.
        public var riseFrom: Float
        /// dB. A jump of this or more counts in full.
        public var riseFull: Float
        /// The least strength that is a hit.
        public var leastStrength: Float
        /// Seconds after a hit in which there is no other.
        public var gap: Double

        public init(
            lookBack: Double = 0.4,
            riseFrom: Float = 1,
            riseFull: Float = 6,
            leastStrength: Float = 0.2,
            gap: Double = 0.3
        ) {
            self.lookBack = lookBack
            self.riseFrom = riseFrom
            self.riseFull = riseFull
            self.leastStrength = leastStrength
            self.gap = gap
        }
    }

    public let hopDuration: Double
    public let configuration: Configuration

    /// The newest hops, this many, that the average leaves out: those whose analysis windows overlap
    /// this hop's, which already hold part of a hit's rise.
    private let overlapHops: Int
    /// Hops the average is taken over.
    private let averageHops: Int
    /// Hops that must pass after a hit before the next.
    private let gapHops: Int
    /// The band's power on the last `averageHops + overlapHops` hops, the oldest at `next` once full.
    private var history: [Float]
    private var next = 0
    private var filled = 0
    /// The last hop's strength and power, and by how much its power had risen.
    private var lastStrength: Float = 0
    private var lastPower: Float = 0
    private var lastRise: Float = 0
    /// Whether the strength has been below the least since the last rise was dealt with.
    private var isArmed = true
    /// Hops since the last hit, capped at `gapHops`.
    private var hopsSinceHit: Int

    /// `overlapHops` is how many hops one analysis window spans.
    public init(hopDuration: Double, overlapHops: Int, configuration: Configuration = Configuration()) {
        precondition(hopDuration.isFinite && hopDuration > 0, "hopDuration must be finite and positive")
        precondition(overlapHops >= 0, "overlapHops must not be negative")
        precondition(configuration.lookBack.isFinite && configuration.lookBack >= 0, "lookBack must be finite and not negative")
        precondition(configuration.riseFull > configuration.riseFrom, "riseFull must exceed riseFrom")
        precondition(configuration.leastStrength >= 0, "leastStrength must not be negative")
        precondition(configuration.gap.isFinite && configuration.gap >= 0, "gap must be finite and not negative")

        self.hopDuration = hopDuration
        self.overlapHops = overlapHops
        self.configuration = configuration
        averageHops = max(1, Int((configuration.lookBack / hopDuration).rounded()))
        gapHops = max(1, Int((configuration.gap / hopDuration).rounded(.up)))
        history = [Float](repeating: 0, count: averageHops + overlapHops)
        hopsSinceHit = gapHops
    }

    /// Takes one hop's power in the low band and `weight`, how strong the band is in the music from 0
    /// to 1, and returns the strength (0 < s <= 1) of a hit found on this hop, or 0.
    ///
    /// A silent hop has no strength. A power that is not finite or is negative counts as 0, and a
    /// weight that is not finite as 0.
    public mutating func process(power: Float, weight: Float, isSilent: Bool) -> Float {
        let power = power.isFinite ? max(power, 0) : 0
        let weight = weight.isFinite ? min(max(weight, 0), 1) : 0

        var strength: Float = 0
        if !isSilent, power > 0, let average = average() {
            let rise = 10 * log10(power / max(average, Self.leastPower))
            let range = configuration.riseFull - configuration.riseFrom
            strength = min(max((rise - configuration.riseFrom) / range, 0), 1) * weight
        }
        history[next] = power
        next = (next + 1) % history.count
        filled = min(filled + 1, history.count)

        hopsSinceHit = min(hopsSinceHit + 1, gapHops)
        let rise = power - lastPower
        defer {
            lastStrength = strength
            lastPower = power
            lastRise = rise
        }

        let least = max(configuration.leastStrength, .leastNonzeroMagnitude)
        // Once the band falls, the hop before may have been the stronger.
        let reached = rise < 0 ? max(strength, lastStrength) : strength
        guard reached >= least else {
            isArmed = true
            return 0
        }
        guard isArmed, strength >= Self.allButFull || rise <= lastRise else { return 0 }
        isArmed = false
        guard hopsSinceHit >= gapHops else { return 0 }
        hopsSinceHit = 0
        return reached
    }

    /// After a break in the stream: what was heard before it is forgotten, and there is no hit until
    /// there is something to compare with again.
    public mutating func reset() {
        filled = 0
        next = 0
        lastStrength = 0
        lastPower = 0
        lastRise = 0
        isArmed = true
    }

    /// The strength at which there is nothing left to wait for.
    private static let allButFull: Float = 0.9
    /// The least power an average counts as, so that a jump from digital silence has a size.
    private static let leastPower: Float = 1e-12

    /// The mean power of the hops before those that overlap this one, or `nil` while there is none.
    /// Summed anew each hop: a running sum would keep the rounding of the loudest hop.
    private func average() -> Float? {
        let count = filled - overlapHops
        guard count > 0 else { return nil }
        let first = filled < history.count ? 0 : next
        var sum: Float = 0
        for i in 0 ..< count {
            sum += history[(first + i) % history.count]
        }
        return sum / Float(count)
    }
}
