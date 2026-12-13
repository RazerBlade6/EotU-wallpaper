import AppKit
import EyeCore
import Foundation

/// Starts and stops the audio tap on request, rebuilds it after the PLAN 4.7 triggers, reads its
/// samples into the analysis, and with `--stats` prints its level and features once a second and
/// what happened to it.
///
/// Temporary, with the menu item that drives it, until the playback controller takes over capture at M6.
@MainActor
final class ListeningController {
    /// Where stats lines go; standard output in the app.
    typealias Output = @MainActor (String) -> Void
    /// A monotonic clock in seconds.
    typealias Clock = @MainActor () -> Double
    /// The time of day, for the time stamps on event lines.
    typealias WallClock = @MainActor () -> Date
    /// Runs `work` on the main actor after `delay` seconds. Injected, so tests fire or drop it by hand.
    typealias Scheduler = @MainActor (_ delay: Double, _ work: @escaping @MainActor () -> Void) -> Void

    /// How long a burst of triggers is gathered before the one rebuild it causes.
    static let rebuildDelay = 0.3
    /// How long after a failed rebuild the one retry comes.
    static let retryDelay = 1.0
    /// How often the analysis is read while listening.
    static let drainInterval = 1.0 / 60

    /// Something that happened to the audio system or the Mac. The first three rebuild the tap;
    /// the rest are only printed, to show in trials what came before a rebuild.
    enum Trigger: Equatable, Sendable {
        case outputDeviceChanged
        case tapFormatChanged
        case wokeFromSleep
        case willSleep
        case screensSlept
        case screensWoke

        var causesRebuild: Bool {
            switch self {
            case .outputDeviceChanged, .tapFormatChanged, .wokeFromSleep: true
            case .willSleep, .screensSlept, .screensWoke: false
            }
        }

        var name: String {
            switch self {
            case .outputDeviceChanged: "output device changed"
            case .tapFormatChanged: "tap format changed"
            case .wokeFromSleep: "woke from sleep"
            case .willSleep: "will sleep"
            case .screensSlept: "screens slept"
            case .screensWoke: "screens woke"
            }
        }

        init(_ trigger: AudioTapTrigger) {
            switch trigger {
            case .outputDeviceChanged: self = .outputDeviceChanged
            case .formatChanged: self = .tapFormatChanged
            }
        }

        /// The workspace notifications the controller observes, and what each one is.
        static let workspaceNotifications: [(Notification.Name, Trigger)] = [
            (NSWorkspace.didWakeNotification, .wokeFromSleep),
            (NSWorkspace.willSleepNotification, .willSleep),
            (NSWorkspace.screensDidSleepNotification, .screensSlept),
            (NSWorkspace.screensDidWakeNotification, .screensWoke),
        ]
    }

    /// The `--stats` lines, one per event. Times are already formatted as `HH:MM:SS`.
    enum StatsEvent: Equatable {
        case started(AudioTapFormat)
        /// The default output device, described without its name.
        case outputDevice(String)
        case reading(AudioLevel.Reading, AudioTapFormat)
        /// The latest features, with the beats counted since the previous reading and the strongest.
        case features(AudioFeatures, beats: Int, strongest: Float)
        case stopped
        case startFailed(String)
        /// `outputDevice` describes the new default output device, and is printed only for
        /// `.outputDeviceChanged`.
        case event(Trigger, time: String, outputDevice: String? = nil)
        case rebuilt(reasons: [Trigger], time: String, format: AudioTapFormat)
        case rebuildFailed(reasons: [Trigger], time: String, error: String, retrying: Bool)
    }

    /// A rebuild waiting for its scheduled work: the first try, or the one retry after a failure.
    private struct PendingRebuild {
        var reasons: [Trigger]
        var isRetry: Bool
    }

    private let tap: any AudioTapping
    private let printsStats: Bool
    private let rebuildsOnTriggers: Bool
    private let output: Output
    private let now: Clock
    private let wallClock: WallClock
    private let schedule: Scheduler

    /// Reads the tap's ring into the analysis.
    let feed: AudioFeed
    /// The latest read; silent while not listening.
    private(set) var features: AudioFeatures = .silent

    private var timer: Timer?
    /// Drives `drain()`. Temporary, until the frame loop takes over at M5.4.
    private var drainTimer: Timer?
    /// Beats read since the previous reading, and the strongest of them.
    private var beatCount = 0
    private var strongestBeat: Float = 0
    /// The snapshot the next reading is measured from, and when it was taken.
    private var baseline: (snapshot: LevelCounters.Snapshot, time: Double)?
    private var pending: PendingRebuild?
    /// Bumped when pending work is cancelled. Scheduled work cannot be taken back from the
    /// scheduler, so when it fires it compares this with the value it was scheduled under.
    private var generation = 0
    private var workspaceObservers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []

