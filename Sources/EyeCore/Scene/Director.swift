import Foundation

/// Turns the audio features into the scene to draw, using the tuning values (PLAN 4.9).
///
/// Every quantity it drives is an idle floor (none for the beams' launches) plus an audio-driven part,
/// so that silence gives the rest pose with a slow idle wobble. So far it is driven by the loudness,
/// the bass, the mids, the highs, the beats, the drama and the voice. The flow and the wobble's
/// strength follow the smoothed loudness, the swell, so that the eye does not jolt with every hit;
/// the glow and the rays' length follow the loudness directly, so that they pulse with the music.
///
/// Each beat pushes the bulge out, the punchy, local pulse at the centre, which then settles; the bass
/// drives the eye's size through the smoothed bass, the breath, a rounder swell of the whole eye, so
/// that a held bass note swells the eye and does not hold the bulge out. Each beat also launches a
/// ring, flashes the glow and fires a burst of sparks. All are scaled by its strength. There are four
/// ring slots, and when all are taken a new ring replaces the weakest only if it is stronger, so a
/// faint beat never cuts a visible ring off. In silence there is no bulge, breath or ring.
///
/// The highs drive the sparks' steady emission, their brightness and the depth of the rays'
/// shimmer, whose speed follows the flow. In silence there is a slow trickle of sparks and a faint
/// shimmer.
///
/// The highs also launch the colour bands: soft rings of another colour that start at the eye's
/// centre, travel outward through its solid shapes at the band speed and are removed once they have
/// left the spokes' tips by three widths. A band is launched when the highs, as read and not raised
/// to the high curve, reach the trigger level, at least the interval after the last launch. There are
/// four band slots, and while all are taken a launch is dropped and the interval is not begun again,
/// so the next band is launched as soon as a slot frees and the highs allow. A band's colour is the
/// eye's colour of the frame, with its brightness multiplied by the band's brightness and its hue
/// moved by the hue offset, to the side away from the eye's own hue shift at the band's launch, and
/// no further than the end of the eye's hue range on that side: a band shows a colour the eye itself
/// takes, from the other part of its range, and never leaves the violet family. The side is fixed for
/// the band's life, while its colour follows the eye's and the drama's. In silence no band is
/// launched, and those travelling leave the eye.
///
/// The mids drive the embers: their emission and their brightness, through the mids raised to the
/// mid curve. The embers are born on the points of `emberSources`, scaled by the eye's size, and
/// their colour is the eye's colour of the frame, a shade darker. Nothing else drives them: not the
/// loudness, the bass or the highs, nor the loudness's, the pulse's or the highs' switches. In silence
/// there is a slow trickle of embers.
///
/// The voice drives the beams. They run from the eye's hole along the channels of its maze, on the
/// routes of `mazeRoutes`, each with a bright head and a fading tail, leave by an opening and fade out
/// beyond it. A `BeamLauncher` turns the voice into launches: a vocal attack, a jump in the voice
/// above its trail, launches a burst of beams, more the higher the jump, spread over the burst
/// spread, and while the voice goes on a sustain launches small groups at a rate that follows the
/// voice. Each beam is launched at the beam speed raised by the speed gain times the voice of its
/// launch, and keeps that speed for its life, on a route chosen so that beams launched close together
/// take different channels. Without a voice no beam is launched, and those travelling go on to their
/// end. Their colour is the eye's colour of the frame, and their strength the beam brightness, which
/// nothing in the music changes. While `mazeRoutes` is empty no beam is launched.
///
/// The gains are the calm ceilings: what full loudness, full bass or a full-strength beat adds when
/// the music is not dramatic. Drama raises three ceilings, from calm at no drama to full at full
/// drama: one on the warp, which multiplies the wobble gain, the bulge gain and a ring's strength; one
/// on the expansion, which multiplies the breath gain and the ray length gain; and one on the band,
/// which multiplies the colour bands' hue offset, the bands' hue still held within the eye's hue
/// range. It raises nothing else.
///
/// The colours stay within the violet family. The hue of the eye and of the glow turns together, by
/// at most the hue range either side, with the smoothed balance of the highs against the bass, the
/// tone: towards blue for bass and towards magenta for highs. The eye's brightness and saturation
/// follow the swell, so that the eye itself does not flicker with each hit. A flash pales the glow's
/// colour, and with it the rays' and the sparks', towards lavender and never to white. In silence
/// both colours are the tuning's. The colour bands stay within the same hue range.
///
/// Each effect has a switch in the tuning. A switch that is off stops its effect animating, moving
/// or reacting to the audio, so that it holds the look it has in the rest pose; it takes effect at the
/// next update, with no ease. Off, the loudness gives no loudness and no swell, so the flow is the
/// idle flow; the pulse gives no breath, punch, flash, rings or bursts; the highs give no sparkle and
/// launch no colour bands, though the bands already travelling go on; the voice launches no beams and
/// the beams' launcher is reset, though the beams already travelling go on; and the drama ceilings
/// stay at 1. The glow keeps the rest pose's strengths, the rays its length with no shimmer, the
/// sparks none at all (none are emitted, those alive are removed and the emission rate is 0), the
/// embers likewise, the beams none (none are launched, those alive are removed and the launcher is
/// reset), the colour bands none (those travelling are removed and the interval counts as passed),
/// the warp no wobble, bulge or rings, and the colour both of the rest pose's colours, with the tone
/// held at 0, so that a colour band's side is the one for no hue shift. A value moves only when every
/// switch it needs is on, so with every switch off the scene is the rest pose, whatever the audio.
/// The tone reads the bass and the highs as they are, so only the colour's switch holds it. The
/// phases may go on turning while their effects are off, unseen. Resting and waking are the same
/// whatever the switches.
///
/// The wobble's and the shimmer's speeds are integrated through `Phase`, so a change of loudness
/// changes how fast they move without making them jump.
///
/// The swell falls more slowly than it rises, so that when the music stops the flow and the wobble
/// glide down over a few seconds, while the values that follow each hit, such as the glow, the rays'
/// length and the bulge, stop with the sound. The Director does not read the silent
/// flag: in silence every feature is already 0, and what is left is the idle floors.
///
/// The rest pose is reached through `isResting`. While it is true the scene eases to the tuning's
/// rest pose over `Tuning.restEaseOut` seconds; while it is false it eases back to the live values
/// over `Tuning.restEaseIn`. `wake` says how far the scene is from the rest pose, 0 at rest and 1
/// live, and `isAtRest` is true when it is 0. At rest the scene is exactly the tuning's rest pose,
/// with no wobble, shimmer, sparks, embers, colour bands or beams, and the swell, the breath, the
/// flash, the rings, the sparks, the embers, the colour bands and the beams are cleared, the beams'
/// launcher is reset and the interval counts as passed, so that a resume starts clean; the features are not read and nothing
/// moves. `wake` moves linearly with time, so the rest pose is reached at a definite frame, and the
/// blend between the live scene and the rest pose follows a smoothstep of it, so that neither end
/// jolts.
public struct Director: Sendable, Equatable {
    /// Each wobble layer's share of the wobble rate. They are of different sizes and one is
    /// reversed, so that the layers never move in step.
    public static let wobbleLayerRates = SIMD3<Double>(0.9, -1.3, 1.7)

