/// The SplitMix64 generator: a stream of 64-bit values from a 64-bit seed.
///
/// The particles draw every random value from it rather than from the standard library's generators,
/// whose algorithms are not promised: a seed gives the same sparks on every run, on every machine and
/// with every toolchain, so the particles can be tested against fixed values.
public struct SeededGenerator: Sendable, Equatable {
    private var state: UInt64

    public init(seed: UInt64) {
        state = seed
    }

    /// The next value of the stream.
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// The next value as a float uniform in [0, 1): its top 24 bits, which a `Float` holds exactly, so
    /// the result can never round up to 1.
    public mutating func nextUnit() -> Float {
        Float(next() >> 40) * 0x1p-24
    }
}
