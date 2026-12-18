@testable import EyeOfTheUniverse
import EyeCore
import Foundation
import Testing

// Everything here runs against FakeTap, whose ring the tests write as the IOProc would, and a
// scheduler that only records work: no Core Audio, no timers, no waiting.

/// Holds scheduled work until a test fires it.
@MainActor
private final class FakeScheduler {
    private var work: [@MainActor () -> Void] = []

    func schedule(_ delay: Double, _ block: @escaping @MainActor () -> Void) {
        work.append(block)
    }

    /// Runs the oldest scheduled work.
    func fireNext() {
        guard !work.isEmpty else { return }
        work.removeFirst()()
    }
}

@MainActor
private final class Harness {
    let tap = FakeTap()
    let scheduler = FakeScheduler()
    var lines: [String] = []
    var time: Double = 100
    private(set) var controller: ListeningController!

    init(printsStats: Bool = true) {
        controller = ListeningController(
            tap: tap,
            printsStats: printsStats,
            output: { [unowned self] in self.lines.append($0) },
            now: { [unowned self] in self.time },
            schedule: { [unowned self] in self.scheduler.schedule($0, $1) }
        )
    }

    /// Writes `samples` to the tap's ring in 512-sample chunks, advancing the clock by each chunk's
    /// length and draining after each; `afterDrain` sees each chunk once it has been drained.
    func play(_ samples: [Float], afterDrain: (ArraySlice<Float>) -> Void = { _ in }) {
        var start = 0
        while start < samples.count {
            let piece = samples[start ..< min(start + 512, samples.count)]
            _ = piece.withUnsafeBufferPointer { tap.ring.write($0) }
            time += 512.0 / 48000
            controller.readFeatures()
            afterDrain(piece)
            start += 512
        }
    }
}

/// `count` samples of a full-scale 100 Hz sine at 48 kHz from sample `start`.
private func tone(from start: Int = 0, count: Int) -> [Float] {
    (start ..< start + count).map { n in Float(sin(2 * Double.pi * 100 * Double(n) / 48000)) }
}

// MARK: - Lines

@Test func featuresLineFormatting() {
    let sound = AudioFeatures(level: 0.82, bass: 0.40, mid: 0.77, high: 0.35, beat: 0, drama: 0.12, isSilent: false)
    #expect(ListeningController.statsLine(.features(.silent, beats: 0, strongest: 0)) == "audio: features silent")
    #expect(
        ListeningController.statsLine(.features(sound, beats: 2, strongest: 0.93))
            == "audio: features level 0.82, bass 0.40, mid 0.77, high 0.35, drama 0.12, singing 0.00, voice 0.00, "
            + "2 beats (strongest 0.93)"
    )
    #expect(
        ListeningController.statsLine(.features(sound, beats: 1, strongest: 0.5))
            == "audio: features level 0.82, bass 0.40, mid 0.77, high 0.35, drama 0.12, singing 0.00, voice 0.00, "
            + "1 beat (strongest 0.50)"
    )
    #expect(
        ListeningController.statsLine(.features(sound, beats: 0, strongest: 0))
            == "audio: features level 0.82, bass 0.40, mid 0.77, high 0.35, drama 0.12, singing 0.00, voice 0.00, "
            + "no beats"
    )
    var singing = sound
    singing.singing = 0.64
    singing.voice = 0.48
    #expect(
        ListeningController.statsLine(.features(singing, beats: 0, strongest: 0))
            == "audio: features level 0.82, bass 0.40, mid 0.77, high 0.35, drama 0.12, singing 0.64, voice 0.48, "
            + "no beats"
    )
}

// MARK: - Draining

@MainActor
@Test func drainingGivesWhatTheExtractorGives() {
    let harness = Harness()
    harness.controller.start()
    let twin = FeatureExtractor(sampleRate: 48000)
    harness.play(tone(count: 96000)) { piece in
        piece.withUnsafeBufferPointer { twin.process($0) }
        #expect(harness.controller.features == twin.take())
    }
    #expect(harness.controller.feed.hopCount == twin.hopCount)
}

