import EyeCore
import Testing

// The four combinations of the two power facts.
private let mains = PowerConditions(onBattery: false, lowPowerMode: false)
private let battery = PowerConditions(onBattery: true, lowPowerMode: false)
private let lowPower = PowerConditions(onBattery: false, lowPowerMode: true)
private let both = PowerConditions(onBattery: true, lowPowerMode: true)

private func name(_ power: PowerConditions) -> String {
    switch (power.onBattery, power.lowPowerMode) {
    case (false, false): "on mains"
    case (true, false): "on battery"
    case (false, true): "Low Power Mode on mains"
    case (true, true): "Low Power Mode on battery"
    }
}

private func name(_ event: PlaybackEvent) -> String {
    switch event {
    case let .powerChanged(power): "power reported \(name(power))"
    case .userPause: "Pause"
    case .userResume: "Resume"
    }
}

/// A machine in the given state with the given stored power, reached only through the public API.
private func machine(in state: PlaybackState, power: PowerConditions) -> PlaybackStateMachine {
    switch state {
    case .running:
        var machine = PlaybackStateMachine(power: power)
        if machine.state != .running {
            machine.handle(.userResume)
        }
        return machine
    case .pausedByUser:
        var machine = PlaybackStateMachine(power: mains)
        machine.handle(.userPause)
        machine.handle(.powerChanged(power))
        return machine
    case .pausedByPower:
        return PlaybackStateMachine(power: power)
    }
}

@Test func playbackStateIsPaused() {
    #expect(PlaybackState.allCases == [.running, .pausedByUser, .pausedByPower])
    #expect(!PlaybackState.running.isPaused)
    #expect(PlaybackState.pausedByUser.isPaused)
    #expect(PlaybackState.pausedByPower.isPaused)
}

@Test func powerConditionsStartUnrestricted() {
    let power = PowerConditions()
    #expect(!power.onBattery)
    #expect(!power.lowPowerMode)
    #expect(!power.isRestricted)
    #expect(!mains.isRestricted)
    #expect(battery.isRestricted)
    #expect(lowPower.isRestricted)
    #expect(both.isRestricted)
}

@Test func launchStateForEveryPowerCombination() {
    let expected: [(PowerConditions, PlaybackState)] = [
        (mains, .running),
        (battery, .pausedByPower),
        (lowPower, .pausedByPower),
        (both, .pausedByPower),
    ]
    for (power, state) in expected {
        let machine = PlaybackStateMachine(power: power)
        #expect(machine.state == state, "launch \(name(power))")
        #expect(machine.power == power, "launch \(name(power))")
    }
}

/// One row of the rule: the starting situation, the event, and the state and stored power expected after it.
private struct Transition: Sendable, CustomTestStringConvertible {
    let state: PlaybackState
    let power: PowerConditions
    let event: PlaybackEvent
    let expectedState: PlaybackState
    let expectedPower: PowerConditions

    var testDescription: String {
        "\(state) \(name(power)), \(name(event))"
    }
}

private func row(
    _ state: PlaybackState, _ power: PowerConditions, _ event: PlaybackEvent,
    _ expectedState: PlaybackState, _ expectedPower: PowerConditions
) -> Transition {
    Transition(state: state, power: power, event: event, expectedState: expectedState, expectedPower: expectedPower)
}

