import AppKit
import CoreFoundation
import EyeCore
import Foundation
import IOKit.ps
import os

/// Reads the two power facts, the power source and Low Power Mode, at launch and again each time
/// the system says they may have changed (PLAN 4.6), and with `--stats` prints every change.
///
/// Reports only: pausing on battery comes with the controller at M6.3.
@MainActor
final class PowerMonitor {
    /// The type of the power source the Mac is drawing from, or `nil` if the system gave no answer.
    typealias SourceTypeReader = @MainActor () -> String?
    /// Whether Low Power Mode is on.
    typealias LowPowerModeReader = @MainActor () -> Bool
    /// Where stats lines go; standard output in the app.
    typealias Output = ListeningController.Output
    /// The time of day, for the time stamps on the lines.
    typealias WallClock = ListeningController.WallClock

    /// The `--stats` lines. Times are already formatted as `HH:MM:SS`.
    enum StatsEvent: Equatable {
        case launch(PowerConditions)
        case change(PowerConditions, time: String)
    }

    private static let logger = Logger(subsystem: AppIdentity.bundleIdentifier, category: "power")

    /// The facts last read. Unrestricted until `start()`.
    private(set) var conditions = PowerConditions()
    /// Called with the new facts each time either of them changed. Never called by `start()`.
    var onChange: (@MainActor (PowerConditions) -> Void)?

    private let readSourceType: SourceTypeReader
    private let readLowPowerMode: LowPowerModeReader
    private let printsStats: Bool
    private let output: Output
    private let wallClock: WallClock

    private var started = false
    /// Set once a failed read of the power source has been logged, so it is logged only once.
    private var loggedFailedRead = false
    private var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []
    /// The power source's run-loop source and the relay its callback reaches the monitor through.
    private var powerSource: (source: CFRunLoopSource, relay: Unmanaged<PowerSourceRelay>)?

    /// Nothing is read or observed until `start(...)`.
    init(
        readSourceType: @escaping SourceTypeReader = PowerMonitor.readProvidingPowerSourceType,
        readLowPowerMode: @escaping LowPowerModeReader = { ProcessInfo.processInfo.isLowPowerModeEnabled },
        printsStats: Bool,
        output: @escaping Output = ListeningController.writeToStandardOutput,
        wallClock: @escaping WallClock = { Date() }
    ) {
        self.readSourceType = readSourceType
        self.readLowPowerMode = readLowPowerMode
        self.printsStats = printsStats
        self.output = output
        self.wallClock = wallClock
    }

    isolated deinit {
        for observer in observers {
            observer.center.removeObserver(observer.token)
        }
        // Both run on the main run loop, so once the source is invalidated its callback cannot run
        // again, and only then is the relay let go.
        if let powerSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource.source, .commonModes)
            CFRunLoopSourceInvalidate(powerSource.source)
            powerSource.relay.release()
        }
    }

    // MARK: - Reading

    /// Reads both facts, prints the launch line, then observes Low Power Mode on `notifications`,
    /// wake on `workspace` and, with `watchesPowerSource`, the power source itself. The defaults
    /// are the app's; tests pass private centres and may leave the power source out. Only the
    /// first call does anything.
    func start(
        notifications: NotificationCenter = .default,
        workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
        watchesPowerSource: Bool = true
    ) {
        guard !started else { return }
        started = true

        conditions = readConditions()
        let description = Self.describe(conditions)
        Self.logger.notice("Power at launch: \(description, privacy: .public)")
        emit(.launch(conditions))

        // Posted off the main thread, so delivered on the main queue.
        let lowPowerMode = notifications.addObserver(
            forName: .NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        observers.append((notifications, lowPowerMode))

        // A change made while the Mac slept may not be notified, so the facts are read again at wake.
        let wake = workspace.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        observers.append((workspace, wake))

        if watchesPowerSource {
            installPowerSource()
        }
    }

    /// Reads both facts again, and reports them only if either changed. The power source's
    /// notification also fires when neither did (the charge level, for instance).
    func refresh() {
        let current = readConditions()
        guard current != conditions else { return }
        conditions = current
        let description = Self.describe(current)
        Self.logger.notice("Power changed: \(description, privacy: .public)")
        emit(.change(current, time: ListeningController.clockTime(wallClock())))
        onChange?(current)
    }

    private func readConditions() -> PowerConditions {
        let sourceType = readSourceType()
        if sourceType == nil && !loggedFailedRead {
            loggedFailedRead = true
            Self.logger.error("Could not read the power source; taking it to be mains power.")
        }
        return PowerConditions(onBattery: Self.isOnBattery(sourceType: sourceType), lowPowerMode: readLowPowerMode())
    }

    /// `"AC Power"` is mains and any other type is battery. A failed read counts as mains, so it
    /// never pauses the wallpaper.
    nonisolated static func isOnBattery(sourceType: String?) -> Bool {
        guard let sourceType else { return false }
        return sourceType != kIOPMACPowerKey
    }

    /// The system's answer, or `nil` if it gave none.
    static func readProvidingPowerSourceType() -> String? {
        // The Get rule: the string is not ours to release.
        guard let type = IOPSGetProvidingPowerSourceType(nil) else { return nil }
        return type.takeUnretainedValue() as String
    }

    // MARK: - The power source

    /// Adds the power source's notification to the main run loop, in the common modes so it also
    /// fires while a menu is open.
    private func installPowerSource() {
        let relay = PowerSourceRelay(monitor: self)
        // Retained here and released in `deinit`, after the source is invalidated.
        let retained = Unmanaged.passRetained(relay)
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            // The source is on the main run loop, so the callback runs on the main thread.
            MainActor.assumeIsolated {
                Unmanaged<PowerSourceRelay>.fromOpaque(context).takeUnretainedValue().monitor?.refresh()
            }
        }
        // The Create rule: the source is ours.
        guard let source = IOPSNotificationCreateRunLoopSource(callback, retained.toOpaque())?.takeRetainedValue()
        else {
            retained.release()
            Self.logger.error("Could not observe the power source; changes to it will not be noticed.")
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        powerSource = (source, retained)
    }

    // MARK: - Stats lines

    private func emit(_ event: StatsEvent) {
        guard printsStats else { return }
        output(Self.statsLine(event))
    }

    nonisolated static func statsLine(_ event: StatsEvent) -> String {
        switch event {
        case let .launch(conditions):
            "power: \(describe(conditions))"
        case let .change(conditions, time):
            "power: event \(time): \(describe(conditions))"
        }
    }

    /// For example `on battery power, Low Power Mode off`.
    private nonisolated static func describe(_ conditions: PowerConditions) -> String {
        let source = conditions.onBattery ? "on battery power" : "on mains power"
        let mode = conditions.lowPowerMode ? "Low Power Mode on" : "Low Power Mode off"
        return "\(source), \(mode)"
    }
}

/// What the power source's C callback is given in place of the monitor: it holds the monitor
/// weakly, so the callback can never reach one that is gone.
@MainActor
private final class PowerSourceRelay {
    weak var monitor: PowerMonitor?

    init(monitor: PowerMonitor) {
        self.monitor = monitor
    }
}
