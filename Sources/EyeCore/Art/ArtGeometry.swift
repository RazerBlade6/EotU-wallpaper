/// Where the eye sits in its distance field, and how big it is: what the renderer needs to map scene
/// units to source pixels.
///
/// Source pixels have the origin at the top-left corner, x to the right and y down, as in `EyeArt`.
public struct ArtGeometry: Sendable, Equatable {
    /// The field's size in source pixels.
    public var width: Int
    public var height: Int
    /// The eye's centre, in source pixels. The scene's origin is placed here.
    public var centre: SIMD2<Float>
    /// The distance from `centre` to the eye's furthest tip, in source pixels: the length that a
    /// scene's eye scale is measured against.
    public var radius: Float
    /// The radius of the eye's central hole, in source pixels. The glow is masked off within it, so
    /// the centre stays black; 0 is no hole, and no mask.
    public var holeRadius: Float
    /// The radius of the eye's core, in source pixels: beyond it the haze fades over its reach, so it
    /// gathers around the core rather than running out along the spokes.
    public var rimRadius: Float

    public init(
        width: Int,
        height: Int,
        centre: SIMD2<Float>,
        radius: Float,
        holeRadius: Float = 0,
        rimRadius: Float = 0
    ) {
        self.width = width
        self.height = height
        self.centre = centre
        self.radius = radius
        self.holeRadius = holeRadius
        self.rimRadius = rimRadius
    }
}
