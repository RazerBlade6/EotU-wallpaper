import EyeCore
import Foundation
import Testing

private let frame = 1.0 / 60

/// Features with the highs at `high` and everything else as given, not silent.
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

/// Updates `director` with `features` for `count` frames.
private func hold(_ director: inout Director, _ features: AudioFeatures, frames count: Int) {
    for _ in 0 ..< count {
        director.update(features: features, by: frame)
    }
}

/// `tuning` with the switches of `effects` off.
private func tuning(_ tuning: Tuning = .defaults, off effects: [Effect]) -> Tuning {
    var tuning = tuning
    for effect in effects {
        tuning[effect: effect] = false
    }
    return tuning
}

/// How many frames it takes the time since a launch, counted up a frame at a time as the Director
/// counts it, to reach `interval`.
private func frames(toReach interval: Double) -> Int {
    var time = 0.0
    var count = 0
    repeat {
        time += frame
        count += 1
    } while time < interval
    return count
}

/// Whether `scene` holds a band launched in its frame: one at the eye's centre.
private func launched(_ scene: SceneState) -> Bool {
    scene.colourBands.contains { $0.radius == 0 }
}

/// A colour's hue, in degrees from 0 to 360, its saturation and its brightness, each from 0 to 1, as
/// a colour picker shows them.
private struct HSB {
    var hue: Double
    var saturation: Double
    var brightness: Double
}

/// The hue, saturation and brightness of `colour`, worked out in `Double`, as `DirectorColourTests`
/// works them out.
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

/// Expects `band`'s colour to be `eye` with its hue turned by `degrees`, its saturation kept and its
/// brightness multiplied by `brightness`, held to 1.
private func expectBand(
    _ band: ColourBand,
    turnedFrom eye: SIMD3<Float>,
    by degrees: Double,
    brightness: Double,
    _ comment: Comment,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    let live = hsb(band.colour)
    let base = hsb(eye)
    #expect(abs(hueDifference(live.hue, base.hue) - degrees) <= 1e-3, "hue, \(comment)", sourceLocation: sourceLocation)
    #expect(abs(live.saturation - base.saturation) <= 1e-5, "saturation, \(comment)", sourceLocation: sourceLocation)
    #expect(
        abs(live.brightness - min(base.brightness * brightness, 1)) <= 1e-5,
        "brightness, \(comment)",
        sourceLocation: sourceLocation
    )
}

// MARK: - The highs

@Test func noBandIsLaunchedBelowTheTriggerLevel() {
    var director = Director()
    hold(&director, features(level: 0.8, bass: 0.8, mid: 0.8, high: 0.49, beat: 0.5, drama: 1), frames: 900)
    #expect(director.scene.colourBands.isEmpty)
    #expect(director.scene.colourBandWidth == Float(Tuning.defaults.colourBandWidth))

    // At the trigger level a band is launched at once, at the eye's centre.
    director.update(features: features(high: 0.5), by: frame)
    #expect(director.scene.colourBands.count == 1)
    #expect(director.scene.colourBands.first?.radius == 0)
    #expect(director.scene.colourBands.first?.strength == Float(Tuning.defaults.colourBandStrength))
}

@Test func theTriggerReadsTheHighsAsTheyAreNotRaisedToTheirCurve() {
    var steep = Tuning.defaults
    steep.highCurve = 4
    steep.colourBandTrigger = 0.6
    var director = Director(tuning: steep)
    // 0.7 raised to the curve is 0.24, below the trigger; as read it is above.
    director.update(features: features(high: 0.7), by: frame)
    #expect(director.scene.colourBands.count == 1)
}

@Test func aBandTravelsOutwardAtTheBandSpeedAndLeavesTheEye() throws {
    let tuning = Tuning.defaults
    var director = Director()
    director.update(features: features(high: 1), by: frame)
    #expect(director.scene.colourBands.count == 1)

    var age = 0.0
    var removedAt: Int?
    for index in 1 ..< 600 {
        director.update(features: features(), by: frame)
        age += frame
        let radius = tuning.colourBandSpeed * age
        if radius - 1 >= 3 * tuning.colourBandWidth {
            removedAt = removedAt ?? index
        }
        if removedAt == nil {
            #expect(director.scene.colourBands.count == 1, "frame \(index)")
            #expect(director.scene.colourBands.first?.radius == Float(radius), "frame \(index)")
        } else {
            #expect(director.scene.colourBands.isEmpty, "frame \(index)")
        }
    }
    // It leaves three widths beyond the tips, 1.24 eye radii, at 0.35 a second: after 3.54 seconds.
    #expect(try #require(removedAt) == 213)
}

