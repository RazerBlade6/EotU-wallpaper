import AppKit
import EyeCore
import Foundation

/// Starts and stops the audio tap on request, rebuilds it after the PLAN 4.7 triggers, reads its
/// samples into the analysis, watches for a tap that hears nothing while something plays, and with
/// `--stats` prints its level and features once a second and what happened to it.
///
/// It also runs the sound classifier while listening with the voice enabled: started with the tap's
/// rate and the configured window, handed the mono samples as the feed reads them, and its confidence
/// handed to the feed before each read.
///
/// Listening is wanted from `start()` until `stop()`, whatever happens to the tap in between: a
/// tap that cannot be started is retried, never given up.
///
/// The playback controller starts and stops it.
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
    /// How long after a failed rebuild the one quick retry comes.
    static let retryDelay = 1.0
    /// How long between tries once the quick retry has failed too, or the first start did.
    static let longRetryDelay = 30.0

    /// Something that happened to the audio system or the Mac. The three PLAN 4.7 triggers and
    /// the controller's own two rebuild the tap; the rest are only printed, to show in trials what
    /// came before a rebuild.
    enum Trigger: Equatable, Sendable {
        case outputDeviceChanged
        case tapFormatChanged
        case wokeFromSleep
        /// The watchdog's: the output device is in use but the tap hears nothing.
        case nothingHeard
        /// The tap could not be started, and is being tried again.
        case tapNotRunning
        case willSleep
        case screensSlept
        case screensWoke

        var causesRebuild: Bool {
            switch self {
            case .outputDeviceChanged, .tapFormatChanged, .wokeFromSleep, .nothingHeard, .tapNotRunning: true
            case .willSleep, .screensSlept, .screensWoke: false
            }
        }

        var name: String {
            switch self {
            case .outputDeviceChanged: "output device changed"
            case .tapFormatChanged: "tap format changed"
            case .wokeFromSleep: "woke from sleep"
            case .nothingHeard: "nothing heard"
            case .tapNotRunning: "tap not running"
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
        /// `retryIn`: seconds until the next try.
        case rebuildFailed(reasons: [Trigger], time: String, error: String, retryIn: Double)
        case cannotHearAudio(CannotHearReason, time: String)
        case cannotHearAudioCleared(time: String)
    }

    /// What the diagnostics report says about listening.
    struct Diagnostics: Sendable, Equatable {
        /// From `start()` until `stop()`, whether or not the tap is running.
        var isListening: Bool
        var isTapRunning: Bool
        /// The running tap's stream format; `nil` while it is not running.
        var format: AudioTapFormat?
        /// Over the latest interval; `nil` while the tap is not running or before an interval.
        var callbacksPerSecond: Double?
        /// `nil` if nothing non-zero has arrived since listening started.
        var secondsSinceLastSound: Double?
        /// The largest peak over the last `ListeningHealth.peakWindow` seconds, as a linear
        /// amplitude; `nil` with no interval in that time.
        var peak: Float?
        /// Rebuilds carried out since launch.
        var rebuilds: Int
        var cannotHearAudio: Bool
        /// The sound classifier's: off while it is not running.
        var voice: VoiceClassifierStatus = .off
    }

    /// What the sound classifier was started with.
    private struct ClassifierSettings: Equatable {
        var sampleRate: Double
        var window: Double
    }

    /// Why the "can't hear audio" condition was raised.
    enum CannotHearReason: Equatable, Sendable {
        /// The watchdog's: the output device is in use but nothing is heard.
        case nothingHeard
        /// The tap could not be started.
        case tapNotRunning
    }

    /// A rebuild waiting for its scheduled work.
    private struct PendingRebuild {
        enum Stage {
            /// The first try, after a burst of triggers has been gathered.
            case gathering
            /// The one quick retry after the first try failed.
            case retry
            /// Tries every `longRetryDelay` once the quick retry has failed too, or the first start did.
            case longWait
        }

        var reasons: [Trigger]
        var stage: Stage
    }

    /// The tap listened to. Changed only by `replaceTap(_:)`.
    private(set) var tap: any AudioTapping
    /// Listens for singing while the voice is enabled.
    let classifier: any VoiceClassifying
    private let printsStats: Bool
    private let rebuildsOnTriggers: Bool
    private let output: Output
    private let now: Clock
    private let wallClock: WallClock
    private let schedule: Scheduler

    /// Reads the tap's ring into the analysis. A new one is made for each new tap.
    private(set) var feed: AudioFeed
    /// The latest read, by `readFeatures()`; silent while not listening.
    private(set) var features: AudioFeatures = .silent

    /// When the sound behind the latest read arrived: the feed's while listening, `nil` otherwise.
    var soundTiming: SoundTiming? {
        wantsListening ? feed.soundTiming : nil
    }

    /// From `start()` until `stop()`, whether or not the tap is running.
    private var wantsListening = false
    /// What the classifier was last started with; `nil` while it is stopped.
    private var classifierSettings: ClassifierSettings?
    /// Drives `printReading()` and `checkWatchdog()`.
    private var timer: Timer?
    /// The tap could not be started and is being retried.
    private var tapFailed = false
    private var watchdog = TapWatchdog()
    /// The condition as last printed, so each change is printed once.
    private var announcedCannotHear = false
    /// `tap.counters.totalSumOfSquares` as last seen; a change means something non-zero arrived.
    private var lastHeardTotal = 0.0
    /// Beats read since the previous reading, and the strongest of them.
    private var beatCount = 0
    private var strongestBeat: Float = 0
    /// The snapshot the next reading is measured from, and when it was taken.
    private var baseline: (snapshot: LevelCounters.Snapshot, time: Double)?
    /// How the tap has been doing lately, for the diagnostics; fed the readings' snapshots.
    private var health = ListeningHealth()
    /// Each time a rebuild is carried out: the tap stopped and a start tried. Since launch, and not
    /// reset by stopping.
    private(set) var rebuildCount = 0
    private var pending: PendingRebuild?
    /// Bumped when pending work is cancelled. Scheduled work cannot be taken back from the
    /// scheduler, so when it fires it compares this with the value it was scheduled under.
    private var generation = 0
    private var workspaceObservers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []

    /// Nothing is started here: listening begins with `start()`.
    init(
        tap: any AudioTapping,
        printsStats: Bool,
        rebuildsOnTriggers: Bool = true,
        analysis: FeatureExtractor.Configuration = .init(),
        classifier: any VoiceClassifying = VoiceClassifier(),
        output: @escaping Output = ListeningController.writeToStandardOutput,
        now: @escaping Clock = { ProcessInfo.processInfo.systemUptime },
        wallClock: @escaping WallClock = { Date() },
        schedule: @escaping Scheduler = ListeningController.scheduleOnMainQueue
    ) {
        self.tap = tap
        self.printsStats = printsStats
        self.rebuildsOnTriggers = rebuildsOnTriggers
        self.classifier = classifier
        self.output = output
        self.now = now
        self.wallClock = wallClock
        self.schedule = schedule
        feed = AudioFeed(ring: tap.ring, sideRing: tap.sideRing, configuration: analysis)
        setUpFeed()
        observeTriggers(of: tap)
    }

    isolated deinit {
        timer?.invalidate()
        for observer in workspaceObservers {
            observer.center.removeObserver(observer.token)
        }
    }

    /// True for as long as listening is wanted, also while the tap is down and being retried.
    var isListening: Bool { wantsListening }

    /// What the diagnostics report says about listening, at `time` on the monotonic clock. The
    /// callback rate is left out while the tap is down: the last one measured would be stale.
    func diagnostics(at time: Double) -> Diagnostics {
        Diagnostics(
            isListening: wantsListening,
            isTapRunning: tap.isRunning,
            format: tap.format,
            callbacksPerSecond: tap.isRunning ? health.callbacksPerSecond : nil,
            secondsSinceLastSound: health.secondsSinceLastSound(at: time),
            peak: health.peak(at: time),
            rebuilds: rebuildCount,
            cannotHearAudio: cannotHearAudio,
            voice: classifier.status
        )
    }

    /// Shown as the menu's warning line from M6.5.2. A denied audio permission looks like this:
    /// macOS reports it as silence, or as a tap that cannot be started.
    var cannotHearAudio: Bool { tapFailed || watchdog.isRaised }

    /// The analysis's configuration: the feed's. A new one takes effect at once, and the analysis
    /// starts over with it if a stream has started. A new classifier window restarts the classifier.
    var analysis: FeatureExtractor.Configuration {
        get { feed.configuration }
        set {
            feed.reconfigure(newValue)
            updateClassifier()
        }
    }

    /// Whether the voice is followed: the Voice switch. Off, the voice reads 0 and the classifier is
    /// not run. Off until it is set: the app sets it from the tuning before listening starts.
    var isVoiceEnabled = false {
        didSet {
            guard isVoiceEnabled != oldValue else { return }
            feed.isVoiceEnabled = isVoiceEnabled
            if !isVoiceEnabled {
                feed.voiceConfidence = 0
            }
            updateClassifier()
        }
    }

    /// Listens to `newTap` from now on, with a new feed on its ring and the same analysis
    /// configuration. Nothing happens if it is the tap already listened to.
    ///
    /// While listening, the old tap is stopped and the new one started by the ordinary `stop()` and
    /// `start()`, so the stats lines and the state follow them; while not listening, nothing is
    /// started.
    func replaceTap(_ newTap: any AudioTapping) {
        guard newTap !== tap else { return }
        let wasListening = isListening
        if wasListening {
            stop()
        }
        tap.onTrigger = nil
        tap = newTap
        feed = AudioFeed(ring: newTap.ring, sideRing: newTap.sideRing, configuration: feed.configuration)
        setUpFeed()
        observeTriggers(of: newTap)
        if wasListening {
            start()
        }
    }

    /// Gives the feed the voice's switch, and has it hand the samples it reads to the classifier.
    private func setUpFeed() {
        feed.isVoiceEnabled = isVoiceEnabled
        feed.onSamples = { [weak self] samples in
            // The feed is read only by `readFeatures()`, on the main thread.
            MainActor.assumeIsolated { self?.handToClassifier(samples) }
        }
    }

    /// Hands samples the feed has read to the classifier, while it runs.
    private func handToClassifier(_ samples: UnsafeBufferPointer<Float>) {
        guard classifierSettings != nil else { return }
        classifier.analyse(samples)
    }

    /// Starts, stops or restarts the classifier, so that it runs while listening with the voice
    /// enabled and the tap's format known, at the tap's rate and with the configured window. Called
    /// whenever one of those may have changed: when the tap starts or is rebuilt, when listening stops,
    /// and when the switch or the analysis is set. A tap that goes down while a rebuild is tried
    /// leaves it as it is until the tap starts again.
    private func updateClassifier() {
        var wanted: ClassifierSettings?
        if wantsListening, isVoiceEnabled, let format = tap.format {
            wanted = ClassifierSettings(sampleRate: format.sampleRate, window: feed.configuration.voiceWindow)
        }
        guard wanted != classifierSettings else { return }
        if classifierSettings != nil {
            classifier.stop()
        }
        if let wanted {
            classifier.start(sampleRate: wanted.sampleRate, window: wanted.window)
        }
        classifierSettings = wanted
    }

    /// Sends `tap`'s triggers to `handle(_:)`.
    private func observeTriggers(of tap: any AudioTapping) {
        tap.onTrigger = { [weak self] trigger in
            self?.handle(Trigger(trigger))
        }
    }

    /// Starts listening. Returns whether the tap is running afterwards; if it is not, it is
    /// retried every `longRetryDelay` until `stop()`. The tap logs its own failures.
    @discardableResult
    func start() -> Bool {
        guard !wantsListening else { return tap.isRunning }
        wantsListening = true
        tapFailed = false
        watchdog = TapWatchdog()

        // The timer runs whether or not the tap starts: the watchdog has to be checked with or
        // without stats. The features are read by the frame loop through `readFeatures()`, which
        // also reads while the tap is down, so that they fall.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            // Scheduled on the main run loop, so this runs on the main thread.
            MainActor.assumeIsolated {
                self?.printReading()
                self?.checkWatchdog()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        do {
            try tap.start()
        } catch {
            emit(.startFailed(error.description))
            tapFailed = true
            pending = PendingRebuild(reasons: [.tapNotRunning], stage: .longWait)
            scheduleRebuild(after: Self.longRetryDelay)
            announceCannotHearAudio()
            return false
        }
        tapStarted()

        guard printsStats, let format = tap.format else { return true }
        emit(.started(format))
        // Left out when it cannot be read: the started line already says listening began.
        if let device = tap.outputDeviceDescription() {
            emit(.outputDevice(device))
        }
        return true
    }

    /// Also cancels a pending rebuild or retry. The condition goes with listening, unannounced:
    /// the stopped line says enough.
    func stop() {
        guard wantsListening else { return }
        wantsListening = false
        cancelPendingRebuild()
        tap.stop()
        updateClassifier()
        stopReadings()
        tapFailed = false
        watchdog = TapWatchdog()
        announcedCannotHear = false
        emit(.stopped)
    }

    /// Takes the reading since the previous one: records it for the diagnostics and, with `--stats`,
    /// prints it. Called by the once-a-second timer. A snapshot resets the counters' peak, so this is
    /// the one place a reading's snapshot is taken, shared by the record and the stats line.
    func printReading() {
        guard tap.isRunning, let format = tap.format, let baseline else { return }
        let snapshot = tap.counters.snapshot()
        let time = now()
        health.record(snapshot, at: time)
        guard printsStats else {
            self.baseline = (snapshot, time)
            return
        }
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

    /// Reads what the tap has delivered into the analysis, keeps the result in `features` and
    /// returns it. Called by the frame loop, once for each step the scene moves on by. While
    /// listening it reads also while the tap is down: the feed then gets no samples and feeds itself
    /// silence, so the features fall instead of freezing. While not listening it returns silence and
    /// changes nothing.
    ///
    /// The feed is given the classifier's confidence first. While the features read silent the
    /// classifier's confidence is cleared, so that a stale answer cannot open the voice gate when the
    /// sound returns.
    @discardableResult
    func readFeatures() -> AudioFeatures {
        guard wantsListening else { return .silent }
        feed.voiceConfidence = classifierSettings != nil ? classifier.confidence : 0
        features = feed.read(at: now())
        if features.isSilent, classifierSettings != nil {
            classifier.clear()
        }
        if features.beat > 0 {
            beatCount += 1
            strongestBeat = max(strongestBeat, features.beat)
        }
        return features
    }

    /// Ticks the watchdog with what the tap heard since the last check. Called by the
    /// once-a-second timer; not while a rebuild is pending, which restarts the count anyway.
    func checkWatchdog() {
        guard wantsListening, tap.isRunning, pending == nil else { return }
        let total = tap.counters.totalSumOfSquares
        // Not `>`: a NaN in the sum then reads as heard for ever, which fails towards no false alarm.
        let heard = total != lastHeardTotal
        lastHeardTotal = total
        let inUse = tap.isOutputDeviceInUse() ?? false
        switch watchdog.tick(at: now(), heardSound: heard, outputInUse: inUse) {
        case .rebuild:
            handle(.nothingHeard)
        case .raise, .clear:
            announceCannotHearAudio()
        case .none:
            break
        }
    }

    /// The tap has just started or been rebuilt.
    private func tapStarted() {
        startFeed()
        updateClassifier()
        // The next reading covers only the time since the start, with or without stats, since the
        // diagnostics' record is fed from the readings too.
        let snapshot = tap.counters.snapshot()
        let time = now()
        baseline = (snapshot, time)
        health.setBaseline(snapshot, at: time)
        lastHeardTotal = tap.counters.totalSumOfSquares
        watchdog.tapRestarted()
    }

    /// A new stream begins at the tap's rate.
    private func startFeed() {
        guard let format = tap.format else { return }
        feed.start(sampleRate: format.sampleRate, at: now())
    }

    /// Prints the condition if it has changed since it was last printed. Called after anything
    /// that can change it.
    private func announceCannotHearAudio() {
        let current = cannotHearAudio
        guard current != announcedCannotHear else { return }
        announcedCannotHear = current
        let time = Self.clockTime(wallClock())
        if current {
            emit(.cannotHearAudio(tapFailed ? .tapNotRunning : .nothingHeard, time: time))
        } else {
            emit(.cannotHearAudioCleared(time: time))
        }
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

    /// The one way in for triggers and events, from the tap, the workspace and the watchdog alike.
    /// Ignored while not listening. Otherwise printed, and a rebuild trigger schedules one rebuild,
    /// into which any further triggers before it runs are folded.
    func handle(_ trigger: Trigger) {
        guard wantsListening else { return }
        let time = Self.clockTime(wallClock())
        let device = trigger == .outputDeviceChanged && printsStats ? tap.outputDeviceDescription() : nil
        emit(.event(trigger, time: time, outputDevice: device))

        guard trigger.causesRebuild, rebuildsOnTriggers else { return }
        if var pending {
            if !pending.reasons.contains(trigger) {
                pending.reasons.append(trigger)
            }
            if pending.stage == .longWait {
                // A device change or a wake is a good moment to try again at once.
                generation += 1
                pending.stage = .gathering
                scheduleRebuild(after: Self.rebuildDelay)
            }
            self.pending = pending
        } else {
            pending = PendingRebuild(reasons: [trigger], stage: .gathering)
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

    /// A full rebuild: the whole chain torn down and built again. A failure is retried once after
    /// `retryDelay`, then every `longRetryDelay` until it works or listening is stopped.
    private func rebuild() {
        guard let current = pending else { return }
        rebuildCount += 1
        tap.stop()
        do {
            try tap.start()
        } catch {
            let time = Self.clockTime(wallClock())
            switch current.stage {
            case .gathering:
                pending = PendingRebuild(reasons: current.reasons, stage: .retry)
                emit(.rebuildFailed(
                    reasons: current.reasons, time: time, error: error.description, retryIn: Self.retryDelay
                ))
                scheduleRebuild(after: Self.retryDelay)
            case .retry, .longWait:
                pending = PendingRebuild(reasons: current.reasons, stage: .longWait)
                emit(.rebuildFailed(
                    reasons: current.reasons, time: time, error: error.description, retryIn: Self.longRetryDelay
                ))
                scheduleRebuild(after: Self.longRetryDelay)
                tapFailed = true
                announceCannotHearAudio()
            }
            return
        }
        pending = nil
        tapFailed = false
        tapStarted()
        if let format = tap.format {
            emit(.rebuilt(reasons: current.reasons, time: Self.clockTime(wallClock()), format: format))
        }
        announceCannotHearAudio()
    }

    private func cancelPendingRebuild() {
        pending = nil
        generation += 1
    }

    /// Listening has stopped: no more readings or watchdog checks, the features are no longer read,
    /// and they go back to silent.
    private func stopReadings() {
        timer?.invalidate()
        timer = nil
        baseline = nil
        health.reset()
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
                format: "level %.2f, bass %.2f, mid %.2f, high %.2f, drama %.2f, singing %.2f, voice %.2f",
                Double(features.level), Double(features.bass), Double(features.mid),
                Double(features.high), Double(features.drama), Double(features.singing), Double(features.voice)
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
        case let .rebuildFailed(reasons, time, error, retryIn):
            let delay = String(format: "%.0f", retryIn)
            return "audio: rebuild failed \(time) after \(names(reasons)): \(error); retrying in \(delay) s"
        case let .cannotHearAudio(reason, time):
            let detail = switch reason {
            case .nothingHeard: "the output device is in use but nothing is heard"
            case .tapNotRunning: "the tap is not running"
            }
            return "audio: can't hear audio \(time): \(detail)"
        case let .cannotHearAudioCleared(time):
            return "audio: can't hear audio cleared \(time)"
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
