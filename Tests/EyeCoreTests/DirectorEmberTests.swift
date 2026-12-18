import EyeCore
import Foundation
import Testing

private let frame = 1.0 / 60

/// Sixteen points on a ring of radius 0.6 eye units, standing in for the spokes.
private let spokes: [SIMD2<Float>] = (0 ..< 16).map { index in
    let angle = Float(index) * Float.pi / 8
    return SIMD2(0.6 * cos(angle), 0.6 * sin(angle))
}

/// Features with the mids at `mid` and everything else as given, not silent.
private func features(
    level: Float = 0,
    bass: Float = 0,
    mid: Float = 0,
    high: Float = 0,
    beat: Float = 0,
    drama: Float = 0
) -> AudioFeatures {
    AudioFeatures(level: level, bass: bass, mid: mid, high: high, beat: beat, drama: drama, isSilent: false)
}

/// A Director on `tuning` with the ring of spokes as its embers' sources.
private func makeDirector(_ tuning: Tuning = .defaults, seed: UInt64 = 1) -> Director {
    var director = Director(tuning: tuning, seed: seed)
    director.emberSources = spokes
    return director
}

/// Updates `director` with `features` for `count` frames.
private func hold(_ director: inout Director, _ features: AudioFeatures, frames count: Int) {
    for _ in 0 ..< count {
        director.update(features: features, by: frame)
    }
}

/// The defaults with the switches of `effects` off.
private func tuning(off effects: [Effect]) -> Tuning {
    var tuning = Tuning.defaults
    for effect in effects {
        tuning[effect: effect] = false
    }
    return tuning
}

// MARK: - The mids

@Test func withoutSourcesThereAreNoEmbers() {
    var director = Director()
    #expect(director.emberSources.isEmpty)
    hold(&director, features(mid: 1), frames: 600)
    #expect(director.scene.embers.isEmpty)
    // The rate is still the mids', ready for the sources.
    #expect(director.emberEmissionRate == Tuning.defaults.emberEmissionIdle + Tuning.defaults.emberEmissionGain)
}

@Test func theMidsRaiseTheEmissionAndTheStrength() {
    let defaults = Tuning.defaults
    var quiet = makeDirector()
    var busy = makeDirector()
    hold(&quiet, features(), frames: 180)
    hold(&busy, features(mid: 0.7), frames: 180)

    // The mids as the Director reads them: widened from a float and raised to the curve, 2.
    let mids = pow(Double(Float(0.7)), defaults.emberMidCurve)
    #expect(quiet.emberEmissionRate == defaults.emberEmissionIdle)
    #expect(busy.emberEmissionRate == defaults.emberEmissionIdle + defaults.emberEmissionGain * mids)
    #expect(abs(busy.emberEmissionRate - (6 + 10 * 0.49)) <= 1e-6)
    #expect(quiet.scene.emberStrength == Float(defaults.emberStrength))
    #expect(busy.scene.emberStrength == Float(defaults.emberStrength * (1 + defaults.emberBrightnessGain * mids)))

    // Three seconds at 6 a second against 10.9 a second, and none has died yet: the shortest life is
    // 0.6 of 6 seconds. The emission's remainder is carried in a float, so a count may be one short.
    #expect((17 ... 18).contains(quiet.scene.embers.count), "\(quiet.scene.embers.count)")
    #expect((31 ... 32).contains(busy.scene.embers.count), "\(busy.scene.embers.count)")
    // In silence the strength is the rest pose's, bit for bit.
    #expect(quiet.scene.emberStrength == defaults.restScene.emberStrength)
}

