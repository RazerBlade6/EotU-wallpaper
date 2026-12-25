/// Every value of the look and the analysis that the user tunes, in one place, and the switches of
/// the effects.
///
/// Each value is a `Double`, whatever the type of the setting it becomes, and its initial value is
/// the baked default: `Tuning.defaults` is the look the app ships with. `Tuning.parameters` lists
/// every value with its label, unit, group, slider range and needs, in the order the tuning panel
/// shows them; adding a value means adding a property here and its entry there.
///
/// Each `Effect` also has a switch, a `Bool` read and written through `subscript(effect:)`; every
/// switch is on in the baked values. A switch that is off holds its effect at the look of the rest
/// pose: the rest pose itself does not depend on the switches.
///
/// The stored values are not checked: they may be out of range or not finite. Writes through the
/// subscript are clamped, and the derived values (`restScene`, `particleSettings` and `analysis`)
/// start from `clamped()`, so they are always valid, whatever is stored.
///
/// Lengths are in scene units unless a unit is given.
public struct Tuning: Sendable, Equatable {
    // MARK: Eye

    /// The eye's size at rest: the distance from its centre to its furthest tip, in scene units.
    public var eyeScale: Double = 0.9
    /// The red of the eye's colour, from 0 to 1, in Display P3 and gamma-encoded with the sRGB
    /// transfer function, the value a colour picker shows.
    public var eyeRed: Double = 0.4
    /// The green of the eye's colour, from 0 to 1, encoded as `eyeRed` is.
    public var eyeGreen: Double = 4.0 / 15.0
    /// The blue of the eye's colour, from 0 to 1, encoded as `eyeRed` is.
    public var eyeBlue: Double = 2.0 / 3.0

    // MARK: Glow

    /// The red of the glow's colour, from 0 to 1, encoded as `eyeRed` is.
    public var glowRed: Double = 0.605
    /// The green of the glow's colour, from 0 to 1, encoded as `eyeRed` is.
    public var glowGreen: Double = 0.574
    /// The blue of the glow's colour, from 0 to 1, encoded as `eyeRed` is.
    public var glowBlue: Double = 0.972
    /// The halo's brightness right at the eye's edge, as a multiple of the glow colour in linear
    /// light. 0 is no halo.
    public var haloStrength: Double = 0.035
    /// The distance, in scene units, over which the halo falls to 1/e moving away from the eye's edge.
    public var haloRadius: Double = 0.018
    /// The haze's strength, as a multiple of the glow colour in linear light. 0 is no haze.
    public var hazeStrength: Double = 0.17
    /// The distance, in scene units, over which the haze falls to 1/e moving away from the eye's edge.
    public var hazeRadius: Double = 0.10
    /// The distance, in scene units, over which the haze builds up moving away from the eye's edge,
    /// reaching 1 - 1/e of its strength. 0 is no onset.
    public var hazeOnset: Double = 0.03
    /// The distance, in scene units, over which the haze also falls to 1/e moving outward beyond the
    /// rim of the eye's core.
    public var hazeReach: Double = 0.15

    // MARK: Rays

    /// The rays' brightness at rest, as a multiple of the glow colour in linear light. 0 is no rays.
    public var rayStrength: Double = 0.15
    /// How far the rays carry light outward at rest, in scene units.
    public var rayLength: Double = 0.3
    /// The distance, in scene units, over which the rays build up moving away from the eye's edge,
    /// reaching 1 - 1/e of their brightness. 0 is no onset.
    public var rayOnset: Double = 0.03

    // MARK: Sparks