    /// The tuning values the scene is made from. Whatever is set, the value kept is the clamped one,
    /// so every value the Director reads is in range. A new tuning takes effect at the next
    /// `update(features:by:)` with a positive step; setting it does not change `scene`, though the
    /// sparks', the embers', the beams' and the beams' launcher's settings change at once. The sparks
    /// keep `sparkReach` as their reach.
    public var tuning: Tuning {
        didSet {
            tuning = tuning.clamped()
            restScene = tuning.restScene
            particles.settings = Self.particleSettings(for: tuning, reach: sparkReach)
            embers.settings = tuning.emberSettings
            beams.settings = tuning.beamSettings
            beamLauncher.settings = tuning.beamLaunchSettings
        }
    }

    /// The points the embers are born on, in eye units, as `SpokePoints` gives them: empty at first,
    /// and while it is empty no ember is born. The app sets it once the stencil has been read.
    public var emberSources: [SIMD2<Float>] = []

    /// The routes through the eye's maze that the beams travel along, in eye units, as `MazePaths`
    /// finds them: empty at first, and while it is empty no beam is launched. The app sets it once the
    /// routes have been loaded. A beam whose route is no longer among them is removed at the next
    /// update. Setting it works out, once, how far each pair of the routes share their start, by which
    /// the beams' routes are chosen.
    public var mazeRoutes: [MazeRoute] = [] {
        didSet {
            beamRoutes = BeamRoutes(mazeRoutes)
        }
    }

