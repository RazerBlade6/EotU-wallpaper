/// How a view is keeping up: its frame rate and how long its frames take, each `nil` until measured.
struct PerformanceReading: Sendable, Equatable {
    /// Frames drawn a second.
    var framesPerSecond: Double?
    /// The mean time, in seconds, from the start of a frame's callback to its commit.
    var cpuTime: Double?
    /// The mean time, in seconds, the GPU spends on a frame.
    var gpuTime: Double?

    /// The worst of `readings`: the lowest frame rate, the largest CPU time and the largest GPU time,
    /// each `nil` only if no reading has that value. All `nil` for no readings.
    static func slowest(of readings: [PerformanceReading]) -> PerformanceReading {
        PerformanceReading(
            framesPerSecond: readings.compactMap(\.framesPerSecond).min(),
            cpuTime: readings.compactMap(\.cpuTime).max(),
            gpuTime: readings.compactMap(\.gpuTime).max()
        )
    }
}
