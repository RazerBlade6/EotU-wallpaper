import EyeCore
import Foundation
import Testing

private let turn = 2 * Double.pi
private let frame = 1.0 / 60

/// Features with the loudness `level`, the bass `bass`, the highs `high`, the beat `beat` and the
/// drama `drama`, the mid at 0, not silent.
private func features(
    level: Float = 0,
    bass: Float = 0,
    high: Float = 0,
    beat: Float = 0,
    drama: Float = 0
) -> AudioFeatures {
    AudioFeatures(level: level, bass: bass, mid: 0, high: high, beat: beat, drama: drama, isSilent: false)
}

/// The distance between two angles on the circle, in radians: 0 ... pi.
private func distanceOnCircle(_ a: Double, _ b: Double) -> Double {
    let d = abs(a - b).truncatingRemainder(dividingBy: turn)
    return min(d, turn - d)
}

/// A value uniform in [0, 1).
private func unit(_ generator: inout SplitMix64) -> Double {
    Double(generator.next() >> 11) * 0x1p-53
}

/// Updates `director` with `features` for `count` steps of `dt` seconds.
private func hold(_ director: inout Director, _ features: AudioFeatures, steps count: Int, of dt: Double = frame) {
    for _ in 0 ..< count {
        director.update(features: features, by: dt)
    }
}

// MARK: - The highs

@Test func theEmissionRateFollowsTheHighsRaisedToTheCurve() {
    #expect(Director().emissionRate == 3)

    var director = Director()
    director.update(features: features(high: 0.5), by: frame)
    #expect(director.emissionRate == 3 + 60 * 0.25)
    director.update(features: features(high: 0), by: frame)
    #expect(director.emissionRate == 3)
}

@Test func theDirectorEmitsSparksAtTheRate() {
    // 2 s at 3 + 60 sparks a second. At the idle flow no spark reaches the reach in that time.
    var director = Director()
    hold(&director, features(high: 1), steps: 120)
    #expect(abs(director.scene.sparks.count - 126) <= 1, "\(director.scene.sparks.count)")

    var tuning = Tuning.defaults
    tuning.emissionIdle = 0
    var none = Director(tuning: tuning)
    hold(&none, features(), steps: 120)
    #expect(none.scene.sparks.isEmpty)
}

@Test func theHighsBrightenTheSparks() {
    var director = Director()
    director.update(features: features(high: 0.5), by: frame)
    #expect(director.scene.sparkStrength == Float(1.5 * (1 + 0.8 * 0.25)))

    var quiet = Director()
    quiet.update(features: features(high: 0), by: frame)
    #expect(quiet.scene.sparkStrength == Tuning.defaults.restScene.sparkStrength)
}

@Test func theHighsDeepenTheShimmerUpToADepthOf1() {
    var quiet = Director()
    quiet.update(features: features(high: 0), by: frame)
    #expect(quiet.scene.rayShimmer == Float(0.1))

    var director = Director()
    director.update(features: features(high: 0.5), by: frame)
    #expect(director.scene.rayShimmer == Float(min(0.1 + 0.5 * 0.25, 1)))

    var tuning = Tuning.defaults
    tuning.shimmerIdle = 0.8
    tuning.shimmerGain = 1
    var full = Director(tuning: tuning)
    full.update(features: features(high: 1), by: frame)
    #expect(full.scene.rayShimmer == 1)
}

@Test func theShimmerTurnsWithTheFlow() {
    for (level, warmUp) in [(Float(0), 0), (Float(1), 1800)] {
        var director = Director()
        hold(&director, features(level: level), steps: warmUp)
        let dt = frame
        let before = Double(director.scene.rayShimmerPhase)
        director.update(features: features(level: level), by: dt)
        let after = Double(director.scene.rayShimmerPhase)
        let change = 4 * director.flowSpeed * dt
        #expect(distanceOnCircle(after, before + change) <= 1e-6, "at \(level)")
    }
}

@Test func aChangeOfLoudnessDoesNotMakeTheShimmerJump() {
    var generator = SplitMix64(state: 0x5_41AE_0001)
    var director = Director()
    let dt = frame
    for _ in 0 ..< 4000 {
        let before = Double(director.scene.rayShimmerPhase)
        director.update(features: features(level: Float(unit(&generator))), by: dt)
        let phase = director.scene.rayShimmerPhase
        #expect(distanceOnCircle(Double(phase), before) <= 4 * 0.7 * dt + 1e-5)
        #expect(phase >= 0)
        #expect(Double(phase) < turn)
    }
}

