@testable import EyeOfTheUniverse
import EyeCore
import Foundation
import Testing

// Everything here runs against FakeTap and a scheduler that only holds work until a test fires
// it: no Core Audio, no waiting.

@MainActor
private final class Harness {
    let tap = FakeTap()
    var lines: [String] = []
    var time: Double = 100
    private var work: [@MainActor () -> Void] = []
    private(set) var controller: ListeningController!

    init(printsStats: Bool) {
        controller = ListeningController(
            tap: tap,
            printsStats: printsStats,
            output: { [unowned self] in self.lines.append($0) },
            now: { [unowned self] in self.time },
            schedule: { [unowned self] _, block in self.work.append(block) }
        )
    }

    /// Runs the oldest scheduled work, as the main queue would once its delay had passed.
    func fireNext() {
        guard !work.isEmpty else { return }
        work.removeFirst()()
    }

    /// One second of 94 callbacks of 512 stereo frames at -20 dBFS, peaking at `peak`.
    func playASecond(peak: Float = 0.5) {
        for _ in 0..<94 {
            tap.counters.add(frames: 512, sumOfSquares: 10.24, peak: peak)
        }
        time += 1
    }

    var diagnostics: ListeningController.Diagnostics {
        controller.diagnostics(at: time)
    }
}

private let format48k = AudioTapFormat(sampleRate: 48000, channelCount: 2, isInterleaved: true)

@MainActor
@Test func theDiagnosticsOfAControllerNeverStartedSayItIsNotListening() {
    let harness = Harness(printsStats: false)
    #expect(harness.diagnostics == ListeningController.Diagnostics(
        isListening: false,
        isTapRunning: false,
        format: nil,
        callbacksPerSecond: nil,
        secondsSinceLastSound: nil,
        peak: nil,
        rebuilds: 0,
        cannotHearAudio: false
    ))
}

@MainActor
@Test func theRecordIsFedWithoutStats() {
    let harness = Harness(printsStats: false)
    harness.controller.start()
    #expect(harness.diagnostics == ListeningController.Diagnostics(
        isListening: true,
        isTapRunning: true,
        format: format48k,
        callbacksPerSecond: nil,
        secondsSinceLastSound: nil,
        peak: nil,
        rebuilds: 0,
        cannotHearAudio: false
    ))

    harness.playASecond()
    harness.controller.printReading()
    harness.time += 0.5
    #expect(harness.diagnostics == ListeningController.Diagnostics(
        isListening: true,
        isTapRunning: true,
        format: format48k,
        callbacksPerSecond: 94,
        secondsSinceLastSound: 0.5,
        peak: 0.5,
        rebuilds: 0,
        cannotHearAudio: false
    ))
    #expect(harness.lines.isEmpty)
}

@MainActor
@Test func theRecordAndTheStatsLineShareOneSnapshot() {
    let harness = Harness(printsStats: true)
    harness.controller.start()
    harness.playASecond()
    harness.controller.printReading()

    // A second snapshot would have reset the peak, and one of the two would have read zero.
    #expect(harness.lines == [
        "audio: listening started, 48000 Hz 2 ch",
        "audio: rms -20.0 dBFS, peak -6.0 dBFS, 94 callbacks/s, 48128 frames/s, 48000 Hz 2 ch",
        "audio: features silent",
    ])
    #expect(harness.diagnostics.peak == 0.5)
    #expect(harness.diagnostics.callbacksPerSecond == 94)
    #expect(harness.diagnostics.secondsSinceLastSound == 0)
}

@MainActor
@Test func theDiagnosticsHaveNoSoundYetWhileOnlyZerosArrive() {
    let harness = Harness(printsStats: false)
    harness.controller.start()
    for _ in 0..<94 {
        harness.tap.counters.add(frames: 512, sumOfSquares: 0, peak: 0)
    }
    harness.time += 1
    harness.controller.printReading()
    #expect(harness.diagnostics.secondsSinceLastSound == nil)
    #expect(harness.diagnostics.peak == 0)
    #expect(harness.diagnostics.callbacksPerSecond == 94)
}

@MainActor
@Test func stoppingForgetsTheRecordButNotTheRebuilds() {
    let harness = Harness(printsStats: false)
    harness.controller.start()
    harness.tap.fire(.outputDeviceChanged)
    harness.fireNext()
    harness.playASecond()
    harness.controller.printReading()
    #expect(harness.diagnostics.rebuilds == 1)
    #expect(harness.diagnostics.peak == 0.5)

    harness.controller.stop()
    #expect(harness.diagnostics == ListeningController.Diagnostics(
        isListening: false,
        isTapRunning: false,
        format: nil,
        callbacksPerSecond: nil,
        secondsSinceLastSound: nil,
        peak: nil,
        rebuilds: 1,
        cannotHearAudio: false
    ))

    // Started again, the sound heard before the stop is not remembered.
    harness.controller.start()
    #expect(harness.diagnostics.secondsSinceLastSound == nil)
    #expect(harness.diagnostics.peak == nil)
    #expect(harness.diagnostics.rebuilds == 1)
}

@MainActor
@Test func everyRebuildCarriedOutIsCountedWhetherOrNotItWorks() {
    let harness = Harness(printsStats: false)
    harness.controller.start()
    #expect(harness.controller.rebuildCount == 0)

    // A burst of triggers is one rebuild.
    harness.tap.fire(.outputDeviceChanged)
    harness.tap.fire(.formatChanged)
    harness.fireNext()
    #expect(harness.controller.rebuildCount == 1)

    // A failed rebuild counts, and so does its retry.
    harness.tap.failure = .noDefaultOutputDevice
    harness.tap.fire(.outputDeviceChanged)
    harness.fireNext()
    #expect(harness.controller.rebuildCount == 2)
    #expect(harness.tap.stopCalls == 2)
    harness.fireNext()
    #expect(harness.controller.rebuildCount == 3)

    // Stopping and starting are not rebuilds.
    harness.controller.stop()
    harness.tap.failure = nil
    harness.controller.start()
    #expect(harness.controller.rebuildCount == 3)
    #expect(harness.diagnostics.rebuilds == 3)
}

@MainActor
@Test func theDiagnosticsOfATapThatCannotStart() {
    let harness = Harness(printsStats: false)
    harness.tap.failure = .coreAudio(.createTap, -50)
    harness.controller.start()
    #expect(harness.diagnostics == ListeningController.Diagnostics(
        isListening: true,
        isTapRunning: false,
        format: nil,
        callbacksPerSecond: nil,
        secondsSinceLastSound: nil,
        peak: nil,
        rebuilds: 0,
        cannotHearAudio: true
    ))
}

@MainActor
@Test func aTapThatGoesDownLeavesNoCallbackRateButKeepsWhatWasHeard() {
    let harness = Harness(printsStats: false)
    harness.controller.start()
    harness.playASecond()
    harness.controller.printReading()
    #expect(harness.diagnostics.callbacksPerSecond == 94)

    // The rebuild after a device change fails, and the tap is left down.
    harness.tap.failure = .noDefaultOutputDevice
    harness.tap.fire(.outputDeviceChanged)
    harness.fireNext()
    harness.time += 2
    let diagnostics = harness.diagnostics
    #expect(diagnostics.isListening)
    #expect(!diagnostics.isTapRunning)
    #expect(diagnostics.format == nil)
    #expect(diagnostics.callbacksPerSecond == nil)
    #expect(diagnostics.secondsSinceLastSound == 2)
    #expect(diagnostics.peak == 0.5)
    #expect(diagnostics.rebuilds == 1)
}
