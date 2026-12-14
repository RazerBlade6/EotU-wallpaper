import AppKit
import EyeCore
@testable import EyeOfTheUniverse
import Foundation
import IOKit.ps
import Testing

// Everything here runs against fake readers, private notification centres and a clock the tests
// set, and leaves the real power source alone, except the one smoke test at the end.

/// 14:02:11 local time, so the expected time stamps can be written out whatever the time zone.
private let afternoon: Date = {
    let parts = DateComponents(year: 2026, month: 12, day: 14, hour: 14, minute: 2, second: 11)
    return Calendar.current.date(from: parts)!
}()

@MainActor
private final class Harness {
    var sourceType: String? = "AC Power"
    var lowPowerMode = false
    var sourceReads = 0
    var modeReads = 0
    var lines: [String] = []
    var changes: [PowerConditions] = []
    var date = afternoon
    let notifications = NotificationCenter()
    let workspace = NotificationCenter()
    private(set) var monitor: PowerMonitor!

    init(sourceType: String? = "AC Power", lowPowerMode: Bool = false, printsStats: Bool = true) {
        self.sourceType = sourceType
        self.lowPowerMode = lowPowerMode
        monitor = PowerMonitor(
            readSourceType: { [unowned self] in
                self.sourceReads += 1
                return self.sourceType
            },
            readLowPowerMode: { [unowned self] in
                self.modeReads += 1
                return self.lowPowerMode
            },
            printsStats: printsStats,
            output: { [unowned self] in self.lines.append($0) },
            wallClock: { [unowned self] in self.date }
        )
        monitor.onChange = { [unowned self] in self.changes.append($0) }
    }

    func start() {
        monitor.start(notifications: notifications, workspace: workspace, watchesPowerSource: false)
    }

    /// Starts the monitor and forgets what that printed.
    func settle() {
        start()
        lines = []
    }
}

// MARK: - Launch

@MainActor
@Test func beforeStartNothingIsRestricted() {
    let harness = Harness(sourceType: "Battery Power", lowPowerMode: true)
    #expect(harness.monitor.conditions == PowerConditions())
    #expect(harness.sourceReads == 0)
    #expect(harness.modeReads == 0)
}

@MainActor
@Test func aLaunchOnMainsReadsBothFactsOnce() {
    let harness = Harness()
    harness.start()
    #expect(harness.sourceReads == 1)
    #expect(harness.modeReads == 1)
    #expect(harness.monitor.conditions == PowerConditions(onBattery: false, lowPowerMode: false))
    #expect(harness.lines == ["power: on mains power, Low Power Mode off"])
    #expect(harness.changes.isEmpty)
}

@MainActor
@Test func aLaunchOnBatteryWithLowPowerModeOn() {
    let harness = Harness(sourceType: "Battery Power", lowPowerMode: true)
    harness.start()
    #expect(harness.sourceReads == 1)
    #expect(harness.modeReads == 1)
    #expect(harness.monitor.conditions == PowerConditions(onBattery: true, lowPowerMode: true))
    #expect(harness.lines == ["power: on battery power, Low Power Mode on"])
    #expect(harness.changes.isEmpty)
}

// MARK: - Changes

@MainActor
@Test func unpluggingIsReported() {
    let harness = Harness()
    harness.settle()
    harness.sourceType = "Battery Power"
    harness.monitor.refresh()
    let expected = PowerConditions(onBattery: true, lowPowerMode: false)
    #expect(harness.changes == [expected])
    #expect(harness.monitor.conditions == expected)
    #expect(harness.lines == ["power: event 14:02:11: on battery power, Low Power Mode off"])
}

@MainActor
@Test func pluggingInIsReported() {
    let harness = Harness(sourceType: "Battery Power")
    harness.settle()
    harness.sourceType = "AC Power"
    harness.monitor.refresh()
    let expected = PowerConditions(onBattery: false, lowPowerMode: false)
    #expect(harness.changes == [expected])
    #expect(harness.monitor.conditions == expected)
    #expect(harness.lines == ["power: event 14:02:11: on mains power, Low Power Mode off"])
}

@MainActor
@Test func lowPowerModeTurningOnIsReported() {
    let harness = Harness()
    harness.settle()
    harness.lowPowerMode = true
    harness.monitor.refresh()
    let expected = PowerConditions(onBattery: false, lowPowerMode: true)
    #expect(harness.changes == [expected])
    #expect(harness.monitor.conditions == expected)
    #expect(harness.lines == ["power: event 14:02:11: on mains power, Low Power Mode on"])
}

