/// Runs an action once something is ready, or after a time limit, checking on a short interval.
///
/// For the playback controller's start of listening: the first tap start blocks the main thread while
/// the system permission prompt is up, so listening waits until the wallpaper has drawn, rather than
/// leave the desktop blank behind the prompt.
@MainActor
final class DeferredStart {
    static let pollInterval = 0.1
    /// Two seconds: the action runs by then even if nothing is ever ready.
    static let maximumPolls = 20

    private(set) var hasFired = false

    private let isReady: @MainActor () -> Bool
    private let schedule: ListeningController.Scheduler
    private let action: @MainActor () -> Void
    private var hasBegun = false
    private var isCancelled = false
    private var checks = 0

    init(
        isReady: @escaping @MainActor () -> Bool,
        schedule: @escaping ListeningController.Scheduler = ListeningController.scheduleOnMainQueue,
        action: @escaping @MainActor () -> Void
    ) {
        self.isReady = isReady
        self.schedule = schedule
        self.action = action
    }

    /// Schedules the first check; never runs the action synchronously. Only the first call does anything.
    func begin() {
        guard !hasBegun else { return }
        hasBegun = true
        scheduleCheck()
    }

    /// Checks still scheduled then do nothing.
    func cancel() {
        isCancelled = true
    }

    private func scheduleCheck() {
        schedule(Self.pollInterval) { [weak self] in
            self?.check()
        }
    }

    private func check() {
        guard !isCancelled, !hasFired else { return }
        checks += 1
        if isReady() || checks >= Self.maximumPolls {
            // Set first, so an action that leads back here cannot run twice.
            hasFired = true
            action()
        } else {
            scheduleCheck()
        }
    }
}