private let everyTransition: [Transition] = [
    // Running on mains.
    row(.running, mains, .powerChanged(mains), .running, mains),
    row(.running, mains, .powerChanged(battery), .pausedByPower, battery),
    row(.running, mains, .powerChanged(lowPower), .pausedByPower, lowPower),
    row(.running, mains, .powerChanged(both), .pausedByPower, both),
    row(.running, mains, .userPause, .pausedByUser, mains),
    row(.running, mains, .userResume, .running, mains),
    // Running on battery, after a manual resume.
    row(.running, battery, .powerChanged(mains), .running, mains),
    row(.running, battery, .powerChanged(battery), .running, battery),
    row(.running, battery, .powerChanged(lowPower), .pausedByPower, lowPower),
    row(.running, battery, .powerChanged(both), .pausedByPower, both),
    row(.running, battery, .userPause, .pausedByUser, battery),
    row(.running, battery, .userResume, .running, battery),
    // Running under Low Power Mode on mains, after a manual resume.
    row(.running, lowPower, .powerChanged(mains), .running, mains),
    row(.running, lowPower, .powerChanged(battery), .pausedByPower, battery),
    row(.running, lowPower, .powerChanged(lowPower), .running, lowPower),
    row(.running, lowPower, .powerChanged(both), .pausedByPower, both),
    row(.running, lowPower, .userPause, .pausedByUser, lowPower),
    row(.running, lowPower, .userResume, .running, lowPower),
    // Running under both restrictions, after a manual resume.
    row(.running, both, .powerChanged(mains), .running, mains),
    row(.running, both, .powerChanged(battery), .running, battery),
    row(.running, both, .powerChanged(lowPower), .running, lowPower),
    row(.running, both, .powerChanged(both), .running, both),
    row(.running, both, .userPause, .pausedByUser, both),
    row(.running, both, .userResume, .running, both),
    // Paused by the user on mains.
    row(.pausedByUser, mains, .powerChanged(mains), .pausedByUser, mains),
    row(.pausedByUser, mains, .powerChanged(battery), .pausedByUser, battery),
    row(.pausedByUser, mains, .powerChanged(lowPower), .pausedByUser, lowPower),
    row(.pausedByUser, mains, .powerChanged(both), .pausedByUser, both),
    row(.pausedByUser, mains, .userPause, .pausedByUser, mains),
    row(.pausedByUser, mains, .userResume, .running, mains),
    // Paused by the user on battery.
    row(.pausedByUser, battery, .powerChanged(mains), .pausedByUser, mains),
    row(.pausedByUser, battery, .powerChanged(battery), .pausedByUser, battery),
    row(.pausedByUser, battery, .powerChanged(lowPower), .pausedByUser, lowPower),
    row(.pausedByUser, battery, .powerChanged(both), .pausedByUser, both),
    row(.pausedByUser, battery, .userPause, .pausedByUser, battery),
    row(.pausedByUser, battery, .userResume, .running, battery),
    // Paused by the user under Low Power Mode on mains.
    row(.pausedByUser, lowPower, .powerChanged(mains), .pausedByUser, mains),
    row(.pausedByUser, lowPower, .powerChanged(battery), .pausedByUser, battery),
    row(.pausedByUser, lowPower, .powerChanged(lowPower), .pausedByUser, lowPower),
    row(.pausedByUser, lowPower, .powerChanged(both), .pausedByUser, both),
    row(.pausedByUser, lowPower, .userPause, .pausedByUser, lowPower),
    row(.pausedByUser, lowPower, .userResume, .running, lowPower),
    // Paused by the user under both restrictions.
    row(.pausedByUser, both, .powerChanged(mains), .pausedByUser, mains),
    row(.pausedByUser, both, .powerChanged(battery), .pausedByUser, battery),
    row(.pausedByUser, both, .powerChanged(lowPower), .pausedByUser, lowPower),
    row(.pausedByUser, both, .powerChanged(both), .pausedByUser, both),
    row(.pausedByUser, both, .userPause, .pausedByUser, both),
    row(.pausedByUser, both, .userResume, .running, both),
    // Paused by power on battery.
    row(.pausedByPower, battery, .powerChanged(mains), .running, mains),
    row(.pausedByPower, battery, .powerChanged(battery), .pausedByPower, battery),
    row(.pausedByPower, battery, .powerChanged(lowPower), .pausedByPower, lowPower),
    row(.pausedByPower, battery, .powerChanged(both), .pausedByPower, both),
    row(.pausedByPower, battery, .userPause, .pausedByPower, battery),
    row(.pausedByPower, battery, .userResume, .running, battery),
    // Paused by power under Low Power Mode on mains.
    row(.pausedByPower, lowPower, .powerChanged(mains), .running, mains),
    row(.pausedByPower, lowPower, .powerChanged(battery), .pausedByPower, battery),
    row(.pausedByPower, lowPower, .powerChanged(lowPower), .pausedByPower, lowPower),
    row(.pausedByPower, lowPower, .powerChanged(both), .pausedByPower, both),
    row(.pausedByPower, lowPower, .userPause, .pausedByPower, lowPower),
    row(.pausedByPower, lowPower, .userResume, .running, lowPower),
    // Paused by power under both restrictions.
    row(.pausedByPower, both, .powerChanged(mains), .running, mains),
    row(.pausedByPower, both, .powerChanged(battery), .pausedByPower, battery),
    row(.pausedByPower, both, .powerChanged(lowPower), .pausedByPower, lowPower),
    row(.pausedByPower, both, .powerChanged(both), .pausedByPower, both),
    row(.pausedByPower, both, .userPause, .pausedByPower, both),
    row(.pausedByPower, both, .userResume, .running, both),
]

@Test func theTransitionTableCoversEverySituationAndEvent() {
    #expect(everyTransition.count == 66)
    var distinct = 0
    for (index, candidate) in everyTransition.enumerated() {
        let seenBefore = everyTransition[..<index].contains {
            $0.state == candidate.state && $0.power == candidate.power && $0.event == candidate.event
        }
        if !seenBefore { distinct += 1 }
    }
    #expect(distinct == 66)
}

@Test(arguments: everyTransition)
private func transitionRule(_ row: Transition) throws {
    var subject = machine(in: row.state, power: row.power)
    try #require(subject.state == row.state)
    try #require(subject.power == row.power)
    let changed = subject.handle(row.event)
    #expect(subject.state == row.expectedState)
    #expect(subject.power == row.expectedPower)
    #expect(changed == (row.expectedState != row.state))
}