// MARK: - The drama

@Test func dramaRaisesExactlyTheFiveGains() {
    var tuning = Tuning.defaults
    tuning.loudnessSmoothing = 0
    tuning.breathSmoothing = 0

    var full = Director(tuning: tuning)
    full.update(features: features(level: 1, bass: 1, high: 0, beat: 1, drama: 1), by: frame)
    let scene = full.scene
    #expect(scene.wobbleStrength == Float(0.004 + 0.012 * 2.5 * 1.0))
    #expect(scene.bulge == Float(0.08 * 2.5 * 1.0))
    #expect(scene.ringStrengths[0] == Float(0.02 * 2.5 * 1.0))
    #expect(scene.eyeScale == Float(0.9 * (1 + 0.025 * 2.0 * 1.0)))
    #expect(scene.rayLength == Float(0.3 + 0.3 * 2.0 * 1.0))

    var half = Director(tuning: tuning)
    half.update(features: features(level: 1, bass: 1, high: 0, beat: 1, drama: 0.5), by: frame)
    #expect(half.scene.bulge == Float(0.08 * 1.75 * 1.0))

    // Nothing else is raised.
    var calm = Director(tuning: tuning)
    calm.update(features: features(level: 1, bass: 1, high: 0, beat: 1, drama: 0), by: frame)
    #expect(full.flowSpeed == calm.flowSpeed)
    #expect(full.scene.haloStrength == calm.scene.haloStrength)
    #expect(full.scene.hazeStrength == calm.scene.hazeStrength)
    #expect(full.flash == calm.flash)
    #expect(full.emissionRate == calm.emissionRate)
    #expect(full.scene.sparks.count == calm.scene.sparks.count)
    #expect(full.scene.sparkStrength == calm.scene.sparkStrength)
    #expect(full.scene.rayShimmer == calm.scene.rayShimmer)
}

@Test func withoutDramaTheCeilingsChangeNothing() {
    var generator = SplitMix64(state: 0xD8A_4A00)
    var tuning = Tuning.defaults
    tuning.dramaWarp = 4
    tuning.dramaExpansion = 4
    var plain = Director()
    var raised = Director(tuning: tuning)
    for _ in 0 ..< 2000 {
        let level = Float(unit(&generator))
        let bass = Float(unit(&generator))
        // A beat on about one frame in ten, of a random strength.
        let beat: Float = generator.next() % 10 == 0 ? Float(unit(&generator)) : 0
        let features = features(level: level, bass: bass, beat: beat, drama: 0)
        plain.update(features: features, by: frame)
        raised.update(features: features, by: frame)
        #expect(plain.scene == raised.scene)
    }
}

// MARK: - Bad features and the frame rate

@Test func badHighsAndDramaAreReadSafely() {
    var nanHigh = Director()
    nanHigh.update(features: features(high: .nan), by: frame)
    #expect(nanHigh.emissionRate == 3)

    /// The scene after a few frames of busy music at the drama `drama`.
    func scene(drama: Float) -> SceneState {
        var director = Director()
        director.update(features: features(level: 0.7, bass: 0.6, high: 0.5, beat: 1, drama: drama), by: frame)
        hold(&director, features(level: 0.7, bass: 0.6, high: 0.5, drama: drama), steps: 10)
        return director.scene
    }
    #expect(scene(drama: .nan) == scene(drama: 0))
    #expect(scene(drama: 5) == scene(drama: 1))
}

@Test func theFrameRateDoesNotChangeTheHighs() {
    var at60 = Director()
    hold(&at60, features(high: 1), steps: 120, of: 1.0 / 60)
    var at120 = Director()
    hold(&at120, features(high: 1), steps: 240, of: 1.0 / 120)

    #expect(abs(at60.scene.sparks.count - at120.scene.sparks.count) <= 1)
    let phase60 = Double(at60.scene.rayShimmerPhase)
    let phase120 = Double(at120.scene.rayShimmerPhase)
    #expect(distanceOnCircle(phase60, phase120) <= 1e-6)
}
