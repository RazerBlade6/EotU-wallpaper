import EyeCore
@testable import EyeOfTheUniverse
import Foundation
import Testing

// Everything here runs against fake collaborators that record their calls in order, a scheduler
// the tests fire by hand and clocks the tests set. Nothing touches Metal or a tap.

/// 14:02:11 local time, so the expected time stamps can be written out whatever the time zone.
private let afternoon: Date = {
    let parts = DateComponents(year: 2026, month: 12, day: 14, hour: 14, minute: 2, second: 11)
    return Calendar.current.date(from: parts)!
}()

private let mains = PowerConditions()
private let battery = PowerConditions(onBattery: true)
private let lowPower = PowerConditions(lowPowerMode: true)
private let both = PowerConditions(onBattery: true, lowPowerMode: true)

/// A call made to the fake collaborators.
private enum Call: Equatable {
    case setResting(Bool)
    case settleAtOnce
    case setViewsPaused(Bool)
    case startListening
    case stopListening
}

/// Holds scheduled work until a test fires it.
@MainActor
private final class RecordingScheduler {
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

    /// Runs the work at `index`, in the order it was scheduled, out of turn.
    func fire(at index: Int) {
        work.remove(at: index)()
    }
}

/// A controller on fake collaborators. The scene is at rest only when the test says so.
@MainActor
private final class Harness {
    let scheduler = RecordingScheduler()
    var calls: [Call] = []
    var lines: [String] = []
    var sceneAtRest = false
    var drawn = true
    var time = 100.0
    var date = afternoon
    private(set) var controller: PlaybackController!

    init(power: PowerConditions = mains, listens: Bool = true, printsStats: Bool = true) {
        controller = PlaybackController(
            power: power,
            collaborators: PlaybackController.Collaborators(
                setResting: { [unowned self] in self.calls.append(.setResting($0)) },
                isSceneAtRest: { [unowned self] in self.sceneAtRest },
                settleAtOnce: { [unowned self] in
                    self.calls.append(.settleAtOnce)
                    self.sceneAtRest = true
                },
                restEaseOut: { 1 },
                setViewsPaused: { [unowned self] in self.calls.append(.setViewsPaused($0)) },
                startListening: { [unowned self] in self.calls.append(.startListening) },
                stopListening: { [unowned self] in self.calls.append(.stopListening) },
                hasDrawnAFrame: { [unowned self] in self.drawn }
            ),
            listens: listens,
            printsStats: printsStats,
            output: { [unowned self] in self.lines.append($0) },
            now: { [unowned self] in self.time },
            wallClock: { [unowned self] in self.date },
            schedule: { [unowned self] in self.scheduler.schedule($0, $1) }
        )
    }

    /// Starts the controller running with a frame drawn, and forgets what that did.
    func settle() {
        controller.start()
        calls = []
        lines = []
    }

    /// Moves both clocks on by `seconds`.
    func wait(_ seconds: Double) {
        time += seconds
        date += seconds
    }
}

// MARK: - Launch

@MainActor
@Test func nothingHappensUntilStart() {
    let harness = Harness(power: battery)
    #expect(harness.controller.state == .pausedByPower)
    #expect(harness.controller.isPaused)
    #expect(harness.controller.machine == PlaybackStateMachine(power: battery))
    #expect(harness.calls.isEmpty)
    #expect(harness.lines.isEmpty)
}

@MainActor
@Test func aLaunchRunningWithAFrameDrawnListensAtOnce() {
    let harness = Harness()
    harness.controller.start()
    #expect(harness.controller.state == .running)
    #expect(harness.calls == [.startListening])
    #expect(harness.lines == ["playback: running"])
    #expect(harness.scheduler.pendingCount == 0)

    // Only the first call does anything.
    harness.controller.start()
    #expect(harness.calls == [.startListening])
    #expect(harness.lines == ["playback: running"])
}