@MainActor
@Test func lowPowerModeTurningOffIsReported() {
    let harness = Harness(sourceType: "Battery Power", lowPowerMode: true)
    harness.settle()
    harness.lowPowerMode = false
    harness.monitor.refresh()
    let expected = PowerConditions(onBattery: true, lowPowerMode: false)
    #expect(harness.changes == [expected])
    #expect(harness.monitor.conditions == expected)
    #expect(harness.lines == ["power: event 14:02:11: on battery power, Low Power Mode off"])
}

@MainActor
@Test func bothFactsChangingInOneRefreshAreReportedOnce() {
    let harness = Harness()
    harness.settle()
    harness.sourceType = "Battery Power"
    harness.lowPowerMode = true
    harness.monitor.refresh()
    let expected = PowerConditions(onBattery: true, lowPowerMode: true)
    #expect(harness.changes == [expected])
    #expect(harness.monitor.conditions == expected)
    #expect(harness.lines == ["power: event 14:02:11: on battery power, Low Power Mode on"])
}

@MainActor
@Test func aRefreshThatChangesNothingReportsNothing() {
    let harness = Harness()
    harness.settle()
    harness.monitor.refresh()
    #expect(harness.sourceReads == 2)
    #expect(harness.modeReads == 2)
    #expect(harness.changes.isEmpty)
    #expect(harness.lines.isEmpty)
}

@MainActor
@Test func repeatedRefreshesOnBatteryReportOnlyTheFirstChange() {
    let harness = Harness()
    harness.settle()
    harness.sourceType = "Battery Power"
    harness.monitor.refresh()
    harness.monitor.refresh()
    harness.monitor.refresh()
    harness.date += 60
    harness.monitor.refresh()
    #expect(harness.changes == [PowerConditions(onBattery: true, lowPowerMode: false)])
    #expect(harness.lines == ["power: event 14:02:11: on battery power, Low Power Mode off"])
}

@MainActor
@Test func theTimeStampIsTheTimeOfTheChange() {
    let harness = Harness()
    harness.settle()
    harness.date += 75
    harness.lowPowerMode = true
    harness.monitor.refresh()
    #expect(harness.lines == ["power: event 14:03:26: on mains power, Low Power Mode on"])
}

// MARK: - Observer wiring

@MainActor
@Test func theLowPowerModeNotificationRereadsTheFacts() {
    let harness = Harness()
    harness.settle()
    harness.lowPowerMode = true
    harness.notifications.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
    #expect(harness.sourceReads == 2)
    #expect(harness.modeReads == 2)
    #expect(harness.changes == [PowerConditions(onBattery: false, lowPowerMode: true)])
    #expect(harness.lines == ["power: event 14:02:11: on mains power, Low Power Mode on"])
}

@MainActor
@Test func theWakeNotificationRereadsTheFacts() {
    let harness = Harness()
    harness.settle()
    harness.sourceType = "Battery Power"
    harness.workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
    #expect(harness.sourceReads == 2)
    #expect(harness.modeReads == 2)
    #expect(harness.changes == [PowerConditions(onBattery: true, lowPowerMode: false)])
    #expect(harness.lines == ["power: event 14:02:11: on battery power, Low Power Mode off"])
}

@MainActor
@Test func aNotificationThatFindsNothingChangedReportsNothing() {
    let harness = Harness()
    harness.settle()
    harness.notifications.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
    harness.workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
    #expect(harness.sourceReads == 3)
    #expect(harness.modeReads == 3)
    #expect(harness.changes.isEmpty)
    #expect(harness.lines.isEmpty)
}

@MainActor
@Test func otherNotificationsAreNotObserved() {
    let harness = Harness()
    harness.settle()
    harness.workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
    harness.notifications.post(name: NSWorkspace.didWakeNotification, object: nil)
    #expect(harness.sourceReads == 1)
    #expect(harness.modeReads == 1)
}

