@testable import EyeOfTheUniverse
import EyeCore
import Testing

private let frame = 1.0 / 60

/// Lively music: a loud level, strong bass and highs and some drama, no beat.
private let lively = AudioFeatures(level: 0.9, bass: 0.8, mid: 0, high: 0.7, beat: 0, drama: 0.5, isSilent: false)

/// A driver whose features are `features`, at first `lively`, with its reads counted and its lines
/// kept.
@MainActor
private final class Harness {
    var reads = 0
    var lines: [String] = []
    var features = lively
    private(set) var driver: SceneDriver!

    init(printsStats: Bool = false) {
        driver = SceneDriver(
            printsStats: printsStats,
            output: { [unowned self] in self.lines.append($0) },
            readFeatures: { [unowned self] in
                self.reads += 1
                return self.features
            }
        )
    }

    /// Asks for the scene at `count` timestamps a frame apart, from `start`.
    func run(frames count: Int, from start: Double = 100) {
        for index in 0 ..< count {
            _ = driver.scene(at: start + Double(index) * frame)
        }
    }
}

@Test func sceneStatsLineHasTheAgreedShape() {
    #expect(
        SceneDriver.statsLine(swell: 0.416, flowSpeed: 0.35, sparks: 212, embers: 30, beams: 8, wake: 1)
            == "scene: swell 0.42, flow 0.35, 212 sparks, 30 embers, 8 beams, wake 1.00"
    )
}

@MainActor
@Test func withStatsTheDriverPrintsALineAboutOnceASecond() {
    let harness = Harness(printsStats: true)
    harness.run(frames: 150)
    #expect(harness.lines.count == 2)
    #expect(harness.lines.allSatisfy { $0.hasPrefix("scene: swell ") })
}

@MainActor
@Test func withoutStatsTheDriverPrintsNothing() {
    let harness = Harness()
    harness.run(frames: 150)
    #expect(harness.lines.isEmpty)
    #expect(harness.reads == 149)
}

@MainActor
@Test func twoViewsAskingForTheSameFrameReadTheFeaturesOnce() {
    let harness = Harness()
    let first = harness.driver.scene(at: 100)
    #expect(harness.reads == 0)
    #expect(first == harness.driver.scene(at: 100))
    #expect(harness.reads == 0)

    let second = harness.driver.scene(at: 100 + frame)
    #expect(harness.reads == 1)
    #expect(harness.driver.scene(at: 100 + frame) == second)
    #expect(harness.reads == 1)
}

@MainActor
@Test func theDriversSparksReachIsTheDirectors() {
    let harness = Harness()
    #expect(harness.driver.sparkReach == ParticleSettings().reach)
    harness.driver.sparkReach = 2.6
    #expect(harness.driver.live.director.sparkReach == 2.6)
    #expect(harness.driver.sparkReach == 2.6)
}

/// The timing a driver reads, and how often it was read.
@MainActor
private final class TimingSource {
    var next = SoundTiming(soundTime: 1, windowCentre: 0.02, hop: 0.01)
    var reads = 0
}

@MainActor
@Test func theDriverKeepsTheSoundTimingReadWithTheFeatures() {
    let source = TimingSource()
    let driver = SceneDriver(
        readSoundTiming: {
            source.reads += 1
            return source.next
        },
        readFeatures: { lively }
    )
    #expect(driver.soundTiming == nil)

    // The first frame only starts the clock: nothing is read.
    _ = driver.scene(at: 100)
    #expect(driver.soundTiming == nil)
    #expect(source.reads == 0)

    _ = driver.scene(at: 100 + frame)
    #expect(source.reads == 1)
    #expect(driver.soundTiming == SoundTiming(soundTime: 1, windowCentre: 0.02, hop: 0.01))

    // The same timestamp again does not move the scene on, so nothing is read.
    source.next = SoundTiming(soundTime: 2, windowCentre: 0.02, hop: 0.01)
    _ = driver.scene(at: 100 + frame)
    #expect(source.reads == 1)
    #expect(driver.soundTiming?.soundTime == 1)

    _ = driver.scene(at: 100 + 2 * frame)
    #expect(source.reads == 2)
    #expect(driver.soundTiming?.soundTime == 2)
}