@MainActor
@Test func aLaunchRunningWithoutAFrameWaitsForOne() {
    let harness = Harness()
    harness.drawn = false
    harness.controller.start()
    #expect(harness.calls.isEmpty)
    #expect(harness.scheduler.delays == [DeferredStart.pollInterval])

    harness.scheduler.fireNext()
    #expect(harness.calls.isEmpty)
    harness.drawn = true
    harness.scheduler.fireNext()
    #expect(harness.calls == [.startListening])
    #expect(harness.scheduler.pendingCount == 0)
}

@MainActor
@Test func aLaunchRunningListensAtTheTimeLimitIfNothingIsDrawn() {
    let harness = Harness()
    harness.drawn = false
    harness.controller.start()
    for _ in 1 ..< DeferredStart.maximumPolls {
        harness.scheduler.fireNext()
    }
    #expect(harness.calls.isEmpty)
    harness.scheduler.fireNext()
    #expect(harness.calls == [.startListening])
}

@MainActor
@Test func aPauseWhileWaitingForTheFirstFrameMeansListeningNeverStarts() {
    let harness = Harness()
    harness.drawn = false
    harness.sceneAtRest = true
    harness.controller.start()
    harness.controller.pause()
    harness.drawn = true
    while harness.scheduler.pendingCount > 0 {
        harness.scheduler.fireNext()
    }
    #expect(!harness.calls.contains(.startListening))
    #expect(harness.calls == [.setResting(true), .setViewsPaused(true), .stopListening])
}

@MainActor
@Test func aLaunchOnRestrictedPowerIsPaused() {
    for power in [battery, lowPower, both] {
        let harness = Harness(power: power)
        harness.controller.start()
        #expect(harness.controller.state == .pausedByPower)
        #expect(harness.calls == [.setResting(true), .setViewsPaused(true)])
        // Nothing to settle: no deadline, and no settled line.
        #expect(harness.scheduler.pendingCount == 0)
        #expect(harness.lines == ["playback: paused by power"])

        harness.controller.sceneSettled()
        #expect(harness.calls == [.setResting(true), .setViewsPaused(true)])
        #expect(harness.lines == ["playback: paused by power"])
    }
}

@MainActor
@Test func everyChangeOfStateIsReportedAfterItIsActedOn() {
    let harness = Harness()
    var reports: [PlaybackState] = []
    var callsAtReport: [[Call]] = []
    harness.controller.onStateChanged = { [unowned harness] state in
        reports.append(state)
        callsAtReport.append(harness.calls)
    }
    // The launch is not a change.
    harness.settle()
    #expect(reports.isEmpty)

    harness.controller.pause()
    harness.controller.pause()
    harness.controller.resume()
    harness.controller.powerChanged(battery)
    // The facts change and the state does not: nothing to report.
    harness.controller.powerChanged(both)
    harness.controller.powerChanged(mains)
    #expect(reports == [.pausedByUser, .running, .pausedByPower, .running])
    // By the time of the first report the pause has already been acted on.
    #expect(callsAtReport.first == [.setResting(true), .setViewsPaused(true)])
}

// MARK: - Pausing

@MainActor
@Test func aPauseRestsTheSceneAndStopsListeningOnlyWhenItSettles() {
    let harness = Harness()
    harness.settle()
    harness.controller.pause()
    #expect(harness.controller.state == .pausedByUser)
    #expect(harness.calls == [.setResting(true), .setViewsPaused(true)])
    #expect(harness.lines == ["playback: event 14:02:11: paused by user"])
    #expect(harness.scheduler.delays == [1.5])

    harness.wait(1)
    harness.controller.sceneSettled()
    #expect(harness.calls == [.setResting(true), .setViewsPaused(true), .stopListening])
    #expect(harness.lines.last == "playback: settled 14:02:12 after 1.0 s, listening stopped")

    // A second arrival does nothing.
    harness.controller.sceneSettled()
    #expect(harness.calls.filter { $0 == .stopListening }.count == 1)
    #expect(harness.lines.count == 2)

    // Nor does the deadline once the scene has settled.
    harness.scheduler.fireNext()
    #expect(harness.calls == [.setResting(true), .setViewsPaused(true), .stopListening])
    #expect(harness.lines.count == 2)
}

