import AppKit
import CoreGraphics
import EyeCore
@testable import EyeOfTheUniverse
import Foundation
import Testing

// Everything here runs against fake displays, fake windows, private notification centres and
// clocks the tests set: no real windows, no real notifications on any shared centre.

/// 21:07:39 local time, so the expected time stamps can be written out whatever the time zone.
private let evening: Date = {
    let parts = DateComponents(year: 2026, month: 12, day: 13, hour: 21, minute: 7, second: 39)
    return Calendar.current.date(from: parts)!
}()

@MainActor
private final class Harness {
    var displays: [CGDirectDisplayID] = [1]
    /// Displays whose window does not report itself visible.
    var occluded: Set<CGDirectDisplayID> = []
    var frames: [CGDirectDisplayID: Int] = [:]
    /// Every suspend (`true`) and resume (`false`) call, in order.
    var suspendCalls: [(CGDirectDisplayID, Bool)] = []
    var lines: [String] = []
    var time: Double = 1000
    var date = evening
    /// Every any-visible report, in order.
    var anyVisibleReports: [Bool] = []
    private(set) var monitor: VisibilityMonitor!

    init(displays: [CGDirectDisplayID] = [1], suspends: Bool = true, printsStats: Bool = true) {
        self.displays = displays
        monitor = VisibilityMonitor(
            displays: { [unowned self] in self.displays },
            isWindowVisible: { [unowned self] in !self.occluded.contains($0) },
            setSuspended: { [unowned self] in self.suspendCalls.append(($0, $1)) },
            framesDrawn: { [unowned self] in self.frames[$0] ?? 0 },
            suspends: suspends,
            printsStats: printsStats,
            output: { [unowned self] in self.lines.append($0) },
            now: { [unowned self] in self.time },
            wallClock: { [unowned self] in self.date }
        )
        monitor.onAnyVisibleChanged = { [unowned self] in self.anyVisibleReports.append($0) }
    }

    /// Sees the current displays once and forgets what that printed.
    func settle() {
        monitor.refresh()
        lines = []
        suspendCalls = []
    }

    /// Moves both clocks on by `seconds`.
    func advance(_ seconds: Double) {
        time += seconds
        date += seconds
    }

    var suspends: [String] {
        suspendCalls.map { "\($0.0) \($0.1 ? "suspend" : "resume")" }
    }
}

// MARK: - Global signals

@MainActor
@Test func screensSleepAndWake() {
    let harness = Harness()
    harness.frames[1] = 5321
    harness.settle()

    harness.monitor.handle(.screensSlept)
    #expect(harness.lines == [
        "visibility: event 21:07:39: screens slept",
        "visibility: display 1 hidden 21:07:39 (screens asleep), 5321 frames drawn",
    ])
    #expect(harness.suspends == ["1 suspend"])

    harness.advance(13)
    harness.monitor.handle(.screensWoke)
    #expect(harness.lines.suffix(2) == [
        "visibility: event 21:07:52: screens woke",
        "visibility: display 1 visible 21:07:52 after 13.0 s, 5321 frames drawn",
    ])
    #expect(harness.suspends == ["1 suspend", "1 resume"])
}

@MainActor
@Test func sessionResignsAndBecomesActive() {
    let harness = Harness()
    harness.settle()

    harness.monitor.handle(.sessionResigned)
    #expect(harness.lines == [
        "visibility: event 21:07:39: session resigned",
        "visibility: display 1 hidden 21:07:39 (session inactive), 0 frames drawn",
    ])
    #expect(harness.suspends == ["1 suspend"])

    harness.advance(2.26)
    harness.monitor.handle(.sessionBecameActive)
    #expect(harness.lines.suffix(2) == [
        "visibility: event 21:07:41: session active",
        "visibility: display 1 visible 21:07:41 after 2.3 s, 0 frames drawn",
    ])
    #expect(harness.suspends == ["1 suspend", "1 resume"])
}

