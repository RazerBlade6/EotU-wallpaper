import EyeCore
import Foundation
import Testing

private let frame = 1.0 / 60

/// Features with the loudness `level`, the bass `bass` and the beat `beat`, and every other feature
/// at 0, not silent.
private func features(level: Float = 0, bass: Float = 0, beat: Float = 0) -> AudioFeatures {
    AudioFeatures(level: level, bass: bass, mid: 0, high: 0, beat: beat, drama: 0, isSilent: false)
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

/// The distance of `point` from the centre, in scene units.
private func distanceFromCentre(_ point: SIMD2<Float>) -> Double {
    let x = Double(point.x)
    let y = Double(point.y)
    return (x * x + y * y).squareRoot()
}

@Test func withoutBassOrBeatsThereIsNoPulse() {
    var generator = SplitMix64(state: 0x9015_E001)
    var tuning = Tuning.defaults
    tuning.emissionIdle = 0
    var director = Director(tuning: tuning)
    let rest = Tuning.defaults.restScene
    for _ in 0 ..< 600 {
        director.update(features: features(level: Float(unit(&generator))), by: frame)
        let scene = director.scene
        #expect(scene.bulge == 0)
        #expect(scene.eyeScale == rest.eyeScale)
        #expect(scene.ringStrengths == .zero)
        #expect(scene.ringRadii == .zero)
        #expect(scene.sparks.isEmpty)
        #expect(director.breath == 0)
        #expect(director.flash == 0)
    }
}

@Test func aBeatPushesTheBulgeOutByItsStrengthAndItSettles() {
    var director = Director()
    director.update(features: features(beat: 0.5), by: frame)
    #expect(director.scene.bulge == Float(0.08 * 0.5))
    // A weaker beat never pulls the bulge in.
    director.update(features: features(beat: 0.1), by: frame)
    #expect(abs(director.punch - 0.5 * exp(-frame / 0.3)) <= 1e-12)
    director.update(features: features(beat: 1), by: frame)
    #expect(director.scene.bulge == Float(0.08 * 1.0))
    hold(&director, features(), steps: 180, of: 1.0 / 600)
    #expect(abs(director.punch - exp(-1)) <= 1e-9)
    hold(&director, features(), steps: 600)
    #expect(director.scene.bulge < 1e-6)
}

@Test func aHeldBassNoteSwellsTheEyeAndDoesNotBulge() {
    var director = Director()
    hold(&director, features(bass: 1), steps: 600)
    #expect(director.scene.bulge == 0)
    #expect(director.breath > 0.99)
}

@Test func theBreathFollowsTheBassWithItsTimeConstant() {
    var director = Director()
    hold(&director, features(bass: 1), steps: 150, of: 1.0 / 600)
    #expect(abs(director.breath - (1 - exp(-1))) <= 1e-9)
    #expect(director.scene.eyeScale == Float(0.9 * (1 + 0.025 * director.breath)))

    var tuning = Tuning.defaults
    tuning.breathSmoothing = 0
    var unsmoothed = Director(tuning: tuning)
    unsmoothed.update(features: features(bass: 1), by: frame)
    #expect(unsmoothed.breath == 1)
    #expect(unsmoothed.scene.eyeScale == Float(0.9 * (1 + 0.025 * 1.0)))
}

@Test func aBeatLaunchesARingScaledByItsStrength() {
    var director = Director()
    director.update(features: features(beat: 1), by: frame)
    let scene = director.scene
    #expect(scene.ringStrengths[0] == Float(0.02))
    #expect(scene.ringRadii[0] == Float(0.07))
    for i in 1 ..< 4 {
        #expect(scene.ringStrengths[i] == 0)
        #expect(scene.ringRadii[i] == 0)
    }

    var half = Director()
    half.update(features: features(beat: 0.5), by: frame)
    #expect(half.scene.ringStrengths[0] == Float(0.02 * 0.5))
}

@Test func aRingGrowsFadesAndEnds() {
    var director = Director()
    director.update(features: features(beat: 1), by: frame)
    hold(&director, features(), steps: 36)
    let fade = 1 - 0.6 / 1.8
    #expect(abs(Double(director.scene.ringRadii[0]) - (0.07 + 0.55 * 0.6)) <= 1e-5)
    #expect(abs(Double(director.scene.ringStrengths[0]) - 0.02 * fade * fade) <= 1e-6)

    hold(&director, features(), steps: 120 - 36)
    #expect(director.scene.ringStrengths[0] == 0)
    #expect(director.scene.ringRadii[0] == 0)
}

@Test func aNewRingTakesAnEmptySlotOrReplacesAWeakerRing() {
    var director = Director()
    for (slot, beat) in [Float(1), 0.8, 0.6, 0.4].enumerated() {
        director.update(features: features(beat: beat), by: frame)
        for filled in 0 ... slot {
            #expect(director.scene.ringStrengths[filled] > 0, "slot \(filled) after beat \(slot)")
        }
        for empty in slot + 1 ..< 4 {
            #expect(director.scene.ringStrengths[empty] == 0, "slot \(empty) after beat \(slot)")
        }
        #expect(director.scene.ringRadii[slot] == Float(0.07))
    }

    // A faint beat does not cut a stronger ring off.
    var faint = director
    faint.update(features: features(beat: 0.1), by: frame)
    for i in 0 ..< 4 {
        #expect(faint.scene.ringRadii[i] != Float(0.07), "slot \(i)")
        #expect(faint.scene.ringStrengths[i] > 0, "slot \(i)")
    }

    // A strong beat replaces the weakest ring.
    var strong = director
    strong.update(features: features(beat: 1), by: frame)
    #expect(strong.scene.ringRadii[3] == Float(0.07))
    #expect(strong.scene.ringStrengths[3] == Float(0.02))
    for i in 0 ..< 3 {
        #expect(strong.scene.ringStrengths[i] > 0, "slot \(i)")
        #expect(strong.scene.ringRadii[i] > Float(0.07), "slot \(i)")
    }
}

@Test func aBeatFlashesTheGlowAndTheFlashFades() {
    // The beat as the Director reads it: 0.7 narrowed to a `Float` in the features.
    let beat = Double(Float(0.7))
    var director = Director()
    director.update(features: features(beat: Float(beat)), by: frame)
    #expect(director.flash == beat)
    #expect(director.scene.haloStrength == Float(0.035 * (1 + 0.8 * 0.0 + 0.6 * beat)))

    hold(&director, features(), steps: 90, of: 1.0 / 600)
    #expect(abs(director.flash - beat * exp(-1)) <= 1e-9)

    // A beat weaker than the flash does not lower it.
    let before = director.flash
    director.update(features: features(beat: 0.1), by: 1.0 / 600)
    #expect(abs(director.flash - before * exp(-(1.0 / 600) / 0.15)) <= 1e-12)

    director.update(features: features(beat: 1), by: 1.0 / 600)
    #expect(director.flash == 1)
}

@Test func aBeatFiresABurstOfSparks() {
    var director = Director()
    director.update(features: features(beat: 1), by: frame)
    #expect(director.scene.sparks.count == 40)

    var half = Director()
    half.update(features: features(beat: 0.5), by: frame)
    #expect(half.scene.sparks.count == 20)

    var tuning = Tuning.defaults
    tuning.burstCount = 0
    var none = Director(tuning: tuning)
    none.update(features: features(beat: 1), by: frame)
    #expect(none.scene.sparks.isEmpty)
}

@Test func theSameSeedGivesTheSameSparks() {
    var generator = SplitMix64(state: 0x5EED_5EED)
    var first = Director(seed: 7)
    var second = Director(seed: 7)
    for _ in 0 ..< 300 {
        let beat: Float = generator.next() % 8 == 0 ? Float(unit(&generator)) : 0
        let features = features(level: Float(unit(&generator)), bass: Float(unit(&generator)), beat: beat)
        first.update(features: features, by: frame)
        second.update(features: features, by: frame)
        #expect(first.scene == second.scene)
    }

    var one = Director(seed: 1)
    var two = Director(seed: 2)
    one.update(features: features(beat: 1), by: frame)
    two.update(features: features(beat: 1), by: frame)
    #expect(one.scene.sparks != two.scene.sparks)
}

@Test func theSparksMoveAtTheFlowSpeed() {
    var director = Director()
    director.update(features: features(beat: 1), by: frame)
    hold(&director, features(), steps: 59)
    let sparks = director.scene.sparks
    #expect(!sparks.isEmpty)
    for spark in sparks {
        let distance = distanceFromCentre(spark.head)
        #expect(distance > 0.085)
        #expect(distance <= 0.085 + 1.4 * 0.1 * 1.0 + 1e-4)
    }
}

@Test func theSparksNeverExceedTheCap() {
    var tuning = Tuning.defaults
    tuning.burstCount = 300
    var director = Director(tuning: tuning)
    for _ in 0 ..< 600 {
        director.update(features: features(beat: 1), by: frame)
        #expect(director.scene.sparks.count <= ParticleSystem.hardCap)
    }
}

@Test func theFrameRateDoesNotChangeThePulse() {
    let first = features(level: 0.5, bass: 0.7, beat: 1)
    let after = features(level: 0.5, bass: 0.7)
    var at60 = Director()
    at60.update(features: first, by: 1.0 / 60)
    hold(&at60, after, steps: 60, of: 1.0 / 60)
    var at120 = Director()
    at120.update(features: first, by: 1.0 / 60)
    hold(&at120, after, steps: 120, of: 1.0 / 120)

    #expect(abs(Double(at60.scene.ringRadii[0]) - Double(at120.scene.ringRadii[0])) <= 1e-5)
    #expect(abs(Double(at60.scene.ringStrengths[0]) - Double(at120.scene.ringStrengths[0])) <= 1e-6)
    #expect(abs(at60.flash - at120.flash) <= 1e-9)
    #expect(abs(at60.breath - at120.breath) <= 1e-9)
    #expect(abs(Double(at60.scene.eyeScale) - Double(at120.scene.eyeScale)) <= 1e-6)
}

@Test func badBassAndBeatsAreReadSafely() {
    var nanBeat = Director()
    nanBeat.update(features: features(beat: .nan), by: frame)
    #expect(nanBeat.scene.ringStrengths == .zero)
    #expect(nanBeat.flash == 0)
    #expect(nanBeat.scene.sparks.isEmpty)

    for bass in [Float.nan, -1] {
        var director = Director()
        director.update(features: features(bass: bass), by: frame)
        #expect(director.scene.bulge == 0, "\(bass)")
    }

    var overBeat = Director()
    overBeat.update(features: features(beat: 5), by: frame)
    #expect(overBeat.scene.ringStrengths[0] == Float(0.02))
    #expect(overBeat.flash == 1)
}

@Test func aBadStepChangesNothingEvenWithABeat() {
    var director = Director()
    hold(&director, features(level: 0.6, bass: 0.5), steps: 30)
    director.update(features: features(level: 0.6, bass: 0.5, beat: 0.8), by: frame)
    let before = director
    for step in [0, -frame, .nan] {
        director.update(features: features(bass: 1, beat: 1), by: step)
        #expect(director == before, "\(step)")
    }
}

@Test func theSparksSettingsFollowTheTuning() {
    var director = Director()
    director.tuning.flowIdle = 0
    director.tuning.flowGain = 0
    director.tuning.sparkBirthRadius = 0.2
    director.update(features: features(beat: 1), by: frame)
    let sparks = director.scene.sparks
    #expect(!sparks.isEmpty)
    for spark in sparks {
        #expect(abs(distanceFromCentre(spark.head) - 0.2) <= 1e-5)
    }
}
