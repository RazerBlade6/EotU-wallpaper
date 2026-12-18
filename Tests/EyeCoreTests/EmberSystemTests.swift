import EyeCore
import Foundation
import Testing

private let frame: Float = 1.0 / 60

/// Eight points on a ring of radius 0.5 eye units, every 45 degrees from straight right.
private let ring: [SIMD2<Float>] = (0 ..< 8).map { index in
    let angle = Float(index) * Float.pi / 4
    return SIMD2(0.5 * cos(angle), 0.5 * sin(angle))
}

private func length(_ v: SIMD2<Float>) -> Float {
    (v * v).sum().squareRoot()
}

/// The angle from straight `outward` to `v`, in radians: 0 ... pi.
private func angle(from outward: SIMD2<Float>, to v: SIMD2<Float>) -> Float {
    let cosine = (outward * v).sum() / (length(outward) * length(v))
    return acos(min(max(cosine, -1), 1))
}

// MARK: - Determinism, the cap and the sources

@Test func theSameSeedAndCallsGiveTheSameEmbers() {
    var first = EmberSystem(seed: 42)
    var second = EmberSystem(seed: 42)
    var other = EmberSystem(seed: 43)
    var unequal = 0
    for _ in 0 ..< 900 {
        first.advance(by: frame, eyeScale: 0.9, emissionRate: 30, sources: ring)
        second.advance(by: frame, eyeScale: 0.9, emissionRate: 30, sources: ring)
        other.advance(by: frame, eyeScale: 0.9, emissionRate: 30, sources: ring)
        if first.sparks() != second.sparks() { unequal += 1 }
    }
    #expect(unequal == 0, "\(unequal) of 900 steps differ")
    #expect(first.count > 0)
    #expect(first == second)
    #expect(other.sparks() != first.sparks())
}

@Test func theEmbersCapIsNeverExceeded() {
    #expect(EmberSystem.hardCap == 1024)
    var system = EmberSystem(seed: 1)
    var most = 0
    for _ in 0 ..< 120 {
        system.advance(by: frame, eyeScale: 0.9, emissionRate: 100_000, sources: ring)
        most = max(most, system.count)
    }
    #expect(most <= EmberSystem.hardCap)
    #expect(system.count == EmberSystem.hardCap)

    let small = EmberSystem(seed: 1, capacity: 5000)
    #expect(small.capacity == EmberSystem.hardCap)
    var none = EmberSystem(seed: 1, capacity: -3)
    none.advance(by: frame, eyeScale: 0.9, emissionRate: 1000, sources: ring)
    #expect(none.count == 0)
}

@Test func withoutSourcesNoEmberIsBorn() {
    var system = EmberSystem(seed: 3)
    for _ in 0 ..< 600 {
        system.advance(by: frame, eyeScale: 0.9, emissionRate: 50, sources: [])
    }
    #expect(system.count == 0)
    // The share not yet emitted was dropped: the first step with sources emits at the rate alone.
    system.advance(by: 0.1, eyeScale: 0.9, emissionRate: 50, sources: ring)
    #expect(system.count == 5)
}

@Test func emissionKeepsItsRateOverShortSteps() {
    var system = EmberSystem(seed: 4, settings: EmberSettings(lifetime: 15))
    for _ in 0 ..< 600 {
        system.advance(by: frame, eyeScale: 0.9, emissionRate: 6, sources: ring)
    }
    // Ten seconds at 6 a second, and none has died: the shortest life is 0.6 of 15 seconds.
    #expect(system.count == 60 || system.count == 59, "\(system.count)")

    var unmoved = system
    unmoved.advance(by: 0, eyeScale: 0.9, emissionRate: 6, sources: ring)
    unmoved.advance(by: -1, eyeScale: 0.9, emissionRate: 6, sources: ring)
    unmoved.advance(by: .nan, eyeScale: 0.9, emissionRate: 6, sources: ring)
    #expect(unmoved == system)
}

@Test func anEmberIsBornAtItsSourceTimesTheEyeScale() {
    let source = SIMD2<Float>(0.3, -0.4)
    var system = EmberSystem(seed: 5)
    // One step with one ember born, and so not yet moved.
    system.advance(by: 0.5, eyeScale: 0.8, emissionRate: 2, sources: [source])
    let embers = system.sparks()
    #expect(embers.count == 1)
    #expect(embers[0].head == source * 0.8)
    #expect(embers[0].tail == embers[0].head)
    // At its birth it is dark: it has not yet faded in.
    #expect(embers[0].brightness == 0)
}

// MARK: - Motion

