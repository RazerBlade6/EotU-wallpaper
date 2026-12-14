/// How a view is keeping up: its frame rate, how long its frames take and how long after the sound
/// they are shown, each `nil` until measured.
struct PerformanceReading: Sendable, Equatable {
    /// Frames drawn a second.
    var framesPerSecond: Double?
    /// The mean time, in seconds, from the start of a frame's callback to its commit.
    var cpuTime: Double?
    /// The mean time, in seconds, the GPU spends on a frame.
    var gpuTime: Double?
    /// The mean time, in seconds, from the sound to the frame that shows it.
    var delay: Double?
    /// The mean time, in seconds, from a beat to the frame that shows it.
    var beatDelay: Double?
    /// The longest time, in seconds, from a beat to the frame that shows it.
    var worstBeatDelay: Double?

    /// The worst of `readings`: the lowest frame rate and the largest of every time, each `nil` only if
    /// no reading has that value. All `nil` for no readings.
    static func slowest(of readings: [PerformanceReading]) -> PerformanceReading {
        PerformanceReading(
            framesPerSecond: readings.compactMap(\.framesPerSecond).min(),
            cpuTime: readings.compactMap(\.cpuTime).max(),
            gpuTime: readings.compactMap(\.gpuTime).max(),
            delay: readings.compactMap(\.delay).max(),
            beatDelay: readings.compactMap(\.beatDelay).max(),
            worstBeatDelay: readings.compactMap(\.worstBeatDelay).max()
        )
    }

    /// `seconds` in whole milliseconds, rounded, with the unit: `48 ms`.
    static func milliseconds(_ seconds: Double) -> String {
        // `String(format:)` without a locale is not localised; it also copes with a value that is not finite.
        String(format: "%.0f ms", (seconds * 1000).rounded())
    }
}