    /// The sparks' brightness, as a multiple of the glow colour in linear light, for a spark of
    /// brightness 1. 0 is no sparks.
    public var sparkStrength: Double = 1.5
    /// The radius of the ring the sparks are born on, in scene units.
    public var sparkBirthRadius: Double = 0.085
    /// How far a spark's direction may be from straight outward at its birth, in radians.
    public var sparkAngularJitter: Double = 0.2
    /// The lowest share of the flow speed a spark may be given at its birth.
    public var sparkSpeedLow: Double = 0.6
    /// The highest share of the flow speed a spark may be given at its birth.
    public var sparkSpeedHigh: Double = 1.4
    /// The smallest size a spark may be given at its birth, in scene units.
    public var sparkSizeSmall: Double = 0.0015
    /// The largest size a spark may be given at its birth, in scene units.
    public var sparkSizeLarge: Double = 0.0035
    /// The lowest base brightness a spark may be given at its birth, from 0 to 1.
    public var sparkBrightnessLow: Double = 0.35
    /// The highest base brightness a spark may be given at its birth, from 0 to 1.
    public var sparkBrightnessHigh: Double = 1
    /// The distance a spark travels, in scene units, over which it fades in.
    public var sparkFadeInDistance: Double = 0.05
    /// The share of the sparks' reach at which a spark starts to fade out.
    public var sparkFadeOutStart: Double = 0.75
    /// A spark's streak is as long as the spark travels in this time, in seconds.
    public var sparkStreakTime: Double = 0.03

    // MARK: Embers

    /// The share of the eye's brightness the embers' colour has: their colour is the eye's, a shade
    /// darker.
    public var emberShade: Double = 0.75
    /// The embers' light, as a multiple of their colour in linear light, for an ember of brightness 1.
    /// 0 is no embers.
    public var emberStrength: Double = 1
    /// How many embers are emitted a second in silence.
    public var emberEmissionIdle: Double = 6
    /// How many embers a second full mids add to the emission.
    public var emberEmissionGain: Double = 10
    /// The share of the embers' strength that full mids add to it.
    public var emberBrightnessGain: Double = 0.6
    /// The power the mids are raised to before they drive the embers. 1 is a straight line.
    public var emberMidCurve: Double = 2
    /// How fast an ember drifts along its heading, in scene units a second, before its own share.
    public var emberSpeed: Double = 0.03
    /// How fast every ember rises, in scene units a second, on top of its drift.
    public var emberRise: Double = 0.02
    /// The furthest an ember's heading turns from straight outward, in radians.
    public var emberWander: Double = 0.6
    /// How fast an ember's heading wanders, in radians a second, before its own shares.
    public var emberWanderRate: Double = 0.8
    /// How deep an ember's flicker is, from 0, none, to 1, down to nothing at the bottom of each blink.
    public var emberFlickerDepth: Double = 0.7
    /// How often an ember blinks, in hertz, before its own share.
    public var emberFlickerRate: Double = 0.8
    /// How long an ember lives, in seconds, before its own share.
    public var emberLifetime: Double = 6
    /// An ember's size, in scene units, before its own share: the distance from its centre at which
    /// its light has fallen to 1/e.
    public var emberSize: Double = 0.002

    // MARK: Colour band

    /// How far a colour band's hue is moved from the eye's, in degrees, before the drama's ceiling on
    /// it, away from the side the eye's own hue has moved to. The band's hue goes no further than the
    /// end of the eye's hue range, `hueRange`, on that side.
    public var colourBandHue: Double = 15
    /// What a colour band's brightness is, as a multiple of the eye's. The brightness is held to 1.
    public var colourBandBrightness: Double = 1.25
    /// How fully a colour band's colour replaces the eye's at its radius, from 0, not at all, to 1,
    /// wholly.
    public var colourBandStrength: Double = 1
    /// The colour bands' width, in eye radii: a band's share of the eye's colour falls to 1/e this far
    /// either side of its radius.
    public var colourBandWidth: Double = 0.08
    /// How fast a colour band travels outward, in eye radii a second.
    public var colourBandSpeed: Double = 0.35
    /// The highs, from 0 to 1, at or above which a colour band is launched.
    public var colourBandTrigger: Double = 0.5
    /// The shortest time between the launches of two colour bands, in seconds.
    public var colourBandInterval: Double = 3

    // MARK: Beams

