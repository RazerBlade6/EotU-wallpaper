import AppKit
import CoreGraphics
import EyeCore
import Foundation

/// Decides, display by display, whether the wallpaper can be seen (PLAN 4.4), pauses the drawing
/// of the ones that cannot, and with `--stats` prints every signal it receives and every change
/// it makes, so a trial can tell which signal did what (check 6).
///
/// It also reports whether any display at all is visible, so listening can stop while none is
/// (PLAN 4.4). The lock notifications are printed but hide nothing: the occlusion state catches the
/// lock.
@MainActor
final class VisibilityMonitor {
    /// The displays that have a wallpaper window now.
    typealias DisplayList = @MainActor () -> [CGDirectDisplayID]
    /// Whether a display's window reports itself visible.
    typealias WindowVisibility = @MainActor (CGDirectDisplayID) -> Bool
    /// Suspends (`true`) or resumes (`false`) the drawing on a display.
    typealias Suspender = @MainActor (CGDirectDisplayID, Bool) -> Void
    /// The frames drawn on a display so far.
    typealias FrameCount = @MainActor (CGDirectDisplayID) -> Int
    /// Where stats lines go; standard output in the app.
    typealias Output = ListeningController.Output
    /// A monotonic clock in seconds.
    typealias Clock = ListeningController.Clock
    /// The time of day, for the time stamps on the lines.
    typealias WallClock = ListeningController.WallClock

    /// A Mac-wide signal that bears on every display.
    enum Signal: Equatable, Sendable, CaseIterable {
        case screensSlept
        case screensWoke
        case sessionResigned
        case sessionBecameActive
        case screenLocked
        case screenUnlocked

        var name: String {
            switch self {
            case .screensSlept: "screens slept"
            case .screensWoke: "screens woke"
            case .sessionResigned: "session resigned"
            case .sessionBecameActive: "session active"
            case .screenLocked: "screen locked"
            case .screenUnlocked: "screen unlocked"
            }
        }

        /// The workspace notifications the monitor observes, and what each one is.
        static let workspaceNotifications: [(Notification.Name, Signal)] = [
            (NSWorkspace.screensDidSleepNotification, .screensSlept),
            (NSWorkspace.screensDidWakeNotification, .screensWoke),
            (NSWorkspace.sessionDidResignActiveNotification, .sessionResigned),
            (NSWorkspace.sessionDidBecomeActiveNotification, .sessionBecameActive),
        ]

        /// The distributed notifications the monitor observes, and what each one is.
        ///
        /// Both names are undocumented: nothing promises they are posted, or keep being posted
        /// in later releases, so they are printed as hints only and hide nothing (PLAN 4.4).
        static let distributedNotifications: [(Notification.Name, Signal)] = [
            (Notification.Name("com.apple.screenIsLocked"), .screenLocked),
            (Notification.Name("com.apple.screenIsUnlocked"), .screenUnlocked),
        ]
    }

    /// The `--stats` lines. Times are already formatted as `HH:MM:SS`.
    enum StatsEvent: Equatable {
        /// A display's window started or stopped reporting itself visible.
        case occlusion(display: CGDirectDisplayID, visible: Bool, time: String)
        case signal(Signal, time: String)
        /// `reasons` are those in force when the display became hidden.
        case hidden(
            display: CGDirectDisplayID, time: String, reasons: [HiddenReason], framesDrawn: Int, suspended: Bool
        )
        /// `after` is how long the display was hidden, in seconds.
        case visible(display: CGDirectDisplayID, time: String, after: Double, framesDrawn: Int)
    }

    /// What is remembered about a display between refreshes.
    private struct DisplayState {
        var windowVisible: Bool
        var isVisible: Bool
        /// When it became hidden, on the monotonic clock; `nil` while visible.
        var hiddenSince: Double?
    }

    private static let logger = AppLog(category: "visibility")

    private(set) var conditions = VisibilityConditions()

    /// Called at the end of a refresh when whether at least one current display is visible has
    /// changed; never when made with `suspends` false, since hidden displays then keep drawing.
    var onAnyVisibleChanged: (@MainActor (Bool) -> Void)?

