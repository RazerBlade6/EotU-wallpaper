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

/// `scene` with the fields the loudness and the highs drive put back to those of `rest`: the wobble,
/// the glow, the rays' length, the shimmer and its phase, and the sparks and their strength.
private func withLoudnessAndHighsUndone(_ scene: SceneState, rest: SceneState) -> SceneState {
    var scene = scene
    scene.wobbleStrength = rest.wobbleStrength
    scene.wobblePhases = rest.wobblePhases
    scene.haloStrength = rest.haloStrength
    scene.hazeStrength = rest.hazeStrength
    scene.rayLength = rest.rayLength
    scene.rayShimmer = rest.rayShimmer
    scene.rayShimmerPhase = rest.rayShimmerPhase
    scene.sparks = rest.sparks
    scene.sparkStrength = rest.sparkStrength
    return scene
}

/// `scene` with the fields the mids drive put back to those of `rest`: the embers, their strength
/// and their colour, which follows the eye's.
private func withEmbersUndone(_ scene: SceneState, rest: SceneState) -> SceneState {
    var scene = scene
    scene.embers = rest.embers
    scene.emberStrength = rest.emberStrength
    scene.emberColour = rest.emberColour
    return scene
}

/// `scene` with every field the Director drives put back to those of `rest`: the ones the loudness,
/// the highs and the mids drive, and the bulge, the eye's size, the rings, the colour bands, the beams
/// and the two colours.
private func withEverythingDrivenUndone(_ scene: SceneState, rest: SceneState) -> SceneState {
    var scene = withEmbersUndone(withLoudnessAndHighsUndone(scene, rest: rest), rest: rest)
    scene.bulge = rest.bulge
    scene.eyeScale = rest.eyeScale
    scene.ringRadii = rest.ringRadii
    scene.ringStrengths = rest.ringStrengths
    scene.colourBands = rest.colourBands
    scene.beams = rest.beams
    scene.beamStrength = rest.beamStrength
    scene.beamColour = rest.beamColour
    scene.colour = rest.colour
    scene.glowColour = rest.glowColour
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
    expected.rayShimmer = Float(0.1)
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
    #expect(scene.rayShimmer == Float(0.1))
    #expect(scene.sparkStrength == rest.sparkStrength)
    #expect(director.flowSpeed == 0.1)
    #expect(withLoudnessAndHighsUndone(scene, rest: rest) == rest)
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

    for _ in 0 ..< 10 {
        var tuning = Tuning()
        for parameter in Tuning.parameters {
            let range = parameter.range
            tuning[keyPath: parameter.keyPath] =
                range.lowerBound + unit(&generator) * (range.upperBound - range.lowerBound)
        }
        var director = Director(tuning: tuning)
        let t = director.tuning
        let rest = t.restScene

        for _ in 0 ..< 1000 {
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
            #expect(director.breath.isFinite)
            #expect(director.flash.isFinite)
            #expect(scene.wobbleStrength.isFinite)
            #expect(scene.haloStrength.isFinite)
            #expect(scene.hazeStrength.isFinite)
            #expect(scene.rayLength.isFinite)

            #expect((0 ... 1).contains(director.swell))
            #expect((0 ... 1).contains(director.breath))
            #expect((0 ... 1).contains(director.flash))
            #expect((t.flowIdle ... t.flowIdle + t.flowGain).contains(director.flowSpeed))
            #expect(
                (Float(t.wobbleIdle) ... Float(t.wobbleIdle + t.wobbleGain * t.dramaWarp))
                    .contains(scene.wobbleStrength)
            )
            #expect(
                (Float(t.haloStrength) ... Float(t.haloStrength * (1 + t.glowGain + t.flashGain)))
                    .contains(scene.haloStrength)
            )
            #expect(
                (Float(t.hazeStrength) ... Float(t.hazeStrength * (1 + t.glowGain + t.flashGain)))
                    .contains(scene.hazeStrength)
            )
            #expect(
                (Float(t.rayLength) ... Float(t.rayLength + t.rayLengthGain * t.dramaExpansion))
                    .contains(scene.rayLength)
            )
            for i in 0 ..< 3 {
                let phase = scene.wobblePhases[i]
                #expect(phase.isFinite)
                #expect(phase >= 0)
                #expect(Double(phase) < turn)
            }

            #expect((0 ... Float(t.bulgeGain * t.dramaWarp)).contains(scene.bulge))
            #expect(
                (Float(t.eyeScale) ... Float(t.eyeScale * (1 + t.breathGain * t.dramaExpansion)))
                    .contains(scene.eyeScale)
            )
            for i in 0 ..< 4 {
                #expect((0 ... Float(t.ringStrength * t.dramaWarp)).contains(scene.ringStrengths[i]))
                if scene.ringStrengths[i] > 0 {
                    let radii = Float(t.ringStartRadius) ... Float(t.ringStartRadius + t.ringSpeed * t.ringLifetime)
                    #expect(radii.contains(scene.ringRadii[i]))
                }
            }
            #expect(director.emissionRate.isFinite)
            #expect((t.emissionIdle ... t.emissionIdle + t.emissionGain).contains(director.emissionRate))
            #expect(
                (Float(t.sparkStrength) ... Float(t.sparkStrength * (1 + t.sparkGain))).contains(scene.sparkStrength)
            )
            #expect((Float(min(t.shimmerIdle, 1)) ... 1).contains(scene.rayShimmer))
            #expect(scene.rayShimmerPhase.isFinite)
            #expect(scene.rayShimmerPhase >= 0)
            #expect(Double(scene.rayShimmerPhase) < turn)

            #expect(director.tone.isFinite)
            #expect((-1 ... 1).contains(director.tone))
            for i in 0 ..< 3 {
                #expect(scene.colour[i].isFinite)
                #expect((0 ... 1).contains(scene.colour[i]))
                #expect(scene.glowColour[i].isFinite)
                #expect((0 ... 1).contains(scene.glowColour[i]))
            }

            #expect(scene.sparks.count <= ParticleSystem.hardCap)
            // One check for all the sparks, so that a few thousand of them do not make a few
            // thousand expectations a frame.
            #expect(
                scene.sparks.allSatisfy { spark in
                    spark.head.x.isFinite && spark.head.y.isFinite
                        && spark.tail.x.isFinite && spark.tail.y.isFinite
                        && spark.size.isFinite && spark.brightness.isFinite
                }
            )

            #expect(director.emberEmissionRate.isFinite)
            #expect(
                (t.emberEmissionIdle ... t.emberEmissionIdle + t.emberEmissionGain).contains(director.emberEmissionRate)
            )
            #expect(
                (Float(t.emberStrength) ... Float(t.emberStrength * (1 + t.emberBrightnessGain)))
                    .contains(scene.emberStrength)
            )
            for i in 0 ..< 3 {
                #expect(scene.emberColour[i].isFinite)
                #expect((0 ... 1).contains(scene.emberColour[i]))
            }

            #expect(withEverythingDrivenUndone(scene, rest: rest) == rest)
        }
    }
}

