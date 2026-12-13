import EyeCore
import Testing

@Test func countersStartAtZero() {
    let counters = LevelCounters()
    #expect(counters.snapshot() == LevelCounters.Snapshot(callbacks: 0, frames: 0, sumOfSquares: 0, peak: 0))
}

@Test func countersAccumulateTotals() {
    let counters = LevelCounters()
    counters.add(frames: 512, sumOfSquares: 1.5, peak: 0.25)
    counters.add(frames: 512, sumOfSquares: 2.5, peak: 0.75)
    counters.add(frames: 480, sumOfSquares: 0, peak: 0.5)

    let snapshot = counters.snapshot()
    #expect(snapshot.callbacks == 3)
    #expect(snapshot.frames == 1504)
    #expect(snapshot.sumOfSquares == 4)
    #expect(snapshot.peak == 0.75)
}

@Test func snapshotResetsOnlyThePeak() {
    let counters = LevelCounters()
    counters.add(frames: 512, sumOfSquares: 1, peak: 0.9)
    _ = counters.snapshot()

    let quiet = counters.snapshot()
    #expect(quiet.peak == 0)
    #expect(quiet.callbacks == 1)
    #expect(quiet.frames == 512)
    #expect(quiet.sumOfSquares == 1)

    counters.add(frames: 512, sumOfSquares: 1, peak: 0.1)
    let next = counters.snapshot()
    #expect(next.peak == 0.1)
    #expect(next.callbacks == 2)
    #expect(next.frames == 1024)
    #expect(next.sumOfSquares == 2)
}

@Test func totalSumOfSquaresLeavesThePeakAlone() {
    let counters = LevelCounters()
    #expect(counters.totalSumOfSquares == 0)
    counters.add(frames: 512, sumOfSquares: 1.5, peak: 0.25)
    counters.add(frames: 512, sumOfSquares: 2.5, peak: 0.75)
    #expect(counters.totalSumOfSquares == 4)
    #expect(counters.totalSumOfSquares == 4)

    let snapshot = counters.snapshot()
    #expect(snapshot.peak == 0.75)
    #expect(snapshot.sumOfSquares == 4)
}

@Test func peakIsAMagnitudeAndIgnoresNaN() {
    let counters = LevelCounters()
    counters.add(frames: 1, sumOfSquares: 0, peak: -0.5)
    counters.add(frames: 1, sumOfSquares: 0, peak: .nan)
    #expect(counters.snapshot().peak == 0.5)
}