    /// Nothing is started here: listening never begins by itself.
    init(
        tap: any AudioTapping,
        printsStats: Bool,
        rebuildsOnTriggers: Bool = true,
        output: @escaping Output = ListeningController.writeToStandardOutput,
        now: @escaping Clock = { ProcessInfo.processInfo.systemUptime },
        wallClock: @escaping WallClock = { Date() },
        schedule: @escaping Scheduler = ListeningController.scheduleOnMainQueue
    ) {
        self.tap = tap
        self.printsStats = printsStats
        self.rebuildsOnTriggers = rebuildsOnTriggers
        self.output = output
        self.now = now
        self.wallClock = wallClock
        self.schedule = schedule
        feed = AudioFeed(ring: tap.ring)
        tap.onTrigger = { [weak self] trigger in
            self?.handle(Trigger(trigger))
        }
    }

    isolated deinit {
        timer?.invalidate()
        drainTimer?.invalidate()
        for observer in workspaceObservers {
            observer.center.removeObserver(observer.token)
        }
    }

    /// True while the tap runs, and also while a failed rebuild waits for its retry: listening
    /// has not been given up then, so the menu still offers Stop Listening.
    var isListening: Bool { tap.isRunning || pending != nil }

    func toggle() {
        if isListening {
            stop()
        } else {
            start()
        }
    }

    /// Starts the tap. Returns whether it is running afterwards. The tap logs its own failures.
    @discardableResult
    func start() -> Bool {
        guard !isListening else { return true }
        do {
            try tap.start()
        } catch {
            emit(.startFailed(error.description))
            return false
        }
        startFeed()
        let drainTimer = Timer(timeInterval: Self.drainInterval, repeats: true) { [weak self] _ in
            // Scheduled on the main run loop, so this runs on the main thread.
            MainActor.assumeIsolated { self?.drain() }
        }
        RunLoop.main.add(drainTimer, forMode: .common)
        self.drainTimer = drainTimer

        guard printsStats, let format = tap.format else { return true }
        emit(.started(format))
        // Left out when it cannot be read: the started line already says listening began.
        if let device = tap.outputDeviceDescription() {
            emit(.outputDevice(device))
        }
        baseline = (tap.counters.snapshot(), now())
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            // Scheduled on the main run loop, so this runs on the main thread.
            MainActor.assumeIsolated { self?.printReading() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        return true
    }

    /// Also cancels a pending rebuild or retry.
    func stop() {
        guard isListening else { return }
        cancelPendingRebuild()
        tap.stop()
        stopReadings()
        emit(.stopped)
    }

    /// Prints the reading since the previous one. Called by the once-a-second timer.
    func printReading() {
        guard printsStats, tap.isRunning, let format = tap.format, let baseline else { return }
        let snapshot = tap.counters.snapshot()
        let time = now()
        let reading = AudioLevel.reading(
            from: baseline.snapshot,
            to: snapshot,
            elapsed: time - baseline.time,
            channelCount: format.channelCount
        )
        self.baseline = (snapshot, time)
        emit(.reading(reading, format))
        emit(.features(features, beats: beatCount, strongest: strongestBeat))
        beatCount = 0
        strongestBeat = 0
    }

    /// Reads what the tap has delivered into the analysis. Called by the 60 Hz timer while listening.
    func drain() {
        guard tap.isRunning else { return }
        features = feed.read(at: now())
        if features.beat > 0 {
            beatCount += 1
            strongestBeat = max(strongestBeat, features.beat)
        }
    }

    /// The tap has just started or been rebuilt: a new stream begins at its rate.
    private func startFeed() {
        guard let format = tap.format else { return }
        feed.start(sampleRate: format.sampleRate, at: now())
    }

    // MARK: - Triggers and rebuilds

    /// Observes sleep, wake and the screens on `center`, the workspace's in the app.
    func observeWorkspace(_ center: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        for (name, trigger) in Trigger.workspaceNotifications {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // Delivered on the main queue.
                MainActor.assumeIsolated { self?.handle(trigger) }
            }
            workspaceObservers.append((center, token))
        }
    }

    /// The one way in for triggers and events, from the tap and the workspace alike. Ignored
    /// while not listening. Otherwise printed, and a rebuild trigger schedules one rebuild, into
    /// which any further triggers before it runs are folded.
    func handle(_ trigger: Trigger) {
        guard isListening else { return }
        let time = Self.clockTime(wallClock())
        let device = trigger == .outputDeviceChanged && printsStats ? tap.outputDeviceDescription() : nil
        emit(.event(trigger, time: time, outputDevice: device))

        guard trigger.causesRebuild, rebuildsOnTriggers else { return }
        if var pending {
            if !pending.reasons.contains(trigger) {
                pending.reasons.append(trigger)
            }
            self.pending = pending
        } else {
            pending = PendingRebuild(reasons: [trigger], isRetry: false)
            scheduleRebuild(after: Self.rebuildDelay)
        }
    }

