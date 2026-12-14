/// The groups the tuning panel shows the parameters in, in the order it shows them.
public enum TuningGroup: String, Sendable, CaseIterable {
    case eye, glow, rays, sparks, warp, loudness, pulse, highs, ceilings, colour, rest, bands, normalisation, beats,
        drama

    /// The group's heading in the tuning panel.
    public var title: String {
        switch self {
        case .eye: "Eye"
        case .glow: "Glow"
        case .rays: "Rays"
        case .sparks: "Sparks"
        case .warp: "Warp"
        case .loudness: "Loudness"
        case .pulse: "Pulse"
        case .highs: "Highs"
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

    /// The parameter's baked value: its value in `Tuning.defaults`.
    public var defaultValue: Double { Tuning.defaults[keyPath: keyPath] }

    init(
        _ key: String,
        _ label: String,
        unit: String = "",
        _ group: TuningGroup,
        _ range: ClosedRange<Double>,
        _ keyPath: WritableKeyPath<Tuning, Double> & Sendable
    ) {
        self.key = key
        self.label = label
        self.unit = unit
        self.group = group
        self.range = range
        self.keyPath = keyPath
    }
}

extension Tuning {
    /// Every tuned value, in the order the tuning panel shows them, each group's together.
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
        TuningParameter("sparkStrength", "Strength", .sparks, 0 ... 5, \.sparkStrength),
        TuningParameter("sparkBirthRadius", "Birth radius", .sparks, 0.02 ... 0.3, \.sparkBirthRadius),
        TuningParameter("sparkAngularJitter", "Angular jitter", unit: "rad", .sparks, 0 ... 1, \.sparkAngularJitter),
        TuningParameter("sparkSpeedLow", "Lowest speed", .sparks, 0.1 ... 2, \.sparkSpeedLow),
        TuningParameter("sparkSpeedHigh", "Highest speed", .sparks, 0.1 ... 3, \.sparkSpeedHigh),
        TuningParameter("sparkSizeSmall", "Smallest size", .sparks, 0.0005 ... 0.01, \.sparkSizeSmall),
        TuningParameter("sparkSizeLarge", "Largest size", .sparks, 0.0005 ... 0.01, \.sparkSizeLarge),
        TuningParameter("sparkBrightnessLow", "Lowest brightness", .sparks, 0 ... 1, \.sparkBrightnessLow),
        TuningParameter("sparkBrightnessHigh", "Highest brightness", .sparks, 0 ... 1, \.sparkBrightnessHigh),
        TuningParameter("sparkFadeInDistance", "Fade-in distance", .sparks, 0 ... 0.3, \.sparkFadeInDistance),
        TuningParameter("sparkFadeOutStart", "Fade-out start", .sparks, 0.2 ... 1, \.sparkFadeOutStart),
        TuningParameter("sparkStreakTime", "Streak time", unit: "s", .sparks, 0 ... 0.15, \.sparkStreakTime),

        // Warp
        TuningParameter("ringWidth", "Ring width", .warp, 0.02 ... 0.25, \.ringWidth),
        TuningParameter("bulgeRadius", "Bulge radius", .warp, 0.05 ... 0.8, \.bulgeRadius),

        // Loudness
        TuningParameter("loudnessCurve", "Curve", .loudness, 0.5 ... 4, \.loudnessCurve),
        TuningParameter("loudnessSmoothing", "Swell rise", unit: "s", .loudness, 0 ... 3, \.loudnessSmoothing),
        TuningParameter("loudnessSettle", "Swell fall", unit: "s", .loudness, 0 ... 5, \.loudnessSettle),
        TuningParameter("flowIdle", "Flow at idle", .loudness, 0 ... 0.5, \.flowIdle),
        TuningParameter("flowGain", "Flow gain", .loudness, 0 ... 2, \.flowGain),
        TuningParameter("wobbleRate", "Wobble rate", .loudness, 0 ... 12, \.wobbleRate),
        TuningParameter("wobbleIdle", "Wobble at idle", .loudness, 0 ... 0.03, \.wobbleIdle),
        TuningParameter("wobbleGain", "Wobble gain", .loudness, 0 ... 0.06, \.wobbleGain),
        TuningParameter("glowGain", "Glow gain", .loudness, 0 ... 3, \.glowGain),
        TuningParameter("rayLengthGain", "Ray length gain", .loudness, 0 ... 1, \.rayLengthGain),

        // Pulse
        TuningParameter("bassCurve", "Bass curve", .pulse, 0.5 ... 4, \.bassCurve),
        TuningParameter("bulgeGain", "Bulge gain", .pulse, 0 ... 0.5, \.bulgeGain),
        TuningParameter("breathSmoothing", "Breath smoothing", unit: "s", .pulse, 0 ... 2, \.breathSmoothing),
        TuningParameter("breathGain", "Breath gain", .pulse, 0 ... 0.15, \.breathGain),
        TuningParameter("ringStrength", "Ring strength", .pulse, 0 ... 0.1, \.ringStrength),
        TuningParameter("ringStartRadius", "Ring start radius", .pulse, 0 ... 0.3, \.ringStartRadius),
        TuningParameter("ringSpeed", "Ring speed", .pulse, 0.1 ... 2, \.ringSpeed),
        TuningParameter("ringLifetime", "Ring lifetime", unit: "s", .pulse, 0.3 ... 5, \.ringLifetime),
        TuningParameter("flashGain", "Flash gain", .pulse, 0 ... 3, \.flashGain),
        TuningParameter("flashDecay", "Flash decay", unit: "s", .pulse, 0.03 ... 1, \.flashDecay),
        TuningParameter("burstCount", "Burst count", .pulse, 0 ... 300, \.burstCount),

        // Highs
        TuningParameter("highCurve", "High curve", .highs, 0.5 ... 4, \.highCurve),
        TuningParameter("emissionIdle", "Emission at idle", .highs, 0 ... 40, \.emissionIdle),
        TuningParameter("emissionGain", "Emission gain", .highs, 0 ... 400, \.emissionGain),
        TuningParameter("sparkGain", "Spark gain", .highs, 0 ... 3, \.sparkGain),
        TuningParameter("shimmerRate", "Shimmer rate", .highs, 0 ... 20, \.shimmerRate),
        TuningParameter("shimmerIdle", "Shimmer at idle", .highs, 0 ... 1, \.shimmerIdle),
        TuningParameter("shimmerGain", "Shimmer gain", .highs, 0 ... 1, \.shimmerGain),

        // Drama ceilings
        TuningParameter("dramaWarp", "Warp at full drama", .ceilings, 1 ... 4, \.dramaWarp),
        TuningParameter("dramaExpansion", "Expansion at full drama", .ceilings, 1 ... 4, \.dramaExpansion),

        // Colour
        TuningParameter("hueRange", "Hue range", unit: "°", .colour, 0 ... 30, \.hueRange),
        TuningParameter("hueGain", "Hue gain", .colour, 0 ... 6, \.hueGain),
        TuningParameter("hueSmoothing", "Hue smoothing", unit: "s", .colour, 0 ... 10, \.hueSmoothing),
        TuningParameter("eyeBrightnessGain", "Eye brightness gain", .colour, 0 ... 1, \.eyeBrightnessGain),
        TuningParameter("eyeSaturationGain", "Eye saturation gain", .colour, 0 ... 1, \.eyeSaturationGain),
        TuningParameter("flashPale", "Flash paleness", .colour, 0 ... 0.9, \.flashPale),

        // Idle and rest
        TuningParameter("restEaseOut", "Ease to rest", unit: "s", .rest, 0.1 ... 5, \.restEaseOut),
        TuningParameter("restEaseIn", "Ease from rest", unit: "s", .rest, 0.1 ... 5, \.restEaseIn),

        // Bands. The ranges do not overlap, so the edges are always in order.
        TuningParameter("bassFrom", "Bass from", unit: "Hz", .bands, 20 ... 60, \.bassFrom),
        TuningParameter("bassToMid", "Bass to mid", unit: "Hz", .bands, 80 ... 300, \.bassToMid),
        TuningParameter("midToHigh", "Mid to high", unit: "Hz", .bands, 1000 ... 4000, \.midToHigh),
        TuningParameter("highTo", "High to", unit: "Hz", .bands, 6000 ... 20000, \.highTo),

        // Normalisation
        TuningParameter("referenceHalfLife", "Reference half-life", unit: "s", .normalisation, 2 ... 60, \.referenceHalfLife),
        TuningParameter("normalizerWindow", "Window", unit: "dB", .normalisation, 10 ... 60, \.normalizerWindow),
        TuningParameter("weakBandLimit", "Weak band limit", unit: "dB", .normalisation, 0 ... 40, \.weakBandLimit),
        TuningParameter("silenceThreshold", "Silence threshold", unit: "dBFS", .normalisation, -90 ... -40, \.silenceThreshold),
        TuningParameter("silenceHold", "Silence hold", unit: "s", .normalisation, 0 ... 3, \.silenceHold),
        TuningParameter("featureAttack", "Attack", unit: "s", .normalisation, 0 ... 0.2, \.featureAttack),
        TuningParameter("featureRelease", "Release", unit: "s", .normalisation, 0.02 ... 2, \.featureRelease),

        // Beats
        TuningParameter("beatThresholdRatio", "Threshold ratio", .beats, 1 ... 4, \.beatThresholdRatio),
        TuningParameter("beatMedianWindow", "Median window", unit: "s", .beats, 0.1 ... 2, \.beatMedianWindow),
        TuningParameter("beatRefractory", "Refractory time", unit: "s", .beats, 0.03 ... 0.5, \.beatRefractory),
        TuningParameter("beatMinimumFlux", "Minimum flux", .beats, 0 ... 0.5, \.beatMinimumFlux),
        TuningParameter("beatFullFlux", "Full flux", .beats, 0.1 ... 3, \.beatFullFlux),
        TuningParameter("beatThresholdDecay", "Threshold decay", unit: "s", .beats, 0 ... 1, \.beatThresholdDecay),

        // Drama
        TuningParameter("dramaLevelStart", "Level start", .drama, 0 ... 0.95, \.dramaLevelStart),
        TuningParameter("dramaLevelFull", "Level full", .drama, 0.05 ... 1, \.dramaLevelFull),
        TuningParameter("dramaBeatMemory", "Beat memory", unit: "s", .drama, 0.2 ... 10, \.dramaBeatMemory),
        TuningParameter("dramaAttack", "Attack", unit: "s", .drama, 0.1 ... 10, \.dramaAttack),
        TuningParameter("dramaRelease", "Release", unit: "s", .drama, 0.1 ... 20, \.dramaRelease),
    ]
}
