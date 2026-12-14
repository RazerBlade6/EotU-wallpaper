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
