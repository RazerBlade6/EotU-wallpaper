import EyeCore
import Foundation
import Testing

private let turn = 2 * Double.pi
private let frame = 1.0 / 60

/// Features with the loudness `level` and every other feature at 0, not silent.
private func features(level: Float) -> AudioFeatures {
    AudioFeatures(level: level, bass: 0, mid: 0, high: 0, beat: 0, drama: 0, isSilent: false)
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

/// Updates `director` with the loudness `level` for `count` steps of `dt` seconds.
private func hold(_ director: inout Director, level: Float, steps count: Int, of dt: Double = frame) {
    for _ in 0 ..< count {
        director.update(features: features(level: level), by: dt)
    }
}

/// `scene` with the fields the loudness drives put back to those of `rest`.
private func withLoudnessUndone(_ scene: SceneState, rest: SceneState) -> SceneState {
    var scene = scene
    scene.wobbleStrength = rest.wobbleStrength
    scene.wobblePhases = rest.wobblePhases
    scene.haloStrength = rest.haloStrength
    scene.hazeStrength = rest.hazeStrength
    scene.rayLength = rest.rayLength
    return scene
}

/// The wobble phases of `scene`, widened to `Double`.
private func phases(_ scene: SceneState) -> [Double] {
    (0 ..< 3).map { Double(scene.wobblePhases[$0]) }
}

@Test func aNewDirectorIsTheRestPoseWithTheIdleWobble() {
    let director = Director()
    var expected = Tuning.defaults.restScene
    expected.wobbleStrength = Float(0.004)
    #expect(director.scene == expected)
    #expect(director.flowSpeed == 0.1)
    #expect(director.swell == 0)
}

@Test func silenceKeepsTheRestPoseAndOnlyTurnsTheWobble() {
    var director = Director()
    hold(&director, level: 0, steps: 600)

    let rest = Tuning.defaults.restScene
    let scene = director.scene
    #expect(scene.haloStrength == rest.haloStrength)
    #expect(scene.hazeStrength == rest.hazeStrength)
    #expect(scene.rayLength == rest.rayLength)
    #expect(scene.wobbleStrength == Float(0.004))
    #expect(director.flowSpeed == 0.1)
    #expect(withLoudnessUndone(scene, rest: rest) == rest)
    #expect(scene.wobblePhases != .zero)
}

@Test func fullLoudnessHeldReachesTheCeilings() {
    var director = Director()
    hold(&director, level: 1, steps: 1800)

    let scene = director.scene
    #expect(abs(director.swell - 1) <= 1e-9)
    #expect(abs(director.flowSpeed - 0.7) <= 1e-9)
    #expect(abs(Double(scene.wobbleStrength) - 0.016) <= 1e-6)
    #expect(scene.haloStrength == Float(0.035 * (1 + 0.8 * 1.0)))
    #expect(scene.hazeStrength == Float(0.17 * (1 + 0.8 * 1.0)))
    #expect(scene.rayLength == Float(0.3 + 0.3 * 1.0))
}

@Test func theLoudnessIsRaisedToTheCurve() {
    var director = Director()
    director.update(features: features(level: 0.5), by: frame)
    #expect(director.scene.haloStrength == Float(0.035 * (1 + 0.8 * 0.25)))
    #expect(director.scene.rayLength == Float(0.3 + 0.3 * 0.25))

    var tuning = Tuning.defaults
    tuning.loudnessCurve = 1
    var straight = Director(tuning: tuning)
    straight.update(features: features(level: 0.5), by: frame)
    #expect(straight.scene.rayLength == Float(0.3 + 0.3 * 0.5))
}

@Test func louderNeverGivesLess() {
    struct Outputs {
        var flowSpeed: Double
        var wobbleStrength: Float
        var haloStrength: Float
        var hazeStrength: Float
        var rayLength: Float
    }
    let outputs = (0 ... 10).map { step -> Outputs in
        var director = Director()
        hold(&director, level: Float(step) / 10, steps: 1800)
        let scene = director.scene
        return Outputs(
            flowSpeed: director.flowSpeed,
            wobbleStrength: scene.wobbleStrength,
            haloStrength: scene.haloStrength,
            hazeStrength: scene.hazeStrength,
            rayLength: scene.rayLength
        )
    }
    for (quieter, louder) in zip(outputs, outputs.dropFirst()) {
        #expect(louder.flowSpeed >= quieter.flowSpeed)
        #expect(louder.wobbleStrength >= quieter.wobbleStrength)
        #expect(louder.haloStrength >= quieter.haloStrength)
        #expect(louder.hazeStrength >= quieter.hazeStrength)
        #expect(louder.rayLength >= quieter.rayLength)
    }
    let silent = outputs[0]
    let loud = outputs[10]
    #expect(loud.flowSpeed > silent.flowSpeed)
    #expect(loud.wobbleStrength > silent.wobbleStrength)
    #expect(loud.haloStrength > silent.haloStrength)
    #expect(loud.hazeStrength > silent.hazeStrength)
    #expect(loud.rayLength > silent.rayLength)
}

@Test func theSwellFollowsTheLoudnessWithItsTimeConstant() {
    var director = Director()
    hold(&director, level: 1, steps: 240, of: 1.0 / 600)
    #expect(abs(director.swell - (1 - exp(-1))) <= 1e-9)

    var tuning = Tuning.defaults
    tuning.loudnessSmoothing = 0
    var unsmoothed = Director(tuning: tuning)
    unsmoothed.update(features: features(level: 1), by: frame)
    #expect(unsmoothed.swell == 1)
}

@Test func theFrameRateDoesNotChangeTheResult() {
    var at60 = Director()
    hold(&at60, level: 0.8, steps: 120, of: 1.0 / 60)
    var at120 = Director()
    hold(&at120, level: 0.8, steps: 240, of: 1.0 / 120)

    #expect(abs(at60.swell - at120.swell) <= 1e-9)
    #expect(at60.scene.haloStrength == at120.scene.haloStrength)
    #expect(at60.scene.hazeStrength == at120.scene.hazeStrength)
    #expect(at60.scene.rayLength == at120.scene.rayLength)
}

@Test func eachWobbleLayerTurnsAtItsShareOfTheRate() {
    for (level, warmUp) in [(Float(0), 0), (Float(1), 1800)] {
        var director = Director()
        hold(&director, level: level, steps: warmUp)
        let dt = frame
        let before = phases(director.scene)
        director.update(features: features(level: level), by: dt)
        let after = phases(director.scene)
        for i in 0 ..< 3 {
            let change = Director.wobbleLayerRates[i] * 3 * director.flowSpeed * dt
            #expect(distanceOnCircle(after[i], before[i] + change) <= 1e-6, "layer \(i) at \(level)")
        }
    }
}

@Test func aChangeOfLoudnessDoesNotMakeTheWobbleJump() {
    var generator = SplitMix64(state: 0x0D1E_C702)
    var director = Director()
    let dt = frame
    for _ in 0 ..< 4000 {
        let before = director.scene
        director.update(features: features(level: Float(unit(&generator))), by: dt)
        let after = director.scene
        let beforePhases = phases(before)
        let afterPhases = phases(after)
        for i in 0 ..< 3 {
            let limit = abs(Director.wobbleLayerRates[i]) * 3 * 0.7 * dt + 1e-5
            #expect(distanceOnCircle(afterPhases[i], beforePhases[i]) <= limit)
        }
        let strengthChange = abs(Double(after.wobbleStrength) - Double(before.wobbleStrength))
        #expect(strengthChange <= 0.012 * (1 - exp(-dt / 0.4)) + 1e-7)
    }
}

@Test func aStepThatIsNotPositiveOrNotFiniteChangesNothing() {
    var director = Director()
    hold(&director, level: 0.6, steps: 90)
    let before = director
    for step in [0, -frame, .nan, .infinity, -.infinity] {
        director.update(features: features(level: 0.9), by: step)
        #expect(director == before, "\(step)")
    }
}

@Test func badFeaturesKeepEveryOutputFiniteAndInBounds() {
    var generator = SplitMix64(state: 0xD1EC_7012)

    /// A feature value that is sometimes not finite, negative or above 1.
    func feature() -> Float {
        switch generator.next() % 8 {
        case 0: .nan
        case 1: .infinity
        case 2: -.infinity
        case 3: -Float(unit(&generator)) * 5
        case 4: 1 + Float(unit(&generator)) * 5
        default: Float(unit(&generator))
        }
    }

    for _ in 0 ..< 20 {
        var tuning = Tuning()
        for parameter in Tuning.parameters {
            let range = parameter.range
            tuning[keyPath: parameter.keyPath] =
                range.lowerBound + unit(&generator) * (range.upperBound - range.lowerBound)
        }
        var director = Director(tuning: tuning)
        let t = director.tuning
        let rest = t.restScene

        for _ in 0 ..< 2000 {
            let features = AudioFeatures(
                level: feature(),
                bass: feature(),
                mid: feature(),
                high: feature(),
                beat: feature(),
                drama: feature(),
                isSilent: generator.next() % 2 == 0
            )
            director.update(features: features, by: frame)
            let scene = director.scene

            #expect(director.swell.isFinite)
            #expect(director.flowSpeed.isFinite)
            #expect(scene.wobbleStrength.isFinite)
            #expect(scene.haloStrength.isFinite)
            #expect(scene.hazeStrength.isFinite)
            #expect(scene.rayLength.isFinite)

            #expect((0 ... 1).contains(director.swell))
            #expect((t.flowIdle ... t.flowIdle + t.flowGain).contains(director.flowSpeed))
            #expect(
                (Float(t.wobbleIdle) ... Float(t.wobbleIdle + t.wobbleGain)).contains(scene.wobbleStrength)
            )
            #expect(
                (Float(t.haloStrength) ... Float(t.haloStrength * (1 + t.glowGain))).contains(scene.haloStrength)
            )
            #expect(
                (Float(t.hazeStrength) ... Float(t.hazeStrength * (1 + t.glowGain))).contains(scene.hazeStrength)
            )
            #expect((Float(t.rayLength) ... Float(t.rayLength + t.rayLengthGain)).contains(scene.rayLength))
            for i in 0 ..< 3 {
                let phase = scene.wobblePhases[i]
                #expect(phase.isFinite)
                #expect(phase >= 0)
                #expect(Double(phase) < turn)
            }
            #expect(withLoudnessUndone(scene, rest: rest) == rest)
        }
    }
}

