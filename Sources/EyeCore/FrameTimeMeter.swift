/// Measures how long something takes, over the last second.
///
/// Fed durations in seconds, each with the timestamp, in seconds, of the event it belongs to. It
/// reports over the samples no older than `window` before the newest timestamp, so an old time rolls
/// off within a second of changing.
public struct FrameTimeMeter: Sendable, Equatable {
    /// How far back from the newest timestamp the measurement reaches, in seconds.
    public static let window: Double = 1

    /// The most samples kept. Far above any display's rate; it only bounds the storage.
    public static let capacity = 1024

    private struct Sample: Sendable, Equatable {
        var timestamp: Double
        var duration: Double
    }

    /// In the order they were recorded, all within `window` of `newest`.
    private var samples: [Sample] = []
    /// The latest timestamp recorded.
    private var newest: Double?

    public init() {}

    /// Adds a duration taken at `timestamp`. A duration that is negative or not finite, or a
    /// timestamp that is not finite, is ignored.
    public mutating func record(_ duration: Double, at timestamp: Double) {
        guard duration.isFinite, duration >= 0, timestamp.isFinite else { return }

        samples.append(Sample(timestamp: timestamp, duration: duration))
        let latest = max(newest ?? timestamp, timestamp)
        newest = latest
        let cutoff = latest - Self.window
        samples.removeAll { $0.timestamp < cutoff }
        if samples.count > Self.capacity {
            samples.removeFirst(samples.count - Self.capacity)
        }
    }

    /// The number of samples in the window.
    public var sampleCount: Int { samples.count }

    /// The mean of the durations in the window, in seconds. `nil` with none.
    public var average: Double? {
        guard !samples.isEmpty else { return nil }
        return samples.reduce(0) { $0 + $1.duration } / Double(samples.count)
    }

    /// The longest duration in the window, in seconds. `nil` with none.
    public var worst: Double? {
        samples.map(\.duration).max()
    }
}
