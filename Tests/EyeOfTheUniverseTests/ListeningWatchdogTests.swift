@testable import EyeOfTheUniverse
import EyeCore
import Foundation
import Testing

// Everything here runs against FakeTap, a scheduler that only records work and clocks the tests
// set: no Core Audio, no timers, no waiting. Each tick is one second on both clocks.

/// Holds scheduled work until a test fires it.
@MainActor
private final class FakeScheduler {
    private(set) var delays: [Double] = []
    private var work: [@MainActor () -> Void] = []

    var pendingCount: Int { work.count }

    func schedule(_ delay: Double, _ block: @escaping @MainActor () -> Void) {
        delays.append(delay)
        work.append(block)
    }

    /// Runs the oldest scheduled work, as the main queue would once its delay had passed.
    func fireNext() {
        guard !work.isEmpty else { return }
        work.removeFirst()()
    }
}

/// 09:41:07 local time, so the expected time stamps can be written out whatever the time zone.
private let morning: Date = {
    let parts = DateComponents(year: 2026, month: 12, day: 13, hour: 9, minute: 41, second: 7)
    return Calendar.current.date(from: parts)!
}()

private let startFailedLine = "audio: start failed: creating the process tap failed: OSStatus -50"
private let notHeardLine = "the output device is in use but nothing is heard"

@MainActor
private final class Harness {
    let tap = FakeTap()
    let scheduler = FakeScheduler()
    var lines: [String] = []
    var time: Double = 100
    var date = morning
    private(set) var controller: ListeningController!

    init(printsStats: Bool = true, rebuildsOnTriggers: Bool = true) {
        controller = ListeningController(
            tap: tap,
            printsStats: printsStats,
            rebuildsOnTriggers: rebuildsOnTriggers,
            output: { [unowned self] in self.lines.append($0) },
            now: { [unowned self] in self.time },
            wallClock: { [unowned self] in self.date },
            schedule: { [unowned self] in self.scheduler.schedule($0, $1) }
        )
    }

    /// Starts listening and forgets the lines that prints.
    func startListening() {
        controller.start()
        lines = []
    }

    /// One second on: one callback, of sound if `heard`, else of zeros, then the watchdog's check.
    func tick(heard: Bool = false) {
        time += 1
        date += 1
        if heard {
            tap.counters.add(frames: 512, sumOfSquares: 1, peak: 0.5)
        } else {
            tap.counters.add(frames: 512, sumOfSquares: 0, peak: 0)
        }
        controller.checkWatchdog()
    }

    func tick(_ count: Int, heard: Bool = false) {
        for _ in 0 ..< count {
            tick(heard: heard)
        }
    }

    /// From a fresh start with the output in use and silent: the watchdog's rebuild at the 6th
    /// tick, fired, then the condition raised at the 6th tick after it.
    func raiseByWatchdog() {
        tap.outputInUse = true
        tick(6)
        scheduler.fireNext()
        tick(6)
    }
}

/// `count` samples of a full-scale 100 Hz sine at 48 kHz.
private func tone(count: Int) -> [Float] {
    (0 ..< count).map { n in Float(sin(2 * Double.pi * 100 * Double(n) / 48000)) }
}

// MARK: - The watchdog

@MainActor
@Test func silenceWithTheOutputIdleIsLeftAlone() {
    let harness = Harness()
    harness.startListening()
    harness.tick(60)
    #expect(harness.lines.isEmpty)
    #expect(harness.scheduler.pendingCount == 0)
    #expect(!harness.controller.cannotHearAudio)
}