@MainActor
@Test func nothingReachesAPowerMonitorThatIsGone() {
    let notifications = NotificationCenter()
    let workspace = NotificationCenter()
    var reads = 0
    var lines: [String] = []
    var changes: [PowerConditions] = []
    var monitor: PowerMonitor? = PowerMonitor(
        readSourceType: {
            reads += 1
            return "Battery Power"
        },
        readLowPowerMode: {
            reads += 1
            return true
        },
        printsStats: true,
        output: { lines.append($0) }
    )
    monitor?.onChange = { changes.append($0) }
    monitor?.start(notifications: notifications, workspace: workspace, watchesPowerSource: false)
    #expect(reads == 2)
    lines = []
    monitor = nil

    notifications.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
    workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
    #expect(reads == 2)
    #expect(changes.isEmpty)
    #expect(lines.isEmpty)
}

// MARK: - The source rule

@Test func onlyACPowerIsMains() {
    #expect(kIOPMACPowerKey == "AC Power")
    #expect(PowerMonitor.isOnBattery(sourceType: "AC Power") == false)
    #expect(PowerMonitor.isOnBattery(sourceType: "Battery Power") == true)
    #expect(PowerMonitor.isOnBattery(sourceType: "UPS Power") == true)
    #expect(PowerMonitor.isOnBattery(sourceType: "Fusion Power") == true)
    #expect(PowerMonitor.isOnBattery(sourceType: "") == true)
    #expect(PowerMonitor.isOnBattery(sourceType: nil) == false)
}

@MainActor
@Test func aFailedReadOfTheSourceCountsAsMains() {
    let harness = Harness(sourceType: nil)
    harness.start()
    #expect(harness.monitor.conditions == PowerConditions(onBattery: false, lowPowerMode: false))
    #expect(harness.lines == ["power: on mains power, Low Power Mode off"])

    // From battery, a failed read is a change back to mains.
    let unplugged = Harness(sourceType: "Battery Power")
    unplugged.settle()
    unplugged.sourceType = nil
    unplugged.monitor.refresh()
    unplugged.monitor.refresh()
    #expect(unplugged.changes == [PowerConditions(onBattery: false, lowPowerMode: false)])
    #expect(unplugged.monitor.conditions.onBattery == false)
}

// MARK: - Line formats

@Test func powerStatsLinesHaveTheAgreedShape() {
    typealias Monitor = PowerMonitor
    #expect(Monitor.statsLine(.launch(PowerConditions(onBattery: false, lowPowerMode: false)))
        == "power: on mains power, Low Power Mode off")
    #expect(Monitor.statsLine(.launch(PowerConditions(onBattery: false, lowPowerMode: true)))
        == "power: on mains power, Low Power Mode on")
    #expect(Monitor.statsLine(.launch(PowerConditions(onBattery: true, lowPowerMode: false)))
        == "power: on battery power, Low Power Mode off")
    #expect(Monitor.statsLine(.launch(PowerConditions(onBattery: true, lowPowerMode: true)))
        == "power: on battery power, Low Power Mode on")
    #expect(Monitor.statsLine(.change(PowerConditions(onBattery: true, lowPowerMode: true), time: "14:02:11"))
        == "power: event 14:02:11: on battery power, Low Power Mode on")
    #expect(Monitor.statsLine(.change(PowerConditions(onBattery: false, lowPowerMode: false), time: "09:00:05"))
        == "power: event 09:00:05: on mains power, Low Power Mode off")
}

@MainActor
@Test func withoutStatsNothingIsPrintedButChangesStillHappen() {
    let harness = Harness(printsStats: false)
    harness.start()
    harness.sourceType = "Battery Power"
    harness.monitor.refresh()
    harness.lowPowerMode = true
    harness.notifications.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
    #expect(harness.lines.isEmpty)
    #expect(harness.changes == [
        PowerConditions(onBattery: true, lowPowerMode: false),
        PowerConditions(onBattery: true, lowPowerMode: true),
    ])
    #expect(harness.monitor.conditions == PowerConditions(onBattery: true, lowPowerMode: true))
}

// MARK: - The real system

@MainActor
@Test func theRealReadersAndPowerSourceWorkAndGoAway() {
    var lines: [String] = []
    var monitor: PowerMonitor? = PowerMonitor(printsStats: true, output: { lines.append($0) })
    monitor?.start(notifications: NotificationCenter(), workspace: NotificationCenter())
    let expected = PowerConditions(
        onBattery: PowerMonitor.isOnBattery(sourceType: PowerMonitor.readProvidingPowerSourceType()),
        lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
    )
    #expect(monitor?.conditions == expected)
    #expect(lines == [PowerMonitor.statsLine(.launch(expected))])

    monitor = nil
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    RunLoop.main.run(mode: .eventTracking, before: Date().addingTimeInterval(0.05))
}
