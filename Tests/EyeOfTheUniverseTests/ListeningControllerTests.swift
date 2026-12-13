@testable import EyeOfTheUniverse
import EyeCore
import Testing

/// Stands in for `AudioTap`, so no test touches Core Audio.
@MainActor
final class FakeTap: AudioTapping {
    var failure: AudioTapError?
    var startFormat = AudioTapFormat(sampleRate: 48000, channelCount: 2, isInterleaved: true)
    private(set) var startCalls = 0
    private(set) var stopCalls = 0
    private(set) var isRunning = false
    private(set) var format: AudioTapFormat?
    let counters = LevelCounters()
    let ring = RingBuffer()
    var onTrigger: (@MainActor (AudioTapTrigger) -> Void)?
    /// What `outputDeviceDescription()` returns; unreadable unless a test sets it.
    var outputDevice: String?
    /// What `isOutputDeviceInUse()` returns; idle unless a test sets it.
    var outputInUse: Bool? = false

    func outputDeviceDescription() -> String? { outputDevice }

    func isOutputDeviceInUse() -> Bool? { outputInUse }

    /// Reports a trigger as the real tap's listeners would.
    func fire(_ trigger: AudioTapTrigger) {
        onTrigger?(trigger)
    }

    func start() throws(AudioTapError) {
        guard !isRunning else { return }
        startCalls += 1
        if let failure { throw failure }
        isRunning = true
        format = startFormat
    }

    func stop() {
        guard isRunning else { return }
        stopCalls += 1
        isRunning = false
        format = nil
    }
}

/// Collects what the controller prints, and supplies the time it reads.
@MainActor
private final class Harness {
    let tap = FakeTap()
    var lines: [String] = []
    var time: Double = 100
    private(set) var controller: ListeningController!

    init(printsStats: Bool) {
        controller = ListeningController(
            tap: tap,
            printsStats: printsStats,
            output: { [unowned self] in self.lines.append($0) },
            now: { [unowned self] in self.time }
        )
    }
}

// MARK: - Control

@MainActor
@Test func controllerDoesNotListenUntilAsked() {
    let harness = Harness(printsStats: true)
    #expect(!harness.controller.isListening)
    #expect(harness.tap.startCalls == 0)
    #expect(harness.lines.isEmpty)
}

@MainActor
@Test func toggleStartsAndStops() {
    let harness = Harness(printsStats: false)
    harness.controller.toggle()
    #expect(harness.controller.isListening)
    #expect(harness.tap.startCalls == 1)

    harness.controller.toggle()
    #expect(!harness.controller.isListening)
    #expect(harness.tap.stopCalls == 1)
}

@MainActor
@Test func startAndStopAreIdempotent() {
    let harness = Harness(printsStats: true)
    #expect(harness.controller.start())
    #expect(harness.controller.start())
    #expect(harness.tap.startCalls == 1)

    harness.controller.stop()
    harness.controller.stop()
    #expect(harness.tap.stopCalls == 1)
    #expect(harness.lines == ["audio: listening started, 48000 Hz 2 ch", "audio: listening stopped"])
}

@MainActor
@Test func aFailedStartKeepsListeningWanted() throws {
    let harness = Harness(printsStats: true)
    harness.tap.failure = .coreAudio(.createTap, -50)
    #expect(!harness.controller.start())
    #expect(harness.controller.isListening)
    #expect(harness.controller.cannotHearAudio)
    try #require(harness.lines.count == 2)
    #expect(harness.lines[0] == "audio: start failed: creating the process tap failed: OSStatus -50")
    // This harness has no fixed wall clock, so the time in the middle is left out.
    #expect(harness.lines[1].hasPrefix("audio: can't hear audio "))
    #expect(harness.lines[1].hasSuffix(": the tap is not running"))

    harness.controller.stop()
    #expect(!harness.controller.isListening)
    #expect(!harness.controller.cannotHearAudio)
}

@MainActor
@Test func withoutStatsNothingIsPrinted() {
    let harness = Harness(printsStats: false)
    harness.controller.start()
    harness.tap.counters.add(frames: 512, sumOfSquares: 10, peak: 0.5)
    harness.time += 1
    harness.controller.printReading()
    harness.controller.stop()
    harness.tap.failure = .noDefaultOutputDevice
    harness.controller.start()
    #expect(harness.lines.isEmpty)
}

@MainActor
@Test func readingsCoverTheTimeSinceThePreviousOne() {
    let harness = Harness(printsStats: true)
    harness.controller.start()

    // 94 callbacks of 512 stereo frames, each with a sum of squares of 10.24: an RMS of 0.1, -20 dBFS.
    for _ in 0..<94 {
        harness.tap.counters.add(frames: 512, sumOfSquares: 10.24, peak: 0.5)
    }
    harness.time += 1
    harness.controller.printReading()

    // Then a second with nothing at all.
    harness.time += 1
    harness.controller.printReading()

    // Then a second of zeros.
    for _ in 0..<94 {
        harness.tap.counters.add(frames: 512, sumOfSquares: 0, peak: 0)
    }
    harness.time += 1
    harness.controller.printReading()

    #expect(harness.lines == [
        "audio: listening started, 48000 Hz 2 ch",
        "audio: rms -20.0 dBFS, peak -6.0 dBFS, 94 callbacks/s, 48128 frames/s, 48000 Hz 2 ch",
        "audio: features silent",
        "audio: no callbacks, 48000 Hz 2 ch",
        "audio: features silent",
        "audio: silent (all zeros), 94 callbacks/s, 48128 frames/s, 48000 Hz 2 ch",
        "audio: features silent",
    ])
}

@MainActor
@Test func noReadingWhileStopped() {
    let harness = Harness(printsStats: true)
    harness.controller.printReading()
    #expect(harness.lines.isEmpty)
}

// MARK: - Stats lines

@Test func statsLineFormatting() {
    let format = AudioTapFormat(sampleRate: 48000, channelCount: 2, isInterleaved: true)

    #expect(ListeningController.statsLine(.started(format)) == "audio: listening started, 48000 Hz 2 ch")
    #expect(ListeningController.statsLine(.stopped) == "audio: listening stopped")
    #expect(
        ListeningController.statsLine(.startFailed("creating the process tap failed: OSStatus -50"))
            == "audio: start failed: creating the process tap failed: OSStatus -50"
    )

    let sound = AudioLevel.Reading(
        level: .sound(rmsDBFS: -18.3, peakDBFS: -6.0),
        callbacksPerSecond: 94,
        framesPerSecond: 48000
    )
    #expect(
        ListeningController.statsLine(.reading(sound, format))
            == "audio: rms -18.3 dBFS, peak -6.0 dBFS, 94 callbacks/s, 48000 frames/s, 48000 Hz 2 ch"
    )

    let silent = AudioLevel.Reading(level: .silent, callbacksPerSecond: 94, framesPerSecond: 48000)
    #expect(
        ListeningController.statsLine(.reading(silent, format))
            == "audio: silent (all zeros), 94 callbacks/s, 48000 frames/s, 48000 Hz 2 ch"
    )

    let nothing = AudioLevel.Reading(level: .noCallbacks, callbacksPerSecond: 0, framesPerSecond: 0)
    #expect(ListeningController.statsLine(.reading(nothing, format)) == "audio: no callbacks, 48000 Hz 2 ch")

    let noTime = AudioLevel.Reading(level: .silent, callbacksPerSecond: nil, framesPerSecond: nil)
    #expect(
        ListeningController.statsLine(.reading(noTime, format))
            == "audio: silent (all zeros), n/a callbacks/s, n/a frames/s, 48000 Hz 2 ch"
    )
}
