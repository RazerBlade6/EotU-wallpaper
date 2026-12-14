@testable import EyeOfTheUniverse
import EyeCore
import Testing

private let frame = 1.0 / 60

/// A driver whose features are given, in turn, by `next`.
@MainActor
private final class Harness {
    var next: [AudioFeatures] = []
    private(set) var driver: SceneDriver!

    init() {
        driver = SceneDriver(readFeatures: { [unowned self] in
            self.next.isEmpty ? .silent : self.next.removeFirst()
        })
    }
}

private func features(level: Float, beat: Float) -> AudioFeatures {
    AudioFeatures(level: level, bass: 0.3, mid: 0.2, high: 0.1, beat: beat, drama: 0.05, isSilent: false)
}

@MainActor
@Test func theDriversTuningIsTheDirectors() {
    let harness = Harness()
    #expect(harness.driver.tuning == .defaults)

    var tuning = Tuning.defaults
    tuning.eyeScale = 1.1
    tuning.flowGain = 1.5
    harness.driver.tuning = tuning
    #expect(harness.driver.live.director.tuning == tuning)
    #expect(harness.driver.tuning == tuning)
}

@MainActor
@Test func aMeterReadingIsSilentBeforeAnythingIsRead() {
    let harness = Harness()
    #expect(harness.driver.lastFeatures == .silent)
    #expect(harness.driver.takeMeterReading() == .silent)
    // The first frame only starts the clock: nothing is read.
    _ = harness.driver.scene(at: 100)
    #expect(harness.driver.takeMeterReading() == .silent)
}

@MainActor
@Test func aMeterReadingKeepsTheStrongestBeatSinceTheLast() {
    let harness = Harness()
    harness.next = [
        features(level: 0.5, beat: 0),
        features(level: 0.6, beat: 0.7),
        features(level: 0.7, beat: 0.4),
        features(level: 0.8, beat: 0),
    ]
    for index in 0 ... 4 {
        _ = harness.driver.scene(at: 100 + Double(index) * frame)
    }
    #expect(harness.next.isEmpty)
    #expect(harness.driver.lastFeatures == features(level: 0.8, beat: 0))

    #expect(harness.driver.takeMeterReading() == features(level: 0.8, beat: 0.7))
    #expect(harness.driver.takeMeterReading() == features(level: 0.8, beat: 0))
}