@MainActor
@Test func screenLocksAndUnlocksArePrintedAndHideNothing() {
    let harness = Harness()
    harness.frames[1] = 7
    harness.settle()

    harness.monitor.handle(.screenLocked)
    #expect(harness.lines == ["visibility: event 21:07:39: screen locked"])
    #expect(harness.suspendCalls.isEmpty)
    #expect(harness.monitor.isVisible(1) == true)

    harness.advance(60)
    harness.monitor.handle(.screenUnlocked)
    #expect(harness.lines == [
        "visibility: event 21:07:39: screen locked",
        "visibility: event 21:08:39: screen unlocked",
    ])
    #expect(harness.suspendCalls.isEmpty)
    #expect(harness.anyVisibleReports.isEmpty)
}

@MainActor
@Test func aLockNeverFollowedByAnUnlockLeavesTheDisplayToTheOtherSignals() {
    let harness = Harness()
    harness.settle()
    harness.monitor.handle(.screenLocked)
    harness.occluded = [1]
    harness.monitor.refresh()
    harness.occluded = []
    harness.monitor.refresh()
    #expect(harness.monitor.isVisible(1) == true)
    #expect(harness.suspends == ["1 suspend", "1 resume"])
}

@MainActor
@Test func aGlobalSignalReachesEveryDisplay() {
    let harness = Harness(displays: [3, 1])
    harness.settle()

    harness.monitor.handle(.screensSlept)
    #expect(harness.lines == [
        "visibility: event 21:07:39: screens slept",
        "visibility: display 1 hidden 21:07:39 (screens asleep), 0 frames drawn",
        "visibility: display 3 hidden 21:07:39 (screens asleep), 0 frames drawn",
    ])
    #expect(harness.suspends == ["1 suspend", "3 suspend"])
}

@MainActor
@Test func aRepeatedSignalIsPrintedButChangesNothing() {
    let harness = Harness()
    harness.settle()

    harness.monitor.handle(.screensWoke)
    harness.monitor.handle(.sessionBecameActive)
    harness.monitor.handle(.screenUnlocked)
    #expect(harness.lines == [
        "visibility: event 21:07:39: screens woke",
        "visibility: event 21:07:39: session active",
        "visibility: event 21:07:39: screen unlocked",
    ])
    #expect(harness.suspendCalls.isEmpty)

    harness.monitor.handle(.screenLocked)
    harness.monitor.handle(.screenLocked)
    #expect(harness.lines.suffix(2) == [
        "visibility: event 21:07:39: screen locked",
        "visibility: event 21:07:39: screen locked",
    ])
    #expect(harness.suspendCalls.isEmpty)
}

// MARK: - Occlusion

@MainActor
@Test func occlusionHidesAndShowsADisplay() {
    let harness = Harness(displays: [1, 2])
    harness.frames = [1: 5321, 2: 99]
    harness.settle()

    harness.occluded = [1]
    harness.monitor.refresh()
    #expect(harness.lines == [
        "visibility: event 21:07:39: display 1 occlusion hidden",
        "visibility: display 1 hidden 21:07:39 (occluded), 5321 frames drawn",
    ])
    #expect(harness.suspends == ["1 suspend"])

    harness.advance(13)
    harness.occluded = []
    harness.monitor.refresh()
    #expect(harness.lines.suffix(2) == [
        "visibility: event 21:07:52: display 1 occlusion visible",
        "visibility: display 1 visible 21:07:52 after 13.0 s, 5321 frames drawn",
    ])
    #expect(harness.suspends == ["1 suspend", "1 resume"])
}

@MainActor
@Test func aRefreshThatChangesNothingPrintsNothing() {
    let harness = Harness(displays: [1, 2])
    harness.settle()
    harness.monitor.refresh()
    harness.monitor.refresh()
    #expect(harness.lines.isEmpty)
    #expect(harness.suspendCalls.isEmpty)
}

// MARK: - Combining reasons