    /// The distance from the centre, in scene units, at which sparks die; at first the default of
    /// `ParticleSettings`. The app sets it from the connected displays. It takes effect at once, for
    /// the sparks already alive too, and survives a change of `tuning`. A value that is not finite or
    /// not above 0 is ignored, and the old value kept.
    public var sparkReach: Float = ParticleSettings().reach {
        didSet {
            guard sparkReach.isFinite, sparkReach > 0 else {
                sparkReach = oldValue
                return
            }
            particles.settings.reach = sparkReach
        }
    }

    /// The scene to draw.
    public private(set) var scene: SceneState
    /// The flow speed, in scene units a second: how fast the wobble's layers and the rays' shimmer
    /// turn and the sparks move.
    public private(set) var flowSpeed: Double
    /// How many sparks are emitted a second.
    public private(set) var emissionRate: Double
    /// How many embers are emitted a second, while there are points to emit them from.
    public private(set) var emberEmissionRate: Double
    /// The smoothed loudness, from 0 to 1.
    public private(set) var swell: Double
    /// The smoothed bass, raised to the bass curve, from 0 to 1: how far the eye has breathed out.
    public private(set) var breath: Double
    /// The punch, from 0 to 1: the strongest recent beat, settling with the bulge decay. It drives the
    /// bulge.
    public private(set) var punch: Double
    /// The flash, from 0 to 1: the strongest recent beat, fading with the flash decay.
    public private(set) var flash: Double
    /// The tone: the smoothed balance of the highs against the bass, from -1, all bass, to 1, all
    /// highs. It is 0 in silence.
    public private(set) var tone: Double

    /// Whether the scene is to rest. While it is true the scene eases to the rest pose; while it is
    /// false it eases back to the live values. Setting it does not change `scene` until the next
    /// `update(features:by:)`.
    public var isResting = false
    /// How far the scene is from the rest pose, from 0 to 1: 0 is the rest pose and 1 the live
    /// values. It moves linearly with time, by the step over `Tuning.restEaseOut` a step while
    /// resting and by the step over `Tuning.restEaseIn` otherwise.
    public private(set) var wake: Double
    /// Whether the scene is at the rest pose: `wake` is 0.
    public var isAtRest: Bool { wake == 0 }
    /// How many beams are alive.
    public var beamCount: Int { beams.count }

    /// A shockwave ring launched by a beat.
    private struct Ring: Sendable, Equatable {
        /// The time since the ring was launched, in seconds.
        var age: Double
        /// The ring's push at its crest when it was launched, in scene units.
        var launchStrength: Double
    }

    /// A colour band launched by the highs.
    private struct Band: Sendable, Equatable {
        /// The time since the band was launched, in seconds.
        var age: Double
        /// The side the band's hue is turned to from the eye's: 1 or -1, fixed at its launch, away
        /// from the eye's own hue shift of that moment.
        var side: Double
    }

    /// The rest pose of `tuning`, kept so that it is not rebuilt every frame.
    private var restScene: SceneState
    /// The phases of the wobble's three layers, in the order of `wobbleLayerRates`.
    private var phase0 = Phase()
    private var phase1 = Phase()
    private var phase2 = Phase()
    /// The phase of the rays' shimmer.
    private var shimmerPhase = Phase()
    /// The four ring slots, in the order of the scene's: each empty or holding a ring.
    private var rings: [Ring?] = [nil, nil, nil, nil]
    /// The four colour band slots: each empty or holding a band. The scene lists the bands held, in
    /// the slots' order.
    private var bands: [Band?] = [nil, nil, nil, nil]
    /// The time since the last colour band was launched, in seconds: infinite when none has been
    /// launched since the bands were last cleared, so that the interval counts as passed.
    private var timeSinceBandLaunch = Double.infinity
    /// The sparks.
    private var particles: ParticleSystem
    /// The embers.
    private var embers: EmberSystem
    /// The beams.
    private var beams: BeamSystem
    /// What turns the voice into the beams' launches.
    private var beamLauncher: BeamLauncher
    /// `mazeRoutes`, with how far each pair of them share their start, for choosing the beams' routes.
    private var beamRoutes = BeamRoutes()

