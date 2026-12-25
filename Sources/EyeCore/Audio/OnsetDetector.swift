import Foundation

/// Finds beats in the bass bins of the power spectrum, one hop at a time.
///
/// Each hop's flux is the summed rise of the bins since the last hop, read against a reference that
/// moves with the volume, so the volume setting has no effect. The reference sets what the strength
/// means: against the loudness it is how hard the beat hits in the music, and against the bass how
/// hard it hits for that track's own bass. A beat is a local peak of the flux that clears a
/// threshold: the larger of a floor, a multiple of the recent median flux and a trace of the last
/// beat that fades away. Peaks closer together than the refractory time are one beat.
///
/// A peak can only be confirmed once the next hop's flux is known, so a beat returned by `process`
/// belongs to the hop before.
///
/// A pure value type: its storage is allocated in `init`, so `process` does not allocate.
public struct OnsetDetector: Sendable {
    public struct Configuration: Sendable, Equatable {
        /// A peak must exceed this many times the median flux.
        public var thresholdRatio: Float
        /// Seconds of flux the median is taken over.
        public var medianWindow: Double
        /// Seconds after a beat in which no other beat can be confirmed.
        public var refractory: Double
        /// No flux at or below this can be a beat, so near silence never beats.
        public var minimumFlux: Float
        /// The flux that reads strength 1.
        public var fullFlux: Float
        /// Seconds, a time constant: how fast the last beat's trace fades from the threshold. 0
        /// means no trace.
        public var thresholdDecay: Double

        public init(
            thresholdRatio: Float = 1.5,
            medianWindow: Double = 0.5,
            refractory: Double = 0.11,
            minimumFlux: Float = 0.04,
            fullFlux: Float = 0.6,
            thresholdDecay: Double = 0.15
        ) {
            self.thresholdRatio = thresholdRatio
            self.medianWindow = medianWindow
            self.refractory = refractory
            self.minimumFlux = minimumFlux
            self.fullFlux = fullFlux
            self.thresholdDecay = thresholdDecay
        }
    }

    public let hopDuration: Double
    public let binCount: Int
    public let configuration: Configuration

    /// Hops of flux the median is taken over.
    private let historyHops: Int
    /// Hops that must pass after a beat before the next can be confirmed.
    private let refractoryHops: Int
    /// What the trace is multiplied by each hop.
    private let traceGain: Float

    /// The last `historyHops` flux values, oldest at `historyStart`.
    private var history: [Float]
    private var historyStart = 0
    /// Where the history is sorted to find its median.
    private var sorted: [Float]
    /// The bins of the last hop.
    private var previous: [Float]
    private var hasPrevious = false
    /// The last hop's flux, which becomes a beat if this hop's flux is no higher.
    private var candidate: Float = 0
    /// The threshold the candidate had to clear, fixed when it arrived.
    private var candidateThreshold: Float = .infinity
    /// Hops since the last beat, capped at `refractoryHops`.
    private var hopsSinceBeat: Int
    /// The last beat's flux, fading.
    private var trace: Float = 0

    public init(hopDuration: Double, binCount: Int, configuration: Configuration = Configuration()) {
        precondition(hopDuration.isFinite && hopDuration > 0, "hopDuration must be finite and positive")
        precondition(binCount >= 0, "binCount must not be negative")
        precondition(configuration.fullFlux > 0, "fullFlux must be positive")
        precondition(configuration.minimumFlux >= 0, "minimumFlux must not be negative")
        precondition(configuration.thresholdRatio >= 0, "thresholdRatio must not be negative")
        precondition(
            configuration.medianWindow.isFinite && configuration.medianWindow >= 0,
            "medianWindow must be finite and not negative"
        )
        precondition(
            configuration.refractory.isFinite && configuration.refractory >= 0,
            "refractory must be finite and not negative"
        )
        precondition(
            configuration.thresholdDecay.isFinite && configuration.thresholdDecay >= 0,
            "thresholdDecay must be finite and not negative"
        )

        self.hopDuration = hopDuration
        self.binCount = binCount
        self.configuration = configuration

        historyHops = max(1, Int((configuration.medianWindow / hopDuration).rounded()))
        refractoryHops = max(1, Int((configuration.refractory / hopDuration).rounded(.up)))
        traceGain = configuration.thresholdDecay > 0
            ? Float(exp(-hopDuration / configuration.thresholdDecay))
            : 0

        history = [Float](repeating: 0, count: historyHops)
        sorted = [Float](repeating: 0, count: historyHops)
        previous = [Float](repeating: 0, count: binCount)
        hopsSinceBeat = refractoryHops
    }

    /// Takes one hop's bass bins and returns the strength (0 < s <= 1) of a beat confirmed by this
    /// hop, or 0. A beat belongs to the hop before.
    ///
    /// `referencePower` is the linear power the flux is read against. A silent hop, or a reference
    /// that is not finite and positive, gives no flux.
    public mutating func process(bins: UnsafeBufferPointer<Float>, referencePower: Float, isSilent: Bool) -> Float {
        precondition(bins.count == binCount, "bins must hold exactly binCount values")

        var flux: Float = 0
        if hasPrevious, !isSilent, referencePower.isFinite, referencePower > 0 {
            var rise: Float = 0
            for i in 0 ..< binCount {
                rise += max(0, bins[i] - previous[i])
            }
            flux = rise / referencePower
            if !flux.isFinite { flux = 0 }
        }
        // Always kept, even when silent, so the hop after a silence compares against it.
        for i in 0 ..< binCount {
            previous[i] = bins[i]
        }
        hasPrevious = true

        hopsSinceBeat = min(hopsSinceBeat + 1, refractoryHops)
        trace *= traceGain

        // The candidate is a peak when this hop's flux does not rise above it.
        var beat: Float = 0
        if candidate > candidateThreshold, candidate >= flux, hopsSinceBeat >= refractoryHops {
            beat = min(1, (candidate / configuration.fullFlux).squareRoot())
            hopsSinceBeat = 0
            trace = candidate * traceGain
        }

        candidateThreshold = max(configuration.minimumFlux, configuration.thresholdRatio * median(), trace)
        candidate = flux

        history[historyStart] = flux
        historyStart = (historyStart + 1) % historyHops

        return beat
    }

    /// After a break in the stream: the next hop only primes the detector and cannot confirm a
    /// beat. The history, the trace and the refractory count are kept.
    public mutating func reset() {
        hasPrevious = false
        candidate = 0
        candidateThreshold = .infinity
    }

    /// The element at `historyHops / 2` of the history sorted ascending. An insertion sort into
    /// storage made in `init`, so it does not allocate.
    private mutating func median() -> Float {
        let count = historyHops
        for i in 0 ..< count {
            let value = history[i]
            var j = i
            while j > 0, sorted[j - 1] > value {
                sorted[j] = sorted[j - 1]
                j -= 1
            }
            sorted[j] = value
        }
        return sorted[count / 2]
    }
}
