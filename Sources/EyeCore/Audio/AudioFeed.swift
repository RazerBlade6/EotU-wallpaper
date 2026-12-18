/// Reads the ring buffer into the analysis once per frame.
///
/// It is the ring's one reader, and the side ring's, if it has one. Samples go to a
/// `FeatureExtractor` as they arrive; when none have arrived for a while, the time without them is
/// fed as silence, so that a tap that stops calling back (as one can when nothing plays) reads as
/// silence rather than as the last sound held.
///
/// The side ring holds the side signal frame for frame with the mono ring, and its writer writes it
/// first, so the mono ring is always read first: each chunk read from it is matched by as many
/// frames read from the side ring. Without a side ring the side is zeros, and silence made up is
/// zeros for both. A side ring that cannot supply as many frames breaks the stream, as dropped
/// frames in either ring do.
///
/// Not `Sendable` and not isolated to an actor: one thread (the main thread) owns a feed and calls it.
public final class AudioFeed {
    /// Seconds without new samples before the analysis is fed silence instead.
    public static let silenceAfter = 0.15
    /// The most silence, in seconds, fed in one read, so a long stall is not replayed.
    public static let maximumCatchUp = 1.0

    /// The frames moved per ring read and per chunk of silence.
    private static let scratchSize = 4096

    public let ring: RingBuffer
    /// The side samples, frame for frame with `ring`; `nil` when there are none, and the side is zeros.
    public let sideRing: RingBuffer?
    public private(set) var configuration: FeatureExtractor.Configuration
    /// The running stream's sample rate; nil before the first start.
    public private(set) var sampleRate: Double?
    /// Hops analysed by the current extractor; 0 before the first start.
    public var hopCount: Int { extractor?.hopCount ?? 0 }
    /// When the sound behind the last read's analysis arrived, by the ring's stamps, set by each
    /// `read(at:)`. `nil` before a stream has started, after a start, when the last read found the
    /// stream broken or fed silence, and when the stamps do not cover the analysed samples.
    public private(set) var soundTiming: SoundTiming?

    /// The sound classifier's latest confidence that it hears singing, handed to the analysis and
    /// held until the next is set.
    public var voiceConfidence: Float = 0 {
        didSet { extractor?.voiceConfidence = voiceConfidence }
    }
    /// Whether the analysis follows the voice; handed to it.
    public var isVoiceEnabled = true {
        didSet { extractor?.isVoiceEnabled = isVoiceEnabled }
    }
    /// Called with each chunk of mono samples read from the ring, once it has been analysed; not with
    /// silence made up. The pointer is valid only during the call.
    public var onSamples: ((UnsafeBufferPointer<Float>) -> Void)?

    private var extractor: FeatureExtractor?
    /// `ring.droppedFrames` as last seen; a change means the stream broke.
    private var lastDropped: UInt64 = 0
    /// `sideRing.droppedFrames` as last seen, 0 without a side ring; a change means the stream broke.
    private var lastSideDropped: UInt64 = 0
    /// When samples last arrived, or the stream last began.
    private var lastSampleTime = 0.0
    /// The time up to which the analysis has been fed, with samples or with silence.
    private var accountedTime = 0.0

    /// Allocated here, so that `read(at:)` allocates nothing.
    private let scratch: UnsafeMutableBufferPointer<Float>
    private let sideScratch: UnsafeMutableBufferPointer<Float>
    private let zeros: UnsafeMutableBufferPointer<Float>

    public init(
        ring: RingBuffer,
        sideRing: RingBuffer? = nil,
        configuration: FeatureExtractor.Configuration = .init()
    ) {
        self.ring = ring
        self.sideRing = sideRing
        self.configuration = configuration
        scratch = .allocate(capacity: Self.scratchSize)
        scratch.initialize(repeating: 0)
        sideScratch = .allocate(capacity: Self.scratchSize)
        sideScratch.initialize(repeating: 0)
        zeros = .allocate(capacity: Self.scratchSize)
        zeros.initialize(repeating: 0)
    }

    deinit {
        scratch.deallocate()
        sideScratch.deallocate()
        zeros.deallocate()
    }

    /// A new stream begins: the tap was started or rebuilt.
    ///
    /// Whatever the ring holds is from before, so it is dropped. At the same rate the analysis is
    /// only reset, keeping what it has learnt of the level; at a new rate it starts over, since that
    /// adaptation was made at the old rate.
    public func start(sampleRate: Double, at time: Double) {
        discardBoth()
        if let extractor, sampleRate == self.sampleRate {
            extractor.reset()
        } else {
            extractor = makeExtractor(sampleRate: sampleRate)
        }
        self.sampleRate = sampleRate
        lastSampleTime = time
        accountedTime = time
        soundTiming = nil
    }

