import EyeCore
import Foundation
import Testing

private let frame = 1.0 / 60

/// Loud, lively music with drama: a loud level, strong bass and highs and much drama, with a beat of
/// 1 on every tenth frame, counting from frame 0.
private func loud(frame index: Int) -> AudioFeatures {
    AudioFeatures(
        level: 0.9, bass: 0.8, mid: 0.4, high: 0.7,
        beat: index % 10 == 0 ? 1 : 0, drama: 0.8, isSilent: false
    )
}

/// The defaults with the switches of `effects` off.
private func tuning(off effects: [Effect]) -> Tuning {
    var tuning = Tuning.defaults
    for effect in effects {
        tuning[effect: effect] = false
    }
    return tuning
}

/// Runs a Director on `tuning` for `count` frames of loud music, calling `check` after each update
/// with the Director and the frame's index.
private func run(_ tuning: Tuning, frames count: Int = 300, _ check: (Director, Int) -> Void) {
    var director = Director(tuning: tuning)
    for index in 0 ..< count {
        director.update(features: loud(frame: index), by: frame)
        check(director, index)
    }
}

/// Whether `values` holds more than one value.
private func moves<T: Equatable>(_ values: [T]) -> Bool {
    guard let first = values.first else { return false }
    return values.contains { $0 != first }
}

/// Whether any of `values` is other than `rest`: whether the value left the rest pose.
private func leaves<T: Equatable>(_ values: [T], _ rest: T) -> Bool {
    values.contains { $0 != rest }
}

// MARK: - Each switch

@Test func withTheGlowOffItHoldsTheRestGlow() {
    let rest = Tuning.defaults.restScene
    var rayLengths: [Float] = []
    run(tuning(off: [.glow])) { director, index in
        #expect(director.scene.haloStrength == rest.haloStrength, "frame \(index)")
        #expect(director.scene.hazeStrength == rest.hazeStrength, "frame \(index)")
        rayLengths.append(director.scene.rayLength)
    }
    #expect(leaves(rayLengths, rest.rayLength))
}

@Test func withTheRaysOffTheyHoldTheRestRays() {
    let rest = Tuning.defaults.restScene
    var halos: [Float] = []
    run(tuning(off: [.rays])) { director, index in
        #expect(director.scene.rayLength == rest.rayLength, "frame \(index)")
        #expect(director.scene.rayShimmer == 0, "frame \(index)")
        #expect(director.scene.rayShimmerPhase == 0, "frame \(index)")
        #expect(director.scene.rayStrength == rest.rayStrength, "frame \(index)")
        halos.append(director.scene.haloStrength)
    }
    #expect(leaves(halos, rest.haloStrength))
}

@Test func withTheSparksOffThereAreNone() {
    let rest = Tuning.defaults.restScene
    var bulges: [Float] = []
    run(tuning(off: [.sparks])) { director, index in
        #expect(director.scene.sparks.isEmpty, "frame \(index)")
        #expect(director.scene.sparkStrength == rest.sparkStrength, "frame \(index)")
        #expect(director.emissionRate == 0, "frame \(index)")
        bulges.append(director.scene.bulge)
    }
    #expect(leaves(bulges, 0))
}

@Test func switchingTheSparksOffRemovesThoseAlive() {
    var director = Director()
    for index in 0 ..< 60 {
        director.update(features: loud(frame: index), by: frame)
    }
    #expect(!director.scene.sparks.isEmpty)
    director.tuning[effect: .sparks] = false
    director.update(features: loud(frame: 60), by: frame)
    #expect(director.scene.sparks.isEmpty)
    #expect(director.scene.sparkStrength == Tuning.defaults.restScene.sparkStrength)
}

@Test func withTheWarpOffNothingIsWarped() {
    let rest = Tuning.defaults.restScene
    var halos: [Float] = []
    run(tuning(off: [.warp])) { director, index in
        #expect(director.scene.wobbleStrength == 0, "frame \(index)")
        #expect(director.scene.wobblePhases == .zero, "frame \(index)")
        #expect(director.scene.bulge == 0, "frame \(index)")
        #expect(director.scene.ringRadii == .zero, "frame \(index)")
        #expect(director.scene.ringStrengths == .zero, "frame \(index)")
        halos.append(director.scene.haloStrength)
    }
    #expect(leaves(halos, rest.haloStrength))
}

