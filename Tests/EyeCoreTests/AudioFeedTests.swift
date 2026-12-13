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

/// `count` samples of a full-scale 100 Hz sine from sample `start`, made in Double and rounded to Float.
private func tone(from start: Int = 0, count: Int) -> [Float] {
    (start ..< start + count).map { n in Float(sin(2 * Double.pi * 100 * Double(n) / sampleRate)) }
}

/// The `k`-th chunk of the tone.
private func toneChunk(_ k: Int) -> [Float] {
    tone(from: k * chunk, count: chunk)
}

/// A started feed after 94 chunks of the tone, each written and read at `(k + 1) * dt`: 91 hops.
/// Returns the feed and the time of its last read.
private func feedAfterOneSecondOfTone() -> (feed: AudioFeed, time: Double) {
    let feed = AudioFeed(ring: RingBuffer())
    feed.start(sampleRate: sampleRate, at: 0)
    var time = 0.0
    for k in 0 ..< 94 {
        push(toneChunk(k), to: feed.ring)
        time = Double(k + 1) * dt
        _ = feed.read(at: time)
    }
    return (feed, time)
}

private func allFinite(_ features: AudioFeatures) -> Bool {
    [features.level, features.bass, features.mid, features.high, features.beat, features.drama].allSatisfy(\.isFinite)
}

// MARK: Tests

@Test func feedIsSilentBeforeAnyStart() {
    let feed = AudioFeed(ring: RingBuffer())
    #expect(feed.read(at: 0) == .silent)
    #expect(feed.hopCount == 0)
    #expect(feed.sampleRate == nil)
}

@Test func feedGivesWhatTheExtractorGives() {
    // A 1 kHz bed with a kick every 0.5 s from 0.25 s, each lasting 0.6 s, for 5 s.
    let n = Int(5 * sampleRate)
    var signal = (0 ..< n).map { i in 0.4 * sin(2 * Double.pi * 1000 * Double(i) / sampleRate) }
    var kickStart = 0.25
    while kickStart < 5 {
        let i0 = Int((kickStart * sampleRate).rounded())
        for i in i0 ..< min(n, i0 + Int(0.6 * sampleRate)) {
            let u = Double(i - i0) / sampleRate
            signal[i] += 0.3 * exp(-u / 0.08) * sin(2 * Double.pi * 60 * u)
        }
        kickStart += 0.5
    }
    let samples = signal.map(Float.init)

    let feed = AudioFeed(ring: RingBuffer())
    let twin = FeatureExtractor(sampleRate: sampleRate)
    feed.start(sampleRate: sampleRate, at: 0)
    var sawBeat = false
    var k = 0
    samples.withUnsafeBufferPointer { all in
        var start = 0
        while start < all.count {
            let piece = UnsafeBufferPointer(rebasing: all[start ..< min(start + chunk, all.count)])
            feed.ring.write(piece)
            let read = feed.read(at: Double(k + 1) * dt)
            twin.process(piece)
            #expect(read == twin.take())
            sawBeat = sawBeat || read.beat > 0
            start += chunk
            k += 1
        }
    }
    #expect(feed.hopCount == twin.hopCount)
    #expect(sawBeat)
}

@Test func aDropDiscardsTheBufferAndResetsTheAnalysis() {
    let feed = AudioFeed(ring: RingBuffer())
    feed.start(sampleRate: sampleRate, at: 0)
    var time = 0.0
    var reads: [AudioFeatures] = []
    for k in 0 ..< 20 {
        push(toneChunk(k), to: feed.ring)
        time += dt
        _ = feed.read(at: time)
    }
    #expect(feed.hopCount == 17)

    // The ring takes 16 384 of these and drops the rest.
    push(tone(from: 20 * chunk, count: 20_000), to: feed.ring)
    #expect(feed.ring.droppedFrames > 0)
    time += dt
    reads.append(feed.read(at: time))
    #expect(feed.ring.availableToRead == 0)
    #expect(feed.hopCount == 17)

    // A full window is needed again: three chunks give no hop, the fourth gives one.
    for k in 0 ..< 4 {
        push(tone(from: 20 * chunk + 20_000 + k * chunk, count: chunk), to: feed.ring)
        time += dt
        reads.append(feed.read(at: time))
        #expect(feed.hopCount == (k < 3 ? 17 : 18))
    }
    #expect(reads.allSatisfy { $0.beat == 0 })
}

@Test func aShortGapFeedsNothing() {
    let (feed, time) = feedAfterOneSecondOfTone()
    #expect(feed.hopCount == 91)
    _ = feed.read(at: time + 0.1)
    #expect(feed.hopCount == 91)
}

@Test func aLongerGapFeedsSilence() {
    let (feed, time) = feedAfterOneSecondOfTone()
    _ = feed.read(at: time + 0.2)
    // 0.2 s is 9600 samples of silence: 18 more hops.
    #expect(feed.hopCount == 109)

    var reads: [AudioFeatures] = []
    for i in 1 ... 60 {
        reads.append(feed.read(at: time + 0.2 + Double(i) / 60))
    }
    #expect(reads.allSatisfy { $0.beat == 0 })
    #expect(reads.last?.isSilent == true)
}

@Test func silenceForALongStallIsCapped() {
    let (feed, time) = feedAfterOneSecondOfTone()
    _ = feed.read(at: time + 100)
    // One second of silence, not a hundred.
    #expect(feed.hopCount == 184)
    _ = feed.read(at: time + 100.5)
    #expect(feed.hopCount == 231)
}

@Test func soundAfterAGapIsHeardAgain() {
    let (feed, time) = feedAfterOneSecondOfTone()
    var now = time + 0.2
    var last = feed.read(at: now)
    for i in 1 ... 60 {
        now = time + 0.2 + Double(i) / 60
        last = feed.read(at: now)
    }
    #expect(last.isSilent)

    var k = 0
    while last.isSilent, k < 200 {
        push(toneChunk(k), to: feed.ring)
        now += dt
        last = feed.read(at: now)
        k += 1
    }
    #expect(!last.isSilent)
}

@Test func aRestartAtTheSameRateKeepsTheAnalysis() {
    let (feed, time) = feedAfterOneSecondOfTone()
    push(tone(count: 1000), to: feed.ring)
    feed.start(sampleRate: sampleRate, at: time)
    #expect(feed.ring.availableToRead == 0)
    #expect(feed.hopCount == 91)
    #expect(feed.sampleRate == 48000)

    var now = time
    for k in 0 ..< 4 {
        push(toneChunk(k), to: feed.ring)
        now += dt
        let read = feed.read(at: now)
        #expect(feed.hopCount == (k < 3 ? 91 : 92))
        if k == 3 {
            #expect(read.beat == 0)
        }
    }
}

@Test func aRestartAtANewRateStartsTheAnalysisOver() {
    let (feed, time) = feedAfterOneSecondOfTone()
    feed.start(sampleRate: 44100, at: time)
    #expect(feed.sampleRate == 44100)
    #expect(feed.hopCount == 0)

    var now = time
    for k in 0 ..< 4 {
        push(toneChunk(k), to: feed.ring)
        now += dt
        _ = feed.read(at: now)
    }
    #expect(feed.hopCount == 1)
}

@Test func oddTimesDoNotTrap() {
    let (feed, time) = feedAfterOneSecondOfTone()
    #expect(allFinite(feed.read(at: .nan)))
    #expect(allFinite(feed.read(at: time - 5)))
    push(toneChunk(94), to: feed.ring)
    #expect(allFinite(feed.read(at: .nan)))
    #expect(allFinite(feed.read(at: time - 10)))
}