@MainActor
@Test func aPauseWithTheSceneAlreadyAtRestSettlesAtOnce() {
    let harness = Harness()
    harness.settle()
    harness.sceneAtRest = true
    harness.controller.pause()
    #expect(harness.calls == [.setResting(true), .setViewsPaused(true), .stopListening])
    #expect(harness.scheduler.pendingCount == 0)
    #expect(harness.lines == [
        "playback: event 14:02:11: paused by user",
        "playback: settled 14:02:11 after 0.0 s, listening stopped",
    ])
}

@MainActor
@Test func theDeadlinePutsTheSceneAtRestAndStopsListening() {
    let harness = Harness()
    harness.settle()
    harness.controller.pause()
    harness.wait(1.5)
    harness.scheduler.fireNext()
    #expect(harness.calls == [.setResting(true), .setViewsPaused(true), .settleAtOnce, .stopListening])
    #expect(harness.lines.last == "playback: settled 14:02:12 after 1.5 s at the deadline, listening stopped")

    // The scene's arrival after it does nothing.
    harness.controller.sceneSettled()
    #expect(harness.calls.filter { $0 == .stopListening }.count == 1)
}

@MainActor
@Test func theDeadlineFollowsTheEaseToRest() {
    let harness = Harness()
    harness.settle()
    harness.controller.pause()
    #expect(harness.scheduler.delays == [1 + PlaybackController.deadlineMargin])
}

// MARK: - Resuming

@MainActor
@Test func aResumeDuringTheEaseToRestTurnsItRound() {
    let harness = Harness()
    harness.settle()
    harness.controller.pause()
    harness.wait(0.4)
    harness.controller.resume()
    #expect(harness.controller.state == .running)
    #expect(harness.calls == [
        .setResting(true), .setViewsPaused(true),
        .setResting(false), .setViewsPaused(false), .startListening,
    ])
    #expect(!harness.calls.contains(.stopListening))

    // The stale deadline does nothing, and neither does the scene settling.
    harness.scheduler.fireNext()
    harness.controller.sceneSettled()
    #expect(!harness.calls.contains(.stopListening))
    #expect(!harness.calls.contains(.settleAtOnce))
    #expect(harness.lines == [
        "playback: event 14:02:11: paused by user",
        "playback: event 14:02:11: running",
    ])
}

@MainActor
@Test func onlyTheNewestPausesDeadlineCounts() {
    let harness = Harness()
    harness.settle()
    harness.controller.pause()
    harness.controller.resume()
    harness.wait(0.2)
    harness.controller.pause()
    #expect(harness.scheduler.pendingCount == 2)
    harness.calls = []

    // The first pause's deadline does nothing, also with a pause waiting to settle.
    harness.scheduler.fire(at: 0)
    #expect(harness.calls.isEmpty)

    harness.wait(1.5)
    harness.scheduler.fireNext()
    #expect(harness.calls == [.settleAtOnce, .stopListening])
    #expect(harness.lines.last == "playback: settled 14:02:12 after 1.5 s at the deadline, listening stopped")
}

@MainActor
@Test func aResumeFromAFullPauseStartsListening() {
    let harness = Harness()
    harness.settle()
    harness.controller.pause()
    harness.controller.sceneSettled()
    harness.calls = []

    harness.controller.resume()
    #expect(harness.calls == [.setResting(false), .setViewsPaused(false), .startListening])
    #expect(harness.lines.last == "playback: event 14:02:11: running")
}

@MainActor
@Test func aResumeWithoutAFrameDrawnWaitsForOne() {
    let harness = Harness(power: battery)
    harness.drawn = false
    harness.controller.start()
    harness.calls = []

    harness.controller.resume()
    #expect(harness.calls == [.setResting(false), .setViewsPaused(false)])
    harness.drawn = true
    harness.scheduler.fireNext()
    #expect(harness.calls == [.setResting(false), .setViewsPaused(false), .startListening])
}

// MARK: - Power

