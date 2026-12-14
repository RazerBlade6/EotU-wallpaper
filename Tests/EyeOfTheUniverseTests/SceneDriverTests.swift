@testable import EyeOfTheUniverse
import EyeCore
import Testing

private let frame = 1.0 / 60

/// Lively music: a loud level, strong bass and highs and some drama, no beat.
private let lively = AudioFeatures(level: 0.9, bass: 0.8, mid: 0, high: 0.7, beat: 0, drama: 0.5, isSilent: false)

/// A driver whose features are `lively`, with its reads counted and its lines kept.
@MainActor
private final class Harness {
    var reads = 0
    var lines: [String] = []
    private(set) var driver: SceneDriver!

    init(printsStats: Bool = false) {
        driver = SceneDriver(
            printsStats: printsStats,
            output: { [unowned self] in self.lines.append($0) },
            readFeatures: { [unowned self] in
                self.reads += 1
                return lively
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
        SceneDriver.statsLine(swell: 0.416, flowSpeed: 0.35, sparks: 212, wake: 1)
            == "scene: swell 0.42, flow 0.35, 212 sparks, wake 1.00"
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
