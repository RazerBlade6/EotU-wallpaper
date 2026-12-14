/// Everything the renderer needs to draw one frame, in scene units.
///
/// Scene units (PLAN 4.10): the origin is the centre of the eye's hole, placed at the centre of the
/// display; 1.0 is half the display's shorter side; x points right and y up. Each display maps them
/// to its own pixels, so the eye is the same relative size on every display.
///
/// Only what the renderer draws so far is here. The other fields PLAN 4.10 lists (the phases, the
/// rings, bulge, wobble, glow, rays and particles) are added as the renderer comes to use them.
public struct SceneState: Sendable, Equatable {
    /// The eye's size: the distance from its centre to its furthest tip, in scene units.
    public var eyeScale: Float
    /// The eye's colour, red, green and blue from 0 to 1, as the drawable stores them: the layer is
    /// tagged Display P3. M4.3 settles the colour handling.
    public var colour: SIMD3<Float>

    public init(eyeScale: Float, colour: SIMD3<Float>) {
        self.eyeScale = eyeScale
        self.colour = colour
    }

    /// The eye at rest, in the artwork's own colour, #6644AA. The size is provisional until M4.3.
    public static let rest = SceneState(eyeScale: 0.9, colour: SIMD3(0.4, 4.0 / 15.0, 2.0 / 3.0))
}
