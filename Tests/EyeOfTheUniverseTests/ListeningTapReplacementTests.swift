@testable import EyeOfTheUniverse
import EyeCore
import Foundation
import Testing

// The controller's analysis configuration, its tap replacement and the test signal switch, all on
// FakeTaps with a scheduler that drops what it is given: no Core Audio, no waiting.

/// A controller on a FakeTap, with its lines kept and its clock set by hand.
@MainActor
private final class Harness {
    let tap = FakeTap()
    var lines: [String] = []
    var time: Double = 100
    private(set) var controller: ListeningController!

    init(analysis: FeatureExtractor.Configuration = .init()) {
        controller = ListeningController(
            tap: tap,
            printsStats: true,
            analysis: analysis,
            output: { [unowned self] in self.lines.append($0) },
            now: { [unowned self] in self.time },
            schedule: { _, _ in }
        )
    }

    /// Writes `samples` to `tap`'s ring in 512-sample chunks, moving the clock on by each chunk's
    /// length and reading the features after each.
    func play(_ samples: [Float], into tap: any AudioTapping) {
        var start = 0
        while start < samples.count {
            let piece = samples[start ..< min(start + 512, samples.count)]
            _ = piece.withUnsafeBufferPointer { tap.ring.write($0) }
            time += 512.0 / 48000
            controller.readFeatures()
            start += 512
        }
    }
}

/// `count` samples of a full-scale 100 Hz sine at 48 kHz.
private func tone(count: Int) -> [Float] {
    (0 ..< count).map { n in Float(sin(2 * Double.pi * 100 * Double(n) / 48000)) }
}

/// The default analysis with the band edges moved.
private var movedBands: FeatureExtractor.Configuration {
    var tuning = Tuning()
    tuning.bassToMid = 90
    tuning.midToHigh = 3000
    return tuning.analysis
}

// MARK: - Analysis

@MainActor
@Test func theControllersAnalysisIsItsFeeds() {
    let harness = Harness(analysis: movedBands)
    #expect(harness.controller.feed.configuration == movedBands)
    #expect(harness.controller.analysis == movedBands)

    harness.controller.analysis = FeatureExtractor.Configuration()
    #expect(harness.controller.feed.configuration == FeatureExtractor.Configuration())
    #expect(harness.controller.analysis == FeatureExtractor.Configuration())
}

// MARK: - Replacing the tap

@MainActor
@Test func replacingTheTapWhileListeningMovesListeningToTheNewTap() {
    let harness = Harness(analysis: movedBands)
    harness.controller.start()
    let oldFeed = harness.controller.feed
    harness.lines = []

    let newTap = FakeTap()
    harness.controller.replaceTap(newTap)
    #expect(harness.tap.stopCalls == 1)
    #expect(!harness.tap.isRunning)
    #expect(newTap.startCalls == 1)
    #expect(newTap.isRunning)
    #expect(harness.controller.isListening)
    #expect(harness.controller.tap === newTap)
    #expect(harness.controller.feed !== oldFeed)
    #expect(harness.controller.feed.ring === newTap.ring)
    #expect(harness.controller.feed.configuration == movedBands)
    #expect(harness.controller.feed.sampleRate == 48000)
    // The ordinary stop and start.
    #expect(harness.lines.first == "audio: listening stopped")
    #expect(harness.lines.dropFirst().first?.hasPrefix("audio: listening started") == true)

    // It reads from the new tap's ring, and no longer from the old one's.
    _ = tone(count: 4096).withUnsafeBufferPointer { harness.tap.ring.write($0) }
    harness.play(tone(count: 48000), into: newTap)
    #expect(newTap.ring.availableToRead == 0)
    #expect(harness.tap.ring.availableToRead == 4096)
    #expect(!harness.controller.features.isSilent)
    harness.controller.stop()
}

@MainActor
@Test func replacingTheTapWhileNotListeningStartsNothing() {
    let harness = Harness()
    let newTap = FakeTap()
    harness.controller.replaceTap(newTap)
    #expect(!harness.controller.isListening)
    #expect(newTap.startCalls == 0)
    #expect(harness.tap.startCalls == 0)
    #expect(harness.tap.stopCalls == 0)
    #expect(harness.controller.tap === newTap)
    #expect(harness.controller.feed.ring === newTap.ring)
    #expect(harness.lines.isEmpty)
}

@MainActor
@Test func replacingTheTapWithItselfDoesNothing() {
    let harness = Harness()
    harness.controller.start()
    let feed = harness.controller.feed
    harness.controller.replaceTap(harness.tap)
    #expect(harness.tap.startCalls == 1)
    #expect(harness.tap.stopCalls == 0)
    #expect(harness.tap.isRunning)
    #expect(harness.controller.feed === feed)
    #expect(harness.tap.onTrigger != nil)
    harness.controller.stop()
}