@Test func theLoudnessTheBassAndTheHighsAloneDoNotDriveTheEmbers() {
    var generator = SeededGenerator(seed: 21)
    var plain = makeDirector()
    var loud = makeDirector()
    for index in 0 ..< 900 {
        let mid = generator.nextUnit()
        plain.update(features: features(mid: mid), by: frame)
        loud.update(
            features: features(
                level: generator.nextUnit(), bass: generator.nextUnit(), mid: mid, high: generator.nextUnit(),
                beat: index % 20 == 0 ? 1 : 0, drama: generator.nextUnit()
            ),
            by: frame
        )
        #expect(loud.emberEmissionRate == plain.emberEmissionRate, "frame \(index)")
        #expect(loud.scene.emberStrength == plain.scene.emberStrength, "frame \(index)")
        #expect(loud.scene.embers.count == plain.scene.embers.count, "frame \(index)")
        // Each ember has the same life; only where it was born moves with the eye's size.
        #expect(
            zip(loud.scene.embers, plain.scene.embers).allSatisfy {
                $0.brightness == $1.brightness && $0.size == $1.size
            },
            "frame \(index)"
        )
    }
    #expect(plain.scene.embers.count > 0)
}

@Test func theEmbersDoNotDependOnTheLoudnessThePulseOrTheHighsSwitches() {
    var on = makeDirector()
    var off = makeDirector(tuning(off: [.loudness, .pulse, .highs]))
    var generator = SeededGenerator(seed: 22)
    for _ in 0 ..< 600 {
        let input = features(level: 0.8, mid: generator.nextUnit(), high: 0.6)
        on.update(features: input, by: frame)
        off.update(features: input, by: frame)
        #expect(off.emberEmissionRate == on.emberEmissionRate)
        #expect(off.scene.emberStrength == on.scene.emberStrength)
        #expect(off.scene.embers.count == on.scene.embers.count)
    }
}

// MARK: - The colour

@Test func theEmbersColourIsTheEyesAShadeDarker() {
    var director = makeDirector()
    var generator = SeededGenerator(seed: 23)
    var moved = false
    for index in 0 ..< 600 {
        let input = features(
            level: 0.9, bass: index < 300 ? 0.9 : 0, mid: 0.5, high: index < 300 ? 0 : 0.9,
            beat: index % 15 == 0 ? generator.nextUnit() : 0
        )
        director.update(features: input, by: frame)
        let scene = director.scene
        // Darkening keeps the hue and the saturation, so every component is the eye's times the shade.
        let expected = scene.colour * Float(director.tuning.emberShade)
        let difference = scene.emberColour - expected
        #expect((difference * difference).max() <= 1e-10, "frame \(index): \(scene.emberColour) against \(expected)")
        moved = moved || scene.emberColour != director.tuning.restScene.emberColour
    }
    #expect(moved)

    // Another shade, set live.
    director.tuning.emberShade = 0.5
    director.update(features: features(level: 0.9, mid: 0.5), by: frame)
    let difference = director.scene.emberColour - director.scene.colour * 0.5
    #expect((difference * difference).max() <= 1e-10)

    // With the colour off, the embers' colour is made from the eye's rest colour.
    var still = makeDirector(tuning(off: [.colour]))
    hold(&still, features(level: 0.9, bass: 0.9, mid: 0.5), frames: 300)
    #expect(still.scene.emberColour == Tuning.defaults.restScene.emberColour)
}

// MARK: - The switch

@Test func withTheEmbersOffThereAreNone() {
    let rest = Tuning.defaults.restScene
    var director = makeDirector(tuning(off: [.embers]))
    var halos: [Float] = []
    for index in 0 ..< 600 {
        director.update(features: features(level: 0.9, mid: 0.9, high: 0.5), by: frame)
        #expect(director.scene.embers.isEmpty, "frame \(index)")
        #expect(director.emberEmissionRate == 0, "frame \(index)")
        #expect(director.scene.emberStrength == rest.emberStrength, "frame \(index)")
        #expect(director.scene.emberColour == rest.emberColour, "frame \(index)")
        halos.append(director.scene.haloStrength)
    }
    #expect(halos.contains { $0 != rest.haloStrength })
}