@Test func withoutRiseTheHeadingStaysWithinTheWanderOfOutward() {
    let wander: Float = 0.5
    let settings = EmberSettings(speed: 0.05, rise: 0, wander: wander, wanderRate: 2.5)
    // One source at a time, so that each ember's birth point is known.
    for (index, source) in ring.enumerated() {
        var one = EmberSystem(seed: UInt64(10 + index), settings: settings)
        one.advance(by: 0.5, eyeScale: 1, emissionRate: 2, sources: [source])
        var previous = one.sparks()[0].head
        var largest: Float = 0
        for _ in 0 ..< 300 {
            one.advance(by: frame, eyeScale: 1, emissionRate: 0, sources: [source])
            guard let ember = one.sparks().first else { break }
            let step = ember.head - previous
            largest = max(largest, angle(from: source, to: step))
            previous = ember.head
        }
        #expect(largest <= wander + 1e-3, "source \(index): turned by \(largest)")
        #expect(largest > 0.05, "source \(index): did not wander")
        // It has drifted outward.
        #expect(length(previous) > length(source))
    }
}

@Test func theRiseMovesEmbersUp() {
    // Straight up from a point to the right, with no drift: only the rise moves it.
    let source = SIMD2<Float>(0.5, 0)
    var system = EmberSystem(seed: 7, settings: EmberSettings(speed: 0.005, rise: 0.1, wander: 0))
    system.advance(by: 0.5, eyeScale: 1, emissionRate: 2, sources: [source])
    for _ in 0 ..< 60 {
        system.advance(by: frame, eyeScale: 1, emissionRate: 0, sources: [source])
    }
    let ember = system.sparks()[0]
    #expect(abs(ember.head.y - 0.1) <= 1e-4, "\(ember.head)")
    #expect(ember.head.x > 0.5 && ember.head.x <= 0.5 + 0.005 * 1.4 + 1e-5, "\(ember.head)")

    // On the left the same rise moves it up as well, while it drifts left.
    var left = EmberSystem(seed: 7, settings: EmberSettings(speed: 0.005, rise: 0.1, wander: 0))
    left.advance(by: 0.5, eyeScale: 1, emissionRate: 2, sources: [SIMD2(-0.5, 0)])
    for _ in 0 ..< 60 {
        left.advance(by: frame, eyeScale: 1, emissionRate: 0, sources: [source])
    }
    #expect(abs(left.sparks()[0].head.y - 0.1) <= 1e-4)
    #expect(left.sparks()[0].head.x < -0.5)
}

// MARK: - Brightness, flicker and death

/// One ember born at (0.5, 0) under `settings` and stepped through its whole life, with its age, its
/// brightness and its size at each step.
private func life(settings: EmberSettings, seed: UInt64 = 8) -> [(age: Float, brightness: Float, size: Float)] {
    var system = EmberSystem(seed: seed, settings: settings)
    system.advance(by: 0.5, eyeScale: 1, emissionRate: 2, sources: [SIMD2(0.5, 0)])
    let born = system.sparks()[0]
    var steps: [(age: Float, brightness: Float, size: Float)] = [(0, born.brightness, born.size)]
    var age: Float = 0
    while let ember = system.sparks().first {
        steps.append((age, ember.brightness, ember.size))
        system.advance(by: frame, eyeScale: 1, emissionRate: 0, sources: [])
        age += frame
    }
    return steps
}

@Test func anEmberFadesInAndOutAndDiesAtItsLifetime() {
    let settings = EmberSettings(flickerDepth: 0, lifetime: 4)
    let steps = life(settings: settings)
    #expect(steps[0].brightness == 0)
    let lived = steps[steps.count - 1].age
    // Its lifetime share is between 0.6 and 1.4 of 4 seconds.
    #expect(lived >= 0.6 * 4 - frame && lived <= 1.4 * 4, "lived \(lived) s")
    // Dark at the end too: its last frame is within a step of its death.
    #expect(steps[steps.count - 1].brightness <= 0.01, "\(steps[steps.count - 1].brightness)")
    // Without flicker, it rises to its base brightness, from 0.5 to 1, and holds it in mid-life.
    let middle = steps[steps.count / 2].brightness
    #expect(middle >= 0.5 && middle <= 1, "\(middle)")
    #expect(steps.allSatisfy { $0.brightness >= 0 && $0.brightness <= 1 })
    // Its size is the size times a share from 0.6 to 1.4, and does not change.
    #expect(steps.allSatisfy { $0.size == steps[0].size })
    #expect(steps[0].size >= 0.6 * settings.size && steps[0].size <= 1.4 * settings.size)
}

