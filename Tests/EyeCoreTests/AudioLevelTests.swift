import EyeCore
import Foundation
import Testing

// The samples are Float and vDSP sums them in Float, so over a second of samples the relative error
// of the sum of squares is around 1e-5, about 1e-4 dB. A hundredth of a dB leaves a wide margin.
private let dBTolerance = 0.01

/// One second of a 1 kHz sine at 48 kHz: exactly 48 periods, so its RMS is amplitude / sqrt(2).
private func sine(amplitude: Float, count: Int = 48000) -> [Float] {
    (0..<count).map { i in amplitude * Float(sin(2 * Double.pi * 1000 * Double(i) / 48000)) }
}

private func rmsAndPeak(_ samples: [Float]) -> (rms: Double, peak: Double) {
    let measured = samples.withUnsafeBufferPointer { AudioLevel.measure($0) }
    let rms = (measured.sumOfSquares / Double(samples.count)).squareRoot()
    return (AudioLevel.dBFS(amplitude: rms), AudioLevel.dBFS(amplitude: Double(measured.peak)))
}

private func isClose(_ value: Double, _ expected: Double) -> Bool {
    abs(value - expected) < dBTolerance
}

@Test func measureOfSilenceIsZero() {
    let silence = [Float](repeating: 0, count: 512)
    let measured = silence.withUnsafeBufferPointer { AudioLevel.measure($0) }
    #expect(measured.sumOfSquares == 0)
    #expect(measured.peak == 0)
}

@Test func measureOfAnEmptyBufferIsZero() {
    let measured = AudioLevel.measure(UnsafeBufferPointer(start: nil, count: 0))
    #expect(measured.sumOfSquares == 0)
    #expect(measured.peak == 0)
}

@Test func measureTakesThePeakMagnitude() {
    let samples: [Float] = [0.25, -0.75, 0.5]
    let measured = samples.withUnsafeBufferPointer { AudioLevel.measure($0) }
    #expect(measured.peak == 0.75)
    // Each value is exact in binary, so the sum of squares is too.
    #expect(measured.sumOfSquares == 0.0625 + 0.5625 + 0.25)
}

@Test func fullScaleSineIsMinus3dBFS() {
    let level = rmsAndPeak(sine(amplitude: 1))
    #expect(isClose(level.rms, -3.0103))
    #expect(isClose(level.peak, 0))
}

@Test func halfScaleSineIs6dBLower() {
    let full = rmsAndPeak(sine(amplitude: 1))
    let half = rmsAndPeak(sine(amplitude: 0.5))
    #expect(isClose(full.rms - half.rms, 6.0206))
    #expect(isClose(full.peak - half.peak, 6.0206))
}

@Test func dBFSOfZeroIsNegativeInfinity() {
    #expect(AudioLevel.dBFS(amplitude: 0) == -.infinity)
    #expect(AudioLevel.dBFS(amplitude: 1) == 0)
    #expect(AudioLevel.dBFS(amplitude: -1) == 0)
}

@Test func readingFromTwoSnapshots() throws {
    let earlier = LevelCounters.Snapshot(callbacks: 10, frames: 4800, sumOfSquares: 100, peak: 0.3)
    // 94 callbacks and 48000 stereo frames; the sum of squares grows by 96000 samples x 0.01,
    // an RMS of 0.1, which is -20 dBFS.
    let later = LevelCounters.Snapshot(callbacks: 104, frames: 52800, sumOfSquares: 1060, peak: 0.5)
    let reading = AudioLevel.reading(from: earlier, to: later, elapsed: 1, channelCount: 2)

    #expect(reading.callbacksPerSecond == 94)
    #expect(reading.framesPerSecond == 48000)
    guard case let .sound(rms, peak) = reading.level else {
        Issue.record("expected a level, got \(reading.level)")
        return
    }
    #expect(isClose(rms, -20))
    #expect(isClose(peak, -6.0206))

    // Half a second for the same counts doubles the rates.
    let faster = AudioLevel.reading(from: earlier, to: later, elapsed: 0.5, channelCount: 2)
    #expect(faster.callbacksPerSecond == 188)
    #expect(faster.framesPerSecond == 96000)
}

@Test func readingWithNoCallbacks() {
    let snapshot = LevelCounters.Snapshot(callbacks: 50, frames: 25600, sumOfSquares: 12, peak: 0)
    let reading = AudioLevel.reading(from: snapshot, to: snapshot, elapsed: 1, channelCount: 2)
    #expect(reading.level == .noCallbacks)
    #expect(reading.callbacksPerSecond == 0)
    #expect(reading.framesPerSecond == 0)
}

@Test func readingWithAllZeros() {
    let earlier = LevelCounters.Snapshot(callbacks: 0, frames: 0, sumOfSquares: 0, peak: 0)
    let later = LevelCounters.Snapshot(callbacks: 94, frames: 48000, sumOfSquares: 0, peak: 0)
    let reading = AudioLevel.reading(from: earlier, to: later, elapsed: 1, channelCount: 2)
    #expect(reading.level == .silent)
    #expect(reading.callbacksPerSecond == 94)
    #expect(reading.framesPerSecond == 48000)
}

@Test func readingWithCallbacksButNoFramesIsSilent() {
    let earlier = LevelCounters.Snapshot(callbacks: 0, frames: 0, sumOfSquares: 0, peak: 0)
    let later = LevelCounters.Snapshot(callbacks: 3, frames: 0, sumOfSquares: 0, peak: 0)
    let reading = AudioLevel.reading(from: earlier, to: later, elapsed: 1, channelCount: 2)
    #expect(reading.level == .silent)
}

@Test func readingWithNoElapsedTimeHasNoRates() {
    let earlier = LevelCounters.Snapshot(callbacks: 0, frames: 0, sumOfSquares: 0, peak: 0)
    let later = LevelCounters.Snapshot(callbacks: 2, frames: 1024, sumOfSquares: 20.48, peak: 0.5)
    for elapsed in [0, -1, Double.nan] {
        let reading = AudioLevel.reading(from: earlier, to: later, elapsed: elapsed, channelCount: 2)
        #expect(reading.callbacksPerSecond == nil)
        #expect(reading.framesPerSecond == nil)
        // The level does not depend on time.
        guard case let .sound(rms, _) = reading.level else {
            Issue.record("expected a level, got \(reading.level)")
            continue
        }
        #expect(isClose(rms, -20))
    }
}