// `#expect` cannot hold a mutating call, so below `handle`'s result is taken into `changed` first.

@Test func aRepeatedReportWithTheSameFactsLeavesAManualResumeOnBatteryAlone() {
    var changed: Bool
    var subject = PlaybackStateMachine(power: battery)
    changed = subject.handle(.userResume)
    #expect(changed)
    changed = subject.handle(.powerChanged(battery))
    #expect(!changed)
    #expect(subject.state == .running)
}

@Test func lowPowerModeTurningOnWhileOnBatteryRepausesAManualResume() {
    var changed: Bool
    var subject = PlaybackStateMachine(power: battery)
    subject.handle(.userResume)
    changed = subject.handle(.powerChanged(both))
    #expect(changed)
    #expect(subject.state == .pausedByPower)
}

@Test func unpluggingRepausesAManualResumeMadeUnderLowPowerMode() {
    var changed: Bool
    var subject = PlaybackStateMachine(power: lowPower)
    subject.handle(.userResume)
    #expect(subject.state == .running)
    changed = subject.handle(.powerChanged(both))
    #expect(changed)
    #expect(subject.state == .pausedByPower)
}

@Test func aRestrictionGoingAwayKeepsAManualResumeRunning() {
    var changed: Bool
    var lowPowerOff = PlaybackStateMachine(power: both)
    lowPowerOff.handle(.userResume)
    changed = lowPowerOff.handle(.powerChanged(battery))
    #expect(!changed)
    #expect(lowPowerOff.state == .running)

    var pluggedIn = PlaybackStateMachine(power: both)
    pluggedIn.handle(.userResume)
    changed = pluggedIn.handle(.powerChanged(lowPower))
    #expect(!changed)
    #expect(pluggedIn.state == .running)

    // From battery only: plugging in keeps running, and unplugging again pauses.
    changed = lowPowerOff.handle(.powerChanged(mains))
    #expect(!changed)
    #expect(lowPowerOff.state == .running)
    changed = lowPowerOff.handle(.powerChanged(battery))
    #expect(changed)
    #expect(lowPowerOff.state == .pausedByPower)
}

@Test func aManualPauseSurvivesPowerBeingRestrictedAndReturning() {
    var changed: Bool
    var subject = PlaybackStateMachine(power: mains)
    changed = subject.handle(.userPause)
    #expect(changed)
    for power in [battery, both, lowPower, mains] {
        changed = subject.handle(.powerChanged(power))
        #expect(!changed)
        #expect(subject.state == .pausedByUser)
    }
}

@Test func aPowerPauseResumesByItselfOnlyWhenBothRestrictionsAreGone() {
    var changed: Bool
    var throughBattery = PlaybackStateMachine(power: both)
    changed = throughBattery.handle(.powerChanged(battery))
    #expect(!changed)
    #expect(throughBattery.state == .pausedByPower)
    changed = throughBattery.handle(.powerChanged(mains))
    #expect(changed)
    #expect(throughBattery.state == .running)

    var throughLowPower = PlaybackStateMachine(power: both)
    changed = throughLowPower.handle(.powerChanged(lowPower))
    #expect(!changed)
    #expect(throughLowPower.state == .pausedByPower)
    changed = throughLowPower.handle(.powerChanged(mains))
    #expect(changed)
    #expect(throughLowPower.state == .running)
}

@Test func pauseWhilePausedByPowerStaysAPowerPause() {
    var changed: Bool
    var subject = PlaybackStateMachine(power: battery)
    changed = subject.handle(.userPause)
    #expect(!changed)
    #expect(subject.state == .pausedByPower)
    changed = subject.handle(.powerChanged(mains))
    #expect(changed)
    #expect(subject.state == .running)
}

@Test func invariantsHoldOverARandomWalk() {
    let combinations = [mains, battery, lowPower, both]
    var random = SplitMix64(state: 0x504C_4159)
    var reported = combinations[Int(random.next() % 4)]
    var subject = PlaybackStateMachine(power: reported)
    var visited: [PlaybackState] = [subject.state]
    for _ in 0 ..< 5000 {
        let event: PlaybackEvent
        switch random.next() % 6 {
        case 0 ..< 4:
            reported = combinations[Int(random.next() % 4)]
            event = .powerChanged(reported)
        case 4: event = .userPause
        default: event = .userResume
        }
        let before = subject.state
        let changed = subject.handle(event)
        #expect(changed == (subject.state != before))
        #expect(subject.power == reported)
        #expect(!(subject.state == .pausedByPower && !subject.power.isRestricted))
        if !visited.contains(subject.state) { visited.append(subject.state) }
    }
    #expect(visited.count == PlaybackState.allCases.count)
}
