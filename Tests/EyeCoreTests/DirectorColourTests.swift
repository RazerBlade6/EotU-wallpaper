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

/// A colour's hue, in degrees from 0 to 360, its saturation and its brightness, each from 0 to 1, as
/// a colour picker shows them.
private struct HSB {
    var hue: Double
    var saturation: Double
    var brightness: Double
}

/// The hue, saturation and brightness of `colour`, worked out in `Double`: the brightness is the
/// largest component, the saturation the largest less the smallest over the largest, or 0 for black,
/// and the hue the angle of the six sectors, 0 for a grey.
private func hsb(_ colour: SIMD3<Float>) -> HSB {
    let red = Double(colour.x)
    let green = Double(colour.y)
    let blue = Double(colour.z)
    let largest = max(red, green, blue)
    let smallest = min(red, green, blue)
    let spread = largest - smallest
    var hue: Double
    if spread == 0 {
        hue = 0
    } else if largest == red {
        hue = 60 * ((green - blue) / spread)
    } else if largest == green {
        hue = 60 * ((blue - red) / spread + 2)
    } else {
        hue = 60 * ((red - green) / spread + 4)
    }
    if hue < 0 {
        hue += 360
    }
    return HSB(hue: hue, saturation: largest > 0 ? spread / largest : 0, brightness: largest)
}

/// How far the hue `a` is from the hue `b`, in degrees, the shorter way round the circle: positive
/// when `a` is ahead of `b`, from -180 to 180.
private func hueDifference(_ a: Double, _ b: Double) -> Double {
    var difference = (a - b).truncatingRemainder(dividingBy: 360)
    if difference > 180 {
        difference -= 360
    } else if difference < -180 {
        difference += 360
    }
    return difference
}

/// The default tuning with the tone not smoothed.
private func unsmoothedTone() -> Tuning {
    var tuning = Tuning.defaults
    tuning.hueSmoothing = 0
    return tuning
}

/// Expects the eye's colour and the glow's colour of `scene` to have the hue of `rest`'s turned by
/// `degrees`, and the same saturation and brightness as `rest`'s.
private func expectHuesTurned(
    _ scene: SceneState,
    from rest: SceneState,
    by degrees: Double,
    _ comment: Comment,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    for (name, colour, restColour) in [
        ("eye", scene.colour, rest.colour),
        ("glow", scene.glowColour, rest.glowColour),
    ] {
        let live = hsb(colour)
        let resting = hsb(restColour)
        #expect(
            abs(hueDifference(live.hue, resting.hue) - degrees) <= 1e-3,
            "\(name) hue, \(comment)",
            sourceLocation: sourceLocation
        )
        #expect(
            abs(live.saturation - resting.saturation) <= 1e-5,
            "\(name) saturation, \(comment)",
            sourceLocation: sourceLocation
        )
        #expect(
            abs(live.brightness - resting.brightness) <= 1e-5,
            "\(name) brightness, \(comment)",
            sourceLocation: sourceLocation
        )
    }
}

// MARK: - Silence

@Test func silenceKeepsTheTuningsColours() {
    let rest = Tuning.defaults.restScene
    var director = Director()
    #expect(director.tone == 0)
    #expect(director.scene.colour == rest.colour)
    #expect(director.scene.glowColour == rest.glowColour)

    hold(&director, features(), steps: 600)
    #expect(director.tone == 0)
    #expect(director.scene.colour == rest.colour)
    #expect(director.scene.glowColour == rest.glowColour)
}

// MARK: - The tone

@Test func theToneFollowsTheBalanceWithItsTimeConstant() {
    var director = Director()
    hold(&director, features(high: 1), steps: 1200, of: 1.0 / 600)
    #expect(abs(director.tone - (1 - exp(-1))) <= 1e-9)

    var unsmoothed = Director(tuning: unsmoothedTone())
    unsmoothed.update(features: features(bass: Float(0.2), high: Float(0.7)), by: frame)
    #expect(unsmoothed.tone == Double(Float(0.7)) - Double(Float(0.2)))
}