    private func scheduleRebuild(after delay: Double) {
        let scheduled = generation
        schedule(delay) { [weak self] in
            guard let self, self.generation == scheduled else { return }
            self.rebuild()
        }
    }

    /// A full rebuild: the whole chain torn down and built again.
    private func rebuild() {
        guard let current = pending else { return }
        tap.stop()
        do {
            try tap.start()
        } catch {
            let time = Self.clockTime(wallClock())
            if current.isRetry {
                pending = nil
                stopReadings()
                emit(.rebuildFailed(reasons: current.reasons, time: time, error: error.description, retrying: false))
            } else {
                pending = PendingRebuild(reasons: current.reasons, isRetry: true)
                emit(.rebuildFailed(reasons: current.reasons, time: time, error: error.description, retrying: true))
                scheduleRebuild(after: Self.retryDelay)
            }
            return
        }
        pending = nil
        startFeed()
        // The next reading covers only the time since the rebuild.
        if baseline != nil {
            baseline = (tap.counters.snapshot(), now())
        }
        if let format = tap.format {
            emit(.rebuilt(reasons: current.reasons, time: Self.clockTime(wallClock()), format: format))
        }
    }

    private func cancelPendingRebuild() {
        pending = nil
        generation += 1
    }

    /// Listening has stopped: no more readings or draining, and the features go back to silent.
    private func stopReadings() {
        timer?.invalidate()
        timer = nil
        baseline = nil
        drainTimer?.invalidate()
        drainTimer = nil
        features = .silent
        beatCount = 0
        strongestBeat = 0
    }

    /// On the main queue, which the main actor runs on.
    static func scheduleOnMainQueue(_ delay: Double, _ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            MainActor.assumeIsolated { work() }
        }
    }

    // MARK: - Stats lines

    private func emit(_ event: StatsEvent) {
        guard printsStats else { return }
        output(Self.statsLine(event))
    }

    nonisolated static func statsLine(_ event: StatsEvent) -> String {
        func rate(_ value: Double?) -> String {
            value.map { String(format: "%.0f", $0) } ?? "n/a"
        }
        func names(_ reasons: [Trigger]) -> String {
            reasons.map(\.name).joined(separator: " + ")
        }
        switch event {
        case let .started(format):
            return "audio: listening started, \(format.summary)"
        case let .outputDevice(device):
            return "audio: output device: \(device)"
        case .stopped:
            return "audio: listening stopped"
        case let .startFailed(reason):
            return "audio: start failed: \(reason)"
        case let .reading(reading, format):
            let rates = "\(rate(reading.callbacksPerSecond)) callbacks/s, \(rate(reading.framesPerSecond)) frames/s"
            switch reading.level {
            case .noCallbacks:
                return "audio: no callbacks, \(format.summary)"
            case .silent:
                return "audio: silent (all zeros), \(rates), \(format.summary)"
            case let .sound(rms, peak):
                let levels = String(format: "rms %.1f dBFS, peak %.1f dBFS", rms, peak)
                return "audio: \(levels), \(rates), \(format.summary)"
            }
        case let .features(features, beats, strongest):
            guard !features.isSilent else { return "audio: features silent" }
            let values = String(
                format: "level %.2f, bass %.2f, mid %.2f, high %.2f, drama %.2f",
                Double(features.level), Double(features.bass), Double(features.mid),
                Double(features.high), Double(features.drama)
            )
            let strongestText = String(format: "%.2f", Double(strongest))
            let beatText = switch beats {
            case 0: "no beats"
            case 1: "1 beat (strongest \(strongestText))"
            default: "\(beats) beats (strongest \(strongestText))"
            }
            return "audio: features \(values), \(beatText)"
        case let .event(trigger, time, device):
            let detail = trigger == .outputDeviceChanged ? " (\(device ?? "unknown"))" : ""
            return "audio: event \(time): \(trigger.name)\(detail)"
        case let .rebuilt(reasons, time, format):
            return "audio: rebuilt \(time) after \(names(reasons)), \(format.summary)"
        case let .rebuildFailed(reasons, time, error, retrying):
            let outcome = retrying ? "retrying in 1 s" : "listening stopped"
            return "audio: rebuild failed \(time) after \(names(reasons)): \(error); \(outcome)"
        }
    }

    /// The local time of day as `HH:MM:SS`, in 24-hour form whatever the user's locale.
    nonisolated static func clockTime(_ date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        return String(format: "%02d:%02d:%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
    }

    /// Written straight to the descriptor, like the display lines: unbuffered, so nothing is lost
    /// when the process is killed.
    static func writeToStandardOutput(_ line: String) {
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }
}
