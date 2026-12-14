/// Everything the renderer needs to draw one frame, in scene units.
///
/// Scene units (PLAN 4.10): the origin is the centre of the eye's hole, placed at the centre of the
/// display; 1.0 is half the display's shorter side; x points right and y up. Each display maps them
/// to its own pixels, so the eye is the same relative size on every display.
///
/// Only what the renderer draws so far is here. The other fields PLAN 4.10 lists (the phases, the
/// rings, bulge, wobble, rays and particles) are added as the renderer comes to use them.
public struct SceneState: Sendable, Equatable {
    /// The eye's size: the distance from its centre to its furthest tip, in scene units.
    public var eyeScale: Float
    /// The eye's colour in Display P3, gamma-encoded with the sRGB transfer function: red, green and
    /// blue from 0 to 1, the values a colour picker shows. The renderer decodes them to linear light,
    /// blends there and encodes once at the end, into a drawable tagged Display P3.
    public var colour: SIMD3<Float>
    /// The glow's brightness right at the eye's edge, as a fraction of the eye's own brightness in
    /// linear light. 0 is no glow.
    public var glowStrength: Float
    /// The distance, in scene units, over which the glow's wide part falls to 1/e. Being in scene
    /// units, the glow keeps its size relative to the display, like the eye.
    public var glowRadius: Float

    /// Without a glow strength there is no glow, so callers that give only a scale and a colour draw
    /// the bare eye.
    public init(eyeScale: Float, colour: SIMD3<Float>, glowStrength: Float = 0, glowRadius: Float = 0.12) {
        self.eyeScale = eyeScale
        self.colour = colour
        self.glowStrength = glowStrength
        self.glowRadius = glowRadius
    }

    /// The eye at rest, with the static soft glow of the rest pose. The colour is the artwork's
    /// #6644AA taken as Display P3 components, which is more vivid than the sRGB original. The scale
    /// and the glow's strength and radius are defaults; they become tuning values at M5.1 and are
    /// tuned by the user at M7.3.
    public static let rest = SceneState(
        eyeScale: 0.9,
        colour: SIMD3(0.4, 4.0 / 15.0, 2.0 / 3.0),
        glowStrength: 0.22,
        glowRadius: 0.12
    )
}
