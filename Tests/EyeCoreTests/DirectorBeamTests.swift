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

/// Lively music, with the highs well above the bass so the eye's hue moves.
private let lively = AudioFeatures(level: 0.9, bass: 0.1, mid: 0.6, high: 0.9, beat: 0, drama: 0.7, isSilent: false)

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

@Test func withRoutesTheBeamsAreLaunchedAndDrawnAtTheirBrightness() {
    var director = makeDirector()
    #expect(director.beamCount == 0)
    #expect(director.scene.beams.isEmpty)
    hold(&director, .silent, frames: 120)
    // About two a second, and none has finished yet: each takes over two seconds to.
    #expect((3 ... 4).contains(director.beamCount))
    #expect(!director.scene.beams.isEmpty)
    #expect(director.scene.beams.allSatisfy { $0.size == Float(Tuning.defaults.beamWidth) })
    #expect(director.scene.beamStrength == Float(Tuning.defaults.beamBrightness))
    // In silence, in the eye's own colour.
    #expect(director.scene.beamColour == director.scene.colour)
    #expect(director.scene.beamColour == Tuning.defaults.restScene.beamColour)
}

@Test func withoutRoutesThereAreNoBeams() {
    var director = Director()
    #expect(director.mazeRoutes.isEmpty)
    hold(&director, lively, frames: 300)
    #expect(director.beamCount == 0)
    #expect(director.scene.beams.isEmpty)
    // Once there are routes, there is no burst of beams pending.
    director.mazeRoutes = routes
    hold(&director, lively, frames: 1)
    #expect(director.beamCount == 0)
}

@Test func theBeamsAreTheEyesColourOfTheFrame() {
    // With the colour on, the eye's colour moves with the music, and the beams' with it.
    var director = makeDirector()
    hold(&director, lively, frames: 240)
    #expect(director.scene.colour != Tuning.defaults.restScene.colour)
    #expect(director.scene.beamColour == director.scene.colour)

    // With it off, the eye's rest colour.
    var plain = makeDirector(tuning(off: [.colour]))
    hold(&plain, lively, frames: 240)
    #expect(plain.scene.beamColour == Tuning.defaults.restScene.colour)
    #expect(plain.scene.beamColour == Tuning.defaults.restScene.beamColour)
}

@Test func theBeamsDoNotReadTheAudio() {
    // With the colour off, so that the beams' colour is the same either way.
    var quiet = makeDirector(tuning(off: [.colour]))
    var loud = makeDirector(tuning(off: [.colour]))
    for index in 0 ..< 300 {
        quiet.update(features: .silent, by: frame)
        var features = lively
        features.beat = index % 20 == 0 ? 1 : 0
        loud.update(features: features, by: frame)
        #expect(quiet.scene.beams == loud.scene.beams)
        #expect(quiet.scene.beamStrength == loud.scene.beamStrength)
        #expect(quiet.scene.beamColour == loud.scene.beamColour)
    }
    #expect(quiet.beamCount > 0)
}

@Test func withTheBeamsOffThereAreNoneAndThoseAliveAreRemoved() {
    var director = makeDirector()
    hold(&director, lively, frames: 120)
    #expect(director.beamCount > 0)

    director.tuning[effect: .beams] = false
    hold(&director, lively, frames: 1)
    #expect(director.beamCount == 0)
    #expect(director.scene.beams.isEmpty)
    // The rest pose's strength and colour, though the eye's colour moves.
    let rest = Tuning.defaults.restScene
    #expect(director.scene.beamStrength == rest.beamStrength)
    #expect(director.scene.beamColour == rest.beamColour)
    #expect(director.scene.colour != rest.colour)
    hold(&director, lively, frames: 120)
    #expect(director.beamCount == 0)

    // Back on, they are launched again.
    director.tuning[effect: .beams] = true
    hold(&director, lively, frames: 60)
    #expect(director.beamCount > 0)
}