// Later Director steps replace this test as the other features gain their effects.
@Test func onlyTheLoudnessHasAnEffect() {
    var generator = SplitMix64(state: 0x1E7E_1000)
    var plain = Director()
    var busy = Director()
    for _ in 0 ..< 2000 {
        let level = Float(unit(&generator))
        plain.update(features: features(level: level), by: frame)
        busy.update(
            features: AudioFeatures(
                level: level,
                bass: Float(unit(&generator)),
                mid: Float(unit(&generator)),
                high: Float(unit(&generator)),
                beat: Float(unit(&generator)),
                drama: Float(unit(&generator)),
                isSilent: true
            ),
            by: frame
        )
        #expect(plain.scene == busy.scene)
    }
}

@Test func theTuningIsKeptClampedAndTakesEffectAtTheNextUpdate() {
    var director = Director()
    director.tuning.glowGain = 100
    #expect(director.tuning.glowGain == 3)
    director.tuning.wobbleIdle = .nan
    #expect(director.tuning.wobbleIdle == 0.004)

    var outOfRange = Tuning.defaults
    outOfRange.flowGain = -1
    outOfRange.eyeScale = .infinity
    #expect(Director(tuning: outOfRange).tuning == outOfRange.clamped())

    let before = director.scene
    director.tuning.rayLengthGain = 1
    #expect(director.scene == before)
    director.update(features: features(level: 1), by: 0)
    #expect(director.scene == before)

    director.update(features: features(level: 1), by: frame)
    #expect(director.scene.rayLength == Float(0.3 + 1.0 * 1.0))
    #expect(director.scene.haloStrength == Float(0.035 * (1 + 3.0 * 1.0)))
}
