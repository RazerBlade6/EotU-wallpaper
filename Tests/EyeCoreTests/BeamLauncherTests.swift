import EyeCore
import Foundation
import Testing

private let frame: Float = 1.0 / 60

/// The default settings with no sustain, so that only the attacks launch.
private func attacksOnly(_ change: (inout BeamLaunchSettings) -> Void = { _ in }) -> BeamLaunchSettings {
    var settings = BeamLaunchSettings()
    settings.sustainRate = 0
    change(&settings)
    return settings
}

/// The default settings with attacks of no beams, so that only the sustain launches.
private func sustainOnly(_ change: (inout BeamLaunchSettings) -> Void = { _ in }) -> BeamLaunchSettings {
    var settings = BeamLaunchSettings()
    settings.attackLeast = 0
    settings.attackMost = 0
    change(&settings)
    return settings
}

/// What `launcher` launches in each of `voices`, a step of `step` each.
private func run(_ launcher: inout BeamLauncher, _ voices: [Float], step: Float = frame) -> [Int] {
    voices.map { launcher.update(voice: $0, by: step) }
}

/// `value` held for `seconds` of frames.
private func held(_ value: Float, for seconds: Float) -> [Float] {
    [Float](repeating: value, count: Int((seconds / frame).rounded()))
}

@Test func theDefaultLaunchSettingsAreTheTunings() {
    #expect(Tuning.defaults.beamLaunchSettings == BeamLaunchSettings())
    let settings = BeamLaunchSettings()
    #expect(settings.sustainRate == 1.5 && settings.sustainLeast == 1 && settings.sustainMost == 3)
    #expect(settings.attackThreshold == 0.2 && settings.attackFull == 0.6)
    #expect(settings.attackLeast == 4 && settings.attackMost == 14)
    #expect(settings.attackMemory == 0.5 && settings.attackRelease == 1 && settings.burstSpread == 0.2)

    var tuning = Tuning.defaults
    tuning.beamSustainRate = 3
    tuning.beamSustainLeast = 2
    tuning.beamSustainMost = 5
    tuning.beamAttackThreshold = 0.2
    tuning.beamAttackFull = 0.8
    tuning.beamAttackLeast = 6
    tuning.beamAttackMost = 20
    tuning.beamAttackMemory = 1
    tuning.beamAttackRelease = 2
    tuning.beamBurstSpread = 0.5
    #expect(tuning.beamLaunchSettings == BeamLaunchSettings(
        sustainRate: 3, sustainLeast: 2, sustainMost: 5, attackThreshold: 0.2, attackFull: 0.8,
        attackLeast: 6, attackMost: 20, attackMemory: 1, attackRelease: 2, burstSpread: 0.5
    ))
    // Out of range, the settings are the clamped values.
    tuning.beamAttackMost = 100
    tuning.beamBurstSpread = -1
    tuning.beamAttackRelease = 9
    #expect(tuning.beamLaunchSettings.attackMost == 32)
    #expect(tuning.beamLaunchSettings.attackRelease == 5)
    #expect(tuning.beamLaunchSettings.burstSpread == 0)
}

@Test func withNoVoiceThereAreNoLaunches() {
    var launcher = BeamLauncher(seed: 1)
    #expect(run(&launcher, held(0, for: 10)).allSatisfy { $0 == 0 })
    #expect(launcher.isArmed)
    #expect(!launcher.isAttacking)
    // A voice that is not a number counts as none.
    #expect(run(&launcher, [.nan, .nan, -.infinity]).allSatisfy { $0 == 0 })
}

