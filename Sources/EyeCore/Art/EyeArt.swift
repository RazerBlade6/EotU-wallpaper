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
}
