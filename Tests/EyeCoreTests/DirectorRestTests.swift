import EyeCore
import Foundation
import Testing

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

/// Lively music: a loud level, strong bass and highs and some drama, with the beat `beat`.
private func lively(beat: Float = 0) -> AudioFeatures {
    features(level: 0.9, bass: 0.8, high: 0.7, beat: beat, drama: 0.5)
}

/// Lively music with a beat of 1 on every tenth frame, counting from frame 0.
private func lively(frame index: Int) -> AudioFeatures {
    lively(beat: index % 10 == 0 ? 1 : 0)
}

/// Updates `director` with `features` for `count` steps of `dt` seconds.
private func hold(_ director: inout Director, _ features: AudioFeatures, steps count: Int, of dt: Double = frame) {
    for _ in 0 ..< count {
        director.update(features: features, by: dt)
    }
}

/// A Director after 30 s of full loudness, its swell all but 1.
private func raised() -> Director {
    var director = Director()
    hold(&director, features(level: 1), steps: 1800)
    return director
}

/// A Director given lively music for 120 frames, with a beat of 1 on every tenth, then set resting
/// for 61 more frames of the same: by then it is at rest.
private func rested() -> Director {
    var director = Director()
    for index in 0 ..< 120 {
        director.update(features: lively(frame: index), by: frame)
    }
    director.isResting = true
    for index in 120 ..< 181 {
        director.update(features: lively(frame: index), by: frame)
    }
    return director
}

/// The smoothstep of `wake` the scene is blended by.
private func smoothstep(_ wake: Double) -> Double {
    wake * wake * (3 - 2 * wake)
}

/// The scene's fields that are blended between the live values and the rest pose, apart from the
/// rings' and the sparks' strengths.
private let blendedFields: [(String, KeyPath<SceneState, Float> & Sendable)] = [
    ("eyeScale", \.eyeScale),
    ("haloStrength", \.haloStrength),
    ("hazeStrength", \.hazeStrength),
    ("wobbleStrength", \.wobbleStrength),
    ("bulge", \.bulge),
    ("rayLength", \.rayLength),
    ("rayShimmer", \.rayShimmer),
]

// MARK: - The swell's fall

@Test func theSwellFallsWithItsOwnTimeConstant() {
    let start = raised()
    let before = start.swell

    var falling = start
    hold(&falling, features(level: 0), steps: 600, of: 1.0 / 600)
    #expect(abs(falling.swell - before * exp(-1)) <= 1e-9)

    var instant = start
    instant.tuning.loudnessSettle = 0
    instant.update(features: features(level: 0), by: frame)
    #expect(instant.swell == 0)
}

@Test func theFrameRateDoesNotChangeTheFall() {
    let start = raised()
    var at60 = start
    hold(&at60, features(level: 0), steps: 60, of: 1.0 / 60)
    var at120 = start
    hold(&at120, features(level: 0), steps: 120, of: 1.0 / 120)
    #expect(abs(at60.swell - at120.swell) <= 1e-9)
}

// MARK: - The rest pose

@Test func restingEndsExactlyAtTheRestPose() {
    let director = rested()
    #expect(director.isAtRest)
    #expect(director.wake == 0)
    #expect(director.scene == director.tuning.restScene)
    #expect(director.swell == 0)
    #expect(director.breath == 0)
    #expect(director.flash == 0)
    #expect(director.flowSpeed == 0.1)
    #expect(director.emissionRate == 3)
}

@Test func wakeIsLinearInTime() {
    var at60 = Director()
    at60.isResting = true
    hold(&at60, lively(), steps: 15, of: 1.0 / 60)
    #expect(abs(at60.wake - 0.75) <= 1e-9)

    var at120 = Director()
    at120.isResting = true
    hold(&at120, lively(), steps: 30, of: 1.0 / 120)
    #expect(abs(at120.wake - 0.75) <= 1e-9)
}

@Test func theSceneIsBlendedTowardsTheRestPoseMidway() {
    var warmed = Director()
    hold(&warmed, lively(), steps: 600)

    for beatOnLastFrame in [false, true] {
        var live = warmed
        var resting = warmed
        resting.isResting = true
        for index in 0 ..< 30 {
            let beat: Float = beatOnLastFrame && index == 29 ? 1 : 0
            live.update(features: lively(beat: beat), by: frame)
            resting.update(features: lively(beat: beat), by: frame)
        }

        #expect(abs(resting.wake - 0.5) <= 1e-9)
        let w = smoothstep(resting.wake)
        let rest = resting.tuning.restScene
        for (name, field) in blendedFields {
            let expected = Double(rest[keyPath: field])
                + (Double(live.scene[keyPath: field]) - Double(rest[keyPath: field])) * w
            #expect(
                abs(Double(resting.scene[keyPath: field]) - expected) <= 1e-6,
                "\(name), beat on the last frame: \(beatOnLastFrame)"
            )
        }
        #expect(abs(Double(resting.scene.sparkStrength) - Double(live.scene.sparkStrength) * w) <= 1e-6)
        #expect(resting.scene.wobblePhases == live.scene.wobblePhases)
        #expect(resting.scene.ringRadii == live.scene.ringRadii)
        #expect(resting.scene.rayShimmerPhase == live.scene.rayShimmerPhase)
        #expect(resting.scene.sparks == live.scene.sparks)

        if beatOnLastFrame {
            #expect(live.scene.ringStrengths != .zero)
            for i in 0 ..< 4 {
                let expected = Double(live.scene.ringStrengths[i]) * w
                #expect(abs(Double(resting.scene.ringStrengths[i]) - expected) <= 1e-6, "ring \(i)")
            }
        }
    }
}