@MainActor
@Test func featuresAreSilentWhileNotListening() {
    let harness = Harness()
    _ = tone(count: 512).withUnsafeBufferPointer { harness.tap.ring.write($0) }
    harness.controller.readFeatures()
    #expect(harness.controller.features == .silent)

    harness.controller.start()
    harness.play(tone(count: 48000))
    #expect(harness.controller.features != .silent)
    harness.controller.stop()
    #expect(harness.controller.features == .silent)

    harness.play(tone(count: 4096))
    #expect(harness.controller.features == .silent)
}

@MainActor
@Test func beatsAreCountedPerReading() {
    let harness = Harness()
    harness.controller.start()
    harness.lines = []

    harness.play([Float](repeating: 0, count: 24000) + tone(count: 48000))
    harness.controller.printReading()
    let first = harness.lines.last ?? ""
    #expect(first.hasPrefix("audio: features level"))
    #expect(first.hasSuffix(", 1 beat (strongest 1.00)"))

    harness.play(tone(from: 48000, count: 48000))
    harness.controller.printReading()
    let second = harness.lines.last ?? ""
    #expect(second.hasPrefix("audio: features level"))
    #expect(second.hasSuffix(", no beats"))
}

@MainActor
@Test func aRebuildRestartsTheFeed() {
    let harness = Harness()
    harness.controller.start()
    harness.play(tone(count: 4096))

    _ = tone(count: 1000).withUnsafeBufferPointer { harness.tap.ring.write($0) }
    harness.tap.fire(.formatChanged)
    harness.scheduler.fireNext()
    #expect(harness.tap.ring.availableToRead == 0)
    #expect(harness.controller.feed.sampleRate == 48000)

    // The device moves to 44.1 kHz, so the rebuilt tap comes back at that rate.
    harness.tap.startFormat = AudioTapFormat(sampleRate: 44100, channelCount: 2, isInterleaved: true)
    harness.tap.fire(.outputDeviceChanged)
    harness.scheduler.fireNext()
    #expect(harness.controller.feed.sampleRate == 44100)
}

@MainActor
@Test func withoutStatsDrainingStillReads() {
    let harness = Harness(printsStats: false)
    harness.controller.start()
    harness.play(tone(count: 48000))
    harness.time += 1
    harness.controller.printReading()
    #expect(harness.controller.features != .silent)
    #expect(!harness.controller.features.isSilent)
    #expect(harness.lines.isEmpty)
}

@MainActor
@Test func readingTheFeaturesWhileNotListeningGivesSilenceAndChangesNothing() {
    let harness = Harness()
    _ = tone(count: 4096).withUnsafeBufferPointer { harness.tap.ring.write($0) }
    harness.time += 1
    #expect(harness.controller.readFeatures() == .silent)
    #expect(harness.controller.features == .silent)
    #expect(harness.tap.ring.availableToRead == 4096)

    harness.controller.start()
    harness.play(tone(count: 48000))
    _ = tone(from: 48000, count: 512).withUnsafeBufferPointer { harness.tap.ring.write($0) }
    harness.time += 512.0 / 48000
    let read = harness.controller.readFeatures()
    #expect(read == harness.controller.features)
    #expect(!read.isSilent)

    harness.controller.stop()
    _ = tone(count: 4096).withUnsafeBufferPointer { harness.tap.ring.write($0) }
    harness.time += 1
    #expect(harness.controller.readFeatures() == .silent)
    #expect(harness.controller.features == .silent)
}

// MARK: - Sound timing

@MainActor
@Test func theSoundTimingIsTheFeedsWhileListening() throws {
    let harness = Harness(printsStats: false)
    let controller = harness.controller!
    #expect(controller.soundTiming == nil)

    controller.start()
    let samples = [Float](repeating: 0, count: 2048)
    _ = samples.withUnsafeBufferPointer { harness.tap.ring.write($0, at: 50.0) }
    harness.time += 2048.0 / 48000
    controller.readFeatures()
    let timing = try #require(controller.soundTiming)
    #expect(timing == controller.feed.soundTiming)
    #expect(abs(timing.soundTime - 50.0) <= 1e-9)

    controller.stop()
    #expect(controller.feed.soundTiming != nil)
    #expect(controller.soundTiming == nil)
}
