/// The effects that can be switched off, each with a switch in `Tuning`, in the order the tuning
/// panel shows them.
///
/// A switch that is off does not remove its effect: it stops it animating, moving or reacting to the
/// audio, so that it holds the look it has in the rest pose. With every switch off the scene is the
/// rest pose.
///
/// The Voice switch drives the beams' launches: off, the voice reads 0, the sound classifier is not
/// run and no beam is launched. The Colour band switch is the colour bands' own; they are launched by
/// the highs, so the Highs switch must be on too for a band to be launched. The Beams switch is the
/// beams' own; they are launched by the voice, so the Voice switch must be on too for a beam to be
/// launched.
public enum Effect: String, CaseIterable, Sendable {
    case glow, rays, sparks, embers, colourBand, beams, warp, loudness, pulse, highs, voice, ceilings, colour

    /// The switch's key in the saved JSON, the raw value followed by `On`, such as `glowOn`. It must
    /// stay the same from one version to the next.
    public var key: String { rawValue + "On" }
}

/// The groups the tuning panel shows the parameters in, in the order it shows them.
public enum TuningGroup: String, Sendable, CaseIterable {
    case eye, glow, rays, sparks, embers, colourBand, beams, warp, loudness, pulse, highs, voice, ceilings, colour,
        rest, bands, normalisation, beats, drama

    /// The effect whose switch the tuning panel shows under the group's heading: the effect of the
    /// same name, or `nil` for a group that has none.
    public var effect: Effect? {
        switch self {
        case .glow: .glow
        case .rays: .rays
        case .sparks: .sparks
        case .embers: .embers
        case .colourBand: .colourBand
        case .beams: .beams
        case .warp: .warp
        case .loudness: .loudness
        case .pulse: .pulse
        case .highs: .highs
        case .voice: .voice
        case .ceilings: .ceilings
        case .colour: .colour
        case .eye, .rest, .bands, .normalisation, .beats, .drama: nil
        }
    }

    /// The group's heading in the tuning panel.
    public var title: String {
        switch self {
        case .eye: "Eye"
        case .glow: "Glow"
        case .rays: "Rays"
        case .sparks: "Sparks"
        case .embers: "Embers"
        case .colourBand: "Colour band"
        case .beams: "Beams"
        case .warp: "Warp"
        case .loudness: "Loudness"
        case .pulse: "Pulse"
        case .highs: "Highs"
        case .voice: "Voice"
        case .ceilings: "Drama ceilings"
        case .colour: "Colour"
        case .rest: "Idle and rest"
        case .bands: "Bands"
        case .normalisation: "Normalisation"
        case .beats: "Beats"
        case .drama: "Drama"
        }
    }
}

/// One value of `Tuning`, as the tuning panel shows it: a slider with a label, a unit and a range.
public struct TuningParameter: Sendable {
    /// The name of the `Tuning` property this parameter holds. It is the value's key in the saved
    /// JSON, so it must stay the same from one version to the next.
    public let key: String
    /// What the slider shows next to it.
    public let label: String
    /// The unit the value is in, as the slider shows it, or "" when there is none.
    public let unit: String
    /// The group the slider is shown in.
    public let group: TuningGroup
    /// The slider's range. Writes through `Tuning`'s subscript are held inside it.
    public let range: ClosedRange<Double>
    /// Where the value is stored in a `Tuning`.
    public let keyPath: WritableKeyPath<Tuning, Double> & Sendable
    /// The switches that must all be on for the value to change the picture: with any of them off it
    /// changes nothing, and the tuning panel greys it. Empty for a value that always counts, such as
    /// one that sets the look of the rest pose.
    public let needs: [Effect]

    /// The parameter's baked value: its value in `Tuning.defaults`.
    public var defaultValue: Double { Tuning.defaults[keyPath: keyPath] }

    init(
        _ key: String,
        _ label: String,
        unit: String = "",
        _ group: TuningGroup,
        _ range: ClosedRange<Double>,
        _ keyPath: WritableKeyPath<Tuning, Double> & Sendable,
        needs: [Effect] = []
    ) {
        self.key = key
        self.label = label
        self.unit = unit
        self.group = group
        self.range = range
        self.keyPath = keyPath
        self.needs = needs
    }
}

