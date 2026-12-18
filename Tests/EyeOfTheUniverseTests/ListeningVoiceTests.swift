@testable import EyeOfTheUniverse
import EyeCore
import Foundation
import Testing

// Everything here runs against FakeTap and a fake classifier, with a scheduler that only records
// work: no Core Audio, no SoundAnalysis, no timers, no waiting.

/// Stands in for `VoiceClassifier`, recording what it is asked to do.
@MainActor
final class FakeClassifier: VoiceClassifying {
    var confidence: Float = 0
    var status: VoiceClassifierStatus = .off
    /// What a start sets the status to; running unless a test sets a failure.
    var startStatus: VoiceClassifierStatus = .running
    private(set) var starts: [(sampleRate: Double, window: Double)] = []
    private(set) var stopCalls = 0
    private(set) var clearCalls = 0
    private(set) var analysed: [Float] = []

    func start(sampleRate: Double, window: Double) {
        starts.append((sampleRate, window))
        status = startStatus
    }

    func stop() {
        stopCalls += 1
        status = .off
        confidence = 0
    }

    func analyse(_ samples: UnsafeBufferPointer<Float>) {
        analysed.append(contentsOf: samples)
    }

    func clear() {
        clearCalls += 1
        confidence = 0
    }
}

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
    let classifier = FakeClassifier()
    let scheduler = FakeScheduler()
    var time: Double = 100
    private(set) var controller: ListeningController!

    /// `sideRing`: the tap has one, which `play` writes before the mono ring.
    init(voiceEnabled: Bool = true, sideRing: Bool = false) {
        if sideRing {
            tap.sideRing = RingBuffer()
        }
        controller = ListeningController(
            tap: tap,
            printsStats: false,
            classifier: classifier,
            output: { _ in },
            now: { [unowned self] in self.time },
            schedule: { [unowned self] in self.scheduler.schedule($0, $1) }
        )
        controller.isVoiceEnabled = voiceEnabled
    }

    /// Writes `samples` to the tap's rings in 512-sample chunks, the side as zeros and first,
    /// advancing the clock by each chunk's length and reading after each.
    func play(_ samples: [Float]) {
        var start = 0
        while start < samples.count {
            let piece = samples[start ..< min(start + 512, samples.count)]
            if let sideRing = tap.sideRing {
                _ = [Float](repeating: 0, count: piece.count).withUnsafeBufferPointer { sideRing.write($0) }
            }
            _ = piece.withUnsafeBufferPointer { tap.ring.write($0) }
            time += 512.0 / 48000
            controller.readFeatures()
            start += 512
        }
    }
}

/// `count` samples of a centred 700 Hz sine at 48 kHz from sample `start`.
private func tone(from start: Int = 0, count: Int) -> [Float] {
    (start ..< start + count).map { n in Float(0.5 * sin(2 * Double.pi * 700 * Double(n) / 48000)) }
}

// MARK: - Starting and stopping

@MainActor
@Test func theClassifierRunsWhileListeningWithTheVoiceOn() {
    let harness = Harness()
    #expect(harness.classifier.starts.isEmpty)
    harness.controller.start()
    #expect(harness.classifier.starts.count == 1)
    #expect(harness.classifier.starts.first?.sampleRate == 48000)
    #expect(harness.classifier.starts.first?.window == 1.0)
    #expect(harness.controller.diagnostics(at: harness.time).voice == .running)

    harness.controller.stop()
    #expect(harness.classifier.stopCalls == 1)
    #expect(harness.controller.diagnostics(at: harness.time).voice == .off)

    // Stopping again, or starting and stopping the switch while not listening, does nothing.
    harness.controller.stop()
    harness.controller.isVoiceEnabled = false
    harness.controller.isVoiceEnabled = true
    #expect(harness.classifier.starts.count == 1)
    #expect(harness.classifier.stopCalls == 1)
}

@MainActor
@Test func withTheVoiceOffTheClassifierIsNeverStarted() {
    let harness = Harness(voiceEnabled: false)
    harness.controller.start()
    harness.classifier.confidence = 0.9
    harness.play(tone(count: 48000))
    #expect(harness.classifier.starts.isEmpty)
    #expect(harness.classifier.analysed.isEmpty)
    #expect(harness.controller.features.singing == 0)
    #expect(harness.controller.features.voice == 0)
    #expect(harness.controller.diagnostics(at: harness.time).voice == .off)
    harness.controller.stop()
    #expect(harness.classifier.stopCalls == 0)
}

@MainActor
@Test func theSwitchStartsAndStopsTheClassifierWhileListening() {
    let harness = Harness(voiceEnabled: false)
    harness.controller.start()
    harness.controller.isVoiceEnabled = true
    #expect(harness.classifier.starts.count == 1)
    harness.controller.isVoiceEnabled = false
    #expect(harness.classifier.stopCalls == 1)
    // Setting it to what it is changes nothing.
    harness.controller.isVoiceEnabled = false
    #expect(harness.classifier.stopCalls == 1)
    harness.controller.isVoiceEnabled = true
    #expect(harness.classifier.starts.count == 2)
}

@MainActor
@Test func aTapThatCannotStartStartsNoClassifierUntilItDoes() {
    let harness = Harness()
    harness.tap.failure = .coreAudio(.createTap, -50)
    harness.controller.start()
    #expect(harness.classifier.starts.isEmpty)

    harness.tap.failure = nil
    harness.scheduler.fireNext()
    #expect(harness.classifier.starts.count == 1)
    #expect(harness.classifier.starts.first?.sampleRate == 48000)
}