    /// The beams' light, as a multiple of their colour in linear light, at a beam's head. 0 is no
    /// beams.
    public var beamBrightness: Double = 2.5
    /// A beam's width, in eye radii: the distance from its centre line at which its light has fallen
    /// to 1/e.
    public var beamWidth: Double = 0.006
    /// How far behind its head a beam's tail reaches, in eye radii.
    public var beamTail: Double = 0.10
    /// How fast a beam's head travels along its route, in eye radii a second, before the voice raises
    /// it.
    public var beamSpeed: Double = 0.15
    /// The share of the beam speed that full voice adds to it: a beam travels at the beam speed times
    /// 1 plus this times the voice at its launch.
    public var beamSpeedGain: Double = 1.5
    /// How many groups of beams the sustain launches a second at full voice: the rate is this times
    /// the voice.
    public var beamSustainRate: Double = 1.5
    /// The fewest beams in a group the sustain launches.
    public var beamSustainLeast: Double = 1
    /// The most beams in a group the sustain launches.
    public var beamSustainMost: Double = 3
    /// The jump in the voice above its trail, from 0 to 1, at or above which a vocal attack begins.
    public var beamAttackThreshold: Double = 0.2
    /// The jump in the voice at or above which an attack launches the most beams.
    public var beamAttackFull: Double = 0.6
    /// How many beams an attack at the threshold launches.
    public var beamAttackLeast: Double = 4
    /// How many beams an attack at or beyond the full jump launches.
    public var beamAttackMost: Double = 14
    /// The time constant, in seconds, with which the voice's trail rises towards the voice: a rise
    /// much slower than this is no attack.
    public var beamAttackMemory: Double = 0.5
    /// The time constant, in seconds, with which the voice's trail falls towards the voice: a dip in
    /// the voice much shorter than this is no new attack when the voice returns. 0 drops the trail to
    /// the voice at once.
    public var beamAttackRelease: Double = 1
    /// How long an attack's burst is spread over, in seconds. 0 is all at once.
    public var beamBurstSpread: Double = 0.2
    /// How far beyond its route's opening a beam flies on, fading as it goes, in eye radii. 0 is gone
    /// at the opening.
    public var beamExitReach: Double = 0.25

    // MARK: Warp

    /// The shockwave rings' width, in scene units: a ring's push falls to 1/e this far either side of
    /// its radius.
    public var ringWidth: Double = 0.07
    /// The distance from the eye's centre, in scene units, at which the bulge's extra magnification
    /// has fallen to 1/e.
    public var bulgeRadius: Double = 0.3

    // MARK: Loudness

    /// The power the loudness is raised to before it drives anything. 1 is a straight line; more
    /// spreads quiet and loud passages further apart.
    public var loudnessCurve: Double = 2
    /// The time constant, in seconds, with which the swell rises: with which the flow and the
    /// wobble's strength follow the loudness as it rises. 0 is none: they rise with it at once.
    public var loudnessSmoothing: Double = 0.4
    /// The time constant, in seconds, with which the swell falls: with which the flow and the
    /// wobble's strength follow the loudness as it falls. 0 is none: they fall with it at once.
    public var loudnessSettle: Double = 1
    /// The flow speed in silence, in scene units a second.
    public var flowIdle: Double = 0.1
    /// What full loudness adds to the flow speed, in scene units a second.
    public var flowGain: Double = 0.6
    /// How far the wobble's layers turn, in radians, for each scene unit of flow. Each layer then
    /// turns by its own share of it.
    public var wobbleRate: Double = 3
    /// The wobble's strength in silence, in scene units.
    public var wobbleIdle: Double = 0.004
    /// What full loudness adds to the wobble's strength, in scene units.
    public var wobbleGain: Double = 0.012
    /// The share of the rest glow that full loudness adds to the halo's and the haze's strengths.
    public var glowGain: Double = 0.8
    /// What full loudness adds to the rays' length, in scene units.
    public var rayLengthGain: Double = 0.3

    // MARK: Pulse

    /// The power the bass is raised to before it drives the breathing. 1 is a straight line.
    public var bassCurve: Double = 2
    /// The bulge at a full-strength beat: how much the bulge magnifies the eye's centre, beyond 1.
    public var bulgeGain: Double = 0.08
    /// The time constant, in seconds, with which the bulge settles after a beat.
    public var bulgeDecay: Double = 0.3
    /// The time constant, in seconds, with which the eye's breathing follows the bass. 0 is none: it
    /// follows the bass at once.
    public var breathSmoothing: Double = 0.25
    /// The share of the rest size that full bass adds to the eye's size.
    public var breathGain: Double = 0.025
    /// The push at the crest of a ring launched by a full-strength beat, in scene units. The renderer
    /// holds a ring's push to half the ring width.
    public var ringStrength: Double = 0.02
    /// The radius a ring is launched at, in scene units.
    public var ringStartRadius: Double = 0.07
    /// How fast a ring's radius grows, in scene units a second.
    public var ringSpeed: Double = 0.55
    /// How long a ring lasts, in seconds. Its push fades with the square of the share of its life it
    /// has left.
    public var ringLifetime: Double = 1.8
    /// The share of the rest glow that a full-strength beat adds to the halo's and the haze's
    /// strengths.
    public var flashGain: Double = 0.6
    /// The time constant, in seconds, with which a flash fades.
    public var flashDecay: Double = 0.15
    /// How many sparks a full-strength beat fires at once.
    public var burstCount: Double = 40