    private let displays: DisplayList
    private let isWindowVisible: WindowVisibility
    private let setSuspended: Suspender
    private let framesDrawn: FrameCount
    private let suspends: Bool
    private let printsStats: Bool
    private let output: Output
    private let now: Clock
    private let wallClock: WallClock

    private var states: [CGDirectDisplayID: DisplayState] = [:]
    /// The last answer to "is any display visible". It starts true, as displays not yet seen are
    /// taken to have been visible.
    private var anyVisible = true
    private var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []

    /// Nothing is observed or suspended until `observe(...)` and `refresh()` are called.
    /// With `suspends` false nothing is ever suspended, but every line is still printed.
    init(
        displays: @escaping DisplayList,
        isWindowVisible: @escaping WindowVisibility,
        setSuspended: @escaping Suspender,
        framesDrawn: @escaping FrameCount,
        suspends: Bool = true,
        printsStats: Bool,
        output: @escaping Output = ListeningController.writeToStandardOutput,
        now: @escaping Clock = { ProcessInfo.processInfo.systemUptime },
        wallClock: @escaping WallClock = { Date() }
    ) {
        self.displays = displays
        self.isWindowVisible = isWindowVisible
        self.setSuspended = setSuspended
        self.framesDrawn = framesDrawn
        self.suspends = suspends
        self.printsStats = printsStats
        self.output = output
        self.now = now
        self.wallClock = wallClock
    }

    isolated deinit {
        for observer in observers {
            observer.center.removeObserver(observer.token)
        }
    }

    /// Whether the monitor currently takes `display` to be visible; `nil` for one it has not seen.
    func isVisible(_ display: CGDirectDisplayID) -> Bool? {
        states[display]?.isVisible
    }

    /// Why the monitor takes `display` to be hidden, in the order of `HiddenReason`'s cases: empty
    /// while it is visible, `nil` for one it has not seen. For the diagnostics.
    func hiddenReasons(_ display: CGDirectDisplayID) -> [HiddenReason]? {
        states[display].map { conditions.hiddenReasons(windowVisible: $0.windowVisible) }
    }

    // MARK: - Signals

    /// Observes occlusion changes on `windows`, the screens and the session on `workspace`, and
    /// the lock on `distributed`, which is only printed. The defaults are the app's centres; tests
    /// pass private ones.
    func observe(
        windows: NotificationCenter = .default,
        workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
        distributed: NotificationCenter = DistributedNotificationCenter.default()
    ) {
        let occlusion = windows.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // Delivered on the main queue.
            MainActor.assumeIsolated { self?.refresh() }
        }
        observers.append((windows, occlusion))

