import EyeCore
import Foundation
import Testing

private let frame = 1.0 / 60

/// Eight straight routes out from the hole's radius, one every 45 degrees: 0.05 to 1 eye radius,
/// points 0.005 apart, each leaving the maze at 0.3 eye radii.
private let routes: [MazeRoute] = (0 ..< 8).map { index in
    let angle = Float(index) * Float.pi / 4
    let direction = SIMD2(cos(angle), sin(angle))
    return MazeRoute(
        points: (0 ... 190).map { direction * (0.05 + Float($0) * 0.005) },
        spacing: 0.005,
        exitIndex: 50,
        opening: index,
        isAlternative: false
    )
}

/// Lively music, with the highs well above the bass so the eye's hue moves, and no voice.
private let lively = AudioFeatures(level: 0.9, bass: 0.1, mid: 0.6, high: 0.9, beat: 0, drama: 0.7, isSilent: false)

/// `lively` with a voice of `voice`.
private func singing(_ voice: Float = 0.6) -> AudioFeatures {
    var features = lively
    features.voice = voice
    return features
}

/// A Director on `tuning` with the eight routes as its maze's.
private func makeDirector(_ tuning: Tuning = .defaults, seed: UInt64 = 1) -> Director {
    var director = Director(tuning: tuning, seed: seed)
    director.mazeRoutes = routes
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

/// The farthest any beam's head has travelled along its route, in eye radii: the routes run straight
/// out from 0.05.
private func farthestHead(_ director: Director) -> Float {
    director.scene.beams.map { ($0.head * $0.head).sum().squareRoot() - 0.05 }.max() ?? 0
}

@Test func withoutAVoiceThereAreNoBeams() {
    var director = makeDirector()
    #expect(director.beamCount == 0)
    #expect(director.scene.beams.isEmpty)
    hold(&director, .silent, frames: 300)
    hold(&director, lively, frames: 300)
    var beating = lively
    beating.beat = 1
    hold(&director, beating, frames: 60)
    #expect(director.beamCount == 0)
    #expect(director.scene.beams.isEmpty)
    // The brightness is there to draw them at all the same.
    #expect(director.scene.beamStrength == Float(Tuning.defaults.beamBrightness))
}

@Test func aStepInTheVoiceLaunchesABurstAndThenTheSustain() {
    var director = makeDirector()
    // A jump of 0.6, the full jump: 14 beams, spread over 0.2 s.
    hold(&director, singing(0.6), frames: 1)
    #expect((1 ... 2).contains(director.beamCount))
    hold(&director, singing(0.6), frames: 6)
    #expect((6 ... 9).contains(director.beamCount))
    hold(&director, singing(0.6), frames: 8)
    #expect(director.beamCount == 14)
    #expect(director.scene.beams.allSatisfy { $0.size == Float(Tuning.defaults.beamWidth) })
    #expect(director.scene.beamStrength == Float(Tuning.defaults.beamBrightness))
    // The sustain: 1.5 times 0.6 groups a second, so its first group comes at about 1.1 s, and none of
    // the burst has finished by 1.5 s.
    hold(&director, singing(0.6), frames: 75)
    #expect((15 ... 17).contains(director.beamCount))

    // With the voice held on, the burst finishes and the sustain goes on.
    var held = makeDirector()
    var counts: [Int] = []
    for _ in 0 ..< 600 {
        held.update(features: singing(0.6), by: frame)
        counts.append(held.beamCount)
    }
    #expect(counts[300 ..< 600].allSatisfy { $0 < 14 })
    #expect(counts[300 ..< 600].contains { $0 > 0 })
}

@Test func aBeamsSpeedFollowsTheVoiceAtItsLaunch() {
    var tuning = Tuning.defaults
    tuning.beamSpeed = 0.1
    tuning.beamSpeedGain = 2
    tuning.beamBurstSpread = 0
    tuning.beamSustainRate = 0
    // All launched in the first frame at 0.1 * (1 + 2 * 0.4).
    var director = makeDirector(tuning)
    hold(&director, singing(0.4), frames: 30)
    #expect(director.beamCount == BeamLauncher(seed: 1, settings: tuning.beamLaunchSettings).attackSize(forJump: 0.4))
    #expect(abs(farthestHead(director) - 0.18 * 0.5) < 1e-4)
    // A louder voice launches faster beams, and those already travelling keep their speed.
    hold(&director, singing(0.9), frames: 30)
    #expect(abs(farthestHead(director) - 0.18 * 1) < 1e-4)

    var louder = makeDirector(tuning)
    hold(&louder, singing(0.9), frames: 30)
    #expect(abs(farthestHead(louder) - 0.28 * 0.5) < 1e-4)
}

@Test func theBeamsStrengthIsTheBrightnessWhateverTheMusic() {
    var director = makeDirector()
    for index in 0 ..< 600 {
        var features = singing(Float(index % 200) / 200)
        features.beat = index % 20 == 0 ? 1 : 0
        features.level = Float(index % 50) / 50
        director.update(features: index % 3 == 0 ? .silent : features, by: frame)
        #expect(director.scene.beamStrength == Float(Tuning.defaults.beamBrightness))
    }
    #expect(director.beamCount > 0)
}

@Test func theBeamsAreTheEyesColourOfTheFrame() {
    // With the colour on, the eye's colour moves with the music, and the beams' with it.
    var director = makeDirector()
    hold(&director, singing(), frames: 240)
    #expect(director.beamCount > 0)
    #expect(director.scene.colour != Tuning.defaults.restScene.colour)
    #expect(director.scene.beamColour == director.scene.colour)

    // With it off, the eye's rest colour.
    var plain = makeDirector(tuning(off: [.colour]))
    hold(&plain, singing(), frames: 240)
    #expect(plain.scene.beamColour == Tuning.defaults.restScene.colour)
    #expect(plain.scene.beamColour == Tuning.defaults.restScene.beamColour)
}

@Test func theBeamsReadOnlyTheVoice() {
    // With the colour off, so that the beams' colour is the same either way.
    var quiet = makeDirector(tuning(off: [.colour]))
    var loud = makeDirector(tuning(off: [.colour]))
    for index in 0 ..< 300 {
        let voice: Float = index < 150 ? 0.5 : 0.8
        var still = AudioFeatures.silent
        still.voice = voice
        quiet.update(features: still, by: frame)
        var features = singing(voice)
        features.beat = index % 20 == 0 ? 1 : 0
        loud.update(features: features, by: frame)
        #expect(quiet.scene.beams == loud.scene.beams)
        #expect(quiet.scene.beamStrength == loud.scene.beamStrength)
        #expect(quiet.scene.beamColour == loud.scene.beamColour)
    }
    #expect(quiet.beamCount > 0)
}

@Test func withTheVoiceOffNoneAreLaunchedAndThoseTravellingGoOn() {
    var director = makeDirector()
    hold(&director, singing(), frames: 30)
    let count = director.beamCount
    #expect(count > 0)

    director.tuning[effect: .voice] = false
    let before = director.scene.beams
    hold(&director, singing(), frames: 1)
    #expect(director.beamCount == count)
    #expect(director.scene.beams != before)
    hold(&director, singing(), frames: 60)
    #expect(director.beamCount == count)
    // They go on to their end, and none follows.
    hold(&director, singing(), frames: 240)
    #expect(director.beamCount == 0)
    #expect(director.scene.beamStrength == Float(Tuning.defaults.beamBrightness))

    // Back on, the launcher starts again from no trail: the voice held is an attack.
    director.tuning[effect: .voice] = true
    hold(&director, singing(), frames: 15)
    #expect(director.beamCount == 14)
}

@Test func withTheBeamsOffThereAreNoneAndThoseAliveAreRemoved() {
    var director = makeDirector()
    hold(&director, singing(), frames: 120)
    #expect(director.beamCount > 0)

    director.tuning[effect: .beams] = false
    hold(&director, singing(), frames: 1)
    #expect(director.beamCount == 0)
    #expect(director.scene.beams.isEmpty)
    // The rest pose's strength and colour, though the eye's colour moves.
    let rest = Tuning.defaults.restScene
    #expect(director.scene.beamStrength == rest.beamStrength)
    #expect(director.scene.beamColour == rest.beamColour)
    #expect(director.scene.colour != rest.colour)
    hold(&director, singing(), frames: 120)
    #expect(director.beamCount == 0)

    // Back on, the launcher has been reset, so the voice held is an attack again.
    director.tuning[effect: .beams] = true
    hold(&director, singing(), frames: 15)
    #expect(director.beamCount == 14)
}

@Test func withEverySwitchOffAndRoutesTheSceneIsStillTheRestPose() {
    var tuning = Tuning.defaults
    for effect in Effect.allCases {
        tuning[effect: effect] = false
    }
    var director = makeDirector(tuning)
    for _ in 0 ..< 300 {
        director.update(features: singing(), by: frame)
        #expect(director.scene == tuning.restScene)
    }
    #expect(director.beamCount == 0)
}

@Test func restingFadesTheBeamsAndClearsThem() {
    var director = makeDirector()
    hold(&director, singing(), frames: 120)
    #expect(director.beamCount > 0)

    // Half way to rest, the strength is the brightness times the blend's weight, and the colour is
    // blended as the eye's is.
    director.isResting = true
    director.update(features: singing(), by: 0.5 * Tuning.defaults.restEaseOut)
    #expect(director.wake == 0.5)
    let weight = Float(0.5 * 0.5 * (3 - 2 * 0.5))
    #expect(director.scene.beamStrength == Float(Tuning.defaults.beamBrightness) * weight)
    #expect(director.scene.beamColour == director.scene.colour)
    #expect(!director.scene.beams.isEmpty)

    // At rest, none, and the scene is the rest pose.
    hold(&director, singing(), frames: 60)
    #expect(director.isAtRest)
    #expect(director.beamCount == 0)
    #expect(director.scene == Tuning.defaults.restScene)
    #expect(director.scene.beams.isEmpty)

    // Waking starts clean: no beam is left over, and the launcher was reset, so the voice held is an
    // attack again.
    director.isResting = false
    hold(&director, lively, frames: 1)
    #expect(director.beamCount == 0)
    hold(&director, singing(), frames: 15)
    #expect(director.beamCount == 14)
}

@Test func aDirectorMadeAtRestHasNoBeams() {
    var director = Director(atRest: true)
    director.mazeRoutes = routes
    #expect(director.scene == Tuning.defaults.restScene)
    #expect(director.scene.beams.isEmpty)
    #expect(director.scene.beamStrength == Float(Tuning.defaults.beamBrightness))
}

/// A voice that rises and falls, with steps up and pauses, over `frames` frames.
private func voice(at index: Int) -> Float {
    let t = Double(index) * frame
    let line = t.truncatingRemainder(dividingBy: 2.5)
    guard line < 1.8 else { return 0 }
    return Float(0.35 + 0.25 * sin(t * 3) + (line > 0.9 ? 0.3 : 0))
}

@Test func theBeamsFollowTheirLauncherAndSystemOnTheirOwnStreams() {
    // The beams are those of a system seeded with the second value of a generator seeded with the
    // Director's seed, launched by a launcher seeded with the third, both on the tuning's settings,
    // the beams launched at the tuning's speed for the voice and moved on by the same steps.
    var tuning = Tuning.defaults
    tuning.beamSpeed = 0.3
    tuning.beamSpeedGain = 0.5
    tuning.beamTail = 0.2
    tuning.beamExitReach = 0.1
    tuning.beamWidth = 0.01
    tuning.beamSustainRate = 4
    tuning.beamSustainLeast = 2
    tuning.beamSustainMost = 4
    tuning.beamAttackThreshold = 0.1
    tuning.beamAttackFull = 0.3
    tuning.beamAttackLeast = 2
    tuning.beamAttackMost = 9
    tuning.beamAttackMemory = 0.3
    tuning.beamBurstSpread = 0.1
    let table = BeamRoutes(routes)
    for seed in [UInt64(1), 7, 42] {
        var director = makeDirector(tuning, seed: seed)
        var seeds = SeededGenerator(seed: seed)
        _ = seeds.next()
        var system = BeamSystem(seed: seeds.next(), settings: tuning.beamSettings)
        var launcher = BeamLauncher(seed: seeds.next(), settings: tuning.beamLaunchSettings)
        for index in 0 ..< 600 {
            let features = singing(voice(at: index))
            director.update(features: features, by: frame)
            let voice = Double(features.voice)
            let count = launcher.update(voice: Float(voice), by: Float(frame))
            system.launch(count, speed: Float(tuning.beamSpeed * (1 + tuning.beamSpeedGain * voice)), routes: table)
            system.advance(by: Float(frame), routes: routes)
            #expect(director.scene.beams == system.segments(routes: routes), "seed \(seed), frame \(index)")
        }
        #expect(director.beamCount == system.count)
        #expect(director.beamCount > 0)
    }

    // Another launch tuning is another set of beams.
    var first = makeDirector(tuning)
    var other = tuning
    other.beamAttackMost = 3
    var second = makeDirector(other)
    for index in 0 ..< 120 {
        first.update(features: singing(voice(at: index)), by: frame)
        second.update(features: singing(voice(at: index)), by: frame)
    }
    #expect(first.beamCount > second.beamCount)
}

@Test func aNewTuningChangesTheBeamsAlreadyAliveAndTheLaunches() {
    var director = makeDirector()
    hold(&director, singing(), frames: 120)
    let count = director.beamCount
    #expect(count > 0)
    director.tuning.beamWidth = 0.02
    director.tuning.beamBrightness = 4
    hold(&director, singing(), frames: 1)
    #expect(director.scene.beams.allSatisfy { $0.size == 0.02 })
    #expect(director.scene.beamStrength == 4)
    // No sustain and attacks of no beams launch no more, whatever the voice.
    director.tuning.beamSustainRate = 0
    director.tuning.beamAttackLeast = 0
    director.tuning.beamAttackMost = 0
    var before = director.beamCount
    for index in 0 ..< 300 {
        director.update(features: singing(index % 60 < 30 ? 0.2 : 0.9), by: frame)
        #expect(director.beamCount <= before)
        before = director.beamCount
    }
}

@Test func withoutRoutesThereAreNoBeams() {
    var director = Director()
    #expect(director.mazeRoutes.isEmpty)
    hold(&director, singing(), frames: 300)
    #expect(director.beamCount == 0)
    #expect(director.scene.beams.isEmpty)
    // Once there are routes, there is no burst of beams pending.
    director.mazeRoutes = routes
    hold(&director, singing(), frames: 1)
    #expect(director.beamCount == 0)
}

@Test func aBeamWhoseRouteIsGoneIsRemoved() {
    var director = makeDirector()
    hold(&director, singing(), frames: 120)
    #expect(director.beamCount > 0)
    director.mazeRoutes = []
    hold(&director, singing(), frames: 1)
    #expect(director.beamCount == 0)
    #expect(director.scene.beams.isEmpty)
}