@Test func theHueFollowsTheBalance() {
    let tuning = unsmoothedTone()
    let rest = tuning.restScene

    for (bass, high, degrees) in [
        (Float(0), Float(0.25), 7.5),
        (0.25, 0, -7.5),
        (0, 1, 15),
        (1, 0, -15),
    ] {
        var director = Director(tuning: tuning)
        director.update(features: features(bass: bass, high: high), by: frame)
        expectHuesTurned(director.scene, from: rest, by: degrees, "bass \(bass), high \(high)")
    }

    var noRange = tuning
    noRange.hueRange = 0
    var director = Director(tuning: noRange)
    director.update(features: features(high: 1), by: frame)
    #expect(director.scene.colour == rest.colour)
    #expect(director.scene.glowColour == rest.glowColour)
}

// MARK: - The swell and the flash

@Test func theEyeFollowsTheSwell() {
    var tuning = Tuning.defaults
    tuning.loudnessSmoothing = 0
    let rest = tuning.restScene
    let restEye = hsb(rest.colour)

    var director = Director(tuning: tuning)
    director.update(features: features(level: 1), by: frame)
    let eye = hsb(director.scene.colour)
    #expect(abs(eye.saturation - restEye.saturation * 1.2) <= 1e-5)
    #expect(abs(eye.brightness - restEye.brightness * 1.25) <= 1e-5)
    #expect(abs(hueDifference(eye.hue, restEye.hue)) <= 1e-3)
    #expect(director.scene.glowColour == rest.glowColour)

    var full = tuning
    full.eyeBrightnessGain = 1
    full.eyeSaturationGain = 1
    var fullDirector = Director(tuning: full)
    fullDirector.update(features: features(level: 1), by: frame)
    let fullEye = hsb(fullDirector.scene.colour)
    #expect(abs(fullEye.saturation - 1) <= 1e-5)
    #expect(abs(fullEye.brightness - 1) <= 1e-5)
    for i in 0 ..< 3 {
        #expect((0 ... 1).contains(fullDirector.scene.colour[i]), "component \(i)")
    }
}

@Test func aFlashPalesTheGlow() {
    let rest = Tuning.defaults.restScene
    let restGlow = hsb(rest.glowColour)

    var director = Director()
    director.update(features: features(beat: 1), by: frame)
    let glow = hsb(director.scene.glowColour)
    #expect(abs(glow.saturation - restGlow.saturation * (1 - 0.6)) <= 1e-5)
    #expect(abs(hueDifference(glow.hue, restGlow.hue)) <= 1e-3)
    #expect(abs(glow.brightness - restGlow.brightness) <= 1e-5)
    #expect(director.scene.colour == rest.colour)

    var tuning = Tuning.defaults
    tuning.flashPale = 5
    var palest = Director(tuning: tuning)
    #expect(palest.tuning.flashPale == 0.9)
    palest.update(features: features(beat: 1), by: frame)
    let palestGlow = hsb(palest.scene.glowColour)
    #expect(abs(palestGlow.saturation - restGlow.saturation * 0.1) <= 1e-5)
    #expect(palestGlow.saturation > 0)
}

// MARK: - Bounds and smoothness

@Test func theColoursStayInBounds() {
    var generator = SplitMix64(state: 0xC010_0001)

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
            #expect(director.tone.isFinite)
            #expect((-1 ... 1).contains(director.tone))
            // One check for each colour, so that the frames do not make thousands of expectations.
            #expect((0 ..< 3).allSatisfy { scene.colour[$0].isFinite && (0 ... 1).contains(scene.colour[$0]) })
            #expect(
                (0 ..< 3).allSatisfy { scene.glowColour[$0].isFinite && (0 ... 1).contains(scene.glowColour[$0]) }
            )
        }
    }

    let rest = Tuning.defaults.restScene
    let restEyeHue = hsb(rest.colour).hue
    let restGlowHue = hsb(rest.glowColour).hue
    var director = Director()
    for _ in 0 ..< 2000 {
        let beat: Float = generator.next() % 10 == 0 ? Float(unit(&generator)) : 0
        let features = features(
            level: Float(unit(&generator)),
            bass: Float(unit(&generator)),
            high: Float(unit(&generator)),
            beat: beat,
            drama: Float(unit(&generator))
        )
        director.update(features: features, by: frame)
        let eyeTurn = abs(hueDifference(hsb(director.scene.colour).hue, restEyeHue))
        let glowTurn = abs(hueDifference(hsb(director.scene.glowColour).hue, restGlowHue))
        #expect(eyeTurn <= 15 + 1e-3, "the eye's hue turned by \(eyeTurn)")
        #expect(glowTurn <= 15 + 1e-3, "the glow's hue turned by \(glowTurn)")
    }
}

