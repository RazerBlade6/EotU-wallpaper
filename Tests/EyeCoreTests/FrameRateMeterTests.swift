import EyeCore
import Testing

// The synthetic timestamps are computed as i / rate, not accumulated, so the only error is
// floating-point rounding, far below this.
private let tolerance = 1e-6

private func feed(_ meter: inout FrameRateMeter, rate: Double, from start: Double, count: Int) {
    for i in 0..<count {
        meter.record(start + Double(i) / rate)
    }
}

private func isClose(_ value: Double?, _ expected: Double) -> Bool {
    guard let value else { return false }
    return abs(value - expected) < tolerance
}

@Test func meterMeasuresSteady60Hz() {
    var meter = FrameRateMeter()
    feed(&meter, rate: 60, from: 1000, count: 180)
    #expect(isClose(meter.rate, 60))
    #expect(isClose(meter.shortestInterval, 1.0 / 60))
    #expect(isClose(meter.longestInterval, 1.0 / 60))
}

@Test func meterMeasuresSteady120Hz() {
    var meter = FrameRateMeter()
    feed(&meter, rate: 120, from: 1000, count: 360)
    #expect(isClose(meter.rate, 120))
    #expect(isClose(meter.shortestInterval, 1.0 / 120))
    #expect(isClose(meter.longestInterval, 1.0 / 120))
}

@Test func meterKeepsOnlyTheLastSecond() {
    var meter = FrameRateMeter()
    feed(&meter, rate: 60, from: 0, count: 600)
    // A second's worth at 60 Hz is 60 intervals, so at most 61 samples.
    #expect(meter.sampleCount <= 61)
    #expect(meter.sampleCount >= 60)
}

@Test func meterRollsOffAnOldRate() {
    var meter = FrameRateMeter()
    feed(&meter, rate: 60, from: 0, count: 120)
    let switchTime = 119.0 / 60

    // Half a second in, both rates are still in the window.
    feed(&meter, rate: 120, from: switchTime + 1.0 / 120, count: 60)
    #expect(isClose(meter.shortestInterval, 1.0 / 120))
    #expect(isClose(meter.longestInterval, 1.0 / 60))

    // A further second later, only the new rate is left.
    feed(&meter, rate: 120, from: switchTime + 61.0 / 120, count: 120)
    #expect(isClose(meter.rate, 120))
    #expect(isClose(meter.longestInterval, 1.0 / 120))
}

@Test func meterHandlesALongGap() {
    var meter = FrameRateMeter()
    feed(&meter, rate: 60, from: 0, count: 60)

    // Longer than the window: everything before the gap rolls off.
    meter.record(10)
    #expect(meter.sampleCount == 1)
    #expect(meter.rate == nil)
    #expect(meter.longestInterval == nil)

    // A gap inside the window shows as the longest interval.
    meter.record(10.5)
    meter.record(10.5 + 1.0 / 60)
    #expect(isClose(meter.longestInterval, 0.5))
    #expect(isClose(meter.shortestInterval, 1.0 / 60))
    #expect(isClose(meter.rate, 2 / (0.5 + 1.0 / 60)))
}

@Test func meterNeedsTwoSamples() {
    var meter = FrameRateMeter()
    #expect(meter.rate == nil)
    #expect(meter.shortestInterval == nil)
    #expect(meter.longestInterval == nil)

    meter.record(5)
    #expect(meter.rate == nil)
    #expect(meter.shortestInterval == nil)
    #expect(meter.longestInterval == nil)

    meter.record(5.25)
    #expect(isClose(meter.rate, 4))
}

@Test func meterIgnoresNonIncreasingTimestamps() {
    var meter = FrameRateMeter()
    meter.record(1)
    meter.record(2)
    let before = meter

    meter.record(2)
    meter.record(1.5)
    meter.record(-3)
    meter.record(.nan)
    meter.record(.infinity)

    #expect(meter == before)
    #expect(isClose(meter.rate, 1))
}