    /// A Director in silence: no swell, breath, punch, flash or tone, the idle flow and emission, the wobble's
    /// layers and the shimmer at 0, no rings and no sparks yet, and the scene the rest pose of
    /// `tuning` with the idle wobble and the idle shimmer. `seed` seeds the random values of the
    /// sparks, the first value of a generator seeded with it seeds the embers', the second the beams'
    /// and the third the beams' launcher's, so no two share a stream.
    ///
    /// With `atRest` true the Director starts at the rest pose instead: `wake` is 0 and the scene
    /// is exactly the tuning's rest pose. `isResting` is false either way, so a Director made at rest
    /// eases to the live values from its first update.
    public init(tuning: Tuning = .defaults, seed: UInt64 = 1, atRest: Bool = false) {
        let tuning = tuning.clamped()
        self.tuning = tuning
        restScene = tuning.restScene
        swell = 0
        breath = 0
        punch = 0
        flash = 0
        tone = 0
        wake = atRest ? 0 : 1
        flowSpeed = tuning.flowIdle
        emissionRate = tuning.emissionIdle
        emberEmissionRate = tuning.emberEmissionIdle
        // `sparkReach` starts at the default reach.
        particles = ParticleSystem(
            seed: seed,
            settings: Self.particleSettings(for: tuning, reach: ParticleSettings().reach)
        )
        var seeds = SeededGenerator(seed: seed)
        embers = EmberSystem(seed: seeds.next(), settings: tuning.emberSettings)
        beams = BeamSystem(seed: seeds.next(), settings: tuning.beamSettings)
        beamLauncher = BeamLauncher(seed: seeds.next(), settings: tuning.beamLaunchSettings)
        // Every property must be set before `makeScene` can be called; the rest pose stands in.
        scene = restScene
        if !atRest {
            scene = makeScene(
                loud: 0, sparkle: 0, mids: 0, warpCeiling: 1, expansionCeiling: 1, bandCeiling: 1
            )
        }
    }

