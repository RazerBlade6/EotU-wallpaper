/// Measures how often something happens, over the last second.
///
/// Fed event timestamps in seconds. It reports over the samples no older than `window` before the
/// newest one, so an old rate rolls off within a second of changing.
public struct FrameRateMeter: Sendable, Equatable {
    /// How far back from the newest sample the measurement reaches, in seconds.
    public static let window: Double = 1

    /// The most samples kept. Far above any display's rate; it only bounds the storage.
    public static let capacity = 1024

    /// Ascending timestamps, all within `window` of the last one.
    private var samples: [Double] = []

    public init() {}

    /// Adds an event. Timestamps that are not later than the newest one, or not finite, are ignored.
    public mutating func record(_ timestamp: Double) {
        guard timestamp.isFinite else { return }
        if let newest = samples.last, timestamp <= newest { return }

        samples.append(timestamp)
        let cutoff = timestamp - Self.window
        if let firstKept = samples.firstIndex(where: { $0 >= cutoff }), firstKept > 0 {
            samples.removeFirst(firstKept)
        }
        if samples.count > Self.capacity {
            samples.removeFirst(samples.count - Self.capacity)
        }
    }

    /// The number of samples in the window.
    public var sampleCount: Int { samples.count }

    /// Events per second: the intervals in the window divided by the time they span.
    /// `nil` with fewer than two samples.
    public var rate: Double? {
        guard samples.count >= 2, let first = samples.first, let last = samples.last else { return nil }
        return Double(samples.count - 1) / (last - first)
    }

    /// The shortest time between two consecutive samples in the window, in seconds.
    public var shortestInterval: Double? {
        intervals.min()
    }

    /// The longest time between two consecutive samples in the window, in seconds.
    public var longestInterval: Double? {
        intervals.max()
    }

    private var intervals: [Double] {
        zip(samples.dropFirst(), samples).map { $0 - $1 }
    }
}
