import Foundation

/// What the analysis hands the scene once per frame.
public struct AudioFeatures: Sendable, Equatable {
    public var level: Float
    /// How strong the bass is in the music, against the loudness of the whole track. It drives the
    /// pulse.
    public var bass: Float
    /// The bass against its own peak, however weak it is in the music. The colour's balance reads it.
    public var ownBass: Float
    public var mid: Float
    public var high: Float
    /// The strongest beat since the last read, 0 if none: how hard it hits in the music, against the
    /// loudness of the whole track.
    public var beat: Float
    public var drama: Float
    public var isSilent: Bool
    /// The sung vocals: the centre level of the voice band while the voice gate is open, from 0 to 1.
    public var voice: Float
    /// The sound classifier's confidence that it hears singing, as last given to the analysis, from
    /// 0 to 1.
    public var singing: Float

    /// Without `ownBass`, it is the same as `bass`.
    public init(
        level: Float,
        bass: Float,
        ownBass: Float? = nil,
        mid: Float,
        high: Float,
        beat: Float,
        drama: Float,
        isSilent: Bool,
        voice: Float = 0,
        singing: Float = 0
    ) {
        self.level = level
        self.bass = bass
        self.ownBass = ownBass ?? bass
        self.mid = mid
        self.high = high
        self.beat = beat
        self.drama = drama
        self.isSilent = isSilent
        self.voice = voice
        self.singing = singing
    }

    /// All zero and silent: what is read before any audio has been analysed.
    public static let silent = AudioFeatures(level: 0, bass: 0, mid: 0, high: 0, beat: 0, drama: 0, isSilent: true)
}

/// The whole analysis: mono and side samples in, `AudioFeatures` out.
///
/// Samples are cut into hops, and each hop goes through the analyser, the normaliser, the beat
/// detectors and the drama meter. There are two detectors: the beats handed out are read against the
/// loudness of the whole track, so that only a beat that is strong in the music is strong here, and
/// the drama's against the bass's own peak, so that music without strong bass can still build. The side samples, half the difference of the first two channels,
/// are cut into hops in step with the mono ones and go through an analyser of their own; with the
/// mono spectrum they give the voice band's centre level, which the voice gate lets through while
/// the classifier's confidence, given through `voiceConfidence`, opens it. The scene reads at its
/// own rate with `take()`, which keeps the strongest beat since the last read so that no beat falls
/// between two frames.
///
/// Not `Sendable` and not isolated to an actor: one thread (the main thread) owns an extractor and
/// calls it.
public final class FeatureExtractor {
    public struct Configuration: Sendable, Equatable {
        /// Samples between the starts of two frames.
        public var hopSize: Int
        public var spectrum: SpectrumAnalyzer.Configuration
        public var normalizer: Normalizer.Configuration
        /// The detector of the beats handed out. Its flux is read against the loudness reference.
        public var onset: OnsetDetector.Configuration
        /// The detector of the drama's beats. Its flux is read against the bass reference.
        public var dramaOnset: OnsetDetector.Configuration
        public var drama: DramaMeter.Configuration
        public var voiceGate: VoiceGate.Configuration
        /// Seconds. The window the sound classifier listens in. The extractor does not use it: it
        /// rides here so that it reaches the listening side as the other analysis values do.
        public var voiceWindow: Double

