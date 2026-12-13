/// SplitMix64, so the tests that need varied values (chunk sizes, noise) get the same ones on every run.
struct SplitMix64 {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// A value in `1 ... limit`.
    mutating func chunk(upTo limit: Int) -> Int {
        Int(next() % UInt64(limit)) + 1
    }
}
