import Accelerate

/// What one analysis frame holds: its power, and how much of that power lies in each band.
///
/// Every value is a mean square on a linear scale, where a full-scale sine is 0.5. The bass, mid and
/// high bands are parts of `power`, so they never add up to more than it.
public struct SpectrumFeatures: Sendable, Equatable {
    /// The Hann-weighted mean square of the whole frame: the loudness.
    public var power: Float
    public var bass: Float
    public var mid: Float
    public var high: Float
    /// The lowest part of the sound, where kicks and basses are and strummed strings are not. It
    /// overlaps the bass.
    public var pulse: Float

    /// Without `pulse`, it is the same as `bass`.
    public init(power: Float, bass: Float, mid: Float, high: Float, pulse: Float? = nil) {
        self.power = power
        self.pulse = pulse ?? bass
        self.bass = bass
        self.mid = mid
        self.high = high
    }

    public static let zero = SpectrumFeatures(power: 0, bass: 0, mid: 0, high: 0)

    /// `power` in dBFS: `10 log10(power)`. Silence is negative infinity.
    public var loudnessDB: Float { Self.decibels(power) }
    public var bassDB: Float { Self.decibels(bass) }
    public var midDB: Float { Self.decibels(mid) }
    public var highDB: Float { Self.decibels(high) }

    private static func decibels(_ value: Float) -> Float {
        10 * log10(value)
    }
}

/// Turns one frame of mono samples into its loudness and the power in the bass, mid and high bands.
///
/// The frame is Hann-windowed and transformed with a vDSP real FFT. The power spectrum is scaled so
/// that its bins add up to the frame's power, which makes each band's value the part of the
/// loudness that lies in that band. Band edges come from the actual sample rate.
///
/// Not `Sendable` and not isolated to an actor: one thread (the main thread) owns an analyser and
/// calls it. Everything it needs is allocated in `init`, so `analyze` never allocates, locks or logs.
public final class SpectrumAnalyzer {
    public struct Configuration: Sendable, Equatable {
        /// Samples per frame. A power of two, at least 8.
        public var windowSize: Int
        /// Band edges in hertz. A bin belongs to a band when its centre frequency is in the range.
        public var bass: Range<Double>
        public var mid: Range<Double>
        public var high: Range<Double>
        /// The pulse band, which overlaps the bass.
        public var pulse: Range<Double>

        public init(
            windowSize: Int = 2048,
            bass: Range<Double> = 30 ..< 150,
            mid: Range<Double> = 150 ..< 2000,
            high: Range<Double> = 2000 ..< 12_000,
            pulse: Range<Double> = 20 ..< 82
        ) {
            self.windowSize = windowSize
            self.bass = bass
            self.mid = mid
            self.high = high
            self.pulse = pulse
        }
    }

    public let sampleRate: Double
    public let configuration: Configuration
    public var windowSize: Int { configuration.windowSize }
    /// The spectrum bins summed into each band.
    public let bassBins: Range<Int>
    public let midBins: Range<Int>
    public let highBins: Range<Int>
    public let pulseBins: Range<Int>

    /// `windowSize / 2`: the bins kept, from DC up to but not including Nyquist.
    private let binCount: Int
    private let log2Size: vDSP_Length
    private let fftSetup: FFTSetup
    /// The periodic Hann window.
    private let window: UnsafeMutablePointer<Float>
    /// The sum of the window's squares, which turns a sum of squares into a weighted mean square.
    private let windowEnergy: Float
    /// The windowed frame split into even and odd samples, which the FFT then overwrites in place.
    private let real: UnsafeMutablePointer<Float>
    private let imag: UnsafeMutablePointer<Float>
    /// The power spectrum of the last frame analysed.
    private let spectrum: UnsafeMutablePointer<Float>

