/// How the tap has been doing lately, for the diagnostics: fed one `LevelCounters.Snapshot` about
/// once a second, with the time it was taken, whether or not `--stats` is on.
///
/// Since a snapshot resets the counters' peak, it must be the same snapshot the stats reading takes,
/// never one of its own.
public struct ListeningHealth: Sendable, Equatable {
    /// How far back the peak reaches, in seconds.
    public static let peakWindow: Double = 10

    private struct Mark: Sendable, Equatable {
        var snapshot: LevelCounters.Snapshot
        var time: Double
    }

    private struct Peak: Sendable, Equatable {
        /// When the interval it covers ended.
        var time: Double
        var peak: Float
    }

    /// The snapshot the next interval is measured from.
    private var baseline: Mark?
    /// One per interval recorded, oldest first, none older than `peakWindow` before the newest.
    private var peaks: [Peak] = []

    /// Callbacks per second over the latest interval; `nil` before one has been recorded since the
    /// last baseline, or when it took no time.
    public private(set) var callbacksPerSecond: Double?

    /// When something non-zero last arrived: the end of the latest interval whose sum of squares
    /// grew. `nil` if nothing has since the last reset.
    public private(set) var lastSoundTime: Double?

    public init() {}

    /// Measures the next interval from `snapshot`, taken at `time`, for a tap that has just started,
    /// been rebuilt or been replaced. What came before it is not an interval: the time between
    /// spans a stop, and the snapshot's peak may be the old stream's. The last sound and the peaks
    /// already recorded are kept.
    public mutating func setBaseline(_ snapshot: LevelCounters.Snapshot, at time: Double) {
        baseline = Mark(snapshot: snapshot, time: time)
        callbacksPerSecond = nil
    }

    /// Records the interval from the baseline to `snapshot`, taken at `time`, which becomes the new
    /// baseline. Without a baseline it only becomes one.
    public mutating func record(_ snapshot: LevelCounters.Snapshot, at time: Double) {
        defer { baseline = Mark(snapshot: snapshot, time: time) }
        guard let baseline else { return }

        let elapsed = time - baseline.time
        let callbacks = snapshot.callbacks &- baseline.snapshot.callbacks
        callbacksPerSecond = elapsed.isFinite && elapsed > 0 ? Double(callbacks) / elapsed : nil
        if snapshot.sumOfSquares > baseline.snapshot.sumOfSquares {
            lastSoundTime = time
        }

        // A snapshot's peak already covers only the time since the one before.
        peaks.append(Peak(time: time, peak: snapshot.peak.isNaN ? 0 : snapshot.peak))
        peaks.removeAll { $0.time < time - Self.peakWindow }
    }

    /// The largest peak, as a linear amplitude, over the intervals that ended in the `peakWindow`
    /// seconds up to `time`; `nil` with none.
    public func peak(at time: Double) -> Float? {
        peaks.filter { $0.time >= time - Self.peakWindow && $0.time <= time }.map(\.peak).max()
    }

    /// Seconds from the last sound to `time`; `nil` if nothing has arrived since the last reset.
    public func secondsSinceLastSound(at time: Double) -> Double? {
        lastSoundTime.map { max(time - $0, 0) }
    }

    /// Forgets everything, for when listening stops.
    public mutating func reset() {
        self = ListeningHealth()
    }
}