    /// Moves the scene on by `step`, in seconds, with `features` the latest audio features. A step
    /// that is not finite, or not greater than 0, changes nothing, and a beat in it launches nothing.
    ///
    /// `wake` moves first. If the Director is resting and `wake` has reached 0, it is at rest: the
    /// state is cleared, the scene is the rest pose and the features are not read. Otherwise the live
    /// scene is made from the features and, while `wake` is below 1, blended towards the rest pose.
    public mutating func update(features: AudioFeatures, by step: Double) {
        guard step.isFinite, step > 0 else {
            return
        }

        if isResting {
            wake = max(wake - step / tuning.restEaseOut, 0)
        } else {
            wake = min(wake + step / tuning.restEaseIn, 1)
        }

        if isResting, wake == 0 {
            settleAtRest()
            return
        }

        let level = Self.unitValue(features.level)
        let bass = Self.unitValue(features.bass)
        let ownBass = Self.unitValue(features.ownBass)
        let high = Self.unitValue(features.high)
        let beat = Self.unitValue(features.beat)
        let drama = Self.unitValue(features.drama)

        // Drama: each ceiling runs from 1, calm, at no drama to its full value at full drama. With the
        // ceilings switched off all three stay at 1.
        let ceilingsOn = tuning[effect: .ceilings]
        let warpCeiling = ceilingsOn ? 1 + (tuning.dramaWarp - 1) * drama : 1
        let expansionCeiling = ceilingsOn ? 1 + (tuning.dramaExpansion - 1) * drama : 1
        let bandCeiling = ceilingsOn ? 1 + (tuning.dramaBand - 1) * drama : 1

        // Loudness. Switched off, there is neither loudness nor swell.
        let loudnessOn = tuning[effect: .loudness]
        let loud = loudnessOn ? pow(level, tuning.loudnessCurve) : 0

        if loudnessOn {
            // The swell rises with one time constant and falls with another, slower one.
            let tau = loud > swell ? tuning.loudnessSmoothing : tuning.loudnessSettle
            if tau > 0 {
                swell += (loud - swell) * (1 - exp(-step / tau))
            } else {
                swell = loud
            }
            swell = min(max(swell, 0), 1)
        } else {
            swell = 0
        }

        flowSpeed = tuning.flowIdle + tuning.flowGain * swell

        let rates = Director.wobbleLayerRates
        phase0.advance(rate: rates[0] * tuning.wobbleRate * flowSpeed, by: step)
        phase1.advance(rate: rates[1] * tuning.wobbleRate * flowSpeed, by: step)
        phase2.advance(rate: rates[2] * tuning.wobbleRate * flowSpeed, by: step)
        shimmerPhase.advance(rate: tuning.shimmerRate * flowSpeed, by: step)

        // Bass. Switched off, the pulse has no breath, punch, flash, rings or bursts.
        let pulseOn = tuning[effect: .pulse]
        let thump = pulseOn ? pow(bass, tuning.bassCurve) : 0

        if !pulseOn {
            breath = 0
        } else if tuning.breathSmoothing > 0 {
            breath += (thump - breath) * (1 - exp(-step / tuning.breathSmoothing))
        } else {
            breath = thump
        }
        breath = min(max(breath, 0), 1)

        // Rings: they belong to both the pulse and the warp, and either switched off clears them.
        if pulseOn, tuning[effect: .warp] {
            for index in rings.indices {
                guard var ring = rings[index] else { continue }
                ring.age += step
                rings[index] = ring.age >= tuning.ringLifetime ? nil : ring
            }
            if beat > 0, tuning.ringStrength * warpCeiling * beat > 0 {
                launchRing(strength: tuning.ringStrength * warpCeiling * beat)
            }
        } else {
            for index in rings.indices {
                rings[index] = nil
            }
        }

        // Punch and flash.
        if pulseOn {
            punch = min(max(punch * exp(-step / tuning.bulgeDecay), beat), 1)
            flash *= exp(-step / tuning.flashDecay)
            flash = max(flash, beat)
            flash = min(max(flash, 0), 1)
        } else {
            punch = 0
            flash = 0
        }

        // Highs. Switched off, there is no sparkle.
        let sparkle = tuning[effect: .highs] ? pow(high, tuning.highCurve) : 0

        // Tone: the balance of the highs against the bass, each against its own peak, so that music
        // light on bass is not held at one end. They are as read and not raised to their curves, so
        // that it does not depend on the pulse's or the highs' switch. Switched off with the colour,
        // it is held at 0.
        if tuning[effect: .colour] {
            let balance = high - ownBass
            if tuning.hueSmoothing > 0 {
                tone += (balance - tone) * (1 - exp(-step / tuning.hueSmoothing))
            } else {
                tone = balance
            }
            tone = min(max(tone, -1), 1)
        } else {
            tone = 0
        }

        // Sparks: a burst on each beat, and a steady stream from the highs. Switched off, none are
        // emitted and those alive are removed.
        if tuning[effect: .sparks] {
            if pulseOn, beat > 0 {
                particles.burst(Int((tuning.burstCount * beat).rounded()))
            }
            emissionRate = tuning.emissionIdle + tuning.emissionGain * sparkle
            particles.advance(by: Float(step), flowSpeed: Float(flowSpeed), emissionRate: Float(emissionRate))
        } else {
            emissionRate = 0
            particles.removeAll()
        }

        // Embers: a steady stream from the mids, born where the eye's spokes are drawn at the eye's
        // size of this frame. Switched off, none are emitted and those alive are removed.
        let mids = pow(Self.unitValue(features.mid), tuning.emberMidCurve)
        if tuning[effect: .embers] {
            emberEmissionRate = tuning.emberEmissionIdle + tuning.emberEmissionGain * mids
            let eyeScale = Float(tuning.eyeScale * (1 + tuning.breathGain * expansionCeiling * breath))
            embers.advance(
                by: Float(step), eyeScale: eyeScale, emissionRate: Float(emberEmissionRate), sources: emberSources
            )
        } else {
            emberEmissionRate = 0
            embers.removeAll()
        }

        // Colour bands: each travels outward at the band speed and is removed once it has left the
        // eye's tips by three widths. One is launched when the highs, as read, reach the trigger level
        // and the interval has passed since the last launch, into the first empty slot; with none
        // empty the launch is dropped and the interval is not begun again. Switched off, the bands are
        // removed and the interval counts as passed.
        if tuning[effect: .colourBand] {
            for index in bands.indices {
                guard var band = bands[index] else { continue }
                band.age += step
                bands[index] = radius(of: band) - 1 >= 3 * tuning.colourBandWidth ? nil : band
            }
            timeSinceBandLaunch += step
            if tuning[effect: .highs], high >= tuning.colourBandTrigger,
               timeSinceBandLaunch >= tuning.colourBandInterval,
               let empty = bands.firstIndex(where: { $0 == nil })
            {
                bands[empty] = Band(age: 0, side: eyeHueShift > 0 ? -1 : 1)
                timeSinceBandLaunch = 0
            }
        } else {
            clearBands()
        }

        // Beams: the launcher turns the voice into launches, each beam at the beam speed raised by the
        // voice of this step, and each runs on along its route at its own speed. With the voice off,
        // none are launched and the launcher is reset, while those travelling go on; with the beams
        // off, those alive are removed too.
        if tuning[effect: .beams] {
            if tuning[effect: .voice] {
                let voice = Self.unitValue(features.voice)
                let count = beamLauncher.update(voice: Float(voice), by: Float(step))
                let speed = tuning.beamSpeed * (1 + tuning.beamSpeedGain * voice)
                beams.launch(count, speed: Float(speed), routes: beamRoutes)
            } else {
                beamLauncher.reset()
            }
            beams.advance(by: Float(step), routes: mazeRoutes)
        } else {
            beams.removeAll()
            beamLauncher.reset()
        }

        let live = makeScene(
            loud: loud, sparkle: sparkle, mids: mids,
            warpCeiling: warpCeiling, expansionCeiling: expansionCeiling, bandCeiling: bandCeiling
        )
        scene = wake < 1 ? blendedTowardsRest(live) : live
    }