@MainActor
@Test func silenceInUseRebuildsOnceThenRaisesTheCondition() {
    let harness = Harness()
    harness.startListening()
    harness.tap.outputInUse = true

    harness.tick(5)
    #expect(harness.lines.isEmpty)
    #expect(harness.scheduler.pendingCount == 0)

    harness.tick()
    #expect(harness.lines == ["audio: event 09:41:13: nothing heard"])
    #expect(harness.scheduler.delays == [0.3])
    #expect(harness.scheduler.pendingCount == 1)

    harness.scheduler.fireNext()
    #expect(harness.lines.last == "audio: rebuilt 09:41:13 after nothing heard, 48000 Hz 2 ch")
    #expect(harness.tap.startCalls == 2)

    harness.tick(5)
    #expect(harness.lines.count == 2)
    #expect(!harness.controller.cannotHearAudio)
    harness.tick()
    #expect(harness.lines == [
        "audio: event 09:41:13: nothing heard",
        "audio: rebuilt 09:41:13 after nothing heard, 48000 Hz 2 ch",
        "audio: can't hear audio 09:41:19: \(notHeardLine)",
    ])
    #expect(harness.controller.cannotHearAudio)
    #expect(harness.scheduler.delays == [0.3])
    #expect(harness.scheduler.pendingCount == 0)
}

@MainActor
@Test func soundClearsTheCondition() {
    let harness = Harness()
    harness.startListening()
    harness.raiseByWatchdog()
    #expect(harness.controller.cannotHearAudio)
    let before = harness.lines.count

    harness.tick(heard: true)
    #expect(harness.lines.count == before + 1)
    #expect(harness.lines.last == "audio: can't hear audio cleared 09:41:20")
    #expect(!harness.controller.cannotHearAudio)
}

@MainActor
@Test func soundInUseIsLeftAlone() {
    let harness = Harness()
    harness.startListening()
    harness.tap.outputInUse = true
    harness.tick(30, heard: true)
    #expect(harness.lines.isEmpty)
    #expect(harness.scheduler.pendingCount == 0)
    #expect(!harness.controller.cannotHearAudio)
}

@MainActor
@Test func whileRaisedTheTapIsRebuiltEveryThirtySeconds() {
    let harness = Harness()
    harness.startListening()
    harness.raiseByWatchdog()
    harness.lines = []

    harness.tick(29)
    #expect(harness.lines.isEmpty)
    #expect(harness.scheduler.pendingCount == 0)

    harness.tick()
    #expect(harness.lines == ["audio: event 09:41:49: nothing heard"])
    #expect(harness.scheduler.pendingCount == 1)

    harness.scheduler.fireNext()
    #expect(harness.lines == [
        "audio: event 09:41:49: nothing heard",
        "audio: rebuilt 09:41:49 after nothing heard, 48000 Hz 2 ch",
    ])
    #expect(harness.tap.startCalls == 3)
    #expect(harness.controller.cannotHearAudio)
}

@MainActor
@Test func theConditionSurvivesTheOutputGoingIdle() {
    let harness = Harness()
    harness.startListening()
    harness.raiseByWatchdog()
    let lineCount = harness.lines.count
    let scheduledCount = harness.scheduler.delays.count

    harness.tap.outputInUse = false
    harness.tick(60)
    #expect(harness.lines.count == lineCount)
    #expect(harness.scheduler.delays.count == scheduledCount)
    #expect(harness.scheduler.pendingCount == 0)
    #expect(harness.controller.cannotHearAudio)
}

@MainActor
@Test func anUnreadableOutputStateCountsAsIdle() {
    let harness = Harness()
    harness.startListening()
    harness.tap.outputInUse = nil
    harness.tick(20)
    #expect(harness.lines.isEmpty)
    #expect(harness.scheduler.pendingCount == 0)
    #expect(!harness.controller.cannotHearAudio)
}

@MainActor
@Test func withoutRebuildingTheWatchdogOnlyPrints() {
    let harness = Harness(rebuildsOnTriggers: false)
    harness.startListening()
    harness.tap.outputInUse = true

    harness.tick(6)
    #expect(harness.lines == ["audio: event 09:41:13: nothing heard"])
    #expect(harness.scheduler.pendingCount == 0)
    #expect(harness.tap.startCalls == 1)

    harness.tick(4)
    #expect(harness.lines.count == 1)
    harness.tick()
    #expect(harness.lines == [
        "audio: event 09:41:13: nothing heard",
        "audio: can't hear audio 09:41:18: \(notHeardLine)",
    ])
    #expect(harness.controller.cannotHearAudio)
    #expect(harness.scheduler.pendingCount == 0)
}