@MainActor
@Test func unpluggingPausesAndPluggingInResumes() {
    let harness = Harness()
    harness.settle()
    harness.sceneAtRest = true
    harness.controller.powerChanged(battery)
    #expect(harness.controller.state == .pausedByPower)
    #expect(harness.calls == [.setResting(true), .setViewsPaused(true), .stopListening])
    #expect(harness.lines.first == "playback: event 14:02:11: paused by power")

    harness.calls = []
    harness.controller.powerChanged(mains)
    #expect(harness.controller.state == .running)
    #expect(harness.calls == [.setResting(false), .setViewsPaused(false), .startListening])
    #expect(harness.lines.last == "playback: event 14:02:11: running")
}

@MainActor
@Test func powerReturningLeavesAUserPauseAlone() {
    let harness = Harness()
    harness.settle()
    harness.sceneAtRest = true
    harness.controller.pause()
    harness.controller.powerChanged(battery)
    harness.calls = []
    harness.lines = []

    harness.controller.powerChanged(mains)
    #expect(harness.controller.state == .pausedByUser)
    #expect(harness.calls.isEmpty)
    #expect(harness.lines.isEmpty)
}

@MainActor
@Test func aRepeatOfTheSamePowerFactsDoesNothing() {
    let harness = Harness(power: battery)
    harness.controller.start()
    harness.controller.resume()
    harness.calls = []
    harness.lines = []

    // A manual resume on battery survives a report of the same facts.
    harness.controller.powerChanged(battery)
    #expect(harness.controller.state == .running)
    #expect(harness.calls.isEmpty)
    #expect(harness.lines.isEmpty)
}

// MARK: - Ignored events

@MainActor
@Test func eventsTheMachineIgnoresDoNothing() {
    let harness = Harness()
    harness.settle()
    harness.controller.resume()
    #expect(harness.calls.isEmpty)
    #expect(harness.lines.isEmpty)

    harness.sceneAtRest = true
    harness.controller.pause()
    harness.calls = []
    harness.lines = []
    harness.controller.pause()
    #expect(harness.controller.state == .pausedByUser)
    #expect(harness.calls.isEmpty)
    #expect(harness.lines.isEmpty)
}

@MainActor
@Test func aPauseByPowerIsNotTurnedIntoAPauseByTheUser() {
    let harness = Harness(power: battery)
    harness.settle()
    harness.controller.pause()
    #expect(harness.controller.state == .pausedByPower)
    #expect(harness.calls.isEmpty)
    #expect(harness.lines.isEmpty)
}

@MainActor
@Test func theSceneSettlingWhileRunningDoesNothing() {
    let harness = Harness()
    harness.settle()
    harness.controller.sceneSettled()
    #expect(harness.calls.isEmpty)
    #expect(harness.lines.isEmpty)
}

// MARK: - Not listening

@MainActor
@Test func withoutListeningNothingIsEverStarted() {
    let harness = Harness(listens: false)
    harness.drawn = false
    harness.controller.start()
    #expect(harness.calls.isEmpty)
    #expect(harness.scheduler.pendingCount == 0)

    harness.drawn = true
    harness.sceneAtRest = true
    harness.controller.pause()
    harness.controller.resume()
    #expect(!harness.calls.contains(.startListening))
    #expect(Array(harness.calls.prefix(2)) == [.setResting(true), .setViewsPaused(true)])
    #expect(Array(harness.calls.suffix(2)) == [.setResting(false), .setViewsPaused(false)])
}

// MARK: - Visibility

@MainActor
@Test func nothingVisibleStopsListeningOnlyAfterTheDelay() {
    let harness = Harness()
    harness.settle()
    harness.controller.displaysVisibleChanged(false)
    #expect(!harness.controller.anyDisplayVisible)
    #expect(harness.calls.isEmpty)
    #expect(harness.lines.isEmpty)
    #expect(PlaybackController.hiddenListeningDelay == 2)
    #expect(harness.scheduler.delays == [PlaybackController.hiddenListeningDelay])

    harness.wait(2)
    harness.scheduler.fireNext()
    // A suspension, not a pause: the state, the scene and the views are left alone.
    #expect(harness.calls == [.stopListening])
    #expect(harness.lines == ["playback: event 14:02:13: listening suspended, nothing visible"])
    #expect(harness.controller.state == .running)
    #expect(harness.scheduler.pendingCount == 0)
}