@MainActor
@Test func aRebuildAtANewRateRestartsTheClassifier() {
    let harness = Harness()
    harness.controller.start()

    // At the same rate it is left running.
    harness.tap.fire(.formatChanged)
    harness.scheduler.fireNext()
    #expect(harness.classifier.starts.count == 1)
    #expect(harness.classifier.stopCalls == 0)

    harness.tap.startFormat = AudioTapFormat(sampleRate: 44100, channelCount: 2, isInterleaved: true)
    harness.tap.fire(.outputDeviceChanged)
    harness.scheduler.fireNext()
    #expect(harness.classifier.stopCalls == 1)
    #expect(harness.classifier.starts.count == 2)
    #expect(harness.classifier.starts.last?.sampleRate == 44100)
}

@MainActor
@Test func aNewWindowRestartsTheClassifierAndOtherAnalysisChangesDoNot() {
    let harness = Harness()
    harness.controller.start()

    var analysis = harness.controller.analysis
    analysis.voiceGate.openAt = 0.4
    analysis.normalizer.window = 40
    harness.controller.analysis = analysis
    #expect(harness.classifier.starts.count == 1)

    analysis.voiceWindow = 0.5
    harness.controller.analysis = analysis
    #expect(harness.classifier.stopCalls == 1)
    #expect(harness.classifier.starts.count == 2)
    #expect(harness.classifier.starts.last?.window == 0.5)
    #expect(harness.classifier.starts.last?.sampleRate == 48000)

    // Set while not listening, the window is used at the next start.
    harness.controller.stop()
    analysis.voiceWindow = 0.75
    harness.controller.analysis = analysis
    #expect(harness.classifier.starts.count == 2)
    harness.controller.start()
    #expect(harness.classifier.starts.last?.window == 0.75)
}

// MARK: - Reading

@MainActor
@Test func theSamplesReadAreHandedToTheClassifier() {
    let harness = Harness(sideRing: true)
    harness.controller.start()
    let samples = tone(count: 4096)
    harness.play(samples)
    #expect(harness.classifier.analysed == samples)

    // Not once it has stopped.
    harness.controller.isVoiceEnabled = false
    harness.play(tone(from: 4096, count: 1024))
    #expect(harness.classifier.analysed == samples)
}

@MainActor
@Test func theConfidenceIsGivenToTheFeedBeforeEachRead() {
    let harness = Harness(sideRing: true)
    harness.controller.start()
    // Until the first hop the features read silent, and each read clears the confidence.
    harness.play(tone(count: 2048))
    #expect(!harness.controller.features.isSilent)
    let clears = harness.classifier.clearCalls

    harness.classifier.confidence = 0.6
    harness.play(tone(from: 2048, count: 48000))
    #expect(harness.controller.features.singing == 0.6)
    // A centred tone with the gate open.
    #expect(harness.controller.features.voice > 0.9)
    #expect(harness.classifier.clearCalls == clears)

    harness.classifier.confidence = 0.05
    harness.play(tone(from: 50048, count: 512))
    #expect(harness.controller.features.singing == 0.05)
}

@MainActor
@Test func inSilenceTheConfidenceIsCleared() {
    let harness = Harness()
    harness.controller.start()
    harness.play([Float](repeating: 0, count: 2048))
    #expect(harness.classifier.clearCalls == 4)
    harness.play(tone(count: 2048))
    let clears = harness.classifier.clearCalls
    harness.classifier.confidence = 0.8
    harness.play(tone(from: 2048, count: 24000))
    #expect(harness.classifier.clearCalls == clears)
    #expect(harness.controller.features.voice > 0)

    // Half a second of quiet hops before the features read silent; from then each read clears.
    harness.play([Float](repeating: 0, count: 48000))
    #expect(harness.controller.features.isSilent)
    #expect(harness.classifier.clearCalls > 0)
    #expect(harness.classifier.confidence == 0)
    #expect(harness.controller.features.voice == 0)
}

@MainActor
@Test func aFailedClassifierLeavesEverythingElseWorking() {
    let harness = Harness()
    harness.classifier.startStatus = .failed("the model could not be loaded")
    harness.controller.start()
    #expect(harness.controller.diagnostics(at: harness.time).voice == .failed("the model could not be loaded"))

    let twin = FeatureExtractor(sampleRate: 48000)
    let samples = tone(count: 48000)
    harness.play(samples)
    samples.withUnsafeBufferPointer { twin.process($0) }
    #expect(harness.controller.features == twin.take())
    #expect(harness.controller.features.voice == 0)
    #expect(!harness.controller.features.isSilent)
    #expect(harness.controller.isListening)
    #expect(!harness.controller.cannotHearAudio)
}

@MainActor
@Test func aNewTapGetsTheVoiceToo() {
    let harness = Harness()
    harness.controller.start()
    let other = FakeTap()
    other.sideRing = RingBuffer()
    harness.controller.replaceTap(other)
    #expect(harness.controller.feed.sideRing === other.sideRing)
    #expect(harness.classifier.stopCalls == 1)
    #expect(harness.classifier.starts.count == 2)

    let samples = tone(count: 4096)
    var start = 0
    while start < samples.count {
        // Set once the first hop has made the features other than silent.
        if start == 2048 {
            harness.classifier.confidence = 0.7
        }
        let piece = samples[start ..< start + 512]
        _ = [Float](repeating: 0, count: 512).withUnsafeBufferPointer { other.sideRing?.write($0) }
        _ = piece.withUnsafeBufferPointer { other.ring.write($0) }
        harness.time += 512.0 / 48000
        harness.controller.readFeatures()
        start += 512
    }
    #expect(harness.controller.features.singing == 0.7)
    #expect(harness.classifier.analysed == samples)
}
