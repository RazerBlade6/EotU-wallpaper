import EyeCore
import Testing

// MARK: Delays

private let timing = SoundTiming(soundTime: 10, windowCentre: 0.02, hop: 0.01)

@Test func delaysAddTheWindowCentreAndTheHop() throws {
    let delays = try #require(timing.delays(shownAt: 10.03))
    #expect(abs(delays.steady - 0.05) <= 1e-12)
    #expect(abs(delays.beat - 0.06) <= 1e-12)
}

@Test func delaysAtTheSoundTimeAreTheWindowCentre() throws {
    let delays = try #require(timing.delays(shownAt: 10))
    #expect(abs(delays.steady - 0.02) <= 1e-12)
}

@Test func delaysOutOfRangeAreNil() {
    #expect(timing.delays(shownAt: 9.99) == nil)
    #expect(timing.delays(shownAt: 12.5) == nil)
    #expect(timing.delays(shownAt: .nan) == nil)
}

// MARK: The feed's timing

private let sampleRate = 48000.0

/// Writes `count` zeros to `ring`, stamped with `time` if given.
private func write(_ count: Int, to ring: RingBuffer, at time: Double? = nil) {
    let zeros = [Float](repeating: 0, count: count)
    zeros.withUnsafeBufferPointer { _ = ring.write($0, at: time) }
}

@Test func theFeedHasNoTimingBeforeAStreamOrARead() {
    let feed = AudioFeed(ring: RingBuffer())
    #expect(feed.soundTiming == nil)
    _ = feed.read(at: 0)
    #expect(feed.soundTiming == nil)
    feed.start(sampleRate: sampleRate, at: 0)
    #expect(feed.soundTiming == nil)
}

@Test func theFeedsTimingFollowsTheStamps() throws {
    let feed = AudioFeed(ring: RingBuffer())
    feed.start(sampleRate: sampleRate, at: 0)

    // One full window, stamped: nothing pending, and the stamp covers exactly the analysed samples.
    write(2048, to: feed.ring, at: 100.0)
    _ = feed.read(at: 0.01)
    let first = try #require(feed.soundTiming)
    #expect(abs(first.soundTime - 100.0) <= 1e-9)
    #expect(abs(first.windowCentre - 1024.0 / 48000) <= 1e-12)
    #expect(abs(first.hop - 512.0 / 48000) <= 1e-12)

    // 300 more, pending, with no new hop: the newest analysed sample is 300 before the stamp.
    write(300, to: feed.ring, at: 100.01)
    _ = feed.read(at: 0.02)
    let second = try #require(feed.soundTiming)
    #expect(abs(second.soundTime - (100.01 - 300.0 / 48000)) <= 1e-9)

    // 212 more complete a hop, with nothing pending.
    write(212, to: feed.ring, at: 100.02)
    _ = feed.read(at: 0.03)
    let third = try #require(feed.soundTiming)
    #expect(abs(third.soundTime - 100.02) <= 1e-9)
}

@Test func unstampedSamplesGiveNoTiming() {
    let feed = AudioFeed(ring: RingBuffer())
    feed.start(sampleRate: sampleRate, at: 0)
    write(2048, to: feed.ring)
    _ = feed.read(at: 0.01)
    #expect(feed.hopCount == 1)
    #expect(feed.soundTiming == nil)
}

@Test func silenceAndANewStartClearTheTiming() {
    let feed = AudioFeed(ring: RingBuffer())
    feed.start(sampleRate: sampleRate, at: 0)
    write(2048, to: feed.ring, at: 100.0)
    _ = feed.read(at: 1)
    #expect(feed.soundTiming != nil)

    // No samples for longer than `silenceAfter`: the feed feeds itself silence.
    _ = feed.read(at: 1 + 2 * AudioFeed.silenceAfter)
    #expect(feed.soundTiming == nil)

    write(2048, to: feed.ring, at: 101.0)
    _ = feed.read(at: 2)
    write(512, to: feed.ring, at: 101.1)
    _ = feed.read(at: 2.01)
    #expect(feed.soundTiming != nil)
    feed.start(sampleRate: sampleRate, at: 3)
    #expect(feed.soundTiming == nil)
}

@Test func aBrokenStreamClearsTheTiming() {
    let ring = RingBuffer(capacity: 4096)
    let feed = AudioFeed(ring: ring)
    feed.start(sampleRate: sampleRate, at: 0)
    write(2048, to: ring, at: 100.0)
    _ = feed.read(at: 0.01)
    #expect(feed.soundTiming != nil)

    // More than the ring holds, without a read: frames are dropped.
    write(4096 + 100, to: ring, at: 100.1)
    #expect(ring.droppedFrames > 0)
    _ = feed.read(at: 0.02)
    #expect(feed.soundTiming == nil)
}
