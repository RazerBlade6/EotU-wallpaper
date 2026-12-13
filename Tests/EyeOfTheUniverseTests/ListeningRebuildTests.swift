import AppKit
@testable import EyeOfTheUniverse
import EyeCore
import Foundation
import Testing

// Everything here runs against FakeTap, a scheduler that only records work and clocks the tests
// set: no Core Audio, no real notifications, no waiting.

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
}

private let format48k = AudioTapFormat(sampleRate: 48000, channelCount: 2, isInterleaved: true)
private let format44k = AudioTapFormat(sampleRate: 44100, channelCount: 2, isInterleaved: true)

// MARK: - Rebuilds

@MainActor
@Test func oneTriggerRebuildsOnce() {
    let harness = Harness()
    harness.startListening()
    // The device moves to Bluetooth at 44.1 kHz, so the rebuilt tap comes back at that rate.
    harness.tap.outputDevice = "bluetooth, 44100 Hz"
    harness.tap.startFormat = format44k

    harness.tap.fire(.outputDeviceChanged)
    #expect(harness.lines == ["audio: event 09:41:07: output device changed (bluetooth, 44100 Hz)"])
    #expect(harness.scheduler.delays == [0.3])
    #expect(harness.tap.stopCalls == 0)
    #expect(harness.tap.startCalls == 1)

    harness.scheduler.fireNext()
    #expect(harness.tap.stopCalls == 1)
    #expect(harness.tap.startCalls == 2)
    #expect(harness.controller.isListening)
    #expect(harness.lines == [
        "audio: event 09:41:07: output device changed (bluetooth, 44100 Hz)",
        "audio: rebuilt 09:41:07 after output device changed, 44100 Hz 2 ch",
    ])
    #expect(harness.scheduler.pendingCount == 0)
}

@MainActor
@Test func aBurstOfTriggersIsOneRebuild() {
    let harness = Harness()
    harness.startListening()

    harness.controller.handle(.outputDeviceChanged)
    harness.tap.fire(.formatChanged)
    harness.controller.handle(.outputDeviceChanged)
    harness.controller.handle(.wokeFromSleep)
    harness.tap.fire(.formatChanged)
    #expect(harness.scheduler.delays == [0.3])
    #expect(harness.lines.count == 5)

    harness.scheduler.fireNext()
    #expect(harness.tap.stopCalls == 1)
    #expect(harness.tap.startCalls == 2)
    #expect(
        harness.lines.last
            == "audio: rebuilt 09:41:07 after output device changed + tap format changed + woke from sleep, 48000 Hz 2 ch"
    )
}

@MainActor
@Test func triggersWhileNotListeningAreIgnored() {
    let harness = Harness()
    for trigger: ListeningController.Trigger in [
        .outputDeviceChanged, .tapFormatChanged, .wokeFromSleep, .willSleep, .screensSlept, .screensWoke,
    ] {
        harness.controller.handle(trigger)
    }
    harness.tap.fire(.outputDeviceChanged)
    #expect(harness.lines.isEmpty)
    #expect(harness.scheduler.pendingCount == 0)
    #expect(harness.tap.startCalls == 0)
}

@MainActor
@Test func withoutRebuildingTriggersAreOnlyPrinted() {
    let harness = Harness(rebuildsOnTriggers: false)
    harness.startListening()
    harness.tap.outputDevice = "usb, 96000 Hz"

    harness.tap.fire(.outputDeviceChanged)
    harness.tap.fire(.formatChanged)
    harness.controller.handle(.wokeFromSleep)
    #expect(harness.lines == [
        "audio: event 09:41:07: output device changed (usb, 96000 Hz)",
        "audio: event 09:41:07: tap format changed",
        "audio: event 09:41:07: woke from sleep",
    ])
    #expect(harness.scheduler.pendingCount == 0)
    #expect(harness.tap.startCalls == 1)
    #expect(harness.tap.stopCalls == 0)
}

@MainActor
@Test func sleepAndScreenEventsAreOnlyPrinted() {
    let harness = Harness()
    harness.startListening()
    harness.controller.handle(.willSleep)
    harness.date += 1
    harness.controller.handle(.screensSlept)
    harness.date += 1
    harness.controller.handle(.screensWoke)
    #expect(harness.lines == [
        "audio: event 09:41:07: will sleep",
        "audio: event 09:41:08: screens slept",
        "audio: event 09:41:09: screens woke",
    ])
    #expect(harness.scheduler.pendingCount == 0)
    #expect(harness.tap.stopCalls == 0)
}

@MainActor
@Test func aFailedRebuildIsRetriedOnce() {
    let harness = Harness()
    harness.startListening()
    harness.controller.handle(.wokeFromSleep)
    harness.tap.failure = .coreAudio(.createTap, -50)
    harness.scheduler.fireNext()

    #expect(harness.lines.last
        == "audio: rebuild failed 09:41:07 after woke from sleep: creating the process tap failed: OSStatus -50; retrying in 1 s")
    #expect(harness.scheduler.delays == [0.3, 1])
    // Not given up yet, so the menu still offers to stop.
    #expect(harness.controller.isListening)

    harness.tap.failure = nil
    harness.date += 1
    harness.scheduler.fireNext()
    #expect(harness.lines.last == "audio: rebuilt 09:41:08 after woke from sleep, 48000 Hz 2 ch")
    #expect(harness.controller.isListening)
    #expect(harness.tap.startCalls == 3)
    #expect(harness.scheduler.pendingCount == 0)
}