@Test func theColoursDoNotJump() {
    /// Runs a default Director for 2000 frames of random features, with beats on about one frame in
    /// ten if `beats`, and returns the largest change of any component of the colour `field` from
    /// one frame to the next.
    func largestChange(of field: KeyPath<SceneState, SIMD3<Float>>, beats: Bool, seed: UInt64) -> Double {
        var generator = SplitMix64(state: seed)
        var director = Director()
        var largest = 0.0
        for _ in 0 ..< 2000 {
            var beat: Float = 0
            if beats, generator.next() % 10 == 0 {
                beat = Float(unit(&generator))
            }
            let features = features(
                level: Float(unit(&generator)),
                bass: Float(unit(&generator)),
                high: Float(unit(&generator)),
                beat: beat,
                drama: Float(unit(&generator))
            )
            let before = director.scene[keyPath: field]
            director.update(features: features, by: frame)
            let after = director.scene[keyPath: field]
            for i in 0 ..< 3 {
                largest = max(largest, abs(Double(after[i]) - Double(before[i])))
            }
        }
        return largest
    }

    let eyeChange = largestChange(of: \.colour, beats: true, seed: 0xC010_0002)
    #expect(eyeChange <= 0.03, "the eye's colour moved by \(eyeChange)")
    let glowChange = largestChange(of: \.glowColour, beats: false, seed: 0xC010_0003)
    #expect(glowChange <= 0.03, "the glow's colour moved by \(glowChange)")
}

// MARK: - The frame rate and bad features

@Test func theFrameRateDoesNotChangeTheTone() {
    var at60 = Director()
    hold(&at60, features(bass: 0.3, high: 1), steps: 60, of: 1.0 / 60)
    var at120 = Director()
    hold(&at120, features(bass: 0.3, high: 1), steps: 120, of: 1.0 / 120)
    #expect(abs(at60.tone - at120.tone) <= 1e-9)
}

@Test func badHighsAndBassGiveNoTone() {
    var director = Director(tuning: unsmoothedTone())
    director.update(features: features(bass: .nan, high: .nan), by: frame)
    #expect(director.tone == 0)
}

// MARK: - The rest pose

@Test func theColoursAreBlendedTowardsTheRestPose() {
    /// The warming music, with a beat of 1 on every tenth frame, counting from frame 0.
    func music(frame index: Int) -> AudioFeatures {
        features(level: 0.9, bass: 0.8, high: 0.2, beat: index % 10 == 0 ? 1 : 0, drama: 0.5)
    }

    var warmed = Director()
    for index in 0 ..< 600 {
        warmed.update(features: music(frame: index), by: frame)
    }

    var live = warmed
    var resting = warmed
    resting.isResting = true
    for index in 600 ..< 630 {
        live.update(features: music(frame: index), by: frame)
        resting.update(features: music(frame: index), by: frame)
    }

    let rest = resting.tuning.restScene
    let wake = resting.wake
    let w = wake * wake * (3 - 2 * wake)
    for i in 0 ..< 3 {
        let eye = Double(rest.colour[i]) + (Double(live.scene.colour[i]) - Double(rest.colour[i])) * w
        #expect(abs(Double(resting.scene.colour[i]) - eye) <= 1e-6, "eye component \(i)")
        let glow = Double(rest.glowColour[i])
            + (Double(live.scene.glowColour[i]) - Double(rest.glowColour[i])) * w
        #expect(abs(Double(resting.scene.glowColour[i]) - glow) <= 1e-6, "glow component \(i)")
    }
    #expect(live.scene.colour != rest.colour)

    for index in 630 ..< 661 {
        resting.update(features: music(frame: index), by: frame)
    }
    #expect(resting.isAtRest)
    #expect(resting.scene == resting.tuning.restScene)
    #expect(resting.tone == 0)
}

@Test func theToneReadsTheBassAgainstItsOwnPeakAndThePulseDoesNot() {
    var tuning = Tuning.defaults
    tuning.hueSmoothing = 0
    var director = Director(tuning: tuning)
    // Music light on bass: none in the music, though the bass there is sits at its own peak.
    director.update(
        features: AudioFeatures(
            level: 0.5, bass: 0, ownBass: 0.75, mid: 0, high: 0.5, beat: 0, drama: 0, isSilent: false
        ),
        by: frame
    )
    #expect(director.tone == -0.25)
    #expect(director.scene.bulge == 0)
    #expect(director.breath == 0)
}