@Test func withEverySwitchOffAndRoutesTheSceneIsStillTheRestPose() {
    var tuning = Tuning.defaults
    for effect in Effect.allCases {
        tuning[effect: effect] = false
    }
    var director = makeDirector(tuning)
    for _ in 0 ..< 300 {
        director.update(features: lively, by: frame)
        #expect(director.scene == tuning.restScene)
    }
    #expect(director.beamCount == 0)
}

@Test func restingFadesTheBeamsAndClearsThem() {
    var director = makeDirector()
    hold(&director, lively, frames: 120)
    #expect(director.beamCount > 0)

    // Half way to rest, the strength is the brightness times the blend's weight, and the colour is
    // blended as the eye's is.
    director.isResting = true
    director.update(features: lively, by: 0.5 * Tuning.defaults.restEaseOut)
    #expect(director.wake == 0.5)
    let weight = Float(0.5 * 0.5 * (3 - 2 * 0.5))
    #expect(director.scene.beamStrength == Float(Tuning.defaults.beamBrightness) * weight)
    #expect(director.scene.beamColour == director.scene.colour)
    #expect(!director.scene.beams.isEmpty)

    // At rest, none, and the scene is the rest pose.
    hold(&director, lively, frames: 60)
    #expect(director.isAtRest)
    #expect(director.beamCount == 0)
    #expect(director.scene == Tuning.defaults.restScene)
    #expect(director.scene.beams.isEmpty)

    // Waking starts clean: no beam is left over.
    director.isResting = false
    hold(&director, lively, frames: 1)
    #expect(director.beamCount == 0)
}

@Test func aDirectorMadeAtRestHasNoBeams() {
    var director = Director(atRest: true)
    director.mazeRoutes = routes
    #expect(director.scene == Tuning.defaults.restScene)
    #expect(director.scene.beams.isEmpty)
    #expect(director.scene.beamStrength == Float(Tuning.defaults.beamBrightness))
}

@Test func theBeamsFollowTheirSystemOnTheirOwnStream() {
    // The beams are those of a system seeded with the second value of a generator seeded with the
    // Director's seed, on the tuning's settings, moved on by the same steps.
    var tuning = Tuning.defaults
    tuning.beamSpeed = 0.3
    tuning.beamTail = 0.2
    tuning.beamExitReach = 0.1
    tuning.beamWidth = 0.01
    tuning.beamLaunchRate = 5
    for seed in [UInt64(1), 7, 42] {
        var director = makeDirector(tuning, seed: seed)
        var seeds = SeededGenerator(seed: seed)
        _ = seeds.next()
        var system = BeamSystem(seed: seeds.next(), settings: tuning.beamSettings)
        for _ in 0 ..< 240 {
            director.update(features: lively, by: frame)
            system.advance(by: Float(frame), launchRate: 5, routes: routes)
            #expect(director.scene.beams == system.segments(routes: routes), "seed \(seed)")
        }
        #expect(director.beamCount == system.count)
        #expect(director.beamCount > 0)
    }
}

@Test func aNewTuningChangesTheBeamsAlreadyAlive() {
    var director = makeDirector()
    hold(&director, .silent, frames: 120)
    let count = director.beamCount
    #expect(count > 0)
    director.tuning.beamWidth = 0.02
    director.tuning.beamBrightness = 4
    hold(&director, .silent, frames: 1)
    #expect(director.scene.beams.allSatisfy { $0.size == 0.02 })
    #expect(director.scene.beamStrength == 4)
    // A zero launch rate launches no more.
    director.tuning.beamLaunchRate = 0
    let before = director.beamCount
    hold(&director, .silent, frames: 30)
    #expect(director.beamCount <= before)
}

@Test func aBeamWhoseRouteIsGoneIsRemoved() {
    var director = makeDirector()
    hold(&director, .silent, frames: 120)
    #expect(director.beamCount > 0)
    director.mazeRoutes = []
    hold(&director, .silent, frames: 1)
    #expect(director.beamCount == 0)
    #expect(director.scene.beams.isEmpty)
}
