import EyeCore

/// A moving scene for development, drawn in place of the rest pose with `--demo`, so that the warp
/// can be seen in motion before the Director exists. Temporary: the Director replaces it at M5.4.
enum DemoScene {
    /// The wobble's strength, in scene units.
    static let wobbleStrength: Float = 0.012

    /// How fast each of the wobble's three layers advances its phase, in radians per second.
    static let wobbleRates = SIMD3<Double>(0.9, -1.3, 1.7)

    /// The scene `seconds` after launch: the rest pose with a wobble whose phases advance at
    /// `wobbleRates`. A pure function of the time.
    static func scene(at seconds: Double) -> SceneState {
        var scene = SceneState.rest
        scene.wobbleStrength = wobbleStrength
        scene.wobblePhases = SIMD3(
            phase(seconds * wobbleRates.x),
            phase(seconds * wobbleRates.y),
            phase(seconds * wobbleRates.z)
        )
        return scene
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
