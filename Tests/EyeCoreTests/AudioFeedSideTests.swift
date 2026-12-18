import EyeCore
import Foundation
import Testing

// MARK: Helpers

private let sampleRate = 48000.0
/// The chunk the tests write between reads, and the time it lasts.
private let chunk = 512
private let dt = 512.0 / 48000

/// Writes `values` into `ring` and returns how many were accepted.
@discardableResult
private func push(_ values: [Float], to ring: RingBuffer) -> Int {
    values.withUnsafeBufferPointer { ring.write($0) }
}

/// The `k`-th chunk of a centred tone at 700 Hz with a tone at 1900 Hz in the left channel only,
/// as its mono and side signals.
private func stereoChunk(_ k: Int) -> (mono: [Float], side: [Float]) {
    let range = k * chunk ..< (k + 1) * chunk
    let centre = range.map { n in 0.3 * sin(2 * Double.pi * 700 * Double(n) / sampleRate) }
    let left = range.map { n in 0.6 * sin(2 * Double.pi * 1900 * Double(n) / sampleRate) }
    let mono = zip(centre, left).map { Float($0 + 0.5 * $1) }
    let side = left.map { Float(0.5 * $0) }
    return (mono, side)
}

/// A started feed on a mono ring and a side ring, with the classifier's confidence at 1.
private func stereoFeed(capacity: Int = 16_384) -> AudioFeed {
    let feed = AudioFeed(ring: RingBuffer(capacity: capacity), sideRing: RingBuffer(capacity: capacity))
    feed.voiceConfidence = 1
    feed.start(sampleRate: sampleRate, at: 0)
    return feed
}

/// Writes chunk `k` as the tap does, the side first, and reads at `(k + 1) * dt`.
private func play(_ k: Int, into feed: AudioFeed) -> AudioFeatures {
    let (mono, side) = stereoChunk(k)
    if let sideRing = feed.sideRing {
        push(side, to: sideRing)
    }
    push(mono, to: feed.ring)
    return feed.read(at: Double(k + 1) * dt)
}

// MARK: Tests

@Test func theTwoRingsAreReadInStep() {
    let feed = stereoFeed()
    let twin = FeatureExtractor(sampleRate: sampleRate)
    twin.voiceConfidence = 1
    var sawVoice = false
    for k in 0 ..< 300 {
        let read = play(k, into: feed)
        let (mono, side) = stereoChunk(k)
        mono.withUnsafeBufferPointer { mono in
            side.withUnsafeBufferPointer { side in twin.process(mono, side: side) }
        }
        #expect(read == twin.take(), "chunk \(k)")
        sawVoice = sawVoice || read.voice > 0.3
        #expect(feed.ring.availableToRead == 0)
        #expect(feed.sideRing?.availableToRead == 0)
    }
    #expect(sawVoice)
    #expect(feed.hopCount == twin.hopCount)
}

@Test func withoutASideRingTheSideIsZeros() {
    let feed = AudioFeed(ring: RingBuffer())
    #expect(feed.sideRing == nil)
    feed.voiceConfidence = 1
    feed.start(sampleRate: sampleRate, at: 0)
    let twin = FeatureExtractor(sampleRate: sampleRate)
    twin.voiceConfidence = 1
    let zeros = [Float](repeating: 0, count: chunk)
    var sawVoice = false
    for k in 0 ..< 200 {
        let read = play(k, into: feed)
        let (mono, _) = stereoChunk(k)
        mono.withUnsafeBufferPointer { mono in
            zeros.withUnsafeBufferPointer { zeros in twin.process(mono, side: zeros) }
        }
        #expect(read == twin.take(), "chunk \(k)")
        sawVoice = sawVoice || read.voice > 0.9
    }
    // With no side, everything is in the centre.
    #expect(sawVoice)
}