@Test func sustainedHighsLaunchABandEveryInterval() {
    // Bands live 3.54 seconds, so neither interval needs more than four slots.
    for interval in [Tuning.defaults.colourBandInterval, 1] {
        var tuning = Tuning.defaults
        tuning.colourBandInterval = interval
        var director = Director(tuning: tuning)
        var launches: [Int] = []
        for index in 0 ..< 900 {
            director.update(features: features(high: 0.8), by: frame)
            if launched(director.scene) {
                launches.append(index)
            }
            #expect(director.scene.colourBands.count <= 4, "frame \(index)")
        }
        let gap = frames(toReach: interval)
        #expect(launches.first == 0, "interval \(interval)")
        #expect(launches.count == (899 / gap) + 1, "interval \(interval): \(launches)")
        #expect(zip(launches, launches.dropFirst()).allSatisfy { $1 - $0 == gap }, "interval \(interval): \(launches)")
    }
}

@Test func aFifthBandIsDroppedAndLaunchedWhenASlotFrees() {
    // Bands launched every half second, each crossing the eye in 1.06 / 0.2 = 5.3 seconds: four fill
    // the slots by 1.5 seconds and the fifth must wait for the first to leave.
    var tuning = Tuning.defaults
    tuning.colourBandInterval = 0.5
    tuning.colourBandSpeed = 0.2
    tuning.colourBandWidth = 0.02
    var director = Director(tuning: tuning)

    var launches: [Int] = []
    var counts: [Int] = []
    for index in 0 ..< 420 {
        director.update(features: features(high: 1), by: frame)
        if launched(director.scene) {
            launches.append(index)
        }
        counts.append(director.scene.colourBands.count)
    }
    let gap = frames(toReach: 0.5)
    #expect(Array(launches.prefix(4)) == [0, gap, 2 * gap, 3 * gap])
    #expect(counts.allSatisfy { $0 <= 4 })
    // Full from the fourth launch on: the fifth is dropped at 2 seconds, and the next comes in the very
    // frame the first band leaves, the interval long passed, into its slot, first in the scene.
    #expect(counts[(3 * gap) ..< 420].allSatisfy { $0 == 4 })
    var age = 0.0
    var firstLeaves = 0
    for index in 1 ..< 420 {
        age += frame
        if tuning.colourBandSpeed * age - 1 >= 3 * tuning.colourBandWidth {
            firstLeaves = index
            break
        }
    }
    #expect(firstLeaves > 4 * gap)
    #expect(launches.count >= 5)
    #expect(launches.dropFirst(4).first == firstLeaves)

    var replay = Director(tuning: tuning)
    hold(&replay, features(high: 1), frames: firstLeaves + 1)
    #expect(replay.scene.colourBands.first?.radius == 0)
}

// MARK: - The switches

@Test func withTheHighsOffNoBandIsLaunchedButThoseTravellingGoOn() {
    var director = Director(tuning: tuning(off: [.highs]))
    hold(&director, features(level: 0.9, bass: 0.9, high: 1, drama: 1), frames: 600)
    #expect(director.scene.colourBands.isEmpty)

    var travelling = Director()
    travelling.update(features: features(high: 1), by: frame)
    travelling.tuning[effect: .highs] = false
    var radii: [Float] = []
    for index in 0 ..< 400 {
        travelling.update(features: features(high: 1), by: frame)
        #expect(travelling.scene.colourBands.count <= 1, "frame \(index)")
        #expect(!launched(travelling.scene), "frame \(index)")
        radii += travelling.scene.colourBands.map(\.radius)
    }
    #expect(radii.count == 212)
    #expect(zip(radii, radii.dropFirst()).allSatisfy { $1 > $0 })
    #expect(travelling.scene.colourBands.isEmpty)
}

@Test func withTheColourBandOffThereAreNone() {
    let rest = Tuning.defaults.restScene
    var director = Director(tuning: tuning(off: [.colourBand]))
    var halos: [Float] = []
    for index in 0 ..< 600 {
        director.update(features: features(level: 0.9, high: 1, drama: 1), by: frame)
        #expect(director.scene.colourBands.isEmpty, "frame \(index)")
        #expect(director.scene.colourBandWidth == rest.colourBandWidth, "frame \(index)")
        halos.append(director.scene.haloStrength)
    }
    #expect(halos.contains { $0 != rest.haloStrength })
}

@Test func switchingTheColourBandOffRemovesThoseTravellingAndBackOnLaunchesAtOnce() {
    var director = Director()
    hold(&director, features(high: 1), frames: 60)
    #expect(director.scene.colourBands.count == 1)
    director.tuning[effect: .colourBand] = false
    director.update(features: features(high: 1), by: frame)
    #expect(director.scene.colourBands.isEmpty)

    // Back on, the interval counts as passed, so a band is launched in the first frame.
    director.tuning[effect: .colourBand] = true
    director.update(features: features(high: 1), by: frame)
    #expect(director.scene.colourBands.count == 1)
    #expect(director.scene.colourBands.first?.radius == 0)
}