    public init(sampleRate: Double, configuration: Configuration = Configuration()) {
        let size = configuration.windowSize
        precondition(sampleRate.isFinite && sampleRate > 0, "sampleRate must be finite and positive")
        precondition(size >= 8 && size & (size - 1) == 0, "windowSize must be a power of two, at least 8")

        self.sampleRate = sampleRate
        self.configuration = configuration
        binCount = size / 2
        log2Size = vDSP_Length(size.trailingZeroBitCount)

        func bins(_ band: Range<Double>) -> Range<Int> {
            let limit = Double(size / 2)
            let first = min(max((band.lowerBound * Double(size) / sampleRate).rounded(.up), 0), limit)
            let end = min(max((band.upperBound * Double(size) / sampleRate).rounded(.up), 0), limit)
            return Int(first) ..< Int(max(first, end))
        }
        bassBins = bins(configuration.bass)
        midBins = bins(configuration.mid)
        highBins = bins(configuration.high)
        pulseBins = bins(configuration.pulse)

        guard let setup = vDSP_create_fftsetup(log2Size, FFTRadix(kFFTRadix2)) else {
            preconditionFailure("vDSP could not create an FFT setup for \(size) samples")
        }
        fftSetup = setup

        window = .allocate(capacity: size)
        var energy = 0.0
        for n in 0 ..< size {
            let value = Float(0.5 * (1 - cos(2 * Double.pi * Double(n) / Double(size))))
            (window + n).initialize(to: value)
            energy += Double(value) * Double(value)
        }
        windowEnergy = Float(energy)

        real = .allocate(capacity: binCount)
        real.initialize(repeating: 0, count: binCount)
        imag = .allocate(capacity: binCount)
        imag.initialize(repeating: 0, count: binCount)
        spectrum = .allocate(capacity: binCount)
        spectrum.initialize(repeating: 0, count: binCount)
    }

    deinit {
        vDSP_destroy_fftsetup(fftSetup)
        window.deallocate()
        real.deallocate()
        imag.deallocate()
        spectrum.deallocate()
    }

    /// The features of `frame`, which must hold exactly `windowSize` samples. The frame is not changed.
    ///
    /// A frame holding a NaN or an infinity, or one whose power overflows, gives `.zero` and an
    /// all-zero spectrum. Nothing else carries over between frames, so the next good frame is
    /// analysed normally.
    public func analyze(_ frame: UnsafeBufferPointer<Float>) -> SpectrumFeatures {
        precondition(frame.count == windowSize, "a frame must hold exactly windowSize samples")
        guard let samples = frame.baseAddress else { return .zero }
        let half = vDSP_Length(binCount)

        // Window the frame and split it into even and odd samples in one pass: the packed layout
        // the real FFT takes.
        vDSP_vmul(samples, 2, window, 2, real, 1, half)
        vDSP_vmul(samples + 1, 2, window + 1, 2, imag, 1, half)

        var evenSquares: Float = 0
        var oddSquares: Float = 0
        vDSP_svesq(real, 1, &evenSquares, half)
        vDSP_svesq(imag, 1, &oddSquares, half)
        let power = (evenSquares + oddSquares) / windowEnergy
        guard power.isFinite else {
            vDSP_vclr(spectrum, 1, half)
            return .zero
        }

        var split = DSPSplitComplex(realp: real, imagp: imag)
        vDSP_fft_zrip(fftSetup, &split, 1, log2Size, FFTDirection(kFFTDirection_Forward))

        // vDSP returns twice the DFT, so each squared magnitude is four times |X[k]|². Bin 0 packs
        // DC with Nyquist in its imaginary part; Nyquist is left out, so clear it.
        imag[0] = 0
        vDSP_zvmags(&split, 1, spectrum, 1, half)
        // P[k] = c_k |X[k]|² / (N S), with c_0 = 1 and c_k = 2 otherwise, so the bins add up to
        // `power`. With vDSP's factor of four that is |vDSP|² / (2 N S), halved again at DC.
        var scale = 1 / (2 * Float(windowSize) * windowEnergy)
        vDSP_vsmul(spectrum, 1, &scale, spectrum, 1, half)
        spectrum[0] *= 0.5

        return SpectrumFeatures(
            power: power,
            bass: bandPower(bassBins),
            mid: bandPower(midBins),
            high: bandPower(highBins),
            pulse: bandPower(pulseBins)
        )
    }

    /// Calls `body` with the `windowSize / 2` bins of the last frame's power spectrum, all zero before
    /// the first frame. For the beat detector, which needs more than the three band totals.
    public func withPowerSpectrum<R>(_ body: (UnsafeBufferPointer<Float>) throws -> R) rethrows -> R {
        try body(UnsafeBufferPointer(start: spectrum, count: binCount))
    }

    private func bandPower(_ bins: Range<Int>) -> Float {
        guard !bins.isEmpty else { return 0 }
        var sum: Float = 0
        vDSP_sve(spectrum + bins.lowerBound, 1, &sum, vDSP_Length(bins.count))
        return sum
    }
}