@Test func aStepInTheVoiceStartsAnAttackWhenItReachesTheThreshold() {
    let settings = attacksOnly { $0.attackThreshold = 0.25; $0.burstSpread = 0; $0.attackMemory = 0.1 }
    // From nothing: a step of the threshold begins one, a step short of it does not.
    var launcher = BeamLauncher(seed: 1, settings: settings)
    #expect(launcher.update(voice: 0.25, by: frame) == 4)
    var short = BeamLauncher(seed: 1, settings: settings)
    #expect(short.update(voice: 0.2499, by: frame) == 0)
    #expect(!short.isAttacking && short.isArmed)

    // From a voice held below the threshold.
    for (rise, attacks) in [(Float(0.25), true), (0.24, false), (0.1, false)] {
        var launcher = BeamLauncher(seed: 1, settings: settings)
        #expect(run(&launcher, held(0.125, for: 2)).allSatisfy { $0 == 0 })
        #expect(launcher.isArmed)
        let launched = launcher.update(voice: 0.125 + rise, by: frame)
        #expect((launched > 0) == attacks, "\(rise)")
        #expect(launcher.isArmed == !attacks, "\(rise)")
    }
}

@Test func anAttacksSizeRunsFromTheLeastAtTheThresholdToTheMostAtTheFullJump() {
    let launcher = BeamLauncher(seed: 1, settings: BeamLaunchSettings(attackThreshold: 0.15))
    // 4 at the threshold of 0.15, 14 at the full jump of 0.6 and beyond, in proportion between.
    #expect(launcher.attackSize(forJump: 0.15) == 4)
    #expect(launcher.attackSize(forJump: 0.6) == 14)
    #expect(launcher.attackSize(forJump: 1) == 14)
    #expect(launcher.attackSize(forJump: 0.375) == 9)
    #expect(launcher.attackSize(forJump: 0.285) == 7)
    #expect(launcher.attackSize(forJump: 0.555) == 13)
    // With the full jump not above the threshold, the most.
    var flat = BeamLauncher(seed: 1, settings: attacksOnly { $0.attackThreshold = 0.15; $0.attackFull = 0.1 })
    #expect(flat.attackSize(forJump: 0.15) == 14)

    // What a step launches, all at once with no spread.
    for (voice, size) in [(Float(0.15), 4), (0.375, 9), (0.6, 14), (1, 14)] {
        var launcher = BeamLauncher(seed: 1, settings: attacksOnly { $0.attackThreshold = 0.15; $0.burstSpread = 0 })
        #expect(launcher.update(voice: voice, by: frame) == size, "\(voice)")
    }
    flat.settings.burstSpread = 0
    #expect(flat.update(voice: 0.2, by: frame) == 14)
}

@Test func aRiseStillGrowingInsideTheSpreadEarnsItsLargestJump() {
    // A long memory, so the trail barely moves, and a rise over four frames to beyond the full jump.
    let settings = attacksOnly { $0.attackThreshold = 0.15; $0.attackMemory = 3; $0.attackFull = 0.5 }
    var launcher = BeamLauncher(seed: 1, settings: settings)
    var total = 0
    for (index, voice) in ([Float(0.15), 0.3, 0.45, 0.6] + held(0.6, for: 2)).enumerated() {
        total += launcher.update(voice: voice, by: frame)
        // Never more than the size the largest jump so far earns.
        #expect(total <= launcher.attackSize(forJump: min(voice, 0.6)), "frame \(index)")
    }
    #expect(total == 14)

    // A jump that stops at the threshold earns the least.
    var small = BeamLauncher(seed: 1, settings: settings)
    #expect(run(&small, [0.15] + held(0.15, for: 2)).reduce(0, +) == 4)

    // A jump that keeps growing after the spread has closed earns no more.
    var late = BeamLauncher(
        seed: 1, settings: attacksOnly { $0.attackThreshold = 0.15; $0.attackMemory = 3; $0.burstSpread = 0.05 }
    )
    let rise: [Float] = (1 ... 30).map { 0.15 + Float($0) * 0.01 }
    let launched = run(&late, [0.15] + rise)
    // The spread closes after three or four frames, when the jump is not yet 0.19.
    #expect(launched.reduce(0, +) <= late.attackSize(forJump: 0.19))
    #expect(late.attackSize(forJump: 0.19) < late.attackSize(forJump: 0.45))
}