    // MARK: Highs

    /// The power the highs are raised to before they drive anything. 1 is a straight line.
    public var highCurve: Double = 2
    /// How many sparks are emitted a second in silence.
    public var emissionIdle: Double = 3
    /// How many sparks a second full highs add to the emission.
    public var emissionGain: Double = 60
    /// The share of the rest spark strength that full highs add to the sparks' strength.
    public var sparkGain: Double = 0.8
    /// How far the rays' shimmer turns, in radians, for each scene unit of flow.
    public var shimmerRate: Double = 4
    /// The depth of the rays' shimmer in silence, from 0 to 1.
    public var shimmerIdle: Double = 0.1
    /// What full highs add to the depth of the rays' shimmer. The depth is held to 1.
    public var shimmerGain: Double = 0.5

    // MARK: Voice

    /// The sound classifier's confidence that it hears singing, from 0 to 1, at or above which the
    /// closed voice gate opens.
    public var voiceOpenAt: Double = 0.25
    /// The confidence, from 0 to 1, at or above which the open voice gate counts as still hearing
    /// singing. It is taken as no more than `voiceOpenAt`.
    public var voiceStayAt: Double = 0.10
    /// How long the open voice gate stays open after the confidence was last at or above
    /// `voiceStayAt`, in seconds.
    public var voiceHold: Double = 2.5
    /// The window the sound classifier listens in, in seconds.
    public var voiceWindow: Double = 1.0

    // MARK: Drama ceilings

    /// What the wobble gain, the bulge gain and a ring's strength are multiplied by at full drama. 1 is
    /// no change.
    public var dramaWarp: Double = 2.5
    /// What the breath gain and the ray length gain are multiplied by at full drama. 1 is no change.
    public var dramaExpansion: Double = 2
    /// What a colour band's hue offset is multiplied by at full drama. 1 is no change. The band's hue
    /// is still held within the eye's hue range.
    public var dramaBand: Double = 2

    // MARK: Colour

    /// The furthest the hue of the eye and of the glow moves either side of its own, in degrees.
    public var hueRange: Double = 15
    /// How strongly the balance of the highs against the bass moves the hue: the hue reaches the end
    /// of its range when this times the smoothed balance reaches 1.
    public var hueGain: Double = 2
    /// The time constant, in seconds, with which the balance of the highs against the bass is
    /// smoothed. 0 is none.
    public var hueSmoothing: Double = 2
    /// The share of the eye's brightness that a full swell adds. The brightness is held to 1.
    public var eyeBrightnessGain: Double = 0.25
    /// The share of the eye's saturation that a full swell adds. The saturation is held to 1.
    public var eyeSaturationGain: Double = 0.2
    /// The share of the glow's saturation that a full flash removes. It stops short of 1, so a flash
    /// is pale and never white.
    public var flashPale: Double = 0.6

    // MARK: Idle and rest

    /// How long the scene takes to settle to the rest pose, in seconds.
    public var restEaseOut: Double = 1
    /// How long the scene takes to return from the rest pose to its live values, in seconds.
    public var restEaseIn: Double = 0.5

    // MARK: Bands

    /// The bottom of the bass band, in hertz.
    public var bassFrom: Double = 30
    /// The edge between the bass band and the mid band, in hertz.
    public var bassToMid: Double = 150
    /// The edge between the mid band and the high band, in hertz.
    public var midToHigh: Double = 2000
    /// The top of the high band, in hertz.
    public var highTo: Double = 12000

