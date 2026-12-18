import Foundation

/// The sustained sound in the centre of the stereo picture between 300 Hz and 3.4 kHz, where lead
/// vocals are mixed: the centre level, from 0 to 1.
///
/// Each hop it is given two power spectra of the same frame, with the same window and scaling: that
/// of the middle signal, the mono mix, and that of the side signal, half the difference of the first
/// two channels. What both channels share is in the middle signal and not in the side signal, so
/// the centre's power in a bin is the middle's less the side's, no less than 0. The median of each
/// bin over the last `medianHops` hops keeps what is held, such as a sung note, and drops what is
/// struck, such as a drum hit; the sum of the medians is the centre's power. The whole band's power
/// is the sum of the middle's and the side's over the same bins.
///
/// Both are read in dB against one reference that follows the whole band: it falls by 6.0206 dB per
/// half-life and is raised to the band's level whenever that is higher. The centre at the reference
/// reads 1, and one a window below it reads 0. On a silent hop the level is 0 and the reference
/// stays put, as the normaliser's references do, so a pause loses no adaptation.
///
/// A pure value type: its storage is allocated in `init`, so `process` does not allocate.
public struct VoiceBand: Sendable {
    /// The band's edges in hertz. A bin belongs to the band when its centre frequency is in the range.
    public static let band: Range<Double> = 300 ..< 3400
    /// The hops the median is taken over: about 150 ms at 48 kHz with hops of 512 samples. Odd, so
    /// that the median of a full history is one hop's value.
    public static let medianHops = 15

    public let hopDuration: Double
    /// The spectrum bins summed into the band.
    public let bins: Range<Int>
    /// The running peak of the whole band, in dB; negative infinity before the band has been heard.
    public private(set) var reference: Float = -.infinity
    /// The last hop's centre level.
    public private(set) var level: Float = 0

    /// dB. The centre at the reference reads 1; one this far below it reads 0.
    private let window: Float
    /// How far the reference falls per hop, in dB.
    private let decay: Float
    /// The centre's power per bin of the last `medianHops` hops: slot `h` holds `bins.count` values
    /// from `h * bins.count`.
    private var history: [Float]
    /// One bin's values across the held hops, sorted to find their median.
    private var column: [Float]
    /// The slot the next hop is written to.
    private var nextSlot = 0
    /// The hops held so far, up to `medianHops`.
    private var heldHops = 0

    /// A band for spectra of frames of `windowSize` samples at `sampleRate`, one every `hopDuration`
    /// seconds, with the normaliser's `referenceHalfLife` and `window`.
    public init(sampleRate: Double, windowSize: Int, hopDuration: Double, referenceHalfLife: Double, window: Float) {
        precondition(sampleRate.isFinite && sampleRate > 0, "sampleRate must be finite and positive")
        precondition(windowSize > 0, "windowSize must be positive")
        precondition(hopDuration.isFinite && hopDuration > 0, "hopDuration must be finite and positive")
        precondition(referenceHalfLife > 0, "referenceHalfLife must be positive")
        precondition(window > 0, "window must be positive")
        self.hopDuration = hopDuration
        self.window = window
        decay = Float(6.0206 * hopDuration / referenceHalfLife)

        // As `SpectrumAnalyzer` makes its bands, so that the band edges mean the same in both.
        let limit = Double(windowSize / 2)
        let first = min(max((Self.band.lowerBound * Double(windowSize) / sampleRate).rounded(.up), 0), limit)
        let end = min(max((Self.band.upperBound * Double(windowSize) / sampleRate).rounded(.up), 0), limit)
        bins = Int(first) ..< Int(max(first, end))

        history = [Float](repeating: 0, count: Self.medianHops * bins.count)
        column = [Float](repeating: 0, count: Self.medianHops)
    }

    /// Takes one hop's middle and side power spectra, each holding at least `bins.upperBound` bins,
    /// and returns the centre level. `isSilent` is the normaliser's verdict on the hop.
    public mutating func process(
        mid: UnsafeBufferPointer<Float>,
        side: UnsafeBufferPointer<Float>,
        isSilent: Bool
    ) -> Float {
        precondition(mid.count >= bins.upperBound && side.count >= bins.upperBound, "a spectrum is too short")
        let binCount = bins.count
        let lowest = bins.lowerBound
        let slot = nextSlot * binCount
        var bandPower: Float = 0
        var centrePower: Float = 0

        history.withUnsafeMutableBufferPointer { history in
            column.withUnsafeMutableBufferPointer { column in
                for j in 0 ..< binCount {
                    let middle = mid[lowest + j]
                    let sided = side[lowest + j]
                    history[slot + j] = max(middle - sided, 0)
                    bandPower += middle + sided
                }
                let held = min(heldHops + 1, Self.medianHops)
                for j in 0 ..< binCount {
                    // An insertion sort of the held hops' values of bin `j`: there are only a few.
                    for h in 0 ..< held {
                        let value = history[h * binCount + j]
                        var k = h
                        while k > 0 && column[k - 1] > value {
                            column[k] = column[k - 1]
                            k -= 1
                        }
                        column[k] = value
                    }
                    centrePower += column[held / 2]
                }
            }
        }
        nextSlot = (nextSlot + 1) % Self.medianHops
        heldHops = min(heldHops + 1, Self.medianHops)

        guard !isSilent else {
            level = 0
            return 0
        }
        let bandDB = Self.decibels(bandPower)
        let centreDB = Self.decibels(centrePower)
        reference = max(reference - decay, bandDB)
        guard centreDB != -.infinity, reference != -.infinity else {
            level = 0
            return 0
        }
        level = min(max((centreDB - (reference - window)) / window, 0), 1)
        return level
    }

    /// A power in dB, capped at 6 dB as the normaliser caps it. A power that is not finite or is not
    /// positive counts as 0, which is negative infinity.
    private static func decibels(_ power: Float) -> Float {
        guard power.isFinite, power > 0 else { return -.infinity }
        return min(10 * log10(power), 6)
    }
}