@Test func withTheLoudnessOffThereIsNoLoudnessOrSwell() {
    let defaults = Tuning.defaults
    let rest = defaults.restScene
    var bulges: [Float] = []
    run(tuning(off: [.loudness])) { director, index in
        #expect(director.swell == 0, "frame \(index)")
        #expect(director.flowSpeed == defaults.flowIdle, "frame \(index)")
        // The wobble is the idle wobble and the rays' length the rest length: neither has loudness.
        #expect(director.scene.wobbleStrength == Float(defaults.wobbleIdle), "frame \(index)")
        #expect(director.scene.rayLength == rest.rayLength, "frame \(index)")
        // The glow follows only the flash.
        let expectedHalo = Float(defaults.haloStrength * (1 + defaults.flashGain * director.flash))
        #expect(director.scene.haloStrength == expectedHalo, "frame \(index)")
        bulges.append(director.scene.bulge)
    }
    #expect(leaves(bulges, 0))
}

@Test func withThePulseOffThereIsNoPulse() {
    var tuning = tuning(off: [.pulse])
    // No steady stream, so that any spark would be from a burst.
    tuning.emissionIdle = 0
    tuning.emissionGain = 0
    let rest = Tuning.defaults.restScene
    var halos: [Float] = []
    run(tuning) { director, index in
        #expect(director.breath == 0, "frame \(index)")
        #expect(director.flash == 0, "frame \(index)")
        #expect(director.scene.bulge == 0, "frame \(index)")
        #expect(director.scene.eyeScale == rest.eyeScale, "frame \(index)")
        #expect(director.scene.ringRadii == .zero, "frame \(index)")
        #expect(director.scene.ringStrengths == .zero, "frame \(index)")
        #expect(director.scene.sparks.isEmpty, "frame \(index)")
        halos.append(director.scene.haloStrength)
    }
    #expect(leaves(halos, rest.haloStrength))
}

@Test func withTheHighsOffThereIsNoSparkle() {
    let defaults = Tuning.defaults
    let rest = defaults.restScene
    var bulges: [Float] = []
    run(tuning(off: [.highs])) { director, index in
        #expect(director.emissionRate == defaults.emissionIdle, "frame \(index)")
        #expect(director.scene.rayShimmer == Float(defaults.shimmerIdle), "frame \(index)")
        #expect(director.scene.sparkStrength == rest.sparkStrength, "frame \(index)")
        bulges.append(director.scene.bulge)
    }
    #expect(leaves(bulges, 0))
}

@Test func withTheCeilingsOffTheDramaRaisesNothing() {
    // With the ceilings off the scene is that of ceilings of 1 at every drama.
    var calm = Tuning.defaults
    calm.dramaWarp = 1
    calm.dramaExpansion = 1
    calm.dramaBand = 1
    var withoutCeilings = Director(tuning: tuning(off: [.ceilings]))
    var withCalmCeilings = Director(tuning: calm)
    var withCeilings = Director()
    var differsWithCeilings = false
    var bulges: [Float] = []
    for index in 0 ..< 300 {
        withoutCeilings.update(features: loud(frame: index), by: frame)
        withCalmCeilings.update(features: loud(frame: index), by: frame)
        withCeilings.update(features: loud(frame: index), by: frame)
        #expect(withoutCeilings.scene == withCalmCeilings.scene, "frame \(index)")
        differsWithCeilings = differsWithCeilings || withoutCeilings.scene != withCeilings.scene
        bulges.append(withoutCeilings.scene.bulge)
    }
    #expect(differsWithCeilings)
    #expect(leaves(bulges, 0))
}

@Test func withTheColourOffBothColoursAreTheRestPoses() {
    let rest = Tuning.defaults.restScene
    var halos: [Float] = []
    run(tuning(off: [.colour])) { director, index in
        #expect(director.scene.colour == rest.colour, "frame \(index)")
        #expect(director.scene.glowColour == rest.glowColour, "frame \(index)")
        #expect(director.tone == 0, "frame \(index)")
        halos.append(director.scene.haloStrength)
    }
    #expect(leaves(halos, rest.haloStrength))
}

