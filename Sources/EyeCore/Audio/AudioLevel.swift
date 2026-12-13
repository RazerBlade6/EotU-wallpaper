import Accelerate

/// Level arithmetic for the audio readout: what a buffer contributes, decibel conversion, and a
/// reading over the interval between two snapshots of `LevelCounters`.
public enum AudioLevel {
    /// The level over one interval.
    public struct Reading: Sendable, Equatable {
        public enum Level: Sendable, Equatable {
            /// No callbacks arrived in the interval. On macOS 27 this is how silence looks (PLAN 4.7).
            case noCallbacks
            /// Callbacks arrived, but every sample in them was zero. Denied permission looks like this.
            case silent
            /// A real level. RMS is over every sample in the interval; peak is the largest magnitude.
            case sound(rmsDBFS: Double, peakDBFS: Double)
        }

        public let level: Level
        /// `nil` when no time elapsed.
        public let callbacksPerSecond: Double?
        /// `nil` when no time elapsed.
        public let framesPerSecond: Double?

        public init(level: Level, callbacksPerSecond: Double?, framesPerSecond: Double?) {
            self.level = level
            self.callbacksPerSecond = callbacksPerSecond
            self.framesPerSecond = framesPerSecond
        }
    }

    /// The sum of squares and the largest magnitude of `samples`; both zero for an empty buffer.
    ///
    /// Called on the real-time audio thread, so it must not allocate, lock or log: vDSP works in place
    /// on the caller's memory and writes its results into locals.
    public static func measure(_ samples: UnsafeBufferPointer<Float>) -> (sumOfSquares: Double, peak: Float) {
        guard let base = samples.baseAddress, !samples.isEmpty else { return (0, 0) }
        let count = vDSP_Length(samples.count)
        var sumOfSquares: Float = 0
        var peak: Float = 0
        vDSP_svesq(base, 1, &sumOfSquares, count)
        vDSP_maxmgv(base, 1, &peak, count)
        return (Double(sumOfSquares), peak)
    }

    /// A linear amplitude in dBFS, where 1 is full scale: `20 log10(amplitude)`.
    ///
    /// Zero gives negative infinity, which is what silence is on a log scale. The sign of the
    /// amplitude is ignored.
    public static func dBFS(amplitude: Double) -> Double {
        20 * log10(abs(amplitude))
    }

    /// The reading over the interval from `earlier` to `later`, which were taken `elapsed` seconds
    /// apart from a tap with `channelCount` channels.
    ///
    /// The peak is `later`'s, since a snapshot's peak already covers only the time since the one before.
    /// Callbacks that carried no frames count as silent: there is no sample to measure.
    public static func reading(
        from earlier: LevelCounters.Snapshot,
        to later: LevelCounters.Snapshot,
        elapsed: Double,
        channelCount: Int
    ) -> Reading {
        let callbacks = later.callbacks &- earlier.callbacks
        let frames = later.frames &- earlier.frames

        let hasTime = elapsed.isFinite && elapsed > 0
        let callbacksPerSecond = hasTime ? Double(callbacks) / elapsed : nil
        let framesPerSecond = hasTime ? Double(frames) / elapsed : nil

        let level: Reading.Level
        let samples = Double(frames) * Double(max(channelCount, 0))
        let sumOfSquares = max(later.sumOfSquares - earlier.sumOfSquares, 0)
        if callbacks == 0 {
            level = .noCallbacks
        } else if samples == 0 || (sumOfSquares == 0 && later.peak == 0) {
            level = .silent
        } else {
            level = .sound(
                rmsDBFS: dBFS(amplitude: (sumOfSquares / samples).squareRoot()),
                peakDBFS: dBFS(amplitude: Double(later.peak))
            )
        }
        return Reading(level: level, callbacksPerSecond: callbacksPerSecond, framesPerSecond: framesPerSecond)
    }
}
