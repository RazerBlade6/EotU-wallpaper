import EyeCore
import Testing

private let frame = 1.0 / 60

/// The distance from the centre of the furthest spark in `scene`.
private func furthestSpark(in scene: SceneState) -> Float {
    scene.sparks.map { ($0.head * $0.head).sum().squareRoot() }.max() ?? 0
}

/// `director` after 10 s at a held level of 1 with a beat of 1 on every tenth frame, and the
/// furthest spark seen in any of its scenes.
private func burstsOnBeats(_ director: Director) -> (director: Director, furthest: Float) {
    var director = director
    var furthest: Float = 0
    for index in 0 ..< 600 {
        let features = AudioFeatures(
            level: 1, bass: 0, mid: 0, high: 0, beat: index % 10 == 0 ? 1 : 0, drama: 0, isSilent: false
        )
        director.update(features: features, by: frame)
        furthest = max(furthest, furthestSpark(in: director.scene))
    }
    return (director, furthest)
}

/// A Director with `sparkReach` set to `reach`.
private func reaching(_ reach: Float) -> Director {
    var director = Director()
    director.sparkReach = reach
    return director
}

@Test func theSparksReachStartsAtTheDefault() {
    #expect(Director().sparkReach == ParticleSettings().reach)
    #expect(Director(atRest: true).sparkReach == ParticleSettings().reach)
}

@Test func theSparksReachSurvivesAChangeOfTuning() {
    var director = reaching(2.6)
    var tuning = director.tuning
    tuning.sparkBirthRadius = 0.1
    director.tuning = tuning
    #expect(director.sparkReach == 2.6)

    // The sparks still go beyond the default reach, so the particles' settings kept it too.
    let (_, furthest) = burstsOnBeats(director)
    #expect(furthest > ParticleSettings().reach, "the furthest spark at \(furthest)")
}

@Test func aSparksReachThatIsNotFiniteOrNotAboveZeroIsIgnored() {
    var director = Director()
    director.sparkReach = 2.4
    for value in [Float.nan, 0, -1, .infinity] {
        director.sparkReach = value
        #expect(director.sparkReach == 2.4)
    }
}

@Test func noSparkGoesBeyondTheSparksReach() {
    let short = burstsOnBeats(reaching(0.5))
    #expect(!short.director.scene.sparks.isEmpty)
    #expect(short.furthest <= 0.5 + 1e-4, "a spark at \(short.furthest)")

    let long = burstsOnBeats(reaching(2.6))
    #expect(long.furthest > 2.1, "the furthest spark at \(long.furthest)")
}