@MainActor
@Test func reasonsInForceCombineInTheFixedOrder() {
    let harness = Harness()
    harness.settle()
    harness.occluded = [1]

    // The screens sleep while the window is already occluded but before a refresh noticed it,
    // so both reasons are in force at the moment the display becomes hidden.
    harness.monitor.handle(.screensSlept)
    #expect(harness.lines == [
        "visibility: event 21:07:39: screens slept",
        "visibility: event 21:07:39: display 1 occlusion hidden",
        "visibility: display 1 hidden 21:07:39 (occluded + screens asleep), 0 frames drawn",
    ])
    #expect(harness.suspends == ["1 suspend"])
}

@MainActor
@Test func everyReasonAtOnceIsInTheFixedOrder() {
    // No displays while the Mac-wide reasons arrive, so all three are in force when one appears.
    // The lock among them is no reason.
    let harness = Harness(displays: [])
    harness.monitor.handle(.screenLocked)
    harness.monitor.handle(.sessionResigned)
    harness.monitor.handle(.screensSlept)
    harness.lines = []

    harness.displays = [1]
    harness.occluded = [1]
    harness.monitor.refresh()
    #expect(harness.lines == [
        "visibility: event 21:07:39: display 1 occlusion hidden",
        "visibility: display 1 hidden 21:07:39 (occluded + screens asleep + session inactive), 0 frames drawn",
    ])
    #expect(harness.suspends == ["1 suspend"])
}

@MainActor
@Test func aSecondReasonWhileHiddenPrintsOnlyItsEvent() {
    let harness = Harness()
    harness.settle()

    harness.monitor.handle(.sessionResigned)
    harness.monitor.handle(.screensSlept)
    harness.occluded = [1]
    harness.monitor.refresh()
    #expect(harness.lines == [
        "visibility: event 21:07:39: session resigned",
        "visibility: display 1 hidden 21:07:39 (session inactive), 0 frames drawn",
        "visibility: event 21:07:39: screens slept",
        "visibility: event 21:07:39: display 1 occlusion hidden",
    ])
    #expect(harness.suspends == ["1 suspend"])
}

@MainActor
@Test func becomingVisibleNeedsEveryReasonCleared() {
    let harness = Harness()
    harness.frames[1] = 40
    harness.settle()

    harness.monitor.handle(.screensSlept)
    harness.monitor.handle(.sessionResigned)
    harness.monitor.handle(.screenLocked)
    harness.occluded = [1]
    harness.monitor.refresh()
    harness.lines = []

    harness.advance(1)
    harness.monitor.handle(.screensWoke)
    harness.monitor.handle(.screenUnlocked)
    harness.monitor.handle(.sessionBecameActive)
    #expect(harness.lines == [
        "visibility: event 21:07:40: screens woke",
        "visibility: event 21:07:40: screen unlocked",
        "visibility: event 21:07:40: session active",
    ])
    #expect(harness.suspends == ["1 suspend"])
    #expect(harness.monitor.isVisible(1) == false)

    harness.advance(4)
    harness.occluded = []
    harness.monitor.refresh()
    #expect(harness.lines.suffix(2) == [
        "visibility: event 21:07:44: display 1 occlusion visible",
        "visibility: display 1 visible 21:07:44 after 5.0 s, 40 frames drawn",
    ])
    #expect(harness.suspends == ["1 suspend", "1 resume"])
    #expect(harness.monitor.isVisible(1) == true)
}

// MARK: - Options

@MainActor
@Test func withoutSuspendingEverythingIsPrintedAndNothingSuspended() {
    let harness = Harness(suspends: false)
    harness.frames[1] = 5321
    harness.settle()

    harness.monitor.handle(.screensSlept)
    harness.advance(13)
    harness.monitor.handle(.screensWoke)
    #expect(harness.lines == [
        "visibility: event 21:07:39: screens slept",
        "visibility: display 1 hidden 21:07:39 (screens asleep), 5321 frames drawn, not suspended",
        "visibility: event 21:07:52: screens woke",
        "visibility: display 1 visible 21:07:52 after 13.0 s, 5321 frames drawn",
    ])
    #expect(harness.suspendCalls.isEmpty)
}

