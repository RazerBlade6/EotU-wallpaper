@testable import EyeOfTheUniverse
import Testing

@Test func theSlowestReadingTakesTheWorstOfEach() {
    let readings = [
        PerformanceReading(framesPerSecond: 60, cpuTime: 0.002, gpuTime: 0.004),
        PerformanceReading(framesPerSecond: 48, cpuTime: 0.001, gpuTime: nil),
        PerformanceReading(framesPerSecond: nil, cpuTime: 0.003, gpuTime: 0.003),
    ]
    #expect(
        PerformanceReading.slowest(of: readings)
            == PerformanceReading(framesPerSecond: 48, cpuTime: 0.003, gpuTime: 0.004)
    )
}

@Test func theSlowestReadingIsNilOnlyWhereNoReadingHasAValue() {
    let readings = [
        PerformanceReading(framesPerSecond: nil, cpuTime: 0.002, gpuTime: nil),
        PerformanceReading(framesPerSecond: nil, cpuTime: nil, gpuTime: nil),
    ]
    #expect(
        PerformanceReading.slowest(of: readings)
            == PerformanceReading(framesPerSecond: nil, cpuTime: 0.002, gpuTime: nil)
    )
}

@Test func theSlowestOfNoReadingsIsAllNil() {
    #expect(
        PerformanceReading.slowest(of: [])
            == PerformanceReading(framesPerSecond: nil, cpuTime: nil, gpuTime: nil)
    )
}

@Test func theSlowestReadingTakesTheLargestDelays() {
    let readings = [
        PerformanceReading(delay: 0.04, beatDelay: 0.05, worstBeatDelay: nil),
        PerformanceReading(delay: 0.06, beatDelay: nil, worstBeatDelay: 0.08),
        PerformanceReading(delay: nil, beatDelay: 0.07, worstBeatDelay: 0.07),
    ]
    let slowest = PerformanceReading.slowest(of: readings)
    #expect(slowest.delay == 0.06)
    #expect(slowest.beatDelay == 0.07)
    #expect(slowest.worstBeatDelay == 0.08)

    let partial = PerformanceReading.slowest(of: [
        PerformanceReading(delay: 0.04),
        PerformanceReading(),
    ])
    #expect(partial == PerformanceReading(delay: 0.04))
    #expect(PerformanceReading.slowest(of: []).delay == nil)
    #expect(PerformanceReading.slowest(of: []).beatDelay == nil)
    #expect(PerformanceReading.slowest(of: []).worstBeatDelay == nil)
}