        for (name, signal) in Signal.workspaceNotifications {
            let token = workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handle(signal) }
            }
            observers.append((workspace, token))
        }

        let receiver = SignalReceiver(signals: Signal.distributedNotifications) { [weak self] signal in
            self?.handle(signal)
        }
        for (name, _) in Signal.distributedNotifications {
            if let distributed = distributed as? DistributedNotificationCenter {
                // Delivered even while the app is inactive, which an accessory app nearly always
                // is; the default behaviour holds them back until the app is next activated.
                distributed.addObserver(
                    receiver,
                    selector: #selector(SignalReceiver.receive(_:)),
                    name: name,
                    object: nil,
                    suspensionBehavior: .deliverImmediately
                )
            } else {
                distributed.addObserver(
                    receiver, selector: #selector(SignalReceiver.receive(_:)), name: name, object: nil
                )
            }
        }
        // Removing the receiver removes it from every name at once.
        observers.append((distributed, receiver))
    }

    /// The one way in for Mac-wide signals: prints the event, then re-decides every display.
    /// A signal that changes nothing is still printed, since the arrival of signals is what
    /// check 6 studies. The lock signals are printed and change no condition.
    func handle(_ signal: Signal) {
        emit(.signal(signal, time: ListeningController.clockTime(wallClock())))
        switch signal {
        case .screensSlept: conditions.screensAwake = false
        case .screensWoke: conditions.screensAwake = true
        case .sessionResigned: conditions.sessionActive = false
        case .sessionBecameActive: conditions.sessionActive = true
        case .screenLocked, .screenUnlocked: break
        }
        refresh()
    }

    // MARK: - Deciding

    /// Re-decides every current display, and forgets the ones that are gone. A display seen for
    /// the first time is taken to have been visible before, so one that starts hidden is reported.
    /// Then reports whether any display is visible, if that has changed; with none, none is.
    func refresh() {
        let current = displays().sorted()
        let currentSet = Set(current)
        for display in states.keys where !currentSet.contains(display) {
            states[display] = nil
        }

        for display in current {
            let previous = states[display] ?? DisplayState(windowVisible: true, isVisible: true, hiddenSince: nil)
            var state = previous
            state.windowVisible = isWindowVisible(display)
            if state.windowVisible != previous.windowVisible {
                let time = ListeningController.clockTime(wallClock())
                emit(.occlusion(display: display, visible: state.windowVisible, time: time))
            }

            let reasons = conditions.hiddenReasons(windowVisible: state.windowVisible)
            state.isVisible = reasons.isEmpty
            if state.isVisible != previous.isVisible {
                let time = ListeningController.clockTime(wallClock())
                let frames = framesDrawn(display)
                if state.isVisible {
                    let moment = now()
                    let after = moment - (previous.hiddenSince ?? moment)
                    state.hiddenSince = nil
                    Self.logger.notice("Display \(display) visible after \(String(format: "%f", after)) s")
                    emit(.visible(display: display, time: time, after: after, framesDrawn: frames))
                } else {
                    state.hiddenSince = now()
                    let names = reasons.map(\.name).joined(separator: " + ")
                    Self.logger.notice("Display \(display) hidden (\(names))")
                    emit(.hidden(
                        display: display, time: time, reasons: reasons, framesDrawn: frames, suspended: suspends
                    ))
                }
                if suspends {
                    setSuspended(display, !state.isVisible)
                }
            }
            states[display] = state
        }

        guard suspends else { return }
        let anyVisibleNow = current.contains { states[$0]?.isVisible == true }
        if anyVisibleNow != anyVisible {
            anyVisible = anyVisibleNow
            onAnyVisibleChanged?(anyVisibleNow)
        }
    }

    // MARK: - Stats lines

    private func emit(_ event: StatsEvent) {
        guard printsStats else { return }
        output(Self.statsLine(event))
    }

    nonisolated static func statsLine(_ event: StatsEvent) -> String {
        switch event {
        case let .occlusion(display, visible, time):
            return "visibility: event \(time): display \(display) occlusion \(visible ? "visible" : "hidden")"
        case let .signal(signal, time):
            return "visibility: event \(time): \(signal.name)"
        case let .hidden(display, time, reasons, framesDrawn, suspended):
            let names = reasons.map(\.name).joined(separator: " + ")
            let suffix = suspended ? "" : ", not suspended"
            return "visibility: display \(display) hidden \(time) (\(names)), \(framesDrawn) frames drawn\(suffix)"
        case let .visible(display, time, after, framesDrawn):
            let seconds = String(format: "%.1f", after)
            return "visibility: display \(display) visible \(time) after \(seconds) s, \(framesDrawn) frames drawn"
        }
    }
}

/// Receives the lock notifications, which are printed as hints only, through the selector-based
/// API, which is the only one that takes a suspension behaviour on the distributed centre.
private final class SignalReceiver: NSObject {
    private let signals: [Notification.Name: VisibilityMonitor.Signal]
    private let handler: @MainActor @Sendable (VisibilityMonitor.Signal) -> Void

    init(
        signals: [(Notification.Name, VisibilityMonitor.Signal)],
        handler: @escaping @MainActor @Sendable (VisibilityMonitor.Signal) -> Void
    ) {
        self.signals = Dictionary(signals, uniquingKeysWith: { first, _ in first })
        self.handler = handler
    }

    @objc func receive(_ notification: Notification) {
        guard let signal = signals[notification.name] else { return }
        let handler = handler
        if Thread.isMainThread {
            MainActor.assumeIsolated { handler(signal) }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated { handler(signal) }
            }
        }
    }
}