@MainActor
@Test func withoutStatsSuspensionStillHappensAndNothingIsPrinted() {
    let harness = Harness(printsStats: false)
    harness.settle()

    harness.monitor.handle(.screenLocked)
    harness.monitor.handle(.screenUnlocked)
    harness.occluded = [1]
    harness.monitor.refresh()
    #expect(harness.lines.isEmpty)
    // The lock hides nothing; the occlusion does.
    #expect(harness.suspends == ["1 suspend"])
}

// MARK: - Displays coming and going

@MainActor
@Test func aDisplayFirstSeenHiddenIsReportedAndSuspended() {
    let harness = Harness()
    harness.occluded = [1]
    harness.frames[1] = 0

    harness.monitor.refresh()
    #expect(harness.lines == [
        "visibility: event 21:07:39: display 1 occlusion hidden",
        "visibility: display 1 hidden 21:07:39 (occluded), 0 frames drawn",
    ])
    #expect(harness.suspends == ["1 suspend"])
}

@MainActor
@Test func aDisplayFirstSeenVisiblePrintsNothing() {
    let harness = Harness(displays: [1, 2])
    harness.monitor.refresh()
    #expect(harness.lines.isEmpty)
    #expect(harness.suspendCalls.isEmpty)
    #expect(harness.monitor.isVisible(1) == true)
    #expect(harness.monitor.isVisible(2) == true)
}

@MainActor
@Test func aDisplayThatDisappearsIsForgotten() {
    let harness = Harness(displays: [1, 2])
    harness.settle()
    harness.occluded = [2]
    harness.monitor.refresh()
    #expect(harness.monitor.isVisible(2) == false)
    harness.lines = []
    harness.suspendCalls = []

    harness.displays = [1]
    harness.monitor.refresh()
    #expect(harness.monitor.isVisible(2) == nil)
    #expect(harness.lines.isEmpty)
    #expect(harness.suspendCalls.isEmpty)

    // Back again, visible: a new display as far as the monitor knows, so nothing to report.
    harness.occluded = []
    harness.displays = [1, 2]
    harness.monitor.refresh()
    #expect(harness.monitor.isVisible(2) == true)
    #expect(harness.lines.isEmpty)
    #expect(harness.suspendCalls.isEmpty)
}

@MainActor
@Test func aNewDisplayWhileTheScreensAreAsleepIsSuspendedAtOnce() {
    let harness = Harness()
    harness.settle()
    harness.monitor.handle(.screensSlept)
    harness.lines = []
    harness.suspendCalls = []

    harness.displays = [1, 4]
    harness.monitor.refresh()
    #expect(harness.lines == [
        "visibility: display 4 hidden 21:07:39 (screens asleep), 0 frames drawn",
    ])
    #expect(harness.suspends == ["4 suspend"])
}

// MARK: - Any display visible

@MainActor
@Test func oneDisplayHiddenThenVisibleIsReportedOnceEach() {
    let harness = Harness()
    harness.settle()

    harness.occluded = [1]
    harness.monitor.refresh()
    #expect(harness.anyVisibleReports == [false])

    // A second reason while hidden reports nothing more, nor does clearing it.
    harness.monitor.handle(.screensSlept)
    harness.monitor.handle(.screensWoke)
    #expect(harness.anyVisibleReports == [false])

    harness.occluded = []
    harness.monitor.refresh()
    #expect(harness.anyVisibleReports == [false, true])
    harness.monitor.refresh()
    #expect(harness.anyVisibleReports == [false, true])
}