@MainActor
@Test func aDisplayVisibleAgainBeforeTheCheckKeepsListening() {
    let harness = Harness()
    harness.settle()
    harness.controller.displaysVisibleChanged(false)
    harness.wait(1)
    harness.controller.displaysVisibleChanged(true)
    harness.scheduler.fireNext()
    // Starting again is harmless: the listening controller does nothing if already listening.
    #expect(!harness.calls.contains(.stopListening))
    #expect(harness.lines.isEmpty)
}

@MainActor
@Test func onlyTheNewestVisibilityCheckCounts() {
    let harness = Harness()
    harness.settle()
    harness.controller.displaysVisibleChanged(false)
    harness.wait(1)
    harness.controller.displaysVisibleChanged(true)
    harness.wait(1)
    harness.controller.displaysVisibleChanged(false)
    #expect(harness.scheduler.pendingCount == 2)
    harness.calls = []

    harness.scheduler.fire(at: 0)
    #expect(harness.calls.isEmpty)
    #expect(harness.lines.isEmpty)

    harness.wait(2)
    harness.scheduler.fireNext()
    #expect(harness.calls == [.stopListening])
    #expect(harness.lines == ["playback: event 14:02:15: listening suspended, nothing visible"])
}

@MainActor
@Test func aDisplayVisibleAfterASuspensionStartsListeningAgain() {
    let harness = Harness()
    harness.settle()
    harness.controller.displaysVisibleChanged(false)
    harness.scheduler.fireNext()
    harness.calls = []
    harness.lines = []

    harness.wait(5)
    harness.controller.displaysVisibleChanged(true)
    #expect(harness.calls == [.startListening])
    #expect(harness.lines == ["playback: event 14:02:16: listening resumed, a display is visible"])
    #expect(harness.controller.state == .running)

    // A second suspension and resumption print again.
    harness.controller.displaysVisibleChanged(false)
    harness.scheduler.fireNext()
    harness.controller.displaysVisibleChanged(true)
    #expect(harness.calls == [.startListening, .stopListening, .startListening])
    #expect(harness.lines.count == 3)
}

@MainActor
@Test func aPauseByPowerWhileSuspendedSettlesAtItsDeadlineAndStartsNothingOnShowing() {
    let harness = Harness()
    harness.settle()
    harness.controller.displaysVisibleChanged(false)
    harness.scheduler.fireNext()
    harness.calls = []
    harness.lines = []

    harness.controller.powerChanged(battery)
    #expect(harness.controller.state == .pausedByPower)
    #expect(harness.calls == [.setResting(true), .setViewsPaused(true)])
    harness.wait(1.5)
    harness.scheduler.fireNext()
    #expect(harness.calls == [.setResting(true), .setViewsPaused(true), .settleAtOnce, .stopListening])
    #expect(harness.lines == [
        "playback: event 14:02:11: paused by power",
        "playback: settled 14:02:12 after 1.5 s at the deadline, listening stopped",
    ])

    harness.calls = []
    harness.lines = []
    harness.controller.displaysVisibleChanged(true)
    #expect(harness.calls.isEmpty)
    #expect(harness.lines.isEmpty)

    // Plugging in then starts listening, with no resumed line: the suspension is over.
    harness.controller.powerChanged(mains)
    #expect(harness.calls == [.setResting(false), .setViewsPaused(false), .startListening])
    #expect(harness.lines == ["playback: event 14:02:12: running"])
}

@MainActor
@Test func nothingVisibleWhilePausedPrintsNothing() {
    let harness = Harness()
    harness.settle()
    harness.sceneAtRest = true
    harness.controller.pause()
    harness.calls = []
    harness.lines = []

    harness.controller.displaysVisibleChanged(false)
    harness.scheduler.fireNext()
    // Stopping again is harmless: the listening controller does nothing if not listening.
    #expect(harness.calls == [.stopListening])
    #expect(harness.lines.isEmpty)

    harness.controller.displaysVisibleChanged(true)
    #expect(harness.calls == [.stopListening])
    #expect(harness.lines.isEmpty)

    harness.controller.resume()
    #expect(harness.calls == [.stopListening, .setResting(false), .setViewsPaused(false), .startListening])
    #expect(harness.lines == ["playback: event 14:02:11: running"])
}