    /// The top of the pulse band, in hertz: only sound below it drives the pulse. It overlaps the bass
    /// band and has nothing to do with its edges.
    public var pulseTo: Double = 82

    // MARK: Normalisation

    /// The time, in seconds, over which a reference falls by half its power (6.0206 dB).
    public var referenceHalfLife: Double = 10
    /// The range, in dB, below a reference over which a feature reads from 0 to 1.
    public var normalizerWindow: Double = 30
    /// The furthest, in dB, a band's reference may sit under the loudness reference.
    public var weakBandLimit: Double = 15
    /// How far, in dB, the pulse band may sit under the loudness reference and still read as full bass.
    public var bassFullAt: Double = 2
    /// How far, in dB, under the loudness reference the pulse band reads as no bass.
    public var bassNoneAt: Double = 14
    /// The loudness, in dBFS, below which a hop is quiet.
    public var silenceThreshold: Double = -65
    /// The time, in seconds, of quiet hops in a row before the output is flagged silent.
    public var silenceHold: Double = 0.5
    /// The time constant, in seconds, with which the features rise. 0 is instant.
    public var featureAttack: Double = 0.015
    /// The time constant, in seconds, with which the features fall. 0 is instant.
    public var featureRelease: Double = 0.25

    // MARK: Beats

    /// The time, in seconds, whose average low end a beat must jump above.
    public var beatLookBack: Double = 0.4
    /// The jump, in dB, at or below which there is no beat.
    public var beatRiseFrom: Double = 1
    /// The jump, in dB, that counts in full.
    public var beatRiseFull: Double = 6
    /// The least strength, from 0 to 1, that is a beat.
    public var beatLeast: Double = 0.2
    /// The time, in seconds, after a beat in which there is no other.
    public var beatGap: Double = 0.3

    // MARK: Drama

    /// The rise of the bass at or below which nothing is a beat for the drama, as a share of the
    /// bass's own peak.
    public var beatMinimumFlux: Double = 0.04
    /// The rise of the bass that is a full beat for the drama, as a share of the bass's own peak.
    public var beatFullFlux: Double = 0.6
    /// How many times the median flux a peak must exceed to be a beat for the drama.
    public var beatThresholdRatio: Double = 1.5
    /// The time, in seconds, of flux the median is taken over.
    public var beatMedianWindow: Double = 0.5
    /// The time, in seconds, after a beat for the drama in which no other can be confirmed.
    public var beatRefractory: Double = 0.11
    /// The time constant, in seconds, with which the last such beat's trace fades from the threshold. 0
    /// is no trace.
    public var beatThresholdDecay: Double = 0.15
    /// The normalised loudness, from 0 to 1, at or below which there is no drama.
    public var dramaLevelStart: Double = 0.6
    /// The normalised loudness, from 0 to 1, at or above which the beats count in full.
    public var dramaLevelFull: Double = 0.9
    /// The time constant, in seconds, with which a beat's energy fades.
    public var dramaBeatMemory: Double = 2
    /// The time constant, in seconds, with which the drama rises. 0 is instant.
    public var dramaAttack: Double = 2
    /// The time constant, in seconds, with which the drama falls. 0 is instant.
    public var dramaRelease: Double = 4

    // MARK: Switches

    /// The effects whose switches are off. Empty in the baked values: every switch is on.
    private var effectsOff: Set<Effect> = []

    public init() {}

    /// The baked values: the look and the analysis the app ships with.
    public static let defaults = Tuning()

    // MARK: Reads, writes and clamping

    /// The value of `parameter`. A value written is held inside the parameter's range; a value that
    /// is not finite is ignored, and the stored value stays as it was.
    public subscript(parameter: TuningParameter) -> Double {
        get { self[keyPath: parameter.keyPath] }
        set {
            guard newValue.isFinite else { return }
            self[keyPath: parameter.keyPath] = Self.clamp(newValue, to: parameter.range)
        }
    }

    /// Whether the switch of `effect` is on.
    public subscript(effect effect: Effect) -> Bool {
        get { !effectsOff.contains(effect) }
        set {
            if newValue {
                effectsOff.remove(effect)
            } else {
                effectsOff.insert(effect)
            }
        }
    }