@MainActor
@Test func withTwoDisplaysOnlyTheLastOneHiddenIsReported() {
    let harness = Harness(displays: [1, 2])
    harness.settle()

    harness.occluded = [1]
    harness.monitor.refresh()
    #expect(harness.anyVisibleReports.isEmpty)

    harness.occluded = [1, 2]
    harness.monitor.refresh()
    #expect(harness.anyVisibleReports == [false])

    // Showing either one reports true.
    harness.occluded = [1]
    harness.monitor.refresh()
    #expect(harness.anyVisibleReports == [false, true])

    harness.occluded = [1, 2]
    harness.monitor.refresh()
    harness.occluded = [2]
    harness.monitor.refresh()
    #expect(harness.anyVisibleReports == [false, true, false, true])

    // A Mac-wide reason hides both at once: one report.
    harness.monitor.handle(.screensSlept)
    #expect(harness.anyVisibleReports == [false, true, false, true, false])
    harness.occluded = []
    harness.monitor.handle(.screensWoke)
    #expect(harness.anyVisibleReports == [false, true, false, true, false, true])
}

@MainActor
@Test func noDisplaysLeftIsNothingVisible() {
    let harness = Harness(displays: [1, 2])
    harness.settle()
    harness.occluded = [2]
    harness.monitor.refresh()
    #expect(harness.anyVisibleReports.isEmpty)

    harness.displays = [2]
    harness.monitor.refresh()
    #expect(harness.anyVisibleReports == [false])

    harness.displays = []
    harness.monitor.refresh()
    #expect(harness.anyVisibleReports == [false])

    harness.displays = [1]
    harness.monitor.refresh()
    #expect(harness.anyVisibleReports == [false, true])
}

@MainActor
@Test func aFirstRefreshFindingEverythingVisibleReportsNothing() {
    let harness = Harness(displays: [1, 2])
    harness.monitor.refresh()
    #expect(harness.anyVisibleReports.isEmpty)
}

@MainActor
@Test func aFirstRefreshFindingNothingVisibleReportsIt() {
    let harness = Harness()
    harness.occluded = [1]
    harness.monitor.refresh()
    #expect(harness.anyVisibleReports == [false])

    let empty = Harness(displays: [])
    empty.monitor.refresh()
    #expect(empty.anyVisibleReports == [false])
}

@MainActor
@Test func withoutSuspendingNothingIsReported() {
    let harness = Harness(displays: [1, 2], suspends: false)
    harness.occluded = [1, 2]
    harness.monitor.refresh()
    harness.monitor.handle(.screensSlept)
    harness.occluded = []
    harness.monitor.handle(.screensWoke)
    harness.displays = []
    harness.monitor.refresh()
    #expect(harness.anyVisibleReports.isEmpty)
}

@MainActor
@Test func theLockSignalsReportNothing() {
    let harness = Harness()
    harness.settle()
    harness.monitor.handle(.screenLocked)
    #expect(harness.anyVisibleReports.isEmpty)
    harness.monitor.handle(.screenUnlocked)
    #expect(harness.anyVisibleReports.isEmpty)
}

// MARK: - Observer wiring

@MainActor
@Test func theRealNotificationNamesReachTheMonitor() {
    let harness = Harness()
    harness.settle()
    let windows = NotificationCenter()
    let workspace = NotificationCenter()
    let distributed = NotificationCenter()
    harness.monitor.observe(windows: windows, workspace: workspace, distributed: distributed)

    workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
    workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
    workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
    distributed.post(name: Notification.Name("com.apple.screenIsLocked"), object: nil)
    distributed.post(name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
    harness.occluded = [1]
    windows.post(name: NSWindow.didChangeOcclusionStateNotification, object: nil)

    #expect(harness.lines == [
        "visibility: event 21:07:39: screens slept",
        "visibility: display 1 hidden 21:07:39 (screens asleep), 0 frames drawn",
        "visibility: event 21:07:39: screens woke",
        "visibility: display 1 visible 21:07:39 after 0.0 s, 0 frames drawn",
        "visibility: event 21:07:39: session resigned",
        "visibility: display 1 hidden 21:07:39 (session inactive), 0 frames drawn",
        "visibility: event 21:07:39: session active",
        "visibility: display 1 visible 21:07:39 after 0.0 s, 0 frames drawn",
        "visibility: event 21:07:39: screen locked",
        "visibility: event 21:07:39: screen unlocked",
        "visibility: event 21:07:39: display 1 occlusion hidden",
        "visibility: display 1 hidden 21:07:39 (occluded), 0 frames drawn",
    ])
}

