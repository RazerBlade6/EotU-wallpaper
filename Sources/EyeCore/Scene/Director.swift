import Foundation

/// Turns the audio features into the scene to draw, using the tuning values (PLAN 4.9).
///
/// Every quantity it drives is an idle floor plus an audio-driven part, so that silence gives the
/// rest pose with a slow idle wobble. So far it is driven by the loudness alone. The flow and the
/// wobble's strength follow the smoothed loudness, the swell, so that the eye does not jolt with
/// every hit; the glow and the rays' length follow the loudness directly, so that they pulse with
/// the music. The gains are the calm ceilings: what full loudness adds when the music is not
/// dramatic (drama raises them at M5.3.3).
///
/// The wobble's speed is integrated through `Phase`, so a change of loudness changes how fast the
/// wobble moves without making it jump.
public struct Director: Sendable, Equatable {
    /// Each wobble layer's share of the wobble rate. They are of different sizes and one is
    /// reversed, so that the layers never move in step.
    public static let wobbleLayerRates = SIMD3<Double>(0.9, -1.3, 1.7)

    /// The tuning values the scene is made from. Whatever is set, the value kept is the clamped one,
    /// so every value the Director reads is in range. A new tuning takes effect at the next
    /// `update(features:by:)` with a positive step; setting it does not change `scene`.
    public var tuning: Tuning {
        didSet {
            tuning = tuning.clamped()
            restScene = tuning.restScene
        }
    }

    /// The scene to draw.
    public private(set) var scene: SceneState
    /// The flow speed, in scene units a second: how fast the wobble's layers turn, and what the
    /// sparks and the rays' shimmer will move at (M5.3.3).
    public private(set) var flowSpeed: Double
    /// The smoothed loudness, from 0 to 1.
    public private(set) var swell: Double

    /// The rest pose of `tuning`, kept so that it is not rebuilt every frame.
    private var restScene: SceneState
    /// The phases of the wobble's three layers, in the order of `wobbleLayerRates`.
    private var phase0 = Phase()
    private var phase1 = Phase()
    private var phase2 = Phase()

    /// A Director in silence: no swell, the idle flow, the wobble's layers at 0, and the scene the
    /// rest pose of `tuning` with the idle wobble.
    public init(tuning: Tuning = .defaults) {
        let tuning = tuning.clamped()
        self.tuning = tuning
        restScene = tuning.restScene
        swell = 0
        flowSpeed = tuning.flowIdle
        // Every property must be set before `makeScene` can be called; the rest pose stands in.
        scene = restScene
        scene = makeScene(loud: 0)
    }

    /// Moves the scene on by `step`, in seconds, with `features` the latest audio features. A step
    /// that is not finite, or not greater than 0, changes nothing.
    public mutating func update(features: AudioFeatures, by step: Double) {
        guard step.isFinite, step > 0 else {
            return
        }

        var level = Double(features.level)
        if !level.isFinite {
            level = 0
        }
        level = min(max(level, 0), 1)
        let loud = pow(level, tuning.loudnessCurve)

        if tuning.loudnessSmoothing > 0 {
            swell += (loud - swell) * (1 - exp(-step / tuning.loudnessSmoothing))
        } else {
            swell = loud
        }
        swell = min(max(swell, 0), 1)

        flowSpeed = tuning.flowIdle + tuning.flowGain * swell

        let rates = Director.wobbleLayerRates
        phase0.advance(rate: rates[0] * tuning.wobbleRate * flowSpeed, by: step)
        phase1.advance(rate: rates[1] * tuning.wobbleRate * flowSpeed, by: step)
        phase2.advance(rate: rates[2] * tuning.wobbleRate * flowSpeed, by: step)

        scene = makeScene(loud: loud)
    }

    /// The rest pose with the wobble, the glow and the rays' length set for the loudness `loud`,
    /// from 0 to 1, and the current swell and phases.
    private func makeScene(loud: Double) -> SceneState {
        var scene = restScene
        scene.wobbleStrength = Float(tuning.wobbleIdle + tuning.wobbleGain * swell)
        scene.wobblePhases = SIMD3(phase0.radians, phase1.radians, phase2.radians)
        scene.haloStrength = Float(tuning.haloStrength * (1 + tuning.glowGain * loud))
        scene.hazeStrength = Float(tuning.hazeStrength * (1 + tuning.glowGain * loud))
        scene.rayLength = Float(tuning.rayLength + tuning.rayLengthGain * loud)
        return scene
    }
}
