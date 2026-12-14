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

/// The `k`-th chunk of a full-scale 100 Hz sine, made in Double and rounded to Float.
private func toneChunk(_ k: Int) -> [Float] {
    (k * chunk ..< (k + 1) * chunk).map { n in Float(sin(2 * Double.pi * 100 * Double(n) / sampleRate)) }
}

/// Writes chunks `range` of the tone to each feed's ring, reading each feed after each chunk at
/// `(k + 1) * dt`, and returns each feed's reads.
private func play(_ range: Range<Int>, into feeds: [AudioFeed]) -> [[AudioFeatures]] {
    var reads = [[AudioFeatures]](repeating: [], count: feeds.count)
    for k in range {
        for (index, feed) in feeds.enumerated() {
            push(toneChunk(k), to: feed.ring)
            reads[index].append(feed.read(at: Double(k + 1) * dt))
        }
    }
    return reads
}

private func allInUnitRange(_ features: AudioFeatures) -> Bool {
    [features.level, features.bass, features.mid, features.high, features.beat, features.drama]
        .allSatisfy { (0 ... 1).contains($0) }
}

/// The default analysis with the edge between the bass and the mid bands moved below the tone.
private var movedBands: FeatureExtractor.Configuration {
    var tuning = Tuning()
    tuning.bassToMid = 90
    return tuning.analysis
}

// MARK: Tests

@Test func reconfiguringWithTheSameConfigurationChangesNothing() {
    let touched = AudioFeed(ring: RingBuffer())
    let untouched = AudioFeed(ring: RingBuffer())
    touched.start(sampleRate: sampleRate, at: 0)
    untouched.start(sampleRate: sampleRate, at: 0)
    _ = play(0 ..< 50, into: [touched, untouched])

    touched.reconfigure(FeatureExtractor.Configuration())
    #expect(touched.configuration == FeatureExtractor.Configuration())
    let reads = play(50 ..< 150, into: [touched, untouched])
    #expect(reads[0] == reads[1])
    #expect(touched.hopCount == untouched.hopCount)
}

@Test func reconfiguringWithANewConfigurationChangesTheAnalysis() {
    let touched = AudioFeed(ring: RingBuffer())
    let untouched = AudioFeed(ring: RingBuffer())
    touched.start(sampleRate: sampleRate, at: 0)
    untouched.start(sampleRate: sampleRate, at: 0)
    _ = play(0 ..< 50, into: [touched, untouched])

    let configuration = movedBands
    #expect(configuration != FeatureExtractor.Configuration())
    touched.reconfigure(configuration)
    #expect(touched.configuration == configuration)
    #expect(touched.sampleRate == sampleRate)

    let reads = play(50 ..< 150, into: [touched, untouched])
    #expect(zip(reads[0], reads[1]).contains { $0 != $1 })
    #expect(reads[0].allSatisfy(allInUnitRange))
}

@Test func reconfiguringBeforeTheStartOnlyKeepsTheConfiguration() {
    let configuration = movedBands
    let feed = AudioFeed(ring: RingBuffer())
    push(toneChunk(0), to: feed.ring)
    feed.reconfigure(configuration)
    #expect(feed.configuration == configuration)
    #expect(feed.sampleRate == nil)
    #expect(feed.hopCount == 0)
    #expect(feed.ring.availableToRead == chunk)
    #expect(feed.read(at: 1) == .silent)

    // The first start uses it.
    let twin = AudioFeed(ring: RingBuffer(), configuration: configuration)
    feed.start(sampleRate: sampleRate, at: 0)
    twin.start(sampleRate: sampleRate, at: 0)
    let reads = play(0 ..< 100, into: [feed, twin])
    #expect(reads[0] == reads[1])
}
