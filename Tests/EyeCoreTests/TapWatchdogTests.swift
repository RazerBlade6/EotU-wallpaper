import EyeCore
import Testing

// Every test ticks once per whole second, t = 0, 1, 2, …, so every comparison is exact.

/// What one tick reports: sound heard, the output in use, or neither.
private enum Second {
    case heard
    case silentInUse
    case idle
}

/// Ticks `watchdog` at each time in `times` with what `second` says, and returns the actions keyed
/// by time.
@discardableResult
private func run(
    _ watchdog: inout TapWatchdog,
    _ times: ClosedRange<Int>,
    _ second: Second
) -> [Int: TapWatchdog.Action] {
    var actions: [Int: TapWatchdog.Action] = [:]
    for t in times {
        actions[t] = watchdog.tick(
            at: Double(t),
            heardSound: second == .heard,
            outputInUse: second == .silentInUse
        )
    }
    return actions
}

/// The times in `actions` whose action is not `.none`, in order.
private func eventful(_ actions: [Int: TapWatchdog.Action]) -> [Int] {
    actions.filter { $0.value != .none }.keys.sorted()
}

@Test func silenceWithTheOutputIdleIsNeverSuspicious() {
    var watchdog = TapWatchdog()
    let actions = run(&watchdog, 0 ... 99, .idle)
    #expect(actions.count == 100)
    #expect(eventful(actions).isEmpty)
    #expect(!watchdog.isRaised)
}

@Test func silenceInUseRebuildsThenRaisesThenRebuildsEveryThirtySeconds() {
    var watchdog = TapWatchdog()
    let first = run(&watchdog, 0 ... 9, .silentInUse)
    #expect(first[5] == .rebuild)
    #expect(first[10] == nil)
    #expect(eventful(first) == [5])

    #expect(watchdog.tick(at: 10, heardSound: false, outputInUse: true) == .raise)
    #expect(watchdog.isRaised)

    let raised = run(&watchdog, 11 ... 75, .silentInUse)
    #expect(eventful(raised) == [40, 70])
    #expect(raised[40] == .rebuild)
    #expect(raised[70] == .rebuild)
    #expect(watchdog.isRaised)
}

@Test func soundResetsTheCount() {
    var watchdog = TapWatchdog()
    var actions = run(&watchdog, 0 ... 2, .silentInUse)
    actions.merge(run(&watchdog, 3 ... 3, .heard)) { $1 }
    actions.merge(run(&watchdog, 4 ... 9, .silentInUse)) { $1 }
    #expect(eventful(actions) == [9])
    #expect(actions[9] == .rebuild)
}

@Test func anIdleSecondResetsTheCount() {
    var watchdog = TapWatchdog()
    var actions = run(&watchdog, 0 ... 3, .silentInUse)
    actions.merge(run(&watchdog, 4 ... 4, .idle)) { $1 }
    actions.merge(run(&watchdog, 5 ... 10, .silentInUse)) { $1 }
    #expect(eventful(actions) == [10])
    #expect(actions[10] == .rebuild)
}

@Test func soundAfterTheFirstRebuildStartsOver() {
    var watchdog = TapWatchdog()
    var actions = run(&watchdog, 0 ... 5, .silentInUse)
    actions.merge(run(&watchdog, 6 ... 6, .heard)) { $1 }
    actions.merge(run(&watchdog, 7 ... 17, .silentInUse)) { $1 }
    #expect(eventful(actions) == [5, 12, 17])
    #expect(actions[5] == .rebuild)
    #expect(actions[12] == .rebuild)
    #expect(actions[17] == .raise)
}

@Test func theStageSurvivesAnIdleStretch() {
    var watchdog = TapWatchdog()
    var actions = run(&watchdog, 0 ... 5, .silentInUse)
    actions.merge(run(&watchdog, 6 ... 20, .idle)) { $1 }
    actions.merge(run(&watchdog, 21 ... 26, .silentInUse)) { $1 }
    #expect(eventful(actions) == [5, 26])
    #expect(actions[5] == .rebuild)
    #expect(actions[26] == .raise)
}

@Test func soundClearsTheConditionOnce() {
    var watchdog = TapWatchdog()
    run(&watchdog, 0 ... 10, .silentInUse)
    #expect(watchdog.isRaised)

    #expect(watchdog.tick(at: 11, heardSound: true, outputInUse: true) == .clear)
    #expect(!watchdog.isRaised)
    #expect(watchdog.tick(at: 12, heardSound: true, outputInUse: true) == .none)
    #expect(watchdog.tick(at: 13, heardSound: false, outputInUse: true) == .none)
}

@Test func theConditionSurvivesAnIdleStretchAndRebuildsAtOnceAfterIt() {
    var watchdog = TapWatchdog()
    run(&watchdog, 0 ... 10, .silentInUse)
    #expect(watchdog.isRaised)

    let idle = run(&watchdog, 11 ... 100, .idle)
    #expect(eventful(idle).isEmpty)
    #expect(watchdog.isRaised)
    #expect(watchdog.tick(at: 101, heardSound: false, outputInUse: true) == .rebuild)
}

@Test func aRestartedTapRestartsTheCount() {
    var watchdog = TapWatchdog()
    var actions = run(&watchdog, 0 ... 3, .silentInUse)
    watchdog.tapRestarted()
    actions.merge(run(&watchdog, 4 ... 9, .silentInUse)) { $1 }
    #expect(eventful(actions) == [9])
    #expect(actions[9] == .rebuild)
}

@Test func aRestartedTapKeepsTheCondition() {
    var watchdog = TapWatchdog()
    run(&watchdog, 0 ... 10, .silentInUse)
    #expect(watchdog.isRaised)
    watchdog.tapRestarted()
    #expect(watchdog.isRaised)
}

@Test func soundWhileIdleClearsTheConditionToo() {
    var watchdog = TapWatchdog()
    run(&watchdog, 0 ... 10, .silentInUse)
    #expect(watchdog.isRaised)
    #expect(watchdog.tick(at: 11, heardSound: true, outputInUse: false) == .clear)
    #expect(!watchdog.isRaised)
}

@Test func aTickAtNaNChangesNothing() {
    // As the first tick of a stretch of silence.
    var first = TapWatchdog()
    #expect(first.tick(at: .nan, heardSound: false, outputInUse: true) == .none)
    let afterFirst = run(&first, 0 ... 10, .silentInUse)
    #expect(eventful(afterFirst) == [5, 10])
    #expect(afterFirst[5] == .rebuild)
    #expect(afterFirst[10] == .raise)

    // In the middle of one.
    var middle = TapWatchdog()
    var actions = run(&middle, 0 ... 2, .silentInUse)
    #expect(middle.tick(at: .nan, heardSound: false, outputInUse: true) == .none)
    actions.merge(run(&middle, 3 ... 10, .silentInUse)) { $1 }
    #expect(eventful(actions) == [5, 10])

    // While raised.
    var raised = TapWatchdog()
    run(&raised, 0 ... 10, .silentInUse)
    #expect(raised.tick(at: .nan, heardSound: false, outputInUse: true) == .none)
    let afterRaised = run(&raised, 11 ... 40, .silentInUse)
    #expect(eventful(afterRaised) == [40])
    #expect(raised.isRaised)
}
