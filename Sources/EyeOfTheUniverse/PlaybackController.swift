import EyeCore
import Foundation
import os

/// Runs and pauses the wallpaper as the playback state machine decides (PLAN 4.5): running is
/// animating and listening, and the user's Pause and Resume and the power monitor's reports move it.
///
/// A pause first tells the scene to rest, and drawing and listening go on while it eases to the rest
/// pose. Listening stops when the scene arrives at rest, and each view stops once it has shown a
/// frame of it. If the scene has not arrived by a deadline, because no display was drawing, it is
/// put at rest at once and listening stops anyway. A resume clears the resting flag, runs the views
/// and starts listening; during the ease to rest it just turns the ease round.
///
/// Listening also follows visibility (PLAN 4.4): once no display has been visible for
/// `hiddenListeningDelay` it stops, and it starts again as soon as one is, if running. That is a
/// suspension, not a pause: the state, the scene and the views are left alone. Listening never
/// starts while nothing is visible.
///
/// With `--stats` it prints the state at launch, every change and every settle, and when listening
/// is suspended or resumed while running.
@MainActor
final class PlaybackController {
    /// Where stats lines go; standard output in the app.
    typealias Output = ListeningController.Output
    /// A monotonic clock in seconds.
    typealias Clock = ListeningController.Clock
    /// The time of day, for the time stamps on the lines.
    typealias WallClock = ListeningController.WallClock
    typealias Scheduler = ListeningController.Scheduler

    /// What the controller acts on: the scene, the views and listening.
    struct Collaborators {
        /// Sets the scene's resting flag.
        var setResting: @MainActor (Bool) -> Void
        /// Whether the scene is at the rest pose.
        var isSceneAtRest: @MainActor () -> Bool
        /// Puts the scene at rest now, without an ease.
        var settleAtOnce: @MainActor () -> Void
        /// How long the scene takes to ease to rest, in seconds.
        var restEaseOut: @MainActor () -> Double
        /// Pauses (`true`) or runs (`false`) every view's drawing for playback.
        var setViewsPaused: @MainActor (Bool) -> Void
        var startListening: @MainActor () -> Void
        var stopListening: @MainActor () -> Void
        /// Whether any view has drawn a frame yet.
        var hasDrawnAFrame: @MainActor () -> Bool
    }

    /// The `--stats` lines. Times are already formatted as `HH:MM:SS`.
    enum StatsEvent: Equatable {
        case launch(PlaybackState)
        case change(PlaybackState, time: String)
        /// `after` is the time since the pause began, in seconds. `atDeadline`: the scene had not
        /// arrived at rest by the deadline, and was put there.
        case settled(time: String, after: Double, atDeadline: Bool)
        /// Listening stopped because no display has been visible for `hiddenListeningDelay`.
        case listeningSuspended(time: String)
        /// Listening started again because a display became visible.
        case listeningResumed(time: String)
    }

    /// How long after the ease to rest should have ended the deadline falls, in seconds.
    static let deadlineMargin = 0.5

    /// How long no display must be visible before listening stops, in seconds.
    static let hiddenListeningDelay = 2.0

    private static let logger = Logger(subsystem: AppIdentity.bundleIdentifier, category: "playback")

    private(set) var machine: PlaybackStateMachine

    /// Called after each change of state has been acted on, with the new state. Not called at launch.
    var onStateChanged: (@MainActor (PlaybackState) -> Void)?

    private let collaborators: Collaborators
    private let listens: Bool
    private let printsStats: Bool
    private let output: Output
    private let now: Clock
    private let wallClock: WallClock
    private let schedule: Scheduler

    private var started = false
    /// When the pause waiting for the scene to settle began, on the monotonic clock; `nil` when no
    /// pause is waiting.
    private var settlingSince: Double?
    /// Bumped at every change of state. A deadline cannot be taken back from the scheduler, so when
    /// it fires it compares this with the value it was scheduled under.
    private var generation = 0
    /// A listening start waiting for the first frame.
    private var deferredListen: DeferredStart?

    /// Whether any display is visible, as the visibility monitor last reported. True until it says
    /// otherwise; in the `--window` mode nothing ever does.
    private(set) var anyDisplayVisible = true
    /// Bumped at every visibility report, so a check scheduled under an older one does nothing.
    private var visibilityGeneration = 0
    /// True once listening has been stopped because nothing was visible, until a display is again.
    private var isListeningSuspended = false

    /// Makes the machine with the launch rows for `power`. Nothing is done until `start()`. With
    /// `listens` false listening is never started.
    init(
        power: PowerConditions,
        collaborators: Collaborators,
        listens: Bool = true,
        printsStats: Bool,
        output: @escaping Output = ListeningController.writeToStandardOutput,
        now: @escaping Clock = { ProcessInfo.processInfo.systemUptime },
        wallClock: @escaping WallClock = { Date() },
        schedule: @escaping Scheduler = ListeningController.scheduleOnMainQueue
    ) {
        machine = PlaybackStateMachine(power: power)
        self.collaborators = collaborators
        self.listens = listens
        self.printsStats = printsStats
        self.output = output
        self.now = now
        self.wallClock = wallClock
        self.schedule = schedule
    }

    var state: PlaybackState { machine.state }
    var isPaused: Bool { machine.state.isPaused }

    /// Applies the launch state. Running begins listening; paused rests the scene and pauses the
    /// views, and has nothing to settle. Only the first call does anything.
    func start() {
        guard !started else { return }
        started = true
        let description = Self.describe(state)
        Self.logger.notice("Playback at launch: \(description, privacy: .public)")
        emit(.launch(state))
        if isPaused {
            collaborators.setResting(true)
            collaborators.setViewsPaused(true)
        } else {
            beginListening()
        }
    }