@MainActor
@Test func aRebuildThatFailsTwiceKeepsRetrying() {
    let harness = Harness()
    harness.startListening()
    harness.controller.handle(.wokeFromSleep)
    harness.tap.failure = .coreAudio(.createTap, -50)
    harness.scheduler.fireNext()
    harness.date += 1
    harness.scheduler.fireNext()

    #expect(harness.lines == [
        "audio: event 09:41:07: woke from sleep",
        "audio: rebuild failed 09:41:07 after woke from sleep: creating the process tap failed: OSStatus -50; retrying in 1 s",
        "audio: rebuild failed 09:41:08 after woke from sleep: creating the process tap failed: OSStatus -50; retrying in 30 s",
        "audio: can't hear audio 09:41:08: the tap is not running",
    ])
    #expect(harness.controller.isListening)
    #expect(harness.controller.cannotHearAudio)
    #expect(harness.scheduler.delays == [0.3, 1, 30])
    #expect(harness.scheduler.pendingCount == 1)

    harness.tap.failure = nil
    harness.date += 30
    harness.scheduler.fireNext()
    #expect(harness.lines.suffix(2) == [
        "audio: rebuilt 09:41:38 after woke from sleep, 48000 Hz 2 ch",
        "audio: can't hear audio cleared 09:41:38",
    ])
    #expect(harness.lines.count == 6)
    #expect(harness.tap.isRunning)
    #expect(!harness.controller.cannotHearAudio)
}

@MainActor
@Test func aTriggerDuringTheRetryWaitJoinsTheRetry() {
    let harness = Harness()
    harness.startListening()
    harness.controller.handle(.wokeFromSleep)
    harness.tap.failure = .coreAudio(.createTap, -50)
    harness.scheduler.fireNext()

    harness.controller.handle(.outputDeviceChanged)
    #expect(harness.scheduler.pendingCount == 1)
    harness.tap.failure = nil
    harness.scheduler.fireNext()
    #expect(harness.lines.last == "audio: rebuilt 09:41:07 after woke from sleep + output device changed, 48000 Hz 2 ch")
}

@MainActor
@Test func stopCancelsAPendingRebuild() {
    let harness = Harness()
    harness.startListening()
    harness.controller.handle(.outputDeviceChanged)
    harness.controller.stop()
    harness.scheduler.fireNext()

    #expect(harness.tap.startCalls == 1)
    #expect(harness.tap.stopCalls == 1)
    #expect(!harness.controller.isListening)
    #expect(harness.lines == [
        "audio: event 09:41:07: output device changed (unknown)",
        "audio: listening stopped",
    ])
}

@MainActor
@Test func stopCancelsAPendingRetry() {
    let harness = Harness()
    harness.startListening()
    harness.controller.handle(.tapFormatChanged)
    harness.tap.failure = .coreAudio(.createTap, -50)
    harness.scheduler.fireNext()
    #expect(harness.controller.isListening)

    harness.controller.toggle()
    #expect(!harness.controller.isListening)
    harness.tap.failure = nil
    harness.scheduler.fireNext()
    #expect(!harness.controller.isListening)
    #expect(harness.tap.startCalls == 2)
    #expect(harness.lines.last == "audio: listening stopped")
}

@MainActor
@Test func aReadingAfterARebuildCoversOnlyTheTimeSinceIt() {
    let harness = Harness()
    harness.startListening()

    // Loud audio before the rebuild, which must not show in the next reading.
    for _ in 0..<94 {
        harness.tap.counters.add(frames: 512, sumOfSquares: 10.24, peak: 0.5)
    }
    harness.time += 0.5
    harness.controller.handle(.wokeFromSleep)
    harness.scheduler.fireNext()

    // Half a second of zeros after it: 47 callbacks of 512 frames is 94 a second, 48128 frames a second.
    for _ in 0..<47 {
        harness.tap.counters.add(frames: 512, sumOfSquares: 0, peak: 0)
    }
    harness.time += 0.5
    harness.controller.printReading()
    #expect(harness.lines.suffix(2) == [
        "audio: silent (all zeros), 94 callbacks/s, 48128 frames/s, 48000 Hz 2 ch",
        "audio: features silent",
    ])
}

@MainActor
@Test func withoutStatsARebuildStillHappens() {
    let harness = Harness(printsStats: false)
    harness.startListening()
    harness.controller.handle(.outputDeviceChanged)
    harness.scheduler.fireNext()
    #expect(harness.tap.stopCalls == 1)
    #expect(harness.tap.startCalls == 2)
    #expect(harness.lines.isEmpty)
}