@MainActor
@Test func nothingReachesAMonitorThatIsGone() {
    let windows = NotificationCenter()
    let workspace = NotificationCenter()
    let distributed = NotificationCenter()
    var lines: [String] = []
    var monitor: VisibilityMonitor? = VisibilityMonitor(
        displays: { [1] },
        isWindowVisible: { _ in true },
        setSuspended: { _, _ in },
        framesDrawn: { _ in 0 },
        printsStats: true,
        output: { lines.append($0) }
    )
    monitor?.observe(windows: windows, workspace: workspace, distributed: distributed)
    monitor = nil

    workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
    distributed.post(name: Notification.Name("com.apple.screenIsLocked"), object: nil)
    windows.post(name: NSWindow.didChangeOcclusionStateNotification, object: nil)
    #expect(lines.isEmpty)
}

@MainActor
@Test func theNotificationTablesNameEverySignalOnce() {
    let signals = (VisibilityMonitor.Signal.workspaceNotifications + VisibilityMonitor.Signal.distributedNotifications)
        .map(\.1)
    #expect(signals == VisibilityMonitor.Signal.allCases)
    #expect(VisibilityMonitor.Signal.distributedNotifications.map(\.0.rawValue) == [
        "com.apple.screenIsLocked", "com.apple.screenIsUnlocked",
    ])
}

// MARK: - Line formats

@MainActor
@Test func statsLinesHaveTheAgreedShape() {
    typealias Monitor = VisibilityMonitor
    let time = "21:07:39"
    #expect(Monitor.statsLine(.occlusion(display: 1, visible: false, time: time))
        == "visibility: event 21:07:39: display 1 occlusion hidden")
    #expect(Monitor.statsLine(.occlusion(display: 1, visible: true, time: "21:07:52"))
        == "visibility: event 21:07:52: display 1 occlusion visible")
    #expect(Monitor.statsLine(.signal(.screensSlept, time: time)) == "visibility: event 21:07:39: screens slept")
    #expect(Monitor.statsLine(.signal(.screensWoke, time: time)) == "visibility: event 21:07:39: screens woke")
    #expect(Monitor.statsLine(.signal(.sessionResigned, time: time)) == "visibility: event 21:07:39: session resigned")
    #expect(Monitor.statsLine(.signal(.sessionBecameActive, time: time)) == "visibility: event 21:07:39: session active")
    #expect(Monitor.statsLine(.signal(.screenLocked, time: time)) == "visibility: event 21:07:39: screen locked")
    #expect(Monitor.statsLine(.signal(.screenUnlocked, time: time)) == "visibility: event 21:07:39: screen unlocked")
    #expect(Monitor.statsLine(.hidden(display: 1, time: time, reasons: [.occluded], framesDrawn: 5321, suspended: true))
        == "visibility: display 1 hidden 21:07:39 (occluded), 5321 frames drawn")
    #expect(Monitor.statsLine(.hidden(
        display: 1, time: time, reasons: [.occluded, .screensAsleep], framesDrawn: 5321, suspended: true
    )) == "visibility: display 1 hidden 21:07:39 (occluded + screens asleep), 5321 frames drawn")
    #expect(Monitor.statsLine(.hidden(
        display: 2, time: time, reasons: HiddenReason.allCases, framesDrawn: 0, suspended: false
    )) == "visibility: display 2 hidden 21:07:39 (occluded + screens asleep + session inactive), "
        + "0 frames drawn, not suspended")
    #expect(Monitor.statsLine(.visible(display: 1, time: "21:07:52", after: 13, framesDrawn: 5321))
        == "visibility: display 1 visible 21:07:52 after 13.0 s, 5321 frames drawn")
    #expect(Monitor.statsLine(.visible(display: 1, time: "21:07:52", after: 0.04, framesDrawn: 5321))
        == "visibility: display 1 visible 21:07:52 after 0.0 s, 5321 frames drawn")
}
