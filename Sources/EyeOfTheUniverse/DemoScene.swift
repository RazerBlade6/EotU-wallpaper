import EyeCore
import Foundation

/// A moving scene for development, drawn in place of the rest pose with `--demo`, so that the warp's
/// wobble and rings, and the rays, can be seen in motion before the Director exists. `DemoAnimation`
/// adds the particles to it. Temporary: the Director replaces it at M5.4.
enum DemoScene {
    /// The wobble's strength, in scene units.
    static let wobbleStrength: Float = 0.012

    /// How fast each of the wobble's three layers advances its phase, in radians per second.
    static let wobbleRates = SIMD3<Double>(0.9, -1.3, 1.7)

    /// A ring is launched this often, in seconds.
    static let ringInterval = 0.7
    /// How long each ring lives, in seconds: four intervals, so four rings are alive at once and the
    /// four slots are reused in turn.
    static let ringLifetime = 2.8
    /// A ring's radius at launch, in scene units, and how fast it grows, in scene units per second.
    static let ringStartRadius = 0.07
    static let ringSpeed = 0.55
    /// A ring's strength at launch, in scene units; it fades with the square of the life it has left.
    static let ringStartStrength = 0.03
    /// The rings' width, in scene units.
    static let ringWidth: Float = 0.07
    /// The bulge at each ring's launch; it decays by 1/e over `bulgeDecay` seconds.
    static let bulgePeak = 0.18
    static let bulgeDecay = 0.25
    /// The bulge's radius, in scene units.
    static let bulgeRadius: Float = 0.3
    /// The rays' strength and length between launches, the rest pose's, in `Double` so that the
    /// sums below are worked out before they are narrowed; a test checks them against the rest pose.
    static let rayStrengthBase = 0.15
    static let rayLengthBase = 0.3
    /// How much each launch adds to the rays' strength and length, and how fast each addition decays
    /// by 1/e, in seconds.
    static let rayStrengthPeak = 0.3
    static let rayStrengthDecay = 0.4
    static let rayLengthPeak = 0.25
    static let rayLengthDecay = 0.6

    /// The scene `seconds` after launch: the rest pose with a wobble whose phases advance at
    /// `wobbleRates`, a ring launched every `ringInterval`, and a bulge and the rays that pulse with
    /// each launch. A pure function of the time.
    static func scene(at seconds: Double) -> SceneState {
        var scene = SceneState.rest
        scene.wobbleStrength = wobbleStrength
        scene.wobblePhases = SIMD3(
            phase(seconds * wobbleRates.x),
            phase(seconds * wobbleRates.y),
            phase(seconds * wobbleRates.z)
        )
        // Rings n, n - 1, n - 2 and n - 3 are alive, those that have been launched; ring j sits in
        // slot j mod 4. A slot with no ring has no strength, and sits at the launch radius. Worked out
        // in Double, then narrowed.
        var radii = SIMD4<Double>(repeating: ringStartRadius)
        var strengths = SIMD4<Double>.zero
        let newest = launchIndex(at: seconds)
        if newest >= 0 {
            for ring in max(newest - 3, 0) ... newest {
                // Held at 0 or more, against the division rounding up across a launch.
                let age = max(seconds - ringInterval * Double(ring), 0)
                let life = 1 - age / ringLifetime
                radii[ring % 4] = ringStartRadius + ringSpeed * age
                strengths[ring % 4] = ringStartStrength * life * life
            }
        }
        scene.ringRadii = SIMD4<Float>(radii)
        scene.ringStrengths = SIMD4<Float>(strengths)
        scene.ringWidth = ringWidth
        let sinceLaunch = Self.sinceLaunch(at: seconds)
        scene.bulge = Float(bulgePeak * exp(-sinceLaunch / bulgeDecay))
        scene.bulgeRadius = bulgeRadius
        // The rays flare from the rest pose's with each launch and settle back; their onset stays
        // the rest pose's.
        scene.rayStrength = Float(rayStrengthBase + rayStrengthPeak * exp(-sinceLaunch / rayStrengthDecay))
        scene.rayLength = Float(rayLengthBase + rayLengthPeak * exp(-sinceLaunch / rayLengthDecay))
        return scene
    }

    /// The index of the newest ring launched by `seconds`: ring n is launched at n times
    /// `ringInterval`.
    static func launchIndex(at seconds: Double) -> Int {
        Int((seconds / ringInterval).rounded(.down))
    }

    /// The time since the newest ring's launch at `seconds`, held at 0 or more like the rings' ages.
    /// The bulge, the rays and the particles' flow all pulse with it.
    static func sinceLaunch(at seconds: Double) -> Double {
        max(seconds - ringInterval * (seconds / ringInterval).rounded(.down), 0)
    }

    /// `angle` wrapped into [0, 2 pi), worked out in `Double` so that it keeps its precision however
    /// long the app has run, and only then narrowed to `Float`.
    private static func phase(_ angle: Double) -> Float {
        let turn = 2 * Double.pi
        var wrapped = angle.truncatingRemainder(dividingBy: turn)
        if wrapped < 0 {
            wrapped += turn
        }
        // A value just under 2 pi can round up to it, in either precision; that is 0 on the circle.
        let narrowed = Float(wrapped)
        return Double(narrowed) < turn ? narrowed : 0
    }
}