// MARK: - Rest

/// Brings the driver's scene to the live values: a Director made at rest eases in from its first
/// update, over `restEaseIn`.
@MainActor
private func wakeUp(_ harness: Harness, from start: Double = 100) -> Double {
    harness.run(frames: 60, from: start)
    #expect(harness.driver.live.director.wake == 1)
    return start + 60 * frame
}

@MainActor
@Test func theRestingFlagReachesTheDirector() {
    let harness = Harness()
    #expect(!harness.driver.isResting)
    harness.driver.isResting = true
    #expect(harness.driver.live.director.isResting)
    #expect(harness.driver.isResting)
    harness.driver.isResting = false
    #expect(!harness.driver.live.director.isResting)
    // The default scene starts at rest.
    #expect(harness.driver.isAtRest)
}

@MainActor
@Test func onSettledIsCalledOnceOnArrivalAtRest() {
    let harness = Harness()
    var settles = 0
    harness.driver.onSettled = { settles += 1 }
    var time = wakeUp(harness)
    #expect(!harness.driver.isAtRest)
    #expect(settles == 0)

    // The ease to rest takes a second: 60 frames.
    harness.driver.isResting = true
    harness.run(frames: 59, from: time)
    #expect(!harness.driver.isAtRest)
    #expect(settles == 0)
    harness.run(frames: 3, from: time + 59 * frame)
    #expect(harness.driver.isAtRest)
    #expect(settles == 1)

    // Not again while it stays at rest.
    time += 62 * frame
    harness.run(frames: 30, from: time)
    #expect(settles == 1)

    // A resume and a second settle call it again.
    time += 30 * frame
    harness.driver.isResting = false
    time = wakeUp(harness, from: time)
    harness.driver.isResting = true
    harness.run(frames: 70, from: time)
    #expect(settles == 2)
}

@MainActor
@Test func onSettledIsNotCalledForASceneThatStartedAtRest() {
    let harness = Harness()
    var settles = 0
    harness.driver.onSettled = { settles += 1 }
    harness.driver.isResting = true
    harness.run(frames: 60)
    #expect(harness.driver.isAtRest)
    #expect(settles == 0)
}

@MainActor
@Test func settleAtOncePutsTheSceneAtRestWithoutOnSettled() {
    let harness = Harness()
    var settles = 0
    harness.driver.onSettled = { settles += 1 }
    let time = wakeUp(harness)
    #expect(!harness.driver.isAtRest)

    harness.driver.settleAtOnce()
    #expect(harness.driver.isResting)
    #expect(harness.driver.isAtRest)
    #expect(harness.driver.live.scene == harness.driver.tuning.restScene)
    harness.run(frames: 10, from: time)
    #expect(harness.driver.isAtRest)
    #expect(settles == 0)
}

@MainActor
@Test func theEmbersSourcesAreTheDirectors() {
    let harness = Harness()
    #expect(harness.driver.emberSources.isEmpty)
    let points: [SIMD2<Float>] = [SIMD2(0.5, 0.2), SIMD2(-0.4, 0.6), SIMD2(0.1, -0.7)]
    harness.driver.emberSources = points
    #expect(harness.driver.live.director.emberSources == points)
    // With sources, the scene has embers once it has moved on for a while.
    harness.run(frames: 120)
    #expect(!harness.driver.live.director.scene.embers.isEmpty)
}

@MainActor
@Test func theMazeRoutesAreTheDirectors() {
    let harness = Harness()
    #expect(harness.driver.mazeRoutes.isEmpty)
    let route = MazeRoute(
        points: (0 ... 100).map { SIMD2(0.1 + Float($0) * 0.005, 0) },
        spacing: 0.005, exitIndex: 40, opening: 0, isAlternative: false
    )
    harness.driver.mazeRoutes = [route]
    #expect(harness.driver.live.director.mazeRoutes == [route])
    // With routes and a voice, the scene has beams once it has moved on for a while.
    harness.features.voice = 0.6
    harness.run(frames: 120)
    #expect(harness.driver.live.director.beamCount > 0)
    #expect(!harness.driver.live.director.scene.beams.isEmpty)
}