@MainActor
@Test func aUserResumeWhileNothingIsVisibleListensOnlyOnceADisplayIs() {
    let harness = Harness()
    harness.settle()
    harness.sceneAtRest = true
    harness.controller.pause()
    harness.controller.displaysVisibleChanged(false)
    harness.scheduler.fireNext()
    harness.calls = []
    harness.lines = []

    harness.controller.resume()
    #expect(harness.calls == [.setResting(false), .setViewsPaused(false)])
    #expect(harness.scheduler.pendingCount == 0)

    harness.controller.displaysVisibleChanged(true)
    #expect(harness.calls == [.setResting(false), .setViewsPaused(false), .startListening])
    #expect(harness.lines == [
        "playback: event 14:02:11: running",
        "playback: event 14:02:11: listening resumed, a display is visible",
    ])
}

@MainActor
@Test func powerReturningWhileNothingIsVisibleListensOnlyOnceADisplayIs() {
    let harness = Harness(power: battery)
    harness.settle()
    harness.controller.displaysVisibleChanged(false)

    harness.controller.powerChanged(mains)
    #expect(harness.controller.state == .running)
    #expect(harness.calls == [.setResting(false), .setViewsPaused(false)])

    harness.controller.displaysVisibleChanged(true)
    #expect(harness.calls == [.setResting(false), .setViewsPaused(false), .startListening])
    // The check from while it was hidden does nothing.
    harness.scheduler.fireNext()
    #expect(harness.scheduler.pendingCount == 0)
    #expect(harness.calls == [.setResting(false), .setViewsPaused(false), .startListening])
    #expect(harness.lines == ["playback: event 14:02:11: running"])
}

@MainActor
@Test func aLaunchRunningWithNothingVisibleListensOnlyOnceADisplayIs() {
    let harness = Harness()
    harness.drawn = false
    // The monitor's first refresh comes before `start()`: only the fact is kept.
    harness.controller.displaysVisibleChanged(false)
    #expect(harness.scheduler.pendingCount == 0)
    harness.controller.start()
    #expect(harness.lines == ["playback: running"])

    // Nothing waits for a frame, so nothing starts at the time limit either.
    for _ in 0 ..< DeferredStart.maximumPolls {
        harness.scheduler.fireNext()
    }
    harness.drawn = true
    harness.scheduler.fireNext()
    #expect(harness.calls.isEmpty)
    #expect(harness.scheduler.pendingCount == 0)

    harness.drawn = false
    harness.controller.displaysVisibleChanged(true)
    #expect(harness.calls.isEmpty)
    harness.drawn = true
    harness.scheduler.fireNext()
    #expect(harness.calls == [.startListening])
    // Nothing was suspended, so nothing is resumed.
    #expect(harness.lines == ["playback: running"])
}

@MainActor
@Test func aStartWaitingForTheFirstFrameStartsNothingOnceNothingIsVisible() {
    let harness = Harness()
    harness.drawn = false
    harness.controller.start()
    harness.controller.displaysVisibleChanged(false)
    #expect(harness.scheduler.delays == [DeferredStart.pollInterval, PlaybackController.hiddenListeningDelay])

    // The waiting start reaches its time limit before the check fires.
    harness.scheduler.fire(at: 0)
    for _ in 1 ..< DeferredStart.maximumPolls {
        harness.scheduler.fire(at: harness.scheduler.pendingCount - 1)
    }
    #expect(harness.scheduler.pendingCount == 1)
    #expect(harness.calls.isEmpty)

    harness.scheduler.fireNext()
    #expect(harness.calls == [.stopListening])
    #expect(harness.lines.last == "playback: event 14:02:11: listening suspended, nothing visible")
}