    /// Puts the Director at rest: no swell, breath, punch, flash or tone, no rings, sparks, embers, colour
    /// bands or beams, the beams' launcher reset, the interval since the last band counted as passed,
    /// the idle flow and
    /// emissions, and the scene exactly the rest pose. The phases are left where they are.
    private mutating func settleAtRest() {
        swell = 0
        breath = 0
        punch = 0
        flash = 0
        tone = 0
        for index in rings.indices {
            rings[index] = nil
        }
        particles.removeAll()
        embers.removeAll()
        clearBands()
        beams.removeAll()
        beamLauncher.reset()
        flowSpeed = tuning.flowIdle
        emissionRate = tuning.emissionIdle
        emberEmissionRate = tuning.emberEmissionIdle
        scene = restScene
    }

    /// `live` blended towards the rest pose by a smoothstep of `wake`: the eye's size and colour, the
    /// glow and its colour, the wobble's strength, the bulge, the rays' length and shimmer, the rings'
    /// strengths and the embers' and the beams' colours move from the rest pose's towards the live
    /// values, each colour component by component, and the sparks', the embers', each colour band's
    /// and the beams' strengths from nothing, so that the sparks, the embers, the bands and the beams
    /// are invisible by the time they are removed. Every other field is the live scene's.
    private func blendedTowardsRest(_ live: SceneState) -> SceneState {
        let w = Float(wake * wake * (3 - 2 * wake))
        let rest = restScene
        func blend(_ rest: Float, _ live: Float) -> Float {
            rest + (live - rest) * w
        }
        var scene = live
        scene.eyeScale = blend(rest.eyeScale, live.eyeScale)
        scene.colour = rest.colour + (live.colour - rest.colour) * w
        scene.glowColour = rest.glowColour + (live.glowColour - rest.glowColour) * w
        scene.haloStrength = blend(rest.haloStrength, live.haloStrength)
        scene.hazeStrength = blend(rest.hazeStrength, live.hazeStrength)
        scene.wobbleStrength = blend(rest.wobbleStrength, live.wobbleStrength)
        scene.bulge = blend(rest.bulge, live.bulge)
        scene.rayLength = blend(rest.rayLength, live.rayLength)
        scene.rayShimmer = blend(rest.rayShimmer, live.rayShimmer)
        scene.ringStrengths = rest.ringStrengths + (live.ringStrengths - rest.ringStrengths) * w
        scene.sparkStrength = live.sparkStrength * w
        scene.emberColour = rest.emberColour + (live.emberColour - rest.emberColour) * w
        scene.emberStrength = live.emberStrength * w
        for index in scene.colourBands.indices {
            scene.colourBands[index].strength = live.colourBands[index].strength * w
        }
        scene.beamColour = rest.beamColour + (live.beamColour - rest.beamColour) * w
        scene.beamStrength = live.beamStrength * w
        return scene
    }