@Test(arguments: [false, true])
func droppedFramesInEitherRingResetBoth(inTheSide: Bool) throws {
    let feed = stereoFeed(capacity: 4096)
    let sideRing = try #require(feed.sideRing)
    for k in 0 ..< 20 {
        _ = play(k, into: feed)
    }
    let hops = feed.hopCount
    #expect(hops > 0)

    // One ring overflows; both hold something when the feed next reads.
    let overflowing = inTheSide ? sideRing : feed.ring
    let other = inTheSide ? feed.ring : sideRing
    push([Float](repeating: 0.1, count: 5000), to: overflowing)
    push([Float](repeating: 0.1, count: 1000), to: other)
    #expect(overflowing.droppedFrames > 0)

    let read = feed.read(at: 21 * dt)
    #expect(feed.ring.availableToRead == 0)
    #expect(sideRing.availableToRead == 0)
    #expect(feed.hopCount == hops)
    #expect(feed.soundTiming == nil)
    #expect(!read.voice.isNaN)

    // Then the stream carries on, in step again.
    for k in 21 ..< 40 {
        _ = play(k, into: feed)
    }
    #expect(feed.hopCount > hops)
    #expect(feed.ring.availableToRead == 0)
    #expect(sideRing.availableToRead == 0)
}

@Test func aSideRingThatCannotKeepUpResetsBoth() throws {
    let feed = stereoFeed()
    let sideRing = try #require(feed.sideRing)
    for k in 0 ..< 20 {
        _ = play(k, into: feed)
    }
    let hops = feed.hopCount

    // The mono ring has a chunk whose side has not arrived: as when a read lands between the
    // callback's two writes after a discard.
    let (mono, side) = stereoChunk(20)
    push(Array(side.prefix(100)), to: sideRing)
    push(mono, to: feed.ring)
    _ = feed.read(at: 21 * dt)
    #expect(feed.hopCount == hops)
    #expect(feed.ring.availableToRead == 0)
    #expect(sideRing.availableToRead == 0)
    #expect(feed.soundTiming == nil)
}

@Test func startDiscardsBothRings() throws {
    let feed = AudioFeed(ring: RingBuffer(), sideRing: RingBuffer())
    let sideRing = try #require(feed.sideRing)
    push([Float](repeating: 0.5, count: 3000), to: feed.ring)
    push([Float](repeating: 0.5, count: 3000), to: sideRing)
    feed.start(sampleRate: sampleRate, at: 0)
    #expect(feed.ring.availableToRead == 0)
    #expect(sideRing.availableToRead == 0)
}

@Test func theSamplesReadAreHandedOnAndMadeUpSilenceIsNot() {
    let feed = stereoFeed()
    var handed: [Float] = []
    feed.onSamples = { handed.append(contentsOf: $0) }
    var written: [Float] = []
    for k in 0 ..< 10 {
        _ = play(k, into: feed)
        written += stereoChunk(k).mono
    }
    #expect(handed == written)

    // A second with nothing written: the feed makes up silence, and hands nothing on.
    let hops = feed.hopCount
    _ = feed.read(at: 10 * dt + 1)
    #expect(feed.hopCount > hops)
    #expect(handed == written)

    // Without a side ring too, and with a chunk larger than the feed reads at once.
    let mono = AudioFeed(ring: RingBuffer())
    mono.start(sampleRate: sampleRate, at: 0)
    var monoHanded: [Float] = []
    mono.onSamples = { monoHanded.append(contentsOf: $0) }
    let long = (0 ..< 6000).map { Float($0) / 6000 }
    push(long, to: mono.ring)
    _ = mono.read(at: 0.2)
    #expect(monoHanded == long)
}

@Test func theVoicesSwitchAndConfidenceOutliveANewAnalysis() {
    let feed = stereoFeed()
    feed.voiceConfidence = 0.7
    feed.isVoiceEnabled = false
    for k in 0 ..< 50 {
        let read = play(k, into: feed)
        #expect(read.voice == 0 && read.singing == 0, "chunk \(k)")
    }

    // A new configuration, then a new rate: each makes a new analysis, which keeps both.
    var configuration = FeatureExtractor.Configuration()
    configuration.voiceGate.openAt = 0.5
    feed.reconfigure(configuration)
    for k in 50 ..< 100 {
        #expect(play(k, into: feed).singing == 0, "chunk \(k)")
    }
    feed.isVoiceEnabled = true
    var last = AudioFeatures.silent
    for k in 100 ..< 200 {
        last = play(k, into: feed)
    }
    #expect(last.singing == 0.7)
    #expect(last.voice > 0.3)

    feed.start(sampleRate: 44100, at: 200 * dt)
    for k in 200 ..< 300 {
        last = play(k, into: feed)
    }
    #expect(last.singing == 0.7)
    #expect(last.voice > 0.3)
}