@Test func theToneDoesNotDependOnThePulseOrTheHighs() {
    var on = Director()
    var off = Director(tuning: tuning(off: [.pulse, .highs]))
    var tones: [Double] = []
    for index in 0 ..< 300 {
        on.update(features: loud(frame: index), by: frame)
        off.update(features: loud(frame: index), by: frame)
        #expect(off.tone == on.tone, "frame \(index)")
        tones.append(off.tone)
    }
    #expect(moves(tones))
}

@Test func aSwitchTakesEffectAtTheNextUpdateWithNoEase() {
    let rest = Tuning.defaults.restScene
    var director = Director()
    for index in 0 ..< 60 {
        director.update(features: loud(frame: index), by: frame)
    }
    #expect(director.scene.haloStrength != rest.haloStrength)
    #expect(director.scene.colour != rest.colour)

    director.tuning[effect: .glow] = false
    director.tuning[effect: .colour] = false
    director.update(features: loud(frame: 60), by: frame)
    #expect(director.scene.haloStrength == rest.haloStrength)
    #expect(director.scene.hazeStrength == rest.hazeStrength)
    #expect(director.scene.colour == rest.colour)
    #expect(director.scene.glowColour == rest.glowColour)
}

// MARK: - Every switch

@Test func withEverySwitchOffTheSceneIsTheRestPose() {
    let allOff = tuning(off: Effect.allCases)
    var director = Director(tuning: allOff)
    #expect(director.scene == allOff.restScene)
    for index in 0 ..< 1200 {
        director.update(features: loud(frame: index), by: frame)
        #expect(director.scene == director.tuning.restScene, "frame \(index)")
    }
    #expect(director.scene == Tuning.defaults.restScene)

    // Every frame step, and the loudest features of all, give the same.
    for (index, step) in [1.0 / 120, 1.0 / 30, 0.25].enumerated() {
        director.update(
            features: AudioFeatures(level: 1, bass: 1, mid: 1, high: 1, beat: 1, drama: 1, isSilent: false),
            by: step
        )
        #expect(director.scene == director.tuning.restScene, "step \(index)")
    }
}

@Test func theRestPoseIsTheSameWhateverTheSwitches() {
    let allOff = tuning(off: Effect.allCases)
    #expect(allOff.restScene == Tuning.defaults.restScene)
    for effect in Effect.allCases {
        #expect(tuning(off: [effect]).restScene == Tuning.defaults.restScene, "\(effect)")
    }

    var tuned = Tuning.defaults
    tuned.eyeScale = 1.1
    tuned.haloStrength = 0.1
    tuned.rayLength = 0.5
    var tunedOff = tuned
    for effect in Effect.allCases {
        tunedOff[effect: effect] = false
    }
    #expect(tunedOff.restScene == tuned.restScene)
}

@Test func switchingBackOnAnimatesAgain() {
    var director = Director(tuning: tuning(off: Effect.allCases))
    for index in 0 ..< 120 {
        director.update(features: loud(frame: index), by: frame)
    }
    #expect(director.scene == director.tuning.restScene)

    director.tuning = .defaults
    var halos: [Float] = []
    var bulges: [Float] = []
    var sawSparks = false
    var sawRing = false
    for index in 120 ..< 240 {
        director.update(features: loud(frame: index), by: frame)
        halos.append(director.scene.haloStrength)
        bulges.append(director.scene.bulge)
        sawSparks = sawSparks || !director.scene.sparks.isEmpty
        sawRing = sawRing || director.scene.ringStrengths != .zero
    }
    let rest = director.tuning.restScene
    #expect(director.scene != rest)
    #expect(leaves(halos, rest.haloStrength))
    #expect(bulges.contains { $0 > 0 })
    #expect(sawSparks)
    #expect(sawRing)
    #expect(director.swell > 0)
    #expect(director.scene.wobbleStrength > Float(director.tuning.wobbleIdle))
    #expect(director.scene.rayShimmer > 0)
    #expect(director.scene.colour != rest.colour)
}