    /// The sparks' settings of `tuning`, with `reach` as their reach.
    private static func particleSettings(for tuning: Tuning, reach: Float) -> ParticleSettings {
        var settings = tuning.particleSettings
        settings.reach = reach
        return settings
    }

    /// `value` widened to `Double` and held between 0 and 1; a value that is not finite counts as 0.
    private static func unitValue(_ value: Float) -> Double {
        let value = Double(value)
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }

    /// Launches a ring whose push at its crest is `strength`, in scene units: into the first empty
    /// slot or, if there is none, in place of the weakest ring (the first of equals), but only if the
    /// new ring is stronger than it; otherwise the new ring is dropped.
    private mutating func launchRing(strength: Double) {
        let ring = Ring(age: 0, launchStrength: strength)
        if let empty = rings.firstIndex(where: { $0 == nil }) {
            rings[empty] = ring
            return
        }
        var weakest = 0
        var weakestStrength = Double.infinity
        for index in rings.indices {
            guard let held = rings[index] else { continue }
            let current = currentStrength(of: held)
            if current < weakestStrength {
                weakest = index
                weakestStrength = current
            }
        }
        if strength > weakestStrength {
            rings[weakest] = ring
        }
    }

    /// The push at the crest of `ring` now, in scene units: its launch strength, faded with the
    /// square of the share of its life it has left.
    private func currentStrength(of ring: Ring) -> Double {
        let f = max(1 - ring.age / tuning.ringLifetime, 0)
        return ring.launchStrength * f * f
    }

    /// The radius of `ring` now, in scene units.
    private func radius(of ring: Ring) -> Double {
        tuning.ringStartRadius + tuning.ringSpeed * ring.age
    }

    /// The radius of `band` now, in eye radii.
    private func radius(of band: Band) -> Double {
        tuning.colourBandSpeed * band.age
    }

    /// Empties the colour band slots and counts the interval since the last launch as passed.
    private mutating func clearBands() {
        for index in bands.indices {
            bands[index] = nil
        }
        timeSinceBandLaunch = .infinity
    }

    /// The eye's hue shift of this moment, in degrees: the tone's, held to the hue range either side,
    /// with the colour on, and 0 with it off.
    private var eyeHueShift: Double {
        tuning[effect: .colour] ? tuning.hueRange * min(max(tuning.hueGain * tone, -1), 1) : 0
    }

