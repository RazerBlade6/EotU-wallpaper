/// Reads the ring buffer into the analysis once per frame.
///
/// It is the ring's one reader. Samples go to a `FeatureExtractor` as they arrive; when none have
/// arrived for a while, the time without them is fed as silence, so that a tap that stops calling
/// back (as one can when nothing plays) reads as silence rather than as the last sound held.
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
    public private(set) var configuration: FeatureExtractor.Configuration
    /// The running stream's sample rate; nil before the first start.
    public private(set) var sampleRate: Double?
    /// Hops analysed by the current extractor; 0 before the first start.
    public var hopCount: Int { extractor?.hopCount ?? 0 }
    /// When the sound behind the last read's analysis arrived, by the ring's stamps, set by each
    /// `read(at:)`. `nil` before a stream has started, after a start, when the last read found the
    /// stream broken or fed silence, and when the stamps do not cover the analysed samples.
    public private(set) var soundTiming: SoundTiming?

    private var extractor: FeatureExtractor?
    /// `ring.droppedFrames` as last seen; a change means the stream broke.
    private var lastDropped: UInt64 = 0
    /// When samples last arrived, or the stream last began.
    private var lastSampleTime = 0.0
    /// The time up to which the analysis has been fed, with samples or with silence.
    private var accountedTime = 0.0

    /// Allocated here, so that `read(at:)` allocates nothing.
    private let scratch: UnsafeMutableBufferPointer<Float>
    private let zeros: UnsafeMutableBufferPointer<Float>

    public init(ring: RingBuffer, configuration: FeatureExtractor.Configuration = .init()) {
        self.ring = ring
        self.configuration = configuration
        scratch = .allocate(capacity: Self.scratchSize)
        scratch.initialize(repeating: 0)
        zeros = .allocate(capacity: Self.scratchSize)
        zeros.initialize(repeating: 0)
    }

    deinit {
        scratch.deallocate()
        zeros.deallocate()
    }

    /// A new stream begins: the tap was started or rebuilt.
    ///
    /// Whatever the ring holds is from before, so it is dropped. At the same rate the analysis is
    /// only reset, keeping what it has learnt of the level; at a new rate it starts over, since that
    /// adaptation was made at the old rate.
    public func start(sampleRate: Double, at time: Double) {
        ring.discardAll()
        lastDropped = ring.droppedFrames
        if let extractor, sampleRate == self.sampleRate {
            extractor.reset()
        } else {
            extractor = FeatureExtractor(sampleRate: sampleRate, configuration: configuration)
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
            extractor = FeatureExtractor(sampleRate: sampleRate, configuration: configuration)
        }
    }

    /// Drains the ring into the analysis and returns the features; call once per frame.
    ///
    /// `time` is any monotonic clock in seconds.
    public func read(at time: Double) -> AudioFeatures {
        guard let extractor, let sampleRate else {
            soundTiming = nil
            return .silent
        }

        let dropped = ring.droppedFrames
        if dropped != lastDropped {
            // The stream is broken: what is buffered is stale, and nothing is analysed this read.
            lastDropped = dropped
            ring.discardAll()
            extractor.reset()
            lastSampleTime = time
            accountedTime = time
            soundTiming = nil
            return extractor.take()
        }

        var readAny = false
        while true {
            let count = ring.read(into: scratch)
            guard count > 0 else { break }
            extractor.process(UnsafeBufferPointer(rebasing: scratch[0 ..< count]))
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
                extractor.process(UnsafeBufferPointer(rebasing: zeros[0 ..< count]))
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