@Test func theBurstIsReleasedEvenlyOverTheSpread() {
    var launcher = BeamLauncher(seed: 1, settings: attacksOnly())
    let launched = run(&launcher, held(1, for: 1))
    #expect(launched.reduce(0, +) == 14)
    // Over the 0.2 s spread, 12 frames, and none after the attack has closed.
    let last = launched.lastIndex(where: { $0 > 0 })!
    #expect((11 ... 12).contains(last))
    #expect(launched.filter { $0 > 0 }.count >= 10)
    #expect(launched.allSatisfy { $0 <= 2 })
    #expect(!launcher.isAttacking)
    // Half way through the spread, about half have been released.
    #expect((6 ... 8).contains(launched.prefix(6).reduce(0, +)))

    // With a spread of 0, all in the step the attack begins.
    var atOnce = BeamLauncher(seed: 1, settings: attacksOnly { $0.burstSpread = 0 })
    let all = run(&atOnce, held(1, for: 1))
    #expect(all[0] == 14)
    #expect(all.dropFirst().allSatisfy { $0 == 0 })

    // A spread shorter than the step, likewise.
    var short = BeamLauncher(seed: 1, settings: attacksOnly { $0.burstSpread = 0.001 })
    #expect(short.update(voice: 1, by: frame) == 14)
    #expect(!short.isAttacking)

    // Over long steps, the same in all.
    var long = BeamLauncher(seed: 1, settings: attacksOnly())
    #expect(run(&long, held(1, for: 1), step: 0.15).reduce(0, +) == 14)
}

@Test func theLauncherReArmsOnlyOnceTheJumpHasFallenBelowHalfTheThreshold() {
    var launcher = BeamLauncher(seed: 1, settings: attacksOnly())
    let size = launcher.attackSize(forJump: 0.5)

    // A step held: one attack.
    #expect(run(&launcher, held(0.5, for: 3)).reduce(0, +) == size)
    #expect(launcher.isArmed)
    // A second step up: a second attack.
    #expect(run(&launcher, held(1, for: 1)).reduce(0, +) == launcher.attackSize(forJump: 0.5))

    // Before the jump has fallen below half the threshold, a further step begins none.
    var early = BeamLauncher(seed: 1, settings: attacksOnly())
    #expect(run(&early, held(0.5, for: 0.4)).reduce(0, +) == size)
    #expect(!early.isArmed)
    #expect(run(&early, held(0.8, for: 0.4)).reduce(0, +) == 0)

    // With no release, a voice that drops to nothing and comes back is a new attack, however short
    // the gap.
    var lines = BeamLauncher(seed: 1, settings: attacksOnly { $0.attackRelease = 0 })
    let launched = run(&lines, held(0.5, for: 1) + held(0, for: 0.5) + held(0.5, for: 1))
    #expect(launched.reduce(0, +) == 2 * size)
}

@Test func aSlowRiseGivesNoAttack() {
    // From nothing to full over ten seconds, far slower than the memory of half a second.
    var launcher = BeamLauncher(seed: 1, settings: attacksOnly())
    let ramp = (1 ... 600).map { Float($0) / 600 }
    #expect(run(&launcher, ramp).allSatisfy { $0 == 0 })
    #expect(!launcher.isAttacking)
    #expect(launcher.trail > 0.9)
}

@Test func theSustainLaunchesGroupsAtTheRateTimesTheVoice() {
    // Groups of exactly two, so that the groups can be counted: 1.5 a second at full voice. The
    // voices and the steps are powers of two, so that the carried fraction is summed exactly and the
    // count is the whole groups of the rate times the time, whatever the step.
    let settings = sustainOnly { $0.sustainLeast = 2; $0.sustainMost = 2 }
    let cases: [(voice: Float, groups: Int)] = [(1, 150), (0.5, 75), (0.25, 37)]
    for (voice, expected) in cases {
        for step: Float in [1.0 / 64, 1.0 / 8, 0.5] {
            var launcher = BeamLauncher(seed: 1, settings: settings)
            let count = Int((100 / step).rounded())
            let launched = run(&launcher, [Float](repeating: voice, count: count), step: step)
            #expect(launched.reduce(0, +) == 2 * expected, "voice \(voice), step \(step)")
            #expect(launched.allSatisfy { $0 % 2 == 0 })
        }
    }
}

