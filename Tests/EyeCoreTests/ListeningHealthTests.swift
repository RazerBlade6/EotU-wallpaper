import EyeCore
import Testing

private func snapshot(callbacks: UInt64, sumOfSquares: Double = 0, peak: Float = 0) -> LevelCounters.Snapshot {
    LevelCounters.Snapshot(callbacks: callbacks, frames: callbacks * 512, sumOfSquares: sumOfSquares, peak: peak)
}

@Test func healthWithNothingRecordedKnowsNothing() {
    let health = ListeningHealth()
    #expect(health.callbacksPerSecond == nil)
    #expect(health.lastSoundTime == nil)
    #expect(health.secondsSinceLastSound(at: 5) == nil)
    #expect(health.peak(at: 5) == nil)
}

@Test func healthMeasuresCallbacksPerSecondOverTheLatestInterval() {
    var health = ListeningHealth()
    health.setBaseline(snapshot(callbacks: 0), at: 10)
    #expect(health.callbacksPerSecond == nil)

    health.record(snapshot(callbacks: 100), at: 11)
    #expect(health.callbacksPerSecond == 100)

    // Two seconds, 94 a second.
    health.record(snapshot(callbacks: 288), at: 13)
    #expect(health.callbacksPerSecond == 94)

    // An interval that took no time has no rate.
    health.record(snapshot(callbacks: 300), at: 13)
    #expect(health.callbacksPerSecond == nil)
}

@Test func healthWithoutABaselineOnlyTakesOne() {
    var health = ListeningHealth()
    health.record(snapshot(callbacks: 50, sumOfSquares: 4, peak: 0.5), at: 10)
    #expect(health.callbacksPerSecond == nil)
    #expect(health.lastSoundTime == nil)
    #expect(health.peak(at: 10) == nil)

    health.record(snapshot(callbacks: 150, sumOfSquares: 4, peak: 0.25), at: 11)
    #expect(health.callbacksPerSecond == 100)
    #expect(health.peak(at: 11) == 0.25)
}

@Test func healthTakesTheLastSoundFromAnIntervalWhoseSumOfSquaresGrew() {
    var health = ListeningHealth()
    health.setBaseline(snapshot(callbacks: 0), at: 10)

    // Callbacks of zeros are not sound.
    health.record(snapshot(callbacks: 100), at: 11)
    #expect(health.lastSoundTime == nil)

    health.record(snapshot(callbacks: 200, sumOfSquares: 3, peak: 0.1), at: 12)
    #expect(health.lastSoundTime == 12)
    #expect(health.secondsSinceLastSound(at: 12.4) == 12.4 - 12)

    // Silence again: the last sound stays where it was.
    health.record(snapshot(callbacks: 300, sumOfSquares: 3), at: 13)
    health.record(snapshot(callbacks: 400, sumOfSquares: 3), at: 14)
    #expect(health.lastSoundTime == 12)
    #expect(health.secondsSinceLastSound(at: 14) == 2)
}

@Test func healthKeepsTheLargestPeakOfTheLastTenSeconds() {
    var health = ListeningHealth()
    #expect(ListeningHealth.peakWindow == 10)
    health.setBaseline(snapshot(callbacks: 0), at: 0)
    health.record(snapshot(callbacks: 100, sumOfSquares: 1, peak: 0.5), at: 1)
    for second in 2...11 {
        let counters = snapshot(callbacks: UInt64(second) * 100, sumOfSquares: Double(second), peak: 0.1)
        health.record(counters, at: Double(second))
    }
    // The interval that ended at 1 s is still within ten seconds of 11 s.
    #expect(health.peak(at: 11) == 0.5)
    // Half a second later it has rolled off.
    #expect(health.peak(at: 11.5) == 0.1)

    // Once it has been recorded past, it is gone for good.
    health.record(snapshot(callbacks: 1200, sumOfSquares: 12, peak: 0.2), at: 12)
    #expect(health.peak(at: 12) == 0.2)

    // Long after the last interval there is no peak to give.
    #expect(health.peak(at: 30) == nil)
}

@Test func aZeroPeakIsKeptAsSilence() {
    var health = ListeningHealth()
    health.setBaseline(snapshot(callbacks: 0), at: 0)
    health.record(snapshot(callbacks: 100), at: 1)
    #expect(health.peak(at: 1) == 0)
}

@Test func aNewBaselineStartsTheNextIntervalAndKeepsWhatWasHeard() {
    var health = ListeningHealth()
    health.setBaseline(snapshot(callbacks: 0), at: 0)
    health.record(snapshot(callbacks: 100, sumOfSquares: 2, peak: 0.4), at: 1)
    #expect(health.callbacksPerSecond == 100)

    // The tap is rebuilt at 5 s. What arrived between 1 s and 5 s is not an interval: its sound
    // and its callbacks count for nothing.
    health.setBaseline(snapshot(callbacks: 400, sumOfSquares: 9, peak: 0.9), at: 5)
    #expect(health.callbacksPerSecond == nil)
    #expect(health.lastSoundTime == 1)
    #expect(health.peak(at: 5) == 0.4)

    health.record(snapshot(callbacks: 450, sumOfSquares: 9), at: 6)
    #expect(health.callbacksPerSecond == 50)
    #expect(health.lastSoundTime == 1)
    #expect(health.peak(at: 6) == 0.4)
}

@Test func aResetForgetsEverything() {
    var health = ListeningHealth()
    health.setBaseline(snapshot(callbacks: 0), at: 0)
    health.record(snapshot(callbacks: 100, sumOfSquares: 2, peak: 0.4), at: 1)
    health.reset()
    #expect(health == ListeningHealth())
    #expect(health.callbacksPerSecond == nil)
    #expect(health.lastSoundTime == nil)
    #expect(health.peak(at: 1) == nil)

    // Without a baseline the next snapshot only becomes one.
    health.record(snapshot(callbacks: 200, sumOfSquares: 5, peak: 0.3), at: 2)
    #expect(health.callbacksPerSecond == nil)
    #expect(health.lastSoundTime == nil)
}
