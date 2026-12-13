@testable import EyeOfTheUniverse
import Testing

/// Holds scheduled checks until a test fires them.
@MainActor
private final class RecordingScheduler {
    private(set) var delays: [Double] = []
    private var work: [@MainActor () -> Void] = []

    var pendingCount: Int { work.count }

    func schedule(_ delay: Double, _ block: @escaping @MainActor () -> Void) {
        delays.append(delay)
        work.append(block)
    }

    /// Runs the oldest scheduled check, as the main queue would once its delay had passed.
    func fireNext() {
        guard !work.isEmpty else { return }
        work.removeFirst()()
    }
}

/// A deferred start whose readiness the test sets, counting the checks and the runs.
@MainActor
private final class Harness {
    let scheduler = RecordingScheduler()
    var ready = false
    /// Ready from this check on, counting from 1; never if nil.
    var readyFromCheck: Int?
    private(set) var checks = 0
    private(set) var runs = 0
    private(set) var deferred: DeferredStart!

    init() {
        deferred = DeferredStart(
            isReady: { [unowned self] in
                self.checks += 1
                return self.ready || self.readyFromCheck.map { self.checks >= $0 } == true
            },
            schedule: { [unowned self] in self.scheduler.schedule($0, $1) },
            action: { [unowned self] in self.runs += 1 }
        )
    }

    /// Fires every scheduled check, including those the checks schedule, up to `limit`.
    func fireAll(limit: Int = 100) {
        var fired = 0
        while scheduler.pendingCount > 0, fired < limit {
            scheduler.fireNext()
            fired += 1
        }
    }
}

@MainActor
@Test func beginSchedulesOneCheckAndRunsNothing() {
    let harness = Harness()
    harness.ready = true
    harness.deferred.begin()
    #expect(harness.runs == 0)
    #expect(harness.checks == 0)
    #expect(harness.scheduler.delays == [0.1])
    #expect(!harness.deferred.hasFired)
}

@MainActor
@Test func readyOnTheFirstCheckRunsOnce() {
    let harness = Harness()
    harness.ready = true
    harness.deferred.begin()
    harness.scheduler.fireNext()
    #expect(harness.runs == 1)
    #expect(harness.deferred.hasFired)
    #expect(harness.scheduler.pendingCount == 0)
}

@MainActor
@Test func readyOnTheThirdCheckRunsThen() {
    let harness = Harness()
    harness.readyFromCheck = 3
    harness.deferred.begin()
    harness.scheduler.fireNext()
    harness.scheduler.fireNext()
    #expect(harness.runs == 0)
    harness.scheduler.fireNext()
    #expect(harness.runs == 1)
    #expect(harness.checks == 3)
    #expect(harness.scheduler.pendingCount == 0)
    #expect(harness.scheduler.delays == [0.1, 0.1, 0.1])
}

@MainActor
@Test func neverReadyRunsOnTheLastCheck() {
    let harness = Harness()
    harness.deferred.begin()
    for _ in 1 ..< 20 {
        harness.scheduler.fireNext()
    }
    #expect(harness.runs == 0)
    #expect(harness.scheduler.pendingCount == 1)
    harness.scheduler.fireNext()
    #expect(harness.runs == 1)
    #expect(harness.scheduler.delays.count == 20)
    #expect(harness.scheduler.pendingCount == 0)
}

@MainActor
@Test func cancelBeforeACheckMeansItNeverRuns() {
    let harness = Harness()
    harness.ready = true
    harness.deferred.begin()
    harness.deferred.cancel()
    harness.fireAll()
    #expect(harness.runs == 0)
    #expect(!harness.deferred.hasFired)
}

@MainActor
@Test func beginTwiceIsStillOneChain() {
    let harness = Harness()
    harness.deferred.begin()
    harness.deferred.begin()
    #expect(harness.scheduler.pendingCount == 1)
    harness.fireAll()
    #expect(harness.scheduler.delays.count == 20)
    #expect(harness.runs == 1)
}

@MainActor
@Test func theActionNeverRunsTwice() {
    let harness = Harness()
    harness.ready = true
    harness.deferred.begin()
    harness.fireAll()
    harness.deferred.begin()
    harness.fireAll()
    #expect(harness.runs == 1)
    #expect(harness.scheduler.delays.count == 1)
}
