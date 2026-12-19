/// One colour band as the renderer draws it: a soft ring of another colour that travels outward
/// through the eye's solid shapes, changing the eye's own colour and nothing else.
///
/// The band is taken where the eye is read, so it bends with the wobble, the bulge and the rings. Its
/// share of the eye's colour is greatest at its radius and falls to 1/e `SceneState.colourBandWidth`
/// either side of it.
public struct ColourBand: Sendable, Equatable {
    /// The band's distance from the eye's centre, in eye radii: 0 at the centre, 1 at the eye's
    /// furthest tip.
    public var radius: Float
    /// How fully the band's colour replaces the eye's at the band's radius, from 0, not at all, to 1,
    /// wholly. 0 is no band.
    public var strength: Float
    /// The band's colour, in Display P3 and gamma-encoded like `SceneState.colour`.
    public var colour: SIMD3<Float>

    public init(radius: Float, strength: Float, colour: SIMD3<Float>) {
        self.radius = radius
        self.strength = strength
        self.colour = colour
    }
}