@MainActor
@Test func theCheckCancelsAStartWaitingForTheFirstFrame() {
    let harness = Harness()
    harness.drawn = false
    harness.controller.start()
    harness.controller.displaysVisibleChanged(false)
    harness.scheduler.fire(at: 1)
    #expect(harness.calls == [.stopListening])

    harness.drawn = true
    while harness.scheduler.pendingCount > 0 {
        harness.scheduler.fireNext()
    }
    #expect(harness.calls == [.stopListening])
}

@MainActor
@Test func aPauseStillSettlingWhenTheCheckFiresStopsListeningThen() {
    let harness = Harness()
    harness.settle()
    harness.controller.pause()
    harness.controller.displaysVisibleChanged(false)
    #expect(harness.scheduler.delays == [1.5, PlaybackController.hiddenListeningDelay])

    harness.scheduler.fire(at: 1)
    #expect(harness.calls == [.setResting(true), .setViewsPaused(true), .stopListening])
    #expect(harness.lines == ["playback: event 14:02:11: paused by user"])

    harness.wait(1)
    harness.controller.sceneSettled()
    #expect(harness.calls == [.setResting(true), .setViewsPaused(true), .stopListening, .stopListening])
    #expect(harness.lines.last == "playback: settled 14:02:12 after 1.0 s, listening stopped")
    harness.scheduler.fireNext()
    #expect(harness.calls.count == 4)
}

@MainActor
@Test func withoutListeningVisibilityNeverStartsIt() {
    let harness = Harness(listens: false)
    harness.controller.displaysVisibleChanged(false)
    harness.controller.start()
    harness.controller.displaysVisibleChanged(true)
    harness.controller.displaysVisibleChanged(false)
    harness.scheduler.fireNext()
    harness.controller.displaysVisibleChanged(true)
    harness.sceneAtRest = true
    harness.controller.pause()
    harness.controller.displaysVisibleChanged(false)
    harness.controller.resume()
    harness.controller.displaysVisibleChanged(true)
    while harness.scheduler.pendingCount > 0 {
        harness.scheduler.fireNext()
    }
    #expect(!harness.calls.contains(.startListening))
}

@Test func playbackListeningLinesHaveTheAgreedShapes() {
    #expect(
        PlaybackController.statsLine(.listeningSuspended(time: "14:02:13"))
            == "playback: event 14:02:13: listening suspended, nothing visible"
    )
    #expect(
        PlaybackController.statsLine(.listeningResumed(time: "14:05:00"))
            == "playback: event 14:05:00: listening resumed, a display is visible"
    )
}

// MARK: - Stats lines

@Test func playbackStatsLinesHaveTheAgreedShapes() {
    #expect(PlaybackController.statsLine(.launch(.running)) == "playback: running")
    #expect(PlaybackController.statsLine(.launch(.pausedByPower)) == "playback: paused by power")
    #expect(
        PlaybackController.statsLine(.change(.pausedByUser, time: "14:02:11"))
            == "playback: event 14:02:11: paused by user"
    )
    #expect(
        PlaybackController.statsLine(.change(.pausedByPower, time: "14:02:11"))
            == "playback: event 14:02:11: paused by power"
    )
    #expect(PlaybackController.statsLine(.change(.running, time: "14:02:11")) == "playback: event 14:02:11: running")
    #expect(
        PlaybackController.statsLine(.settled(time: "14:02:12", after: 1.04, atDeadline: false))
            == "playback: settled 14:02:12 after 1.0 s, listening stopped"
    )
    #expect(
        PlaybackController.statsLine(.settled(time: "14:02:12", after: 1.5, atDeadline: true))
            == "playback: settled 14:02:12 after 1.5 s at the deadline, listening stopped"
    )
}

@MainActor
@Test func withoutStatsNothingIsPrintedButEverythingHappens() {
    let harness = Harness(printsStats: false)
    harness.controller.start()
    harness.controller.pause()
    harness.scheduler.fireNext()
    harness.controller.resume()
    #expect(harness.lines.isEmpty)
    #expect(harness.calls == [
        .startListening,
        .setResting(true), .setViewsPaused(true), .settleAtOnce, .stopListening,
        .setResting(false), .setViewsPaused(false), .startListening,
    ])
}