extension Tuning {
    /// Every tuned value, in the order the tuning panel shows them, each group's together.
    ///
    /// A value's needs are the switches of every effect it drives. The values of the Eye, Glow and
    /// Rays groups set the look of the rest pose, which every switch keeps, and those of the Idle and
    /// rest, Bands, Normalisation, Beats and Drama groups are not effects of their own, so none of
    /// them needs a switch.
    public static let parameters: [TuningParameter] = [
        // Eye
        TuningParameter("eyeScale", "Rest size", .eye, 0.3 ... 1.2, \.eyeScale),
        TuningParameter("eyeRed", "Red", .eye, 0 ... 1, \.eyeRed),
        TuningParameter("eyeGreen", "Green", .eye, 0 ... 1, \.eyeGreen),
        TuningParameter("eyeBlue", "Blue", .eye, 0 ... 1, \.eyeBlue),

        // Glow
        TuningParameter("glowRed", "Red", .glow, 0 ... 1, \.glowRed),
        TuningParameter("glowGreen", "Green", .glow, 0 ... 1, \.glowGreen),
        TuningParameter("glowBlue", "Blue", .glow, 0 ... 1, \.glowBlue),
        TuningParameter("haloStrength", "Halo strength", .glow, 0 ... 0.2, \.haloStrength),
        TuningParameter("haloRadius", "Halo radius", .glow, 0.002 ... 0.1, \.haloRadius),
        TuningParameter("hazeStrength", "Haze strength", .glow, 0 ... 0.6, \.hazeStrength),
        TuningParameter("hazeRadius", "Haze radius", .glow, 0.01 ... 0.5, \.hazeRadius),
        TuningParameter("hazeOnset", "Haze onset", .glow, 0 ... 0.15, \.hazeOnset),
        TuningParameter("hazeReach", "Haze reach", .glow, 0.01 ... 0.6, \.hazeReach),

        // Rays
        TuningParameter("rayStrength", "Strength at rest", .rays, 0 ... 1, \.rayStrength),
        TuningParameter("rayLength", "Length at rest", .rays, 0.05 ... 1, \.rayLength),
        TuningParameter("rayOnset", "Onset", .rays, 0 ... 0.15, \.rayOnset),

        // Sparks
        TuningParameter("sparkStrength", "Strength", .sparks, 0 ... 5, \.sparkStrength, needs: [.sparks]),
        TuningParameter("sparkBirthRadius", "Birth radius", .sparks, 0.02 ... 0.3, \.sparkBirthRadius, needs: [.sparks]),
        TuningParameter("sparkAngularJitter", "Angular jitter", unit: "rad", .sparks, 0 ... 1, \.sparkAngularJitter, needs: [.sparks]),
        TuningParameter("sparkSpeedLow", "Lowest speed", .sparks, 0.1 ... 2, \.sparkSpeedLow, needs: [.sparks]),
        TuningParameter("sparkSpeedHigh", "Highest speed", .sparks, 0.1 ... 3, \.sparkSpeedHigh, needs: [.sparks]),
        TuningParameter("sparkSizeSmall", "Smallest size", .sparks, 0.0005 ... 0.01, \.sparkSizeSmall, needs: [.sparks]),
        TuningParameter("sparkSizeLarge", "Largest size", .sparks, 0.0005 ... 0.01, \.sparkSizeLarge, needs: [.sparks]),
        TuningParameter("sparkBrightnessLow", "Lowest brightness", .sparks, 0 ... 1, \.sparkBrightnessLow, needs: [.sparks]),
        TuningParameter("sparkBrightnessHigh", "Highest brightness", .sparks, 0 ... 1, \.sparkBrightnessHigh, needs: [.sparks]),
        TuningParameter("sparkFadeInDistance", "Fade-in distance", .sparks, 0 ... 0.3, \.sparkFadeInDistance, needs: [.sparks]),
        TuningParameter("sparkFadeOutStart", "Fade-out start", .sparks, 0.2 ... 1, \.sparkFadeOutStart, needs: [.sparks]),
        TuningParameter("sparkStreakTime", "Streak time", unit: "s", .sparks, 0 ... 0.15, \.sparkStreakTime, needs: [.sparks]),

        // Embers
        TuningParameter("emberShade", "Shade", .embers, 0 ... 1, \.emberShade, needs: [.embers]),
        TuningParameter("emberStrength", "Strength", .embers, 0 ... 5, \.emberStrength, needs: [.embers]),
        TuningParameter("emberEmissionIdle", "Emission at idle", .embers, 0 ... 40, \.emberEmissionIdle, needs: [.embers]),
        TuningParameter("emberEmissionGain", "Emission gain", .embers, 0 ... 60, \.emberEmissionGain, needs: [.embers]),
        TuningParameter("emberBrightnessGain", "Brightness gain", .embers, 0 ... 3, \.emberBrightnessGain, needs: [.embers]),
        TuningParameter("emberMidCurve", "Mid curve", .embers, 0.5 ... 4, \.emberMidCurve, needs: [.embers]),
        TuningParameter("emberSpeed", "Speed", .embers, 0.005 ... 0.2, \.emberSpeed, needs: [.embers]),
        TuningParameter("emberRise", "Rise", .embers, 0 ... 0.2, \.emberRise, needs: [.embers]),
        TuningParameter("emberWander", "Wander", unit: "rad", .embers, 0 ... 1.2, \.emberWander, needs: [.embers]),
        TuningParameter("emberWanderRate", "Wander rate", .embers, 0.1 ... 3, \.emberWanderRate, needs: [.embers]),
        TuningParameter("emberFlickerDepth", "Flicker depth", .embers, 0 ... 1, \.emberFlickerDepth, needs: [.embers]),
        TuningParameter("emberFlickerRate", "Flicker rate", unit: "Hz", .embers, 0.05 ... 4, \.emberFlickerRate, needs: [.embers]),
        TuningParameter("emberLifetime", "Lifetime", unit: "s", .embers, 1 ... 15, \.emberLifetime, needs: [.embers]),
        TuningParameter("emberSize", "Size", .embers, 0.0005 ... 0.01, \.emberSize, needs: [.embers]),

        // Colour band
        TuningParameter("colourBandHue", "Hue offset", unit: "°", .colourBand, 0 ... 60, \.colourBandHue, needs: [.colourBand]),
        TuningParameter("colourBandBrightness", "Brightness", .colourBand, 0.5 ... 2, \.colourBandBrightness, needs: [.colourBand]),
        TuningParameter("colourBandStrength", "Strength", .colourBand, 0 ... 1, \.colourBandStrength, needs: [.colourBand]),
        TuningParameter("colourBandWidth", "Width", .colourBand, 0.02 ... 0.5, \.colourBandWidth, needs: [.colourBand]),
        TuningParameter("colourBandSpeed", "Speed", .colourBand, 0.05 ... 2, \.colourBandSpeed, needs: [.colourBand]),
        TuningParameter("colourBandTrigger", "Trigger level", .colourBand, 0.05 ... 0.95, \.colourBandTrigger, needs: [.colourBand, .highs]),
        TuningParameter("colourBandInterval", "Interval", unit: "s", .colourBand, 0.5 ... 20, \.colourBandInterval, needs: [.colourBand, .highs]),

        // Beams
        TuningParameter("beamBrightness", "Brightness", .beams, 0 ... 8, \.beamBrightness, needs: [.beams]),
        TuningParameter("beamWidth", "Width", .beams, 0.002 ... 0.03, \.beamWidth, needs: [.beams]),
        TuningParameter("beamTail", "Tail length", .beams, 0.02 ... 0.5, \.beamTail, needs: [.beams]),
        TuningParameter("beamSpeed", "Speed", .beams, 0.02 ... 1, \.beamSpeed, needs: [.beams]),
        TuningParameter("beamSpeedGain", "Speed gain", .beams, 0 ... 4, \.beamSpeedGain, needs: [.beams, .voice]),
        TuningParameter("beamSustainRate", "Sustain rate", .beams, 0 ... 6, \.beamSustainRate, needs: [.beams, .voice]),
        TuningParameter("beamSustainLeast", "Sustain beams, least", .beams, 1 ... 5, \.beamSustainLeast, needs: [.beams, .voice]),
        TuningParameter("beamSustainMost", "Sustain beams, most", .beams, 1 ... 8, \.beamSustainMost, needs: [.beams, .voice]),
        TuningParameter("beamAttackThreshold", "Attack threshold", .beams, 0.02 ... 0.9, \.beamAttackThreshold, needs: [.beams, .voice]),
        TuningParameter("beamAttackFull", "Attack full jump", .beams, 0.1 ... 1, \.beamAttackFull, needs: [.beams, .voice]),
        TuningParameter("beamAttackLeast", "Attack beams, least", .beams, 0 ... 20, \.beamAttackLeast, needs: [.beams, .voice]),
        TuningParameter("beamAttackMost", "Attack beams, most", .beams, 0 ... 32, \.beamAttackMost, needs: [.beams, .voice]),
        TuningParameter("beamAttackMemory", "Attack memory", unit: "s", .beams, 0.1 ... 3, \.beamAttackMemory, needs: [.beams, .voice]),
        TuningParameter("beamAttackRelease", "Attack release", unit: "s", .beams, 0 ... 5, \.beamAttackRelease, needs: [.beams, .voice]),
        TuningParameter("beamBurstSpread", "Burst spread", unit: "s", .beams, 0 ... 1, \.beamBurstSpread, needs: [.beams, .voice]),
        TuningParameter("beamExitReach", "Exit reach", .beams, 0 ... 0.7, \.beamExitReach, needs: [.beams]),

        // Warp
        TuningParameter("ringWidth", "Ring width", .warp, 0.02 ... 0.25, \.ringWidth, needs: [.warp, .pulse]),
        TuningParameter("bulgeRadius", "Bulge radius", .warp, 0.05 ... 0.8, \.bulgeRadius, needs: [.warp, .pulse]),

        // Loudness
        TuningParameter("loudnessCurve", "Curve", .loudness, 0.5 ... 4, \.loudnessCurve, needs: [.loudness]),
        TuningParameter("loudnessSmoothing", "Swell rise", unit: "s", .loudness, 0 ... 3, \.loudnessSmoothing, needs: [.loudness]),
        TuningParameter("loudnessSettle", "Swell fall", unit: "s", .loudness, 0 ... 5, \.loudnessSettle, needs: [.loudness]),
        TuningParameter("flowIdle", "Flow at idle", .loudness, 0 ... 0.5, \.flowIdle),
        TuningParameter("flowGain", "Flow gain", .loudness, 0 ... 2, \.flowGain, needs: [.loudness]),
        TuningParameter("wobbleRate", "Wobble rate", .loudness, 0 ... 12, \.wobbleRate, needs: [.warp]),
        TuningParameter("wobbleIdle", "Wobble at idle", .loudness, 0 ... 0.03, \.wobbleIdle, needs: [.warp]),
        TuningParameter("wobbleGain", "Wobble gain", .loudness, 0 ... 0.06, \.wobbleGain, needs: [.loudness, .warp]),
        TuningParameter("glowGain", "Glow gain", .loudness, 0 ... 3, \.glowGain, needs: [.loudness, .glow]),
        TuningParameter("rayLengthGain", "Ray length gain", .loudness, 0 ... 1, \.rayLengthGain, needs: [.loudness, .rays]),

        // Pulse
        TuningParameter("bassCurve", "Bass curve", .pulse, 0.5 ... 4, \.bassCurve, needs: [.pulse]),
        TuningParameter("bulgeGain", "Bulge gain", .pulse, 0 ... 0.5, \.bulgeGain, needs: [.pulse, .warp]),
        TuningParameter("bulgeDecay", "Bulge settle", unit: "s", .pulse, 0.05 ... 2, \.bulgeDecay, needs: [.pulse, .warp]),
        TuningParameter("breathSmoothing", "Breath smoothing", unit: "s", .pulse, 0 ... 2, \.breathSmoothing, needs: [.pulse]),
        TuningParameter("breathGain", "Breath gain", .pulse, 0 ... 0.15, \.breathGain, needs: [.pulse]),
        TuningParameter("ringStrength", "Ring strength", .pulse, 0 ... 0.1, \.ringStrength, needs: [.pulse, .warp]),
        TuningParameter("ringStartRadius", "Ring start radius", .pulse, 0 ... 0.3, \.ringStartRadius, needs: [.pulse, .warp]),
        TuningParameter("ringSpeed", "Ring speed", .pulse, 0.1 ... 2, \.ringSpeed, needs: [.pulse, .warp]),
        TuningParameter("ringLifetime", "Ring lifetime", unit: "s", .pulse, 0.3 ... 5, \.ringLifetime, needs: [.pulse, .warp]),
        TuningParameter("flashGain", "Flash gain", .pulse, 0 ... 3, \.flashGain, needs: [.pulse, .glow]),
        TuningParameter("flashDecay", "Flash decay", unit: "s", .pulse, 0.03 ... 1, \.flashDecay, needs: [.pulse]),
        TuningParameter("burstCount", "Burst count", .pulse, 0 ... 300, \.burstCount, needs: [.pulse, .sparks]),

        // Highs
        TuningParameter("highCurve", "High curve", .highs, 0.5 ... 4, \.highCurve, needs: [.highs]),
        TuningParameter("emissionIdle", "Emission at idle", .highs, 0 ... 40, \.emissionIdle, needs: [.sparks]),
        TuningParameter("emissionGain", "Emission gain", .highs, 0 ... 400, \.emissionGain, needs: [.highs, .sparks]),
        TuningParameter("sparkGain", "Spark gain", .highs, 0 ... 3, \.sparkGain, needs: [.highs, .sparks]),
        TuningParameter("shimmerRate", "Shimmer rate", .highs, 0 ... 20, \.shimmerRate, needs: [.rays]),
        TuningParameter("shimmerIdle", "Shimmer at idle", .highs, 0 ... 1, \.shimmerIdle, needs: [.rays]),
        TuningParameter("shimmerGain", "Shimmer gain", .highs, 0 ... 1, \.shimmerGain, needs: [.highs, .rays]),

        // Voice
        TuningParameter("voiceOpenAt", "Gate opens at", .voice, 0.05 ... 0.9, \.voiceOpenAt, needs: [.voice]),
        TuningParameter("voiceStayAt", "Gate stays open above", .voice, 0.02 ... 0.5, \.voiceStayAt, needs: [.voice]),
        TuningParameter("voiceHold", "Gate hold", unit: "s", .voice, 0 ... 5, \.voiceHold, needs: [.voice]),
        TuningParameter("voiceWindow", "Classifier window", unit: "s", .voice, 0.5 ... 1.0, \.voiceWindow, needs: [.voice]),

        // Drama ceilings
        TuningParameter("dramaWarp", "Warp at full drama", .ceilings, 1 ... 4, \.dramaWarp, needs: [.ceilings, .warp]),
        TuningParameter("dramaExpansion", "Expansion at full drama", .ceilings, 1 ... 4, \.dramaExpansion, needs: [.ceilings]),
        TuningParameter("dramaBand", "Band hue at full drama", .ceilings, 1 ... 4, \.dramaBand, needs: [.ceilings, .colourBand]),

        // Colour
        TuningParameter("hueRange", "Hue range", unit: "°", .colour, 0 ... 30, \.hueRange, needs: [.colour]),
        TuningParameter("hueGain", "Hue gain", .colour, 0 ... 6, \.hueGain, needs: [.colour]),
        TuningParameter("hueSmoothing", "Hue smoothing", unit: "s", .colour, 0 ... 10, \.hueSmoothing, needs: [.colour]),
        TuningParameter("eyeBrightnessGain", "Eye brightness gain", .colour, 0 ... 1, \.eyeBrightnessGain, needs: [.colour, .loudness]),
        TuningParameter("eyeSaturationGain", "Eye saturation gain", .colour, 0 ... 1, \.eyeSaturationGain, needs: [.colour, .loudness]),
        TuningParameter("flashPale", "Flash paleness", .colour, 0 ... 0.9, \.flashPale, needs: [.colour, .pulse]),

        // Idle and rest
        TuningParameter("restEaseOut", "Ease to rest", unit: "s", .rest, 0.1 ... 5, \.restEaseOut),
        TuningParameter("restEaseIn", "Ease from rest", unit: "s", .rest, 0.1 ... 5, \.restEaseIn),

        // Bands. The first four ranges do not overlap, so the edges are always in order.
        TuningParameter("bassFrom", "Bass from", unit: "Hz", .bands, 20 ... 60, \.bassFrom),
        TuningParameter("bassToMid", "Bass to mid", unit: "Hz", .bands, 80 ... 300, \.bassToMid),
        TuningParameter("midToHigh", "Mid to high", unit: "Hz", .bands, 1000 ... 4000, \.midToHigh),
        TuningParameter("highTo", "High to", unit: "Hz", .bands, 6000 ... 20000, \.highTo),
        TuningParameter("pulseTo", "Pulse to", unit: "Hz", .bands, 50 ... 160, \.pulseTo),

        // Normalisation
        TuningParameter("referenceHalfLife", "Reference half-life", unit: "s", .normalisation, 2 ... 60, \.referenceHalfLife),
        TuningParameter("normalizerWindow", "Window", unit: "dB", .normalisation, 10 ... 60, \.normalizerWindow),
        TuningParameter("weakBandLimit", "Weak band limit", unit: "dB", .normalisation, 0 ... 40, \.weakBandLimit),
        // These two ranges do not overlap, so full bass is always above none.
        TuningParameter("bassFullAt", "Bass full at", unit: "dB", .normalisation, 0 ... 8, \.bassFullAt),
        TuningParameter("bassNoneAt", "Bass none at", unit: "dB", .normalisation, 9 ... 40, \.bassNoneAt),
        TuningParameter("silenceThreshold", "Silence threshold", unit: "dBFS", .normalisation, -90 ... -40, \.silenceThreshold),
        TuningParameter("silenceHold", "Silence hold", unit: "s", .normalisation, 0 ... 3, \.silenceHold),
        TuningParameter("featureAttack", "Attack", unit: "s", .normalisation, 0 ... 0.2, \.featureAttack),
        TuningParameter("featureRelease", "Release", unit: "s", .normalisation, 0.02 ... 2, \.featureRelease),

        // Beats. The two rises' ranges do not overlap, so the full one is always the larger.
        TuningParameter("beatRiseFrom", "Jump from", unit: "dB", .beats, 0 ... 5, \.beatRiseFrom),
        TuningParameter("beatRiseFull", "Full jump", unit: "dB", .beats, 5.5 ... 20, \.beatRiseFull),
        TuningParameter("beatLookBack", "Look back", unit: "s", .beats, 0.1 ... 2, \.beatLookBack),
        TuningParameter("beatLeast", "Weakest beat", .beats, 0 ... 0.9, \.beatLeast),
        TuningParameter("beatGap", "Least gap", unit: "s", .beats, 0.1 ... 1.5, \.beatGap),

        // Drama
        TuningParameter("beatMinimumFlux", "Minimum flux", .drama, 0 ... 0.5, \.beatMinimumFlux),
        TuningParameter("beatFullFlux", "Full flux", .drama, 0.1 ... 3, \.beatFullFlux),
        TuningParameter("beatThresholdRatio", "Threshold ratio", .drama, 1 ... 4, \.beatThresholdRatio),
        TuningParameter("beatMedianWindow", "Median window", unit: "s", .drama, 0.1 ... 2, \.beatMedianWindow),
        TuningParameter("beatRefractory", "Refractory time", unit: "s", .drama, 0.03 ... 0.5, \.beatRefractory),
        TuningParameter("beatThresholdDecay", "Threshold decay", unit: "s", .drama, 0 ... 1, \.beatThresholdDecay),
        TuningParameter("dramaLevelStart", "Level start", .drama, 0 ... 0.95, \.dramaLevelStart),
        TuningParameter("dramaLevelFull", "Level full", .drama, 0.05 ... 1, \.dramaLevelFull),
        TuningParameter("dramaBeatMemory", "Beat memory", unit: "s", .drama, 0.2 ... 10, \.dramaBeatMemory),
        TuningParameter("dramaAttack", "Attack", unit: "s", .drama, 0.1 ... 10, \.dramaAttack),
        TuningParameter("dramaRelease", "Release", unit: "s", .drama, 0.1 ... 20, \.dramaRelease),
    ]
}