@Test func eachSustainGroupIsFromTheLeastToTheMost() {
    for (least, most) in [(Float(1), Float(3)), (3, 1), (1.4, 2.6), (2, 5)] {
        // At 1/60 s steps, never more than one group in a step.
        var launcher = BeamLauncher(seed: 3, settings: sustainOnly { $0.sustainLeast = least; $0.sustainMost = most })
        let groups = run(&launcher, held(1, for: 200)).filter { $0 > 0 }
        let low = Int(min(least, most).rounded())
        let high = Int(max(least, most).rounded())
        #expect(groups.count >= 290)
        #expect(groups.allSatisfy { (low ... high).contains($0) }, "\(least) to \(most)")
        // Every size is drawn, about as often as each other.
        for size in low ... high {
            let share = Float(groups.filter { $0 == size }.count) / Float(groups.count)
            #expect(abs(share - 1 / Float(high - low + 1)) < 0.1, "\(least) to \(most): \(size)")
        }
    }
}

@Test func theSustainsFractionIsDroppedWhenTheVoiceReturnsToNothing() {
    var launcher = BeamLauncher(seed: 1, settings: sustainOnly { $0.sustainRate = 1 })
    #expect(launcher.update(voice: 1, by: 0.9) == 0)
    #expect(launcher.update(voice: 0, by: 0.01) == 0)
    // Without the drop the 0.9 would make a group here.
    #expect(launcher.update(voice: 1, by: 0.2) == 0)
    #expect(launcher.update(voice: 1, by: 0.85) > 0)
}

@Test func theSustainRunsAlongsideAnAttack() {
    // The attack draws nothing, so the two together launch what each launches alone.
    let voices = held(0.7, for: 1) + held(0.2, for: 0.5) + held(0.9, for: 2)
    var both = BeamLauncher(seed: 4)
    var attacks = BeamLauncher(seed: 4, settings: attacksOnly())
    var sustain = BeamLauncher(seed: 4, settings: sustainOnly())
    for voice in voices {
        let launched = both.update(voice: voice, by: frame)
        #expect(launched == attacks.update(voice: voice, by: frame) + sustain.update(voice: voice, by: frame))
    }
    // And during the first attack's spread, the sustain launches too.
    var fast = BeamLauncher(seed: 4, settings: BeamLaunchSettings(sustainRate: 6, burstSpread: 1))
    let launched = run(&fast, held(1, for: 1))
    #expect(launched.reduce(0, +) > 14)
}

@Test func theSameSeedGivesTheSameLaunches() {
    let voices = (0 ..< 1200).map { index -> Float in
        let t = Float(index) * frame
        return t.truncatingRemainder(dividingBy: 3) < 2 ? 0.3 + 0.3 * sin(t * 2) : 0
    }
    var first = BeamLauncher(seed: 9)
    var again = BeamLauncher(seed: 9)
    var other = BeamLauncher(seed: 10)
    let launched = run(&first, voices)
    #expect(launched == run(&again, voices))
    #expect(launched != run(&other, voices))
    #expect(launched.reduce(0, +) > 0)
    #expect(first == again)
}

@Test func resetDropsTheTrailTheAttackAndTheFraction() {
    var launcher = BeamLauncher(seed: 1)
    _ = run(&launcher, held(0.8, for: 0.05))
    #expect(launcher.isAttacking)
    #expect(!launcher.isArmed)
    #expect(launcher.trail > 0)
    launcher.reset()
    #expect(launcher.trail == 0)
    #expect(launcher.isArmed)
    #expect(!launcher.isAttacking)
    // What the attack still owed is dropped.
    #expect(run(&launcher, held(0, for: 1)).allSatisfy { $0 == 0 })
    // The voice coming back is a new attack.
    var fresh = BeamLauncher(seed: 1, settings: attacksOnly())
    launcher.settings = attacksOnly()
    #expect(run(&launcher, held(0.8, for: 1)) == run(&fresh, held(0.8, for: 1)))
}