@MainActor
@Test func notCheckedWhileARebuildIsPending() {
    let harness = Harness()
    harness.startListening()
    harness.tap.outputInUse = true
    harness.controller.handle(.outputDeviceChanged)

    harness.tick(10)
    #expect(harness.lines == ["audio: event 09:41:07: output device changed (unknown)"])
    #expect(harness.scheduler.pendingCount == 1)
}

@MainActor
@Test func aTriggersRebuildRestartsTheCount() {
    let harness = Harness()
    harness.startListening()
    harness.tap.outputInUse = true
    harness.tick(4)
    harness.controller.handle(.wokeFromSleep)
    harness.scheduler.fireNext()
    #expect(harness.lines == [
        "audio: event 09:41:11: woke from sleep",
        "audio: rebuilt 09:41:11 after woke from sleep, 48000 Hz 2 ch",
    ])

    harness.tick(5)
    #expect(harness.lines.count == 2)
    harness.tick()
    #expect(harness.lines.last == "audio: event 09:41:17: nothing heard")
}

// MARK: - A tap that cannot be started

@MainActor
@Test func aFailedFirstStartIsRetriedEveryThirtySeconds() {
    let harness = Harness()
    harness.tap.failure = .coreAudio(.createTap, -50)
    #expect(!harness.controller.start())
    #expect(harness.lines == [startFailedLine, "audio: can't hear audio 09:41:07: the tap is not running"])
    #expect(harness.scheduler.delays == [30])
    #expect(harness.controller.isListening)
    #expect(harness.controller.cannotHearAudio)

    harness.tap.failure = nil
    harness.date += 30
    harness.time += 30
    harness.scheduler.fireNext()
    #expect(harness.lines == [
        startFailedLine,
        "audio: can't hear audio 09:41:07: the tap is not running",
        "audio: rebuilt 09:41:37 after tap not running, 48000 Hz 2 ch",
        "audio: can't hear audio cleared 09:41:37",
    ])
    #expect(harness.tap.isRunning)
    #expect(harness.controller.feed.sampleRate == 48000)
    #expect(!harness.controller.cannotHearAudio)
    #expect(harness.scheduler.pendingCount == 0)
}

@MainActor
@Test func aFailedFirstStartWhoseRetryFailsKeepsWaiting() {
    let harness = Harness()
    harness.tap.failure = .coreAudio(.createTap, -50)
    harness.controller.start()
    harness.date += 30
    harness.scheduler.fireNext()

    #expect(harness.lines == [
        startFailedLine,
        "audio: can't hear audio 09:41:07: the tap is not running",
        "audio: rebuild failed 09:41:37 after tap not running: creating the process tap failed: OSStatus -50; retrying in 30 s",
    ])
    #expect(harness.scheduler.delays == [30, 30])
    #expect(harness.scheduler.pendingCount == 1)
    #expect(harness.controller.cannotHearAudio)
    #expect(harness.controller.isListening)
}

@MainActor
@Test func aTriggerDuringTheLongWaitRetriesAtOnce() {
    let harness = Harness()
    harness.tap.failure = .coreAudio(.createTap, -50)
    harness.controller.start()
    harness.controller.handle(.outputDeviceChanged)
    #expect(harness.scheduler.delays == [30, 0.3])

    harness.tap.failure = nil
    harness.scheduler.fireNext()
    #expect(harness.tap.startCalls == 1)
    #expect(!harness.tap.isRunning)

    harness.scheduler.fireNext()
    #expect(harness.tap.startCalls == 2)
    #expect(harness.lines.suffix(2) == [
        "audio: rebuilt 09:41:07 after tap not running + output device changed, 48000 Hz 2 ch",
        "audio: can't hear audio cleared 09:41:07",
    ])
}