// The Director reads the mid for the embers alone, and does not read the silent flag: in silence every
// feature is already 0.
@Test func theMidDrivesOnlyTheEmbersAndSilenceHasNoEffect() {
    var generator = SplitMix64(state: 0x1E7E_1000)
    var plain = Director()
    var busy = Director()
    for _ in 0 ..< 2000 {
        let level = Float(unit(&generator))
        let bass = Float(unit(&generator))
        let high = Float(unit(&generator))
        let drama = Float(unit(&generator))
        // A beat on about one frame in ten, of a random strength.
        let beat: Float = generator.next() % 10 == 0 ? Float(unit(&generator)) : 0
        plain.update(
            features: AudioFeatures(
                level: level, bass: bass, mid: 0, high: high, beat: beat, drama: drama, isSilent: false
            ),
            by: frame
        )
        busy.update(
            features: AudioFeatures(
                level: level,
                bass: bass,
                mid: Float(unit(&generator)),
                high: high,
                beat: beat,
                drama: drama,
                isSilent: true
            ),
            by: frame
        )
        #expect(withEmbersUndone(plain.scene, rest: busy.scene) == busy.scene)
        #expect(plain.scene.emberColour == busy.scene.emberColour)
        #expect(plain.scene.emberStrength <= busy.scene.emberStrength)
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
