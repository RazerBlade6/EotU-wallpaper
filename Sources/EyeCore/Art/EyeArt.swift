/// Constants about the artwork: the stencil image of the eye.
///
/// Coordinates are image pixels with the origin at the top-left corner, x to the right and y down.
/// Pixel (i, j) covers [i, i + 1) x [j, j + 1), so its centre is at (i + 0.5, j + 0.5).
public enum EyeArt {
    /// The stencil's size in pixels.
    public static let width = 1950
    public static let height = 1698

    /// The centre of the eye's central hole, which is not the centre of the image. Everything that
    /// moves around the eye (rays, ripples, sparks) moves around this point. A test checks it against
    /// the largest empty disc near the middle of the real stencil.
    public static let centre = SIMD2<Float>(946, 858)

    /// The radius of the central hole, in source pixels: the distance from `centre` to the nearest
    /// part of the eye. Checked by the same test.
    public static let holeRadius: Float = 69

    /// The distance from `centre` to the furthest covered point of the artwork, the tip of the longest
    /// spike, in source pixels. The eye's scale is measured to it.
    public static let radius: Float = 930

    /// The approximate radius of the eye's core, in source pixels: where the dense pattern ends and
    /// the spokes run on alone. About 62% of the artwork's covered area lies within it. A look
    /// constant for the glow's haze, not a measured edge.
    public static let rimRadius: Float = 270

    /// The stencil's size, centre, radius, hole and core, as the renderer takes them.
    public static let geometry = ArtGeometry(
        width: width,
        height: height,
        centre: centre,
        radius: radius,
        holeRadius: holeRadius,
        rimRadius: rimRadius
    )
}