    // MARK: - Events

    /// The user chose Pause.
    func pause() {
        apply(.userPause)
    }

    /// The user chose Resume.
    func resume() {
        apply(.userResume)
    }

    /// The power monitor reported new facts.
    func powerChanged(_ conditions: PowerConditions) {
        apply(.powerChanged(conditions))
    }

    /// The visibility monitor reported whether any display is visible. Hidden, listening stops once
    /// nothing has been visible for `hiddenListeningDelay`; visible, it starts at once if running.
    /// Before `start()` only the fact is kept.
    func displaysVisibleChanged(_ anyVisible: Bool) {
        anyDisplayVisible = anyVisible
        visibilityGeneration += 1
        guard started else { return }
        if anyVisible {
            if isListeningSuspended {
                isListeningSuspended = false
                if state == .running {
                    Self.logger.notice("Listening resumed: a display is visible")
                    emit(.listeningResumed(time: ListeningController.clockTime(wallClock())))
                }
            }
            if state == .running {
                beginListening()
            }
        } else {
            let scheduled = visibilityGeneration
            schedule(Self.hiddenListeningDelay) { [weak self] in
                guard let self, self.visibilityGeneration == scheduled, !self.anyDisplayVisible else { return }
                self.suspendListening()
            }
        }
    }

    /// Stops listening while nothing is visible. Always stops, since a pause still settling may be
    /// listening; prints only when running.
    private func suspendListening() {
        collaborators.stopListening()
        deferredListen?.cancel()
        deferredListen = nil
        isListeningSuspended = true
        guard state == .running else { return }
        Self.logger.notice("Listening suspended: nothing visible")
        emit(.listeningSuspended(time: ListeningController.clockTime(wallClock())))
    }

    /// The scene has arrived at rest. Does nothing unless a pause is waiting for it.
    func sceneSettled() {
        guard settlingSince != nil else { return }
        settle(atDeadline: false)
    }

    /// Feeds the machine, and acts only on a change of state. Before `start()` only the machine
    /// moves: `start()` applies whatever state it is in then.
    private func apply(_ event: PlaybackEvent) {
        guard machine.handle(event), started else { return }
        generation += 1
        let description = Self.describe(state)
        Self.logger.notice("Playback changed: \(description, privacy: .public)")
        emit(.change(state, time: ListeningController.clockTime(wallClock())))
        if isPaused {
            enterPause()
        } else {
            leavePause()
        }
        onStateChanged?(state)
    }

    private func enterPause() {
        collaborators.setResting(true)
        collaborators.setViewsPaused(true)
        deferredListen?.cancel()
        deferredListen = nil
        settlingSince = now()
        if collaborators.isSceneAtRest() {
            settle(atDeadline: false)
            return
        }
        let scheduled = generation
        schedule(collaborators.restEaseOut() + Self.deadlineMargin) { [weak self] in
            guard let self, self.generation == scheduled, self.settlingSince != nil else { return }
            self.collaborators.settleAtOnce()
            self.settle(atDeadline: true)
        }
    }

    /// Stops listening, once per pause.
    private func settle(atDeadline: Bool) {
        guard let since = settlingSince else { return }
        settlingSince = nil
        collaborators.stopListening()
        let after = now() - since
        let deadline = atDeadline ? " at the deadline" : ""
        Self.logger.notice("Playback settled after \(after, privacy: .public) s\(deadline, privacy: .public)")
        emit(.settled(time: ListeningController.clockTime(wallClock()), after: after, atDeadline: atDeadline))
    }

    private func leavePause() {
        settlingSince = nil
        collaborators.setResting(false)
        collaborators.setViewsPaused(false)
        beginListening()
    }

    /// Starts listening now if a frame has been drawn, or else once one has, or after the time limit.
    /// The first tap start can block the main thread behind the system permission prompt, so it waits
    /// for the wallpaper to be on screen. Does nothing while no display is visible: listening then
    /// starts when one becomes visible.
    private func beginListening() {
        guard listens, anyDisplayVisible else { return }
        deferredListen?.cancel()
        deferredListen = nil
        if collaborators.hasDrawnAFrame() {
            collaborators.startListening()
            return
        }
        let deferred = DeferredStart(
            isReady: collaborators.hasDrawnAFrame,
            schedule: schedule,
            action: { [weak self] in
                guard let self, self.state == .running, self.anyDisplayVisible else { return }
                self.collaborators.startListening()
            }
        )
        deferred.begin()
        deferredListen = deferred
    }

    // MARK: - Stats lines

    private func emit(_ event: StatsEvent) {
        guard printsStats else { return }
        output(Self.statsLine(event))
    }

    nonisolated static func statsLine(_ event: StatsEvent) -> String {
        switch event {
        case let .launch(state):
            return "playback: \(describe(state))"
        case let .change(state, time):
            return "playback: event \(time): \(describe(state))"
        case let .settled(time, after, atDeadline):
            let seconds = String(format: "%.1f", after)
            let deadline = atDeadline ? " at the deadline" : ""
            return "playback: settled \(time) after \(seconds) s\(deadline), listening stopped"
        case let .listeningSuspended(time):
            return "playback: event \(time): listening suspended, nothing visible"
        case let .listeningResumed(time):
            return "playback: event \(time): listening resumed, a display is visible"
        }
    }

    private nonisolated static func describe(_ state: PlaybackState) -> String {
        switch state {
        case .running: "running"
        case .pausedByUser: "paused by user"
        case .pausedByPower: "paused by power"
        }
    }
}