    /// Whether `parameter` changes the picture: whether every switch it needs is on.
    public func isLive(_ parameter: TuningParameter) -> Bool {
        parameter.needs.allSatisfy { self[effect: $0] }
    }

    /// A copy in which every value is held inside its parameter's range, and a value that is not
    /// finite is replaced by the parameter's default. A value already in range is kept as it is,
    /// bit for bit. The switches are kept as they are.
    public func clamped() -> Tuning {
        var copy = self
        for parameter in Self.parameters {
            let value = self[keyPath: parameter.keyPath]
            copy[keyPath: parameter.keyPath] = value.isFinite
                ? Self.clamp(value, to: parameter.range)
                : parameter.defaultValue
        }
        return copy
    }

    /// `value` held inside `range`. A value already inside is returned unchanged, so that a negative
    /// zero at a bound of 0 keeps its sign.
    private static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        if value < range.lowerBound { return range.lowerBound }
        if value > range.upperBound { return range.upperBound }
        return value
    }

    // MARK: Derived values

    /// The rest pose for this tuning: the eye at its rest size and colour, with the static soft glow
    /// and the rays at their minimum, and no wobble, rings, bulge, sparks, embers, colour bands or
    /// beams. The embers' strength is the one they are drawn at when there are some, and their colour
    /// the eye's with its brightness multiplied by the embers' shade; the colour bands' width is
    /// likewise the one they are drawn at, and so are the beams' strength, their brightness, and their
    /// colour, the eye's.
    public var restScene: SceneState {
        let tuning = clamped()
        let emberColour = SIMD3(tuning.eyeRed, tuning.eyeGreen, tuning.eyeBlue).shifted(
            hueBy: 0, saturationBy: 1, brightnessBy: tuning.emberShade
        )
        return SceneState(
            eyeScale: Float(tuning.eyeScale),
            colour: SIMD3(Float(tuning.eyeRed), Float(tuning.eyeGreen), Float(tuning.eyeBlue)),
            glowColour: SIMD3(Float(tuning.glowRed), Float(tuning.glowGreen), Float(tuning.glowBlue)),
            haloStrength: Float(tuning.haloStrength),
            haloRadius: Float(tuning.haloRadius),
            hazeStrength: Float(tuning.hazeStrength),
            hazeRadius: Float(tuning.hazeRadius),
            hazeOnset: Float(tuning.hazeOnset),
            hazeReach: Float(tuning.hazeReach),
            ringWidth: Float(tuning.ringWidth),
            bulgeRadius: Float(tuning.bulgeRadius),
            rayStrength: Float(tuning.rayStrength),
            rayLength: Float(tuning.rayLength),
            rayOnset: Float(tuning.rayOnset),
            sparkStrength: Float(tuning.sparkStrength),
            emberStrength: Float(tuning.emberStrength),
            emberColour: SIMD3(Float(emberColour.x), Float(emberColour.y), Float(emberColour.z)),
            colourBandWidth: Float(tuning.colourBandWidth),
            beamStrength: Float(tuning.beamBrightness),
            beamColour: SIMD3(Float(tuning.eyeRed), Float(tuning.eyeGreen), Float(tuning.eyeBlue))
        )
    }

    /// The sparks' settings for this tuning. Each range runs from the lower of its pair to the
    /// higher, so a crossed pair still gives a range. The reach keeps `ParticleSettings`' own
    /// default: it is taken from the displays, not tuned.
    public var particleSettings: ParticleSettings {
        let tuning = clamped()
        func range(_ a: Double, _ b: Double) -> ClosedRange<Float> {
            Float(min(a, b)) ... Float(max(a, b))
        }
        return ParticleSettings(
            birthRadius: Float(tuning.sparkBirthRadius),
            angularJitter: Float(tuning.sparkAngularJitter),
            speedRange: range(tuning.sparkSpeedLow, tuning.sparkSpeedHigh),
            sizeRange: range(tuning.sparkSizeSmall, tuning.sparkSizeLarge),
            brightnessRange: range(tuning.sparkBrightnessLow, tuning.sparkBrightnessHigh),
            fadeInDistance: Float(tuning.sparkFadeInDistance),
            fadeOutStart: Float(tuning.sparkFadeOutStart),
            streakTime: Float(tuning.sparkStreakTime)
        )
    }

    /// The embers' settings for this tuning.
    public var emberSettings: EmberSettings {
        let tuning = clamped()
        return EmberSettings(
            speed: Float(tuning.emberSpeed),
            rise: Float(tuning.emberRise),
            wander: Float(tuning.emberWander),
            wanderRate: Float(tuning.emberWanderRate),
            flickerDepth: Float(tuning.emberFlickerDepth),
            flickerRate: Float(tuning.emberFlickerRate),
            lifetime: Float(tuning.emberLifetime),
            size: Float(tuning.emberSize)
        )
    }

    /// The beams' settings for this tuning.
    public var beamSettings: BeamSettings {
        let tuning = clamped()
        return BeamSettings(
            tailLength: Float(tuning.beamTail),
            exitReach: Float(tuning.beamExitReach),
            width: Float(tuning.beamWidth)
        )
    }

    /// How the voice launches the beams, for this tuning.
    public var beamLaunchSettings: BeamLaunchSettings {
        let tuning = clamped()
        return BeamLaunchSettings(
            sustainRate: Float(tuning.beamSustainRate),
            sustainLeast: Float(tuning.beamSustainLeast),
            sustainMost: Float(tuning.beamSustainMost),
            attackThreshold: Float(tuning.beamAttackThreshold),
            attackFull: Float(tuning.beamAttackFull),
            attackLeast: Float(tuning.beamAttackLeast),
            attackMost: Float(tuning.beamAttackMost),
            attackMemory: Float(tuning.beamAttackMemory),
            attackRelease: Float(tuning.beamAttackRelease),
            burstSpread: Float(tuning.beamBurstSpread)
        )
    }

    /// The analysis's configuration for this tuning. The hop and window sizes keep their defaults:
    /// they are not tuned. The parameters' ranges keep the band edges in order and every value
    /// within what the analysis accepts; the drama's full level is kept at least 0.01 above its start.
    public var analysis: FeatureExtractor.Configuration {
        let tuning = clamped()
        let levelStart = Float(tuning.dramaLevelStart)
        let levelFull = max(Float(tuning.dramaLevelFull), levelStart + 0.01)
        return FeatureExtractor.Configuration(
            spectrum: SpectrumAnalyzer.Configuration(
                bass: tuning.bassFrom ..< tuning.bassToMid,
                mid: tuning.bassToMid ..< tuning.midToHigh,
                high: tuning.midToHigh ..< tuning.highTo,
                pulse: 20 ..< tuning.pulseTo
            ),
            normalizer: Normalizer.Configuration(
                referenceHalfLife: tuning.referenceHalfLife,
                window: Float(tuning.normalizerWindow),
                weakBandLimit: Float(tuning.weakBandLimit),
                bassFullAt: Float(tuning.bassFullAt),
                bassNoneAt: Float(tuning.bassNoneAt),
                silenceThreshold: Float(tuning.silenceThreshold),
                silenceHold: tuning.silenceHold,
                attack: tuning.featureAttack,
                release: tuning.featureRelease
            ),
            hits: HitDetector.Configuration(
                lookBack: tuning.beatLookBack,
                riseFrom: Float(tuning.beatRiseFrom),
                riseFull: Float(tuning.beatRiseFull),
                leastStrength: Float(tuning.beatLeast),
                gap: tuning.beatGap
            ),
            dramaOnset: OnsetDetector.Configuration(
                thresholdRatio: Float(tuning.beatThresholdRatio),
                medianWindow: tuning.beatMedianWindow,
                refractory: tuning.beatRefractory,
                minimumFlux: Float(tuning.beatMinimumFlux),
                fullFlux: Float(tuning.beatFullFlux),
                thresholdDecay: tuning.beatThresholdDecay
            ),
            drama: DramaMeter.Configuration(
                levelStart: levelStart,
                levelFull: levelFull,
                beatMemory: tuning.dramaBeatMemory,
                attack: tuning.dramaAttack,
                release: tuning.dramaRelease
            ),
            voiceGate: VoiceGate.Configuration(
                openAt: Float(tuning.voiceOpenAt),
                stayAt: Float(tuning.voiceStayAt),
                hold: tuning.voiceHold
            ),
            voiceWindow: tuning.voiceWindow
        )
    }
}