@Test func anInterruptedEaseLeavesNoTrace() throws {
    var warmed = Director()
    for index in 0 ..< 600 {
        warmed.update(features: lively(frame: index), by: frame)
    }

    var plain = warmed
    var interrupted = warmed
    let largestChange = (1.0 / 60) / 0.5 + 1e-12
    var index = 600

    interrupted.isResting = true
    for _ in 0 ..< 10 {
        let before = interrupted.wake
        plain.update(features: lively(frame: index), by: frame)
        interrupted.update(features: lively(frame: index), by: frame)
        index += 1
        #expect(interrupted.wake < before)
        #expect(abs(interrupted.wake - before) <= largestChange)
    }

    interrupted.isResting = false
    var framesSinceStopping = 0
    while interrupted.wake < 1 {
        try #require(framesSinceStopping < 7)
        let before = interrupted.wake
        plain.update(features: lively(frame: index), by: frame)
        interrupted.update(features: lively(frame: index), by: frame)
        index += 1
        framesSinceStopping += 1
        #expect(interrupted.wake > before)
        #expect(abs(interrupted.wake - before) <= largestChange)
    }

    #expect(interrupted == plain)
    for _ in 0 ..< 60 {
        plain.update(features: lively(frame: index), by: frame)
        interrupted.update(features: lively(frame: index), by: frame)
        index += 1
        #expect(interrupted == plain)
    }
}

@Test func nothingJumpsThroughAWholeCycle() throws {
    var director = Director()
    hold(&director, lively(), steps: 600)

    let rest = director.tuning.restScene
    let ranges = blendedFields.map { _, field in
        abs(Double(director.scene[keyPath: field]) - Double(rest[keyPath: field]))
    }
    let sparkRange = Double(director.scene.sparkStrength)

    /// The spark strength that is seen: none without sparks.
    func visibleSparkStrength(_ scene: SceneState) -> Double {
        scene.sparks.isEmpty ? 0 : Double(scene.sparkStrength)
    }

    /// One frame, checking that no field moves by more than a tenth of its range.
    func step() {
        let before = director.scene
        director.update(features: lively(), by: frame)
        let after = director.scene
        for (index, (name, field)) in blendedFields.enumerated() {
            let change = abs(Double(after[keyPath: field]) - Double(before[keyPath: field]))
            #expect(change <= 0.1 * ranges[index] + 1e-6, "\(name) moved by \(change)")
        }
        let sparkChange = abs(visibleSparkStrength(after) - visibleSparkStrength(before))
        #expect(sparkChange <= 0.1 * sparkRange + 1e-6, "the sparks' strength moved by \(sparkChange)")
    }

    director.isResting = true
    var frames = 0
    while !director.isAtRest {
        try #require(frames < 600)
        step()
        frames += 1
    }
    for _ in 0 ..< 30 {
        step()
    }

    director.isResting = false
    frames = 0
    while director.wake < 1 {
        try #require(frames < 600)
        step()
        frames += 1
    }
    for _ in 0 ..< 30 {
        step()
    }
}

@Test func atRestNothingMoves() {
    var director = rested()
    let atRest = director
    for _ in 0 ..< 60 {
        director.update(features: features(level: 1, bass: 1, high: 1, beat: 1, drama: 1), by: frame)
        #expect(director == atRest)
        #expect(director.scene.sparks.isEmpty)
    }
}

@Test func easingBackFromRestGivesTheIdleScene() {
    var director = rested()
    director.isResting = false
    hold(&director, features(), steps: 31)

    let rest = director.tuning.restScene
    #expect(director.wake == 1)
    #expect(director.scene.wobbleStrength == Float(0.004))
    #expect(director.scene.rayShimmer == Float(0.1))
    #expect(director.scene.haloStrength == rest.haloStrength)
    #expect(director.scene.hazeStrength == rest.hazeStrength)
    #expect(director.scene.eyeScale == rest.eyeScale)
    #expect(director.scene.rayLength == rest.rayLength)
}

@Test func aDirectorMadeAtRestEasesIn() {
    var director = Director(atRest: true)
    #expect(director.isAtRest)
    #expect(director.isResting == false)
    #expect(director.scene == Tuning.defaults.restScene)

    director.update(features: features(), by: frame)
    #expect(abs(director.wake - (1.0 / 60) / 0.5) <= 1e-12)
    hold(&director, features(), steps: 30)
    #expect(director.wake == 1)

    let live = Director()
    #expect(live.wake == 1)
    #expect(live.isAtRest == false)
    #expect(live.isResting == false)
}

@Test func aBadStepWhileEasingChangesNothing() {
    var director = Director()
    hold(&director, lively(), steps: 120)
    director.isResting = true
    hold(&director, lively(), steps: 20)
    #expect(director.wake > 0 && director.wake < 1)

    let before = director
    for step in [0, -frame, .nan] {
        director.update(features: lively(beat: 1), by: step)
        #expect(director == before, "\(step)")
    }
}

@Test func settingRestingAloneChangesNothingVisible() {
    var director = Director()
    hold(&director, lively(), steps: 120)
    let scene = director.scene
    let wake = director.wake

    director.isResting = true
    #expect(director.scene == scene)
    #expect(director.wake == wake)

    director.isResting = false
    #expect(director.scene == scene)
    #expect(director.wake == wake)
}