@Test func aBadStepLaunchesNothingAndChangesNothing() {
    var launcher = BeamLauncher(seed: 1)
    _ = run(&launcher, held(0.5, for: 0.1))
    let before = launcher
    for step in [Float(0), -1, .nan, .infinity] {
        #expect(launcher.update(voice: 1, by: step) == 0)
        #expect(launcher == before, "\(step)")
    }
}

// MARK: - The release

@Test func theTrailFallsTowardsTheVoiceWithTheRelease() {
    // No memory, so the trail rises to the voice in one step, then falls with the release of 1 s.
    var launcher = BeamLauncher(seed: 1, settings: attacksOnly { $0.attackMemory = 0 })
    _ = launcher.update(voice: 1, by: frame)
    #expect(launcher.trail == 1)
    _ = launcher.update(voice: 0.2, by: 0.3)
    let expected: Float = 1 + (0.2 - 1) * (1 - exp(-0.3 / 1))
    #expect(abs(launcher.trail - expected) <= 1e-5)

    // The same over one step or over the same time in several.
    var once = BeamLauncher(seed: 1, settings: attacksOnly { $0.attackMemory = 0 })
    var often = once
    _ = once.update(voice: 1, by: frame)
    _ = often.update(voice: 1, by: frame)
    _ = once.update(voice: 0, by: 0.6)
    for _ in 0 ..< 6 {
        _ = often.update(voice: 0, by: 0.1)
    }
    #expect(abs(once.trail - Float(exp(-0.6))) <= 1e-5)
    #expect(abs(once.trail - often.trail) <= 1e-5)

    // With a release of 0, the trail drops to the voice at once.
    var instant = BeamLauncher(seed: 1, settings: attacksOnly { $0.attackMemory = 0; $0.attackRelease = 0 })
    _ = instant.update(voice: 1, by: frame)
    _ = instant.update(voice: 0.2, by: frame)
    #expect(instant.trail == 0.2)
}

@Test func aShortDipIsNoNewAttack() {
    // Held, a dip to nothing for a tenth of the release, and back: the trail has barely fallen.
    var launcher = BeamLauncher(seed: 1, settings: attacksOnly())
    let size = launcher.attackSize(forJump: 0.6)
    let launched = run(&launcher, held(0.6, for: 2) + held(0, for: 0.1) + held(0.6, for: 1))
    #expect(launched.reduce(0, +) == size)
    // The same with a release of 0 re-arms at the dip, and the return is an attack.
    var instant = BeamLauncher(seed: 1, settings: attacksOnly { $0.attackRelease = 0 })
    let again = run(&instant, held(0.6, for: 2) + held(0, for: 0.1) + held(0.6, for: 1))
    #expect(again.reduce(0, +) == 2 * size)
}

@Test func aReturnAfterAGapOfSeveralReleasesIsAnAttack() {
    // A gap of four releases: the trail has fallen to under a fiftieth of the voice.
    var launcher = BeamLauncher(seed: 1, settings: attacksOnly())
    let launched = run(&launcher, held(0.6, for: 2) + held(0, for: 4) + held(0.6, for: 1))
    #expect(launcher.attackSize(forJump: 0.6 * (1 - exp(-4))) == launcher.attackSize(forJump: 0.6))
    #expect(launched.reduce(0, +) == 2 * launcher.attackSize(forJump: 0.6))
    // The second attack begins at the return.
    let back = Int((6 / frame).rounded())
    #expect(launched[..<back].reduce(0, +) == launcher.attackSize(forJump: 0.6))
    #expect(launched[back] > 0)
}