@Test func theVoiceSwitchHasNoBearingOnTheBands() {
    var on = Director()
    var off = Director(tuning: tuning(off: [.voice]))
    var generator = SeededGenerator(seed: 31)
    var sawBands = false
    for index in 0 ..< 1200 {
        let input = features(
            level: generator.nextUnit(), bass: generator.nextUnit(), mid: generator.nextUnit(),
            high: generator.nextUnit(), beat: index % 20 == 0 ? 1 : 0, drama: generator.nextUnit()
        )
        on.update(features: input, by: frame)
        off.update(features: input, by: frame)
        #expect(off.scene.colourBands == on.scene.colourBands, "frame \(index)")
        sawBands = sawBands || !on.scene.colourBands.isEmpty
    }
    #expect(sawBands)
}

@Test func withOnlyTheColourBandOnTheSceneIsTheRestPose() {
    // With the highs off too nothing launches a band, so the scene is the rest pose.
    var director = Director(tuning: tuning(off: Effect.allCases.filter { $0 != .colourBand }))
    for index in 0 ..< 300 {
        director.update(features: features(level: 1, bass: 1, mid: 1, high: 1, beat: 1, drama: 1), by: frame)
        #expect(director.scene == director.tuning.restScene, "frame \(index)")
    }
}

// MARK: - The colour

@Test func theBandsHueTurnsAwayFromTheEyes() throws {
    var tuning = Tuning.defaults
    tuning.hueSmoothing = 0
    let offset = tuning.colourBandHue
    let brightness = tuning.colourBandBrightness

    // Leaning to the highs, the eye's hue moves towards magenta, and the band's turns back from it.
    var highs = Director(tuning: tuning)
    highs.update(features: features(high: 0.6), by: frame)
    let towardsHighs = try #require(highs.scene.colourBands.first)
    expectBand(towardsHighs, turnedFrom: highs.scene.colour, by: -offset, brightness: brightness, "leaning to the highs")

    // Leaning to the bass, the other way.
    var bass = Director(tuning: tuning)
    bass.update(features: features(bass: 0.9, high: 0.6), by: frame)
    let towardsBass = try #require(bass.scene.colourBands.first)
    expectBand(towardsBass, turnedFrom: bass.scene.colour, by: offset, brightness: brightness, "leaning to the bass")

    // With no lean, and with the colour off, the band turns forward from the eye's rest colour.
    var colourOff = Director(tuning: Tuning.defaults.withColourOff())
    colourOff.update(features: features(high: 0.9), by: frame)
    let still = try #require(colourOff.scene.colourBands.first)
    #expect(colourOff.scene.colour == Tuning.defaults.restScene.colour)
    expectBand(still, turnedFrom: colourOff.scene.colour, by: offset, brightness: brightness, "colour off")
}

@Test func theBandsSideIsFixedAtItsLaunch() throws {
    var tuning = Tuning.defaults
    tuning.hueSmoothing = 0
    var director = Director(tuning: tuning)
    // Launched leaning to the highs, then the tone swings a little to the bass for the rest of its
    // life.
    director.update(features: features(high: 0.6), by: frame)
    #expect(director.scene.colourBands.count == 1)
    let restHue = hsb(tuning.restScene.colour).hue
    for index in 0 ..< 200 {
        director.update(features: features(bass: 0.1), by: frame)
        // The eye has swung a fifth of the hue range towards blue.
        let eyeShift = tuning.hueRange * tuning.hueGain * director.tone
        #expect(abs(eyeShift + 3) <= 1e-3, "frame \(index)")
        let eyeHue = hsb(director.scene.colour).hue
        #expect(abs(hueDifference(eyeHue, restHue) - eyeShift) <= 1e-3, "frame \(index)")
        // The band is still on the blue side of the eye's colour of each frame, at the blue end of
        // the hue range, which its offset would pass: its colour follows the eye's, its side stays.
        // Had the side turned with the tone, the band would be the whole offset towards magenta.
        let band = try #require(director.scene.colourBands.first, "frame \(index)")
        expectBand(
            band, turnedFrom: director.scene.colour, by: -tuning.hueRange - eyeShift,
            brightness: tuning.colourBandBrightness, "frame \(index)"
        )
    }
}