@MainActor
@Test func replacingTheTapMovesTheTriggers() {
    let harness = Harness()
    harness.controller.start()
    #expect(harness.tap.onTrigger != nil)

    let newTap = FakeTap()
    harness.controller.replaceTap(newTap)
    #expect(harness.tap.onTrigger == nil)
    #expect(newTap.onTrigger != nil)

    harness.lines = []
    newTap.fire(.formatChanged)
    #expect(harness.lines.count == 1)
    #expect(harness.lines.first?.contains("tap format changed") == true)
    harness.controller.stop()
}

// MARK: - The test signal switch

/// A controller on a real FakeTap and a switch that makes the taps it lacks, counting what it makes.
@MainActor
private final class SwitchHarness {
    let realTap = FakeTap()
    let testTap = FakeTap()
    var realTapsMade = 0
    var testTapsMade = 0
    private(set) var controller: ListeningController!
    private(set) var testSignal: TestSignalSwitch!

    /// `startsOn`: the controller is made on the test tap and the switch starts on.
    init(startsOn: Bool = false) {
        controller = ListeningController(
            tap: startsOn ? testTap : realTap,
            printsStats: false,
            schedule: { _, _ in }
        )
        testSignal = TestSignalSwitch(
            listening: controller,
            isOn: startsOn,
            currentTap: startsOn ? testTap : realTap,
            makeRealTap: { [unowned self] in
                self.realTapsMade += 1
                return self.realTap
            },
            makeTestTap: { [unowned self] in
                self.testTapsMade += 1
                return self.testTap
            }
        )
    }
}

@MainActor
@Test func theTestSignalWhileNotListeningSwapsTheTapsAndStartsNothing() {
    let harness = SwitchHarness()
    harness.testSignal.set(true)
    #expect(harness.testSignal.isOn)
    #expect(!harness.controller.isListening)
    #expect(harness.controller.tap === harness.testTap)
    #expect(harness.testTap.startCalls == 0)
    #expect(harness.realTap.startCalls == 0)
    #expect(harness.realTapsMade == 0)
    #expect(harness.testTapsMade == 1)

    harness.testSignal.set(false)
    #expect(!harness.testSignal.isOn)
    #expect(!harness.controller.isListening)
    #expect(harness.controller.tap === harness.realTap)
    #expect(harness.realTapsMade == 0)
    #expect(harness.testTap.startCalls == 0)
    #expect(harness.realTap.startCalls == 0)

    // Both taps are kept: turning it on again makes nothing.
    harness.testSignal.set(true)
    #expect(harness.testTapsMade == 1)
    harness.testSignal.set(false)
    #expect(harness.testTap.startCalls == 0)
    #expect(harness.realTap.startCalls == 0)
}

@MainActor
@Test func theTestSignalFromListeningGoesBackToTheRealTap() {
    let harness = SwitchHarness()
    harness.controller.start()
    #expect(harness.realTap.isRunning)

    harness.testSignal.set(true)
    #expect(harness.controller.isListening)
    #expect(harness.controller.tap === harness.testTap)
    #expect(harness.testTap.isRunning)
    #expect(!harness.realTap.isRunning)
    #expect(harness.realTap.stopCalls == 1)

    harness.testSignal.set(false)
    #expect(harness.controller.isListening)
    #expect(harness.controller.tap === harness.realTap)
    #expect(harness.realTap.isRunning)
    #expect(!harness.testTap.isRunning)
    harness.controller.stop()
}

@MainActor
@Test func listeningStoppedWhileTheTestSignalIsOnStaysStopped() {
    let harness = SwitchHarness()
    harness.controller.start()
    harness.testSignal.set(true)
    harness.controller.stop()
    let realStarts = harness.realTap.startCalls

    harness.testSignal.set(false)
    #expect(!harness.controller.isListening)
    #expect(harness.controller.tap === harness.realTap)
    #expect(harness.realTap.startCalls == realStarts)
    #expect(!harness.realTap.isRunning)
}

@MainActor
@Test func turningTheTestSignalOffNeverStopsListening() {
    let harness = SwitchHarness(startsOn: true)
    harness.controller.start()
    #expect(harness.testTap.isRunning)

    harness.testSignal.set(false)
    #expect(harness.controller.isListening)
    #expect(harness.controller.tap === harness.realTap)
    #expect(harness.realTapsMade == 1)
    #expect(harness.realTap.isRunning)
    #expect(!harness.testTap.isRunning)
    harness.controller.stop()
}

@MainActor
@Test func settingTheTestSignalToWhatItIsDoesNothing() {
    let harness = SwitchHarness()
    harness.testSignal.set(false)
    #expect(!harness.controller.isListening)
    #expect(harness.controller.tap === harness.realTap)
    #expect(harness.testTapsMade == 0)

    harness.testSignal.set(true)
    let testStarts = harness.testTap.startCalls
    harness.testSignal.set(true)
    #expect(harness.testTap.startCalls == testStarts)
    #expect(harness.testTapsMade == 1)
    #expect(harness.controller.tap === harness.testTap)
    harness.controller.stop()
}