        public init(
            hopSize: Int = 512,
            spectrum: SpectrumAnalyzer.Configuration = .init(),
            normalizer: Normalizer.Configuration = .init(),
            onset: OnsetDetector.Configuration = .init(minimumFlux: 0.03, fullFlux: 0.25),
            dramaOnset: OnsetDetector.Configuration = .init(),
            drama: DramaMeter.Configuration = .init(),
            voiceGate: VoiceGate.Configuration = .init(),
            voiceWindow: Double = 1.0
        ) {
            self.hopSize = hopSize
            self.spectrum = spectrum
            self.normalizer = normalizer
            self.onset = onset
            self.dramaOnset = dramaOnset
            self.drama = drama
            self.voiceGate = voiceGate
            self.voiceWindow = voiceWindow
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

    /// The sound classifier's latest confidence that it hears singing, held until the next is set.
    public var voiceConfidence: Float = 0
    /// Whether the voice is analysed. Off, `voice` and `singing` read 0 and the voice gate is closed.
    public var isVoiceEnabled = true {
        didSet {
            guard !isVoiceEnabled else { return }
            voiceGate.reset()
            latest.voice = 0
            latest.singing = 0
        }
    }

    private var framer: HopFramer
    private let analyzer: SpectrumAnalyzer
    private var normalizer: Normalizer
    private var onset: OnsetDetector
    private var dramaOnset: OnsetDetector
    private var dramaMeter: DramaMeter
    /// The side signal's framer and analyser, in step with the mono ones.
    private var sideFramer: HopFramer
    private let sideAnalyzer: SpectrumAnalyzer
    private var voiceBand: VoiceBand
    private var voiceGate: VoiceGate
    /// A window of zeros: the side of samples given without one. Allocated here, so that `process`
    /// allocates nothing.
    private let zeros: UnsafeMutableBufferPointer<Float>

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
        dramaOnset = OnsetDetector(
            hopDuration: hopDuration,
            binCount: analyzer.bassBins.count,
            configuration: configuration.dramaOnset
        )
        dramaMeter = DramaMeter(hopDuration: hopDuration, configuration: configuration.drama)
        sideFramer = HopFramer(windowSize: configuration.spectrum.windowSize, hopSize: configuration.hopSize)
        sideAnalyzer = SpectrumAnalyzer(sampleRate: sampleRate, configuration: configuration.spectrum)
        voiceBand = VoiceBand(
            sampleRate: sampleRate,
            windowSize: configuration.spectrum.windowSize,
            hopDuration: hopDuration,
            referenceHalfLife: configuration.normalizer.referenceHalfLife,
            window: configuration.normalizer.window
        )
        voiceGate = VoiceGate(hopDuration: hopDuration, configuration: configuration.voiceGate)
        zeros = .allocate(capacity: configuration.spectrum.windowSize)
        zeros.initialize(repeating: 0)
    }

    deinit {
        zeros.deallocate()
    }

    /// Takes mono samples and the side samples of the same frames, in chunks of any size, and
    /// analyses every hop they complete. Without `side` the side is zeros. The mono features do not
    /// depend on the side.
    public func process(_ samples: UnsafeBufferPointer<Float>, side: UnsafeBufferPointer<Float>? = nil) {
        if let side {
            precondition(side.count == samples.count, "the side must hold as many samples as the mono")
        }
        // In pieces that each complete at most one frame, the side's first, so that each mono hop
        // finds the side spectrum of the same frame.
        var taken = 0
        while taken < samples.count {
            let count = min(samples.count - taken, framer.samplesToNextFrame)
            let range = taken ..< taken + count
            let sidePiece = side.map { UnsafeBufferPointer(rebasing: $0[range]) }
                ?? UnsafeBufferPointer(UnsafeMutableBufferPointer(rebasing: zeros[0 ..< count]))
            sideFramer.append(sidePiece) { frame in
                _ = sideAnalyzer.analyze(frame)
            }
            framer.append(UnsafeBufferPointer(rebasing: samples[range])) { frame in
                analyzeHop(frame)
            }
            taken += count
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
        sideFramer.reset()
        onset.reset()
        dramaOnset.reset()
    }

    private func analyzeHop(_ frame: UnsafeBufferPointer<Float>) {
        let spectrum = analyzer.analyze(frame)
        let normalized = normalizer.process(spectrum)
        // The flux is read against the references after this hop's update, so it scales with the
        // volume exactly as the bins do.
        let loudnessPower = pow(10, normalizer.references.level / 10)
        let bassPower = pow(10, normalizer.references.bass / 10)
        let (beat, dramaBeat) = analyzer.withPowerSpectrum { bins in
            let bass = UnsafeBufferPointer(rebasing: bins[analyzer.bassBins])
            return (
                onset.process(bins: bass, referencePower: loudnessPower, isSilent: normalized.isSilent),
                dramaOnset.process(bins: bass, referencePower: bassPower, isSilent: normalized.isSilent)
            )
        }
        let drama = dramaMeter.process(level: normalized.level, beat: dramaBeat, isSilent: normalized.isSilent)

        let centre = analyzer.withPowerSpectrum { mid in
            sideAnalyzer.withPowerSpectrum { side in
                voiceBand.process(mid: mid, side: side, isSilent: normalized.isSilent)
            }
        }
        var voice: Float = 0
        var singing: Float = 0
        if isVoiceEnabled {
            // In silence the gate hears no singing, whatever the classifier last said.
            let open = voiceGate.process(confidence: normalized.isSilent ? 0 : voiceConfidence)
            voice = normalized.isSilent ? 0 : centre * open
            singing = voiceConfidence
        }

        latest = AudioFeatures(
            level: normalized.level,
            bass: normalized.bass,
            ownBass: normalized.ownBass,
            mid: normalized.mid,
            high: normalized.high,
            beat: 0,
            drama: drama,
            isSilent: normalized.isSilent,
            voice: voice,
            singing: singing
        )
        pendingBeat = max(pendingBeat, beat)
        hopCount += 1
    }
}