@Test func theBandsHueStaysWithinTheEyesHueRange() throws {
    var tuning = Tuning.defaults
    tuning.hueSmoothing = 0
    tuning.colourBandHue = 60
    let range = tuning.hueRange
    let brightness = tuning.colourBandBrightness

    // The eye at the magenta end of its range: the band is at the blue end, the whole range away,
    // however large the offset.
    var highs = Director(tuning: tuning)
    highs.update(features: features(high: 0.6), by: frame)
    let across = try #require(highs.scene.colourBands.first)
    expectBand(across, turnedFrom: highs.scene.colour, by: -2 * range, brightness: brightness, "from the magenta end")

    // With the colour off the eye is in the middle, and the band at the magenta end.
    var colourOff = Director(tuning: tuning.withColourOff())
    colourOff.update(features: features(high: 0.9), by: frame)
    let half = try #require(colourOff.scene.colourBands.first)
    expectBand(half, turnedFrom: colourOff.scene.colour, by: range, brightness: brightness, "colour off")

    // With no hue range the band has the eye's hue, and its brightness alone sets it apart.
    var flat = tuning
    flat.hueRange = 0
    var none = Director(tuning: flat)
    none.update(features: features(high: 0.6), by: frame)
    let same = try #require(none.scene.colourBands.first)
    expectBand(same, turnedFrom: none.scene.colour, by: 0, brightness: brightness, "no hue range")
}

@Test func theDramaRaisesTheBandsHueOffsetToItsCeiling() throws {
    var tuning = Tuning.defaults.withColourOff()
    tuning.hueRange = 30
    tuning.colourBandHue = 8
    tuning.dramaBand = 3
    let eye = tuning.restScene.colour
    let brightness = tuning.colourBandBrightness

    func band(drama: Float, _ tuning: Tuning) -> ColourBand? {
        var director = Director(tuning: tuning)
        director.update(features: features(high: 1, drama: drama), by: frame)
        return director.scene.colourBands.first
    }
    // Calm, the offset is the band's own; at full drama, the ceiling times it; between, in proportion.
    for (drama, degrees) in [(Float(0), 8.0), (1, 24), (0.5, 16)] {
        let launched = try #require(band(drama: drama, tuning), "drama \(drama)")
        expectBand(launched, turnedFrom: eye, by: degrees, brightness: brightness, "drama \(drama)")
    }
    // The band's hue is held at the end of the eye's hue range.
    var wide = tuning
    wide.colourBandHue = 20
    wide.dramaBand = 4
    let held = try #require(band(drama: 1, wide))
    expectBand(held, turnedFrom: eye, by: 30, brightness: brightness, "held at the range's end")
    // With the ceilings off, the drama raises nothing.
    let calm = try #require(band(drama: 1, tuning.withCeilingsOff()))
    expectBand(calm, turnedFrom: eye, by: 8, brightness: brightness, "ceilings off")

    // A band already travelling follows the drama.
    var director = Director(tuning: tuning)
    director.update(features: features(high: 1), by: frame)
    director.update(features: features(drama: 1), by: frame)
    let travelling = try #require(director.scene.colourBands.first)
    #expect(travelling.radius > 0)
    expectBand(travelling, turnedFrom: eye, by: 24, brightness: brightness, "travelling")
}

// MARK: - Rest

@Test func restingFadesTheBandsAndClearsThem() {
    let tuning = Tuning.defaults
    var director = Director()
    hold(&director, features(level: 0.8, high: 1), frames: 30)
    #expect(director.scene.colourBands.count == 1)

    director.isResting = true
    director.update(features: features(level: 0.8, high: 1), by: frame)
    // Part way, each band's strength is the live one faded by the smoothstep of the wake.
    let wake = director.wake
    let w = Float(wake * wake * (3 - 2 * wake))
    #expect(wake > 0 && wake < 1)
    #expect(director.scene.colourBands.count == 1)
    #expect(director.scene.colourBands.first?.strength == Float(tuning.colourBandStrength) * w)

    hold(&director, features(level: 0.8, high: 1), frames: 61)
    #expect(director.isAtRest)
    #expect(director.scene == tuning.restScene)
    #expect(director.scene.colourBands.isEmpty)

    // Waking without the highs, no band comes back: the slots were cleared.
    director.isResting = false
    hold(&director, features(), frames: 60)
    #expect(director.scene.colourBands.isEmpty)
    // And the interval counts as passed: the highs launch one at once.
    director.update(features: features(high: 1), by: frame)
    #expect(director.scene.colourBands.count == 1)
    #expect(director.scene.colourBands.first?.radius == 0)
}

private extension Tuning {
    /// This tuning with the colour's switch off.
    func withColourOff() -> Tuning {
        var tuning = self
        tuning[effect: .colour] = false
        return tuning
    }

    /// This tuning with the drama ceilings' switch off.
    func withCeilingsOff() -> Tuning {
        var tuning = self
        tuning[effect: .ceilings] = false
        return tuning
    }
}