    /// The rest pose with the wobble, the glow, the rays' length and shimmer, the bulge, the eye's
    /// size, the rings, the sparks, the embers, the colour bands, the beams and the colours set for the
    /// loudness `loud`, the highs `sparkle` and the mids `mids`, each raised to its
    /// curve and from 0 to 1, the drama's ceilings `warpCeiling`, `expansionCeiling` and
    /// `bandCeiling`, each 1 or more, and the current swell, phases, breath, punch, flash, tone, rings,
    /// sparks, embers, colour bands and beams.
    ///
    /// The fields of an effect whose switch is off are left as the rest pose has them: the glow's
    /// strengths for the glow; the rays' length, shimmer and shimmer phase for the rays; the sparks
    /// and their strength for the sparks; the embers, their strength and their colour for the embers;
    /// the colour bands, none, for the colour band; the beams, their strength and their colour for the
    /// beams; the wobble, the bulge and the rings for the warp; and the eye's and the glow's colours
    /// for the colour. With the colour off the embers', the colour bands' and the beams' colours are
    /// made from the eye's rest colour.
    private func makeScene(
        loud: Double,
        sparkle: Double,
        mids: Double,
        warpCeiling: Double,
        expansionCeiling: Double,
        bandCeiling: Double
    ) -> SceneState {
        var scene = restScene
        if tuning[effect: .warp] {
            scene.wobbleStrength = Float(tuning.wobbleIdle + tuning.wobbleGain * warpCeiling * swell)
            scene.wobblePhases = SIMD3(phase0.radians, phase1.radians, phase2.radians)
            scene.bulge = Float(tuning.bulgeGain * warpCeiling * punch)
            for index in rings.indices {
                if let ring = rings[index] {
                    scene.ringRadii[index] = Float(radius(of: ring))
                    scene.ringStrengths[index] = Float(currentStrength(of: ring))
                } else {
                    scene.ringRadii[index] = 0
                    scene.ringStrengths[index] = 0
                }
            }
        }
        if tuning[effect: .glow] {
            scene.haloStrength = Float(tuning.haloStrength * (1 + tuning.glowGain * loud + tuning.flashGain * flash))
            scene.hazeStrength = Float(tuning.hazeStrength * (1 + tuning.glowGain * loud + tuning.flashGain * flash))
        }
        if tuning[effect: .rays] {
            scene.rayLength = Float(tuning.rayLength + tuning.rayLengthGain * expansionCeiling * loud)
            scene.rayShimmer = Float(min(tuning.shimmerIdle + tuning.shimmerGain * sparkle, 1))
            scene.rayShimmerPhase = shimmerPhase.radians
        }
        scene.eyeScale = Float(tuning.eyeScale * (1 + tuning.breathGain * expansionCeiling * breath))
        if tuning[effect: .sparks] {
            scene.sparks = particles.sparks()
            scene.sparkStrength = Float(tuning.sparkStrength * (1 + tuning.sparkGain * sparkle))
        }

        // Colour: both hues turn with the tone; the eye brightens and saturates with the swell, and a
        // flash pales the glow. In silence both are the rest pose's, bit for bit.
        var eyeColour = SIMD3(tuning.eyeRed, tuning.eyeGreen, tuning.eyeBlue)
        if tuning[effect: .colour] {
            let hueShift = tuning.hueRange * min(max(tuning.hueGain * tone, -1), 1)
            let eye = SIMD3(tuning.eyeRed, tuning.eyeGreen, tuning.eyeBlue).shifted(
                hueBy: hueShift,
                saturationBy: 1 + tuning.eyeSaturationGain * swell,
                brightnessBy: 1 + tuning.eyeBrightnessGain * swell
            )
            let glow = SIMD3(tuning.glowRed, tuning.glowGreen, tuning.glowBlue).shifted(
                hueBy: hueShift,
                saturationBy: 1 - tuning.flashPale * flash,
                brightnessBy: 1
            )
            scene.colour = SIMD3(Float(eye.x), Float(eye.y), Float(eye.z))
            scene.glowColour = SIMD3(Float(glow.x), Float(glow.y), Float(glow.z))
            eyeColour = eye
        }

        // Embers: their brightness follows the mids, and their colour the eye's, a shade darker. In
        // silence both are the rest pose's, bit for bit.
        if tuning[effect: .embers] {
            scene.embers = embers.sparks()
            scene.emberStrength = Float(tuning.emberStrength * (1 + tuning.emberBrightnessGain * mids))
            let ember = eyeColour.shifted(hueBy: 0, saturationBy: 1, brightnessBy: tuning.emberShade)
            scene.emberColour = SIMD3(Float(ember.x), Float(ember.y), Float(ember.z))
        }

        // Colour bands: each is the eye's colour of this frame, brightened by the band's brightness and
        // its hue moved by the band's hue offset, raised by the drama's ceiling, to the side fixed at
        // its launch, and no further than the end of the eye's own hue range on that side. So a band
        // shows a colour the eye itself takes, from the other part of its range.
        if tuning[effect: .colourBand] {
            let offset = tuning.colourBandHue * bandCeiling
            let eyeShift = eyeHueShift
            scene.colourBands = bands.compactMap { band in
                guard let band else { return nil }
                let shift = min(max(eyeShift + band.side * offset, -tuning.hueRange), tuning.hueRange)
                let colour = eyeColour.shifted(
                    hueBy: shift - eyeShift, saturationBy: 1, brightnessBy: tuning.colourBandBrightness
                )
                return ColourBand(
                    radius: Float(radius(of: band)),
                    strength: Float(tuning.colourBandStrength),
                    colour: SIMD3(Float(colour.x), Float(colour.y), Float(colour.z))
                )
            }
        }

        // Beams: in the eye's colour of this frame, as it is, at the beam brightness, which nothing in
        // the music changes.
        if tuning[effect: .beams] {
            scene.beams = beams.segments(routes: mazeRoutes)
            scene.beamStrength = Float(tuning.beamBrightness)
            scene.beamColour = SIMD3(Float(eyeColour.x), Float(eyeColour.y), Float(eyeColour.z))
        }
        return scene
    }
}
