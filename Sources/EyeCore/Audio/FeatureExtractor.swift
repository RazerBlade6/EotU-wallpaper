import Foundation

/// What the analysis hands the scene once per frame.
public struct AudioFeatures: Sendable, Equatable {
    public var level: Float
    public var bass: Float
    public var mid: Float
    public var high: Float
    /// The strongest beat since the last read, 0 if none.
    public var beat: Float
    public var drama: Float
    public var isSilent: Bool

    public init(level: Float, bass: Float, mid: Float, high: Float, beat: Float, drama: Float, isSilent: Bool) {
        self.level = level
        self.bass = bass
        self.mid = mid
        self.high = high
        self.beat = beat
        self.drama = drama
        self.isSilent = isSilent
    }

    /// All zero and silent: what is read before any audio has been analysed.
    public static let silent = AudioFeatures(level: 0, bass: 0, mid: 0, high: 0, beat: 0, drama: 0, isSilent: true)
}

/// The whole analysis: mono samples in, `AudioFeatures` out.
///
/// Samples are cut into hops, and each hop goes through the analyser, the normaliser, the beat
/// detector and the drama meter. The scene reads at its own rate with `take()`, which keeps the
/// strongest beat since the last read so that no beat falls between two frames.
///
/// Not `Sendable` and not isolated to an actor: one thread (the main thread) owns an extractor and
/// calls it.
public final class FeatureExtractor {
    public struct Configuration: Sendable, Equatable {
        /// Samples between the starts of two frames.
        public var hopSize: Int
        public var spectrum: SpectrumAnalyzer.Configuration
        public var normalizer: Normalizer.Configuration
        public var onset: OnsetDetector.Configuration
        public var drama: DramaMeter.Configuration

        public init(
            hopSize: Int = 512,
            spectrum: SpectrumAnalyzer.Configuration = .init(),
            normalizer: Normalizer.Configuration = .init(),
            onset: OnsetDetector.Configuration = .init(),
            drama: DramaMeter.Configuration = .init()
        ) {
            self.hopSize = hopSize
            self.spectrum = spectrum
            self.normalizer = normalizer
            self.onset = onset
            self.drama = drama
        }
    }

    public let sampleRate: Double
    public let configuration: Configuration
    /// Seconds per hop.
    public var hopDuration: Double { Double(configuration.hopSize) / sampleRate }
    /// Hops analysed since creation.
    public private(set) var hopCount = 0
    /// Samples taken since the last hop was analysed; `nil` if none has been since creation or the
    /// last `reset()`.
    public var samplesSinceLastHop: Int? { framer.samplesSinceLastFrame }

    private var framer: HopFramer
    private let analyzer: SpectrumAnalyzer
    private var normalizer: Normalizer
    private var onset: OnsetDetector
    private var dramaMeter: DramaMeter

    /// The latest hop's values; `latest.beat` is not used.
    private var latest = AudioFeatures.silent
    /// The strongest beat since the last `take()`.
    private var pendingBeat: Float = 0

    public init(sampleRate: Double, configuration: Configuration = Configuration()) {
        self.sampleRate = sampleRate
        self.configuration = configuration
        let hopDuration = Double(configuration.hopSize) / sampleRate
        framer = HopFramer(windowSize: configuration.spectrum.windowSize, hopSize: configuration.hopSize)
        analyzer = SpectrumAnalyzer(sampleRate: sampleRate, configuration: configuration.spectrum)
        normalizer = Normalizer(hopDuration: hopDuration, configuration: configuration.normalizer)
        onset = OnsetDetector(
            hopDuration: hopDuration,
            binCount: analyzer.bassBins.count,
            configuration: configuration.onset
        )
        dramaMeter = DramaMeter(hopDuration: hopDuration, configuration: configuration.drama)
    }

    /// Takes mono samples in chunks of any size and analyses every hop they complete.
    public func process(_ samples: UnsafeBufferPointer<Float>) {
        framer.append(samples) { frame in
            analyzeHop(frame)
        }
    }

    /// The latest values, with the strongest beat since the previous `take()`, which this clears.
    public func take() -> AudioFeatures {
        var features = latest
        features.beat = pendingBeat
        pendingBeat = 0
        return features
    }

    /// After a break in the stream: a full window is needed again and the next frame cannot be a beat.
    public func reset() {
        framer.reset()
        onset.reset()
    }

    private func analyzeHop(_ frame: UnsafeBufferPointer<Float>) {
        let spectrum = analyzer.analyze(frame)
        let normalized = normalizer.process(spectrum)
        // The flux is read against the bass reference after this hop's update, so it scales with
        // the volume exactly as the bins do.
        let referencePower = pow(10, normalizer.references.bass / 10)
        let bassBins = analyzer.bassBins
        let beat = analyzer.withPowerSpectrum { bins in
            onset.process(
                bins: UnsafeBufferPointer(rebasing: bins[bassBins]),
                referencePower: referencePower,
                isSilent: normalized.isSilent
            )
        }
        let drama = dramaMeter.process(level: normalized.level, beat: beat, isSilent: normalized.isSilent)

        latest = AudioFeatures(
            level: normalized.level,
            bass: normalized.bass,
            mid: normalized.mid,
            high: normalized.high,
            beat: 0,
            drama: drama,
            isSilent: normalized.isSilent
        )
        pendingBeat = max(pendingBeat, beat)
        hopCount += 1
    }
}