@MainActor
@Test func stopDuringTheLongWaitCancelsIt() {
    let harness = Harness()
    harness.tap.failure = .coreAudio(.createTap, -50)
    harness.controller.start()
    harness.controller.stop()
    harness.tap.failure = nil
    harness.scheduler.fireNext()

    #expect(harness.tap.startCalls == 1)
    #expect(!harness.controller.isListening)
    #expect(!harness.controller.cannotHearAudio)
    #expect(harness.lines.last == "audio: listening stopped")
    #expect(!harness.lines.contains { $0.hasPrefix("audio: can't hear audio cleared") })
}

@MainActor
@Test func stopWhileRaisedClearsTheConditionQuietly() {
    let harness = Harness()
    harness.startListening()
    harness.raiseByWatchdog()
    #expect(harness.controller.cannotHearAudio)

    harness.controller.stop()
    #expect(!harness.controller.cannotHearAudio)
    #expect(harness.lines.last == "audio: listening stopped")
    #expect(!harness.lines.contains { $0.hasPrefix("audio: can't hear audio cleared") })

    // A fresh start begins with a clean watchdog: six ticks to the event again.
    harness.startListening()
    harness.tick(5)
    #expect(harness.lines.isEmpty)
    harness.tick()
    #expect(harness.lines == ["audio: event 09:41:25: nothing heard"])
}

// MARK: - The tap down

@MainActor
@Test func theFeaturesFallWhileTheTapIsDown() {
    let harness = Harness()
    harness.startListening()
    let samples = tone(count: 48000)
    var start = 0
    while start < samples.count {
        let piece = samples[start ..< min(start + 512, samples.count)]
        _ = piece.withUnsafeBufferPointer { harness.tap.ring.write($0) }
        harness.time += 512.0 / 48000
        harness.controller.readFeatures()
        start += 512
    }
    #expect(harness.controller.features.level > 0)
    #expect(!harness.controller.features.isSilent)

    harness.controller.handle(.wokeFromSleep)
    harness.tap.failure = .coreAudio(.createTap, -50)
    harness.scheduler.fireNext()
    harness.scheduler.fireNext()
    #expect(!harness.tap.isRunning)
    #expect(harness.controller.isListening)

    for _ in 0 ..< 120 {
        harness.time += 1.0 / 60
        harness.controller.readFeatures()
    }
    #expect(harness.controller.features.isSilent)
}

@MainActor
@Test func theTapFailingWhileRaisedChangesNothingShown() {
    let harness = Harness()
    harness.startListening()
    harness.raiseByWatchdog()
    harness.lines = []

    harness.controller.handle(.outputDeviceChanged)
    harness.tap.failure = .coreAudio(.createTap, -50)
    harness.scheduler.fireNext()
    harness.date += 1
    harness.scheduler.fireNext()
    #expect(harness.lines == [
        "audio: event 09:41:19: output device changed (unknown)",
        "audio: rebuild failed 09:41:19 after output device changed: creating the process tap failed: OSStatus -50; retrying in 1 s",
        "audio: rebuild failed 09:41:20 after output device changed: creating the process tap failed: OSStatus -50; retrying in 30 s",
    ])
    #expect(harness.controller.cannotHearAudio)

    harness.tap.failure = nil
    harness.date += 30
    harness.time += 31
    harness.scheduler.fireNext()
    #expect(harness.lines.count == 4)
    #expect(harness.lines.last == "audio: rebuilt 09:41:50 after output device changed, 48000 Hz 2 ch")
    #expect(harness.controller.cannotHearAudio)

    harness.tick(heard: true)
    #expect(harness.lines.count == 5)
    #expect(harness.lines.last == "audio: can't hear audio cleared 09:41:51")
    #expect(!harness.controller.cannotHearAudio)
}

@MainActor
@Test func withoutStatsTheWatchdogStillWorks() {
    let harness = Harness(printsStats: false)
    harness.startListening()
    harness.raiseByWatchdog()
    #expect(harness.controller.cannotHearAudio)
    #expect(harness.tap.startCalls == 2)
    #expect(harness.lines.isEmpty)
}