@MainActor
@Test func startPrintsTheOutputDeviceWhenItCanBeRead() {
    let harness = Harness()
    harness.tap.outputDevice = "built-in, 48000 Hz"
    harness.controller.start()
    #expect(harness.lines == ["audio: listening started, 48000 Hz 2 ch", "audio: output device: built-in, 48000 Hz"])
}

// MARK: - Workspace notifications

@Test func workspaceNotificationsMapToTriggers() {
    let table = ListeningController.Trigger.workspaceNotifications
    #expect(table.count == 4)
    let map = Dictionary(uniqueKeysWithValues: table.map { ($0.0, $0.1) })
    #expect(map[NSWorkspace.didWakeNotification] == .wokeFromSleep)
    #expect(map[NSWorkspace.willSleepNotification] == .willSleep)
    #expect(map[NSWorkspace.screensDidSleepNotification] == .screensSlept)
    #expect(map[NSWorkspace.screensDidWakeNotification] == .screensWoke)
}

@Test func onlyThePlanTriggersAndTheControllersOwnRebuild() {
    let rebuilding: [ListeningController.Trigger] = [
        .outputDeviceChanged, .tapFormatChanged, .wokeFromSleep, .nothingHeard, .tapNotRunning,
    ]
    let printed: [ListeningController.Trigger] = [.willSleep, .screensSlept, .screensWoke]
    #expect(rebuilding.allSatisfy { $0.causesRebuild })
    #expect(printed.allSatisfy { !$0.causesRebuild })
}

// MARK: - Lines

@Test func newStatsLineFormatting() {
    #expect(ListeningController.statsLine(.outputDevice("built-in, 48000 Hz")) == "audio: output device: built-in, 48000 Hz")

    #expect(
        ListeningController.statsLine(.event(.outputDeviceChanged, time: "09:41:07", outputDevice: "bluetooth, 44100 Hz"))
            == "audio: event 09:41:07: output device changed (bluetooth, 44100 Hz)"
    )
    #expect(
        ListeningController.statsLine(.event(.outputDeviceChanged, time: "09:41:07"))
            == "audio: event 09:41:07: output device changed (unknown)"
    )
    let plain: [(ListeningController.Trigger, String)] = [
        (.tapFormatChanged, "tap format changed"),
        (.wokeFromSleep, "woke from sleep"),
        (.nothingHeard, "nothing heard"),
        (.tapNotRunning, "tap not running"),
        (.willSleep, "will sleep"),
        (.screensSlept, "screens slept"),
        (.screensWoke, "screens woke"),
    ]
    for (trigger, name) in plain {
        #expect(ListeningController.statsLine(.event(trigger, time: "09:41:07")) == "audio: event 09:41:07: \(name)")
    }

    #expect(
        ListeningController.statsLine(
            .rebuilt(reasons: [.outputDeviceChanged, .tapFormatChanged], time: "09:41:07", format: format44k)
        ) == "audio: rebuilt 09:41:07 after output device changed + tap format changed, 44100 Hz 2 ch"
    )
    #expect(
        ListeningController.statsLine(
            .rebuildFailed(reasons: [.wokeFromSleep], time: "09:41:07", error: "it broke", retryIn: 1)
        ) == "audio: rebuild failed 09:41:07 after woke from sleep: it broke; retrying in 1 s"
    )
    #expect(
        ListeningController.statsLine(
            .rebuildFailed(reasons: [.wokeFromSleep], time: "09:41:08", error: "it broke", retryIn: 30)
        ) == "audio: rebuild failed 09:41:08 after woke from sleep: it broke; retrying in 30 s"
    )

    #expect(
        ListeningController.statsLine(.cannotHearAudio(.nothingHeard, time: "09:41:17"))
            == "audio: can't hear audio 09:41:17: the output device is in use but nothing is heard"
    )
    #expect(
        ListeningController.statsLine(.cannotHearAudio(.tapNotRunning, time: "09:41:08"))
            == "audio: can't hear audio 09:41:08: the tap is not running"
    )
    #expect(
        ListeningController.statsLine(.cannotHearAudioCleared(time: "09:41:30"))
            == "audio: can't hear audio cleared 09:41:30"
    )
}

@Test func clockTimeFormatting() throws {
    let utc = try #require(TimeZone(secondsFromGMT: 0))
    // 09:41:07 on 1 January 1970, UTC.
    let nineFortyOne = Date(timeIntervalSince1970: 9 * 3600 + 41 * 60 + 7)
    #expect(ListeningController.clockTime(nineFortyOne, timeZone: utc) == "09:41:07")
    #expect(ListeningController.clockTime(Date(timeIntervalSince1970: 0), timeZone: utc) == "00:00:00")
    #expect(ListeningController.clockTime(Date(timeIntervalSince1970: 86399), timeZone: utc) == "23:59:59")
    // In 24-hour form, and in the zone given.
    let plusFive = try #require(TimeZone(secondsFromGMT: 5 * 3600))
    #expect(ListeningController.clockTime(nineFortyOne, timeZone: plusFive) == "14:41:07")
}