    /// Changes the analysis's configuration. Nothing happens if it is the same as the current one.
    ///
    /// Once a stream has started, the analysis starts over with the new configuration at the same
    /// rate, and has to learn the level again; the ring and the feed's times are left as they are.
    /// Before that, the configuration is only kept for the first start.
    public func reconfigure(_ configuration: FeatureExtractor.Configuration) {
        guard configuration != self.configuration else { return }
        self.configuration = configuration
        if let sampleRate {
            extractor = makeExtractor(sampleRate: sampleRate)
        }
    }

    /// A new analysis at `sampleRate` with the configuration, given the voice's confidence and switch.
    private func makeExtractor(sampleRate: Double) -> FeatureExtractor {
        let extractor = FeatureExtractor(sampleRate: sampleRate, configuration: configuration)
        extractor.voiceConfidence = voiceConfidence
        extractor.isVoiceEnabled = isVoiceEnabled
        return extractor
    }

    /// Drops what both rings hold, the mono ring's first, and takes their dropped counts as seen.
    ///
    /// The writer writes the side first, so a callback caught between its two writes can leave the
    /// mono ring holding frames whose side was discarded here, but never the other way round; the
    /// side ring then cannot match the next read, which breaks the stream again until both agree.
    private func discardBoth() {
        ring.discardAll()
        sideRing?.discardAll()
        lastDropped = ring.droppedFrames
        lastSideDropped = sideRing?.droppedFrames ?? 0
    }

    /// The stream is broken: what is buffered is stale, and nothing more is analysed this read.
    private func breakStream(at time: Double, _ extractor: FeatureExtractor) -> AudioFeatures {
        discardBoth()
        extractor.reset()
        lastSampleTime = time
        accountedTime = time
        soundTiming = nil
        return extractor.take()
    }

    /// Drains the ring into the analysis and returns the features; call once per frame.
    ///
    /// `time` is any monotonic clock in seconds.
    public func read(at time: Double) -> AudioFeatures {
        guard let extractor, let sampleRate else {
            soundTiming = nil
            return .silent
        }

        if ring.droppedFrames != lastDropped || (sideRing?.droppedFrames ?? 0) != lastSideDropped {
            return breakStream(at: time, extractor)
        }

        var readAny = false
        while true {
            let count = ring.read(into: scratch)
            guard count > 0 else { break }
            let samples = UnsafeBufferPointer(rebasing: scratch[0 ..< count])
            let side: UnsafeBufferPointer<Float>
            if let sideRing {
                let sideCount = sideRing.read(into: UnsafeMutableBufferPointer(rebasing: sideScratch[0 ..< count]))
                guard sideCount == count else { return breakStream(at: time, extractor) }
                side = UnsafeBufferPointer(rebasing: sideScratch[0 ..< count])
            } else {
                side = UnsafeBufferPointer(rebasing: zeros[0 ..< count])
            }
            extractor.process(samples, side: side)
            onSamples?(samples)
            readAny = true
        }
        var fedSilence = false
        if readAny {
            lastSampleTime = time
            accountedTime = time
        } else if time.isFinite, time - lastSampleTime >= Self.silenceAfter {
            // The first such read feeds the whole gap since the last samples; later ones feed the
            // time since the read before.
            let owed = min(time - accountedTime, Self.maximumCatchUp)
            var remaining = owed > 0 ? Int(owed * sampleRate) : 0
            while remaining > 0 {
                let count = min(remaining, zeros.count)
                let silence = UnsafeBufferPointer(rebasing: zeros[0 ..< count])
                extractor.process(silence, side: silence)
                remaining -= count
            }
            accountedTime = time
            fedSilence = true
        }
        soundTiming = fedSilence ? nil : Self.soundTiming(
            ring: ring,
            pending: extractor.samplesSinceLastHop,
            sampleRate: sampleRate,
            configuration: configuration
        )
        return extractor.take()
    }

    /// When the newest analysed sample arrived: the latest stamp moved back by the samples written
    /// after that sample, at the stream's rate. So a sample counts as arriving when it would have
    /// arrived had it been delivered the moment it was captured. `nil` without a hop analysed since
    /// the analysis began or was reset, without a stamp, or when the stamp is older than that sample.
    private static func soundTiming(
        ring: RingBuffer,
        pending: Int?,
        sampleRate: Double,
        configuration: FeatureExtractor.Configuration
    ) -> SoundTiming? {
        guard let pending, let stamp = ring.latestArrival else { return nil }
        let totalRead = ring.totalRead
        // More pending than ever read can only come of silence the feed made up; it would underflow.
        guard UInt64(pending) <= totalRead else { return nil }
        let analysed = totalRead - UInt64(pending)
        guard stamp.written >= analysed else { return nil }
        return SoundTiming(
            soundTime: stamp.time - Double(stamp.written - analysed) / sampleRate,
            windowCentre: Double(configuration.spectrum.windowSize) / 2 / sampleRate,
            hop: Double(configuration.hopSize) / sampleRate
        )
    }
}
