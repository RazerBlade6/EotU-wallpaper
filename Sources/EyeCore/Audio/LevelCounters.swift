import Synchronization

/// Running totals of what the audio thread has received, for the main thread to read.
///
/// The audio thread is the only writer and the main thread the only reader. Every field is an
/// atomic, so neither side ever takes a lock: the writer runs on a real-time thread.
public final class LevelCounters: Sendable {
    /// The totals at one instant. The peak covers only the time since the previous snapshot.
    public struct Snapshot: Sendable, Equatable {
        public var callbacks: UInt64
        public var frames: UInt64
        public var sumOfSquares: Double
        public var peak: Float

        public init(callbacks: UInt64, frames: UInt64, sumOfSquares: Double, peak: Float) {
            self.callbacks = callbacks
            self.frames = frames
            self.sumOfSquares = sumOfSquares
            self.peak = peak
        }
    }

    private let callbacks = Atomic<UInt64>(0)
    private let frames = Atomic<UInt64>(0)
    private let sumOfSquares = Atomic<Double>(0)
    /// The peak's bit pattern. For non-negative floats the bit patterns sort in the same order as
    /// the values, so an integer `max` keeps the largest peak without a compare-and-swap loop.
    private let peakBits = Atomic<UInt32>(0)

    public init() {}

    /// Adds one callback's worth. Audio thread only: it is the single writer, which is what lets the
    /// sum of squares be a plain load and store rather than a read-modify-write.
    public func add(frames frameCount: Int, sumOfSquares squares: Double, peak: Float) {
        sumOfSquares.store(sumOfSquares.load(ordering: .relaxed) + squares, ordering: .relaxed)
        frames.wrappingAdd(UInt64(max(frameCount, 0)), ordering: .relaxed)
        // A NaN would otherwise stick as the largest bit pattern.
        let magnitude = peak.isNaN ? 0 : abs(peak)
        peakBits.max(magnitude.bitPattern, ordering: .relaxed)
        // Last and releasing: a reader that sees this callback counted also sees its other fields.
        callbacks.wrappingAdd(1, ordering: .releasing)
    }

    /// The running sum of squares, read without resetting the peak, for a reader that only needs
    /// to know whether anything non-zero has arrived.
    public var totalSumOfSquares: Double {
        sumOfSquares.load(ordering: .relaxed)
    }

    /// The totals now, and the peak since the last snapshot, which this resets.
    ///
    /// The fields are read one at a time, not as one unit, so a callback that lands during the read
    /// can have its peak counted in this interval and its totals in the next. Nothing is lost
    /// overall, and for a once-a-second readout that blur at the edge of an interval is acceptable.
    public func snapshot() -> Snapshot {
        let callbacks = callbacks.load(ordering: .acquiring)
        return Snapshot(
            callbacks: callbacks,
            frames: frames.load(ordering: .relaxed),
            sumOfSquares: sumOfSquares.load(ordering: .relaxed),
            peak: Float(bitPattern: peakBits.exchange(0, ordering: .relaxed))
        )
    }
}