@Test func switchingTheEmbersOffRemovesThoseAliveAndBackOnBringsThemBack() {
    var director = makeDirector()
    hold(&director, features(mid: 0.8), frames: 120)
    #expect(!director.scene.embers.isEmpty)
    director.tuning[effect: .embers] = false
    director.update(features: features(mid: 0.8), by: frame)
    #expect(director.scene.embers.isEmpty)
    #expect(director.scene.emberStrength == Tuning.defaults.restScene.emberStrength)

    director.tuning[effect: .embers] = true
    hold(&director, features(mid: 0.8), frames: 60)
    #expect(!director.scene.embers.isEmpty)
    #expect(director.scene.emberStrength > Tuning.defaults.restScene.emberStrength)
}

@Test func withEverySwitchOffAndSourcesTheSceneIsStillTheRestPose() {
    let allOff = tuning(off: Effect.allCases)
    var director = makeDirector(allOff)
    for index in 0 ..< 600 {
        director.update(
            features: features(level: 1, bass: 1, mid: 1, high: 1, beat: index % 10 == 0 ? 1 : 0, drama: 1),
            by: frame
        )
        #expect(director.scene == director.tuning.restScene, "frame \(index)")
    }
    #expect(director.scene == Tuning.defaults.restScene)
}

// MARK: - Rest

@Test func restingFadesTheEmbersAndClearsThem() {
    var director = makeDirector()
    hold(&director, features(level: 0.8, mid: 0.8), frames: 300)
    let live = director.scene
    #expect(!live.embers.isEmpty)

    director.isResting = true
    director.update(features: features(level: 0.8, mid: 0.8), by: frame)
    // Part way, the strength is the live one faded by the smoothstep of the wake, as the sparks' is.
    let wake = director.wake
    let w = Float(wake * wake * (3 - 2 * wake))
    #expect(wake > 0 && wake < 1)
    let mids = pow(Double(Float(0.8)), director.tuning.emberMidCurve)
    let liveStrength = Float(director.tuning.emberStrength * (1 + director.tuning.emberBrightnessGain * mids))
    #expect(director.scene.emberStrength == liveStrength * w)
    #expect(director.scene.sparkStrength < live.sparkStrength)

    hold(&director, features(level: 0.8, mid: 0.8), frames: 61)
    #expect(director.isAtRest)
    #expect(director.scene == Tuning.defaults.restScene)
    #expect(director.scene.embers.isEmpty)
    #expect(director.emberEmissionRate == Tuning.defaults.emberEmissionIdle)

    // Waking, the embers start again from none.
    director.isResting = false
    director.update(features: features(mid: 0.8), by: frame)
    #expect(director.scene.embers.count <= 1)
}

// MARK: - The seed and the settings

@Test func theEmbersHaveAStreamOfTheirOwn() {
    // The sparks are the same whether or not there are embers: the two do not share a generator.
    var withEmbers = makeDirector()
    var without = Director()
    var differentSeed = makeDirector(seed: 2)
    var generator = SeededGenerator(seed: 24)
    for index in 0 ..< 300 {
        let beat = index % 12 == 0 ? generator.nextUnit() : 0
        let input = features(level: 0.8, bass: 0.6, mid: 0.8, high: 0.7, beat: beat)
        withEmbers.update(features: input, by: frame)
        without.update(features: input, by: frame)
        differentSeed.update(features: input, by: frame)
        #expect(withEmbers.scene.sparks == without.scene.sparks, "frame \(index)")
    }
    #expect(!withEmbers.scene.embers.isEmpty)
    #expect(withEmbers.scene.embers != differentSeed.scene.embers)
}

@Test func aNewTuningChangesTheEmbersAlreadyAlive() {
    var director = makeDirector()
    hold(&director, features(mid: 0.5), frames: 120)
    let before = director.scene.embers
    #expect(!before.isEmpty)
    director.tuning.emberSize = 0.004
    director.update(features: features(mid: 0.5), by: frame)
    let after = director.scene.embers
    // The embers alive before are first in storage order, and none has died in two seconds.
    #expect(after.count >= before.count)
    #expect(zip(before, after).allSatisfy { abs($1.size - 2 * $0.size) <= 1e-7 })
}
