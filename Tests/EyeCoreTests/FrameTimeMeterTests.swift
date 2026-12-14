import EyeCore
import Testing

@Test func aTimeMeterWithNoSamplesReportsNothing() {
    let meter = FrameTimeMeter()
    #expect(meter.average == nil)
    #expect(meter.worst == nil)
    #expect(meter.sampleCount == 0)
}

@Test func aTimeMeterGivesTheMeanAndTheLargest() {
    var meter = FrameTimeMeter()
    meter.record(0.002, at: 10)
    meter.record(0.006, at: 10.1)
    meter.record(0.004, at: 10.2)
    #expect(meter.sampleCount == 3)
    #expect(abs((meter.average ?? 0) - 0.004) < 1e-12)
    #expect(meter.worst == 0.006)
}

@Test func aTimeMeterDropsSamplesOlderThanItsWindow() {
    var meter = FrameTimeMeter()
    meter.record(0.009, at: 10)
    meter.record(0.002, at: 10.5)
    meter.record(0.004, at: 11.25)
    #expect(meter.sampleCount == 2)
    #expect(meter.worst == 0.004)
    #expect(abs((meter.average ?? 0) - 0.003) < 1e-12)
}

@Test func aTimeMeterIgnoresBadSamples() {
    var meter = FrameTimeMeter()
    meter.record(-0.001, at: 10)
    meter.record(.nan, at: 10)
    meter.record(.infinity, at: 10)
    meter.record(0.001, at: .nan)
    #expect(meter.sampleCount == 0)
    #expect(meter.average == nil)

    meter.record(0.003, at: 10)
    #expect(meter.sampleCount == 1)
    #expect(meter.average == 0.003)
}

@Test func aTimeMeterKeepsNoMoreThanItsCapacity() {
    var meter = FrameTimeMeter()
    // Every sample within the window, so only the capacity drops any.
    for index in 0 ..< FrameTimeMeter.capacity + 100 {
        meter.record(index < 100 ? 1 : 0.001, at: 10 + Double(index) * 1e-6)
    }
    #expect(meter.sampleCount == FrameTimeMeter.capacity)
    // The oldest, the large ones, went first.
    #expect(meter.worst == 0.001)
}
