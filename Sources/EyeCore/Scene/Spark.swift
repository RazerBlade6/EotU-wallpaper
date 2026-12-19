/// One spark as the renderer draws it: a soft streak of light from `tail` to `head`, in the glow's
/// colour. The embers are drawn as sparks too, and so are the segments of the beams, whose positions
/// and size are in eye units rather than scene units.
///
/// The layout is the shader's `Spark` in `Sparks.metal`, which reads an array of them straight from a
/// buffer: `head` at offset 0, `tail` at 8, `size` at 16 and `brightness` at 20, 24 bytes in all, with
/// an alignment of 8.
public struct Spark: Sendable, Equatable {
    /// Where the spark is, in scene units: the streak's leading end.
    public var head: SIMD2<Float>
    /// Where the streak starts, in scene units. The same as `head` for a spark drawn as a dot.
    public var tail: SIMD2<Float>
    /// The distance from the streak's centre line, in scene units, at which its light has fallen to 1/e.
    public var size: Float
    /// How bright the spark is, from 0 to 1.
    public var brightness: Float

    public init(head: SIMD2<Float>, tail: SIMD2<Float>, size: Float, brightness: Float) {
        self.head = head
        self.tail = tail
        self.size = size
        self.brightness = brightness
    }
}