@Test func flickerDepthZeroIsNoFlickerAndTheFlickerIsNeverNegative() {
    // Without flicker the brightness rises, holds and falls: it never dips and rises again.
    let steady = life(settings: EmberSettings(flickerDepth: 0, flickerRate: 3, lifetime: 5))
    let peak = steady.indices.max { steady[$0].brightness < steady[$1].brightness }!
    #expect(zip(steady[..<peak], steady[1 ... peak]).allSatisfy { $0.brightness <= $1.brightness })
    #expect(zip(steady[peak...], steady[(peak + 1)...]).allSatisfy { $0.brightness >= $1.brightness })

    // With full flicker it blinks down to nothing and back, and never below 0, even with a depth
    // beyond 1.
    let blinking = life(settings: EmberSettings(flickerDepth: 1, flickerRate: 3, lifetime: 5))
    let middle = blinking[blinking.count / 4 ... 3 * blinking.count / 5].map(\.brightness)
    #expect(middle.min()! <= 0.02, "\(middle.min()!)")
    #expect(middle.max()! >= 0.4, "\(middle.max()!)")
    #expect(blinking.allSatisfy { $0.brightness >= 0 })
    let beyond = life(settings: EmberSettings(flickerDepth: 3, flickerRate: 3, lifetime: 5))
    #expect(beyond.allSatisfy { $0.brightness >= 0 })
}

// MARK: - Live settings

@Test func settingsChangeTheEmbersAlreadyAlive() {
    var system = EmberSystem(seed: 9, settings: EmberSettings(lifetime: 10, size: 0.002))
    for _ in 0 ..< 120 {
        system.advance(by: frame, eyeScale: 0.9, emissionRate: 20, sources: ring)
    }
    let count = system.count
    #expect(count > 20)
    let before = system.sparks()

    // A larger size draws the same embers larger at once, each by the same factor.
    system.settings.size = 0.004
    let after = system.sparks()
    #expect(after.count == before.count)
    #expect(zip(before, after).allSatisfy { abs($1.size - 2 * $0.size) <= 1e-7 && $0.head == $1.head })

    // A faster rise moves them up faster from the next step.
    var slow = system
    var fast = system
    fast.settings.rise = 0.2
    slow.advance(by: frame, eyeScale: 0.9, emissionRate: 0, sources: ring)
    fast.advance(by: frame, eyeScale: 0.9, emissionRate: 0, sources: ring)
    #expect(zip(slow.sparks(), fast.sparks()).allSatisfy { $1.head.y > $0.head.y })

    // A shorter lifetime ends the embers already alive: after another 1.5 seconds none is left,
    // where with the lifetime as it was every one would be.
    var unchanged = system
    system.settings.lifetime = 1
    system.advance(by: 1.5, eyeScale: 0.9, emissionRate: 0, sources: ring)
    unchanged.advance(by: 1.5, eyeScale: 0.9, emissionRate: 0, sources: ring)
    #expect(system.count == 0)
    #expect(unchanged.count == count)
}

@Test func removeAllKeepsTheGeneratorAndDropsWhatIsPending() {
    var system = EmberSystem(seed: 11)
    for _ in 0 ..< 60 {
        system.advance(by: frame, eyeScale: 0.9, emissionRate: 13, sources: ring)
    }
    #expect(system.count > 0)
    system.removeAll()
    #expect(system.count == 0)
    #expect(system.sparks().isEmpty)
    system.advance(by: 0.1, eyeScale: 0.9, emissionRate: 10, sources: ring)
    #expect(system.count == 1)
}

@Test func tuningGivesTheEmbersSettings() {
    #expect(Tuning.defaults.emberSettings == EmberSettings())
    var tuning = Tuning.defaults
    tuning.emberSpeed = 0.1
    tuning.emberRise = 0.05
    tuning.emberWander = 1
    tuning.emberWanderRate = 2
    tuning.emberFlickerDepth = 0.3
    tuning.emberFlickerRate = 1.5
    tuning.emberLifetime = 9
    tuning.emberSize = 0.004
    #expect(tuning.emberSettings == EmberSettings(
        speed: 0.1, rise: 0.05, wander: 1, wanderRate: 2, flickerDepth: 0.3, flickerRate: 1.5, lifetime: 9, size: 0.004
    ))
    // Out of range, held to it.
    tuning.emberLifetime = 100
    tuning.emberSize = .nan
    #expect(tuning.emberSettings.lifetime == 15)
    #expect(tuning.emberSettings.size == 0.002)
}
