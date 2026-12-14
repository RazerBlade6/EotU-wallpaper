import EyeCore
import Foundation
import Testing

// MARK: - The generator and the spark's layout

@Test func seededGeneratorGivesThePublishedSplitMix64Values() {
    var generator = SeededGenerator(seed: 0)
    #expect(generator.next() == 0xE220_A839_7B1D_CDAF)
    #expect(generator.next() == 0x6E78_9E6A_A1B9_65F4)
    #expect(generator.next() == 0x06C4_5D18_8009_454F)
}

@Test func seededGeneratorsUnitValuesAreUniformInZeroToOne() {
    var generator = SeededGenerator(seed: 12345)
    var total = 0.0
    var outside = 0
    for _ in 0 ..< 10000 {
        let value = generator.nextUnit()
        if !(value >= 0 && value < 1) { outside += 1 }
        total += Double(value)
    }
    #expect(outside == 0)
    let mean = total / 10000
    #expect(abs(mean - 0.5) <= 0.02, "mean \(mean)")
}

@Test func sparkLayoutMatchesTheShader() {
    #expect(MemoryLayout<Spark>.size == 24)
    #expect(MemoryLayout<Spark>.stride == 24)
    #expect(MemoryLayout<Spark>.alignment == 8)
    #expect(MemoryLayout<Spark>.offset(of: \.head) == 0)
    #expect(MemoryLayout<Spark>.offset(of: \.tail) == 8)
    #expect(MemoryLayout<Spark>.offset(of: \.size) == 16)
    #expect(MemoryLayout<Spark>.offset(of: \.brightness) == 20)
}

// MARK: - Helpers

private let defaults = ParticleSettings()

private func length(_ v: SIMD2<Float>) -> Float {
    (v * v).sum().squareRoot()
}

// MARK: - Determinism and the cap

@Test func theSameSeedAndCallsGiveTheSameSparks() {
    var first = ParticleSystem(seed: 42)
    var second = ParticleSystem(seed: 42)
    var other = ParticleSystem(seed: 43)
    var unequal = 0
    for step in 0 ..< 600 {
        if step % 30 == 0 {
            first.burst(100)
            second.burst(100)
            other.burst(100)
        }
        first.advance(by: 1.0 / 60, flowSpeed: 0.5, emissionRate: 200)
        second.advance(by: 1.0 / 60, flowSpeed: 0.5, emissionRate: 200)
        other.advance(by: 1.0 / 60, flowSpeed: 0.5, emissionRate: 200)
        if first.sparks() != second.sparks() { unequal += 1 }
    }
    #expect(unequal == 0, "\(unequal) of 600 steps differ")
    #expect(first.count > 0)
    #expect(other.sparks() != first.sparks())
}

@Test func theCapIsNeverExceeded() {
    var system = ParticleSystem(seed: 1)
    var most = 0
    for _ in 0 ..< 120 {
        system.advance(by: 1.0 / 60, flowSpeed: 0.01, emissionRate: 100_000)
        most = max(most, system.count)
    }
    #expect(most <= 4096)
    #expect(system.count == 4096)
    #expect(ParticleSystem.hardCap == 4096)

    var burst = ParticleSystem(seed: 2)
    burst.burst(10000)
    #expect(burst.count == 4096)

    var small = ParticleSystem(seed: 3, capacity: 500)
    #expect(small.capacity == 500)
    var smallMost = 0
    for _ in 0 ..< 120 {
        small.advance(by: 1.0 / 60, flowSpeed: 0.01, emissionRate: 100_000)
        smallMost = max(smallMost, small.count)
    }
    #expect(smallMost <= 500)
    #expect(small.count == 500)

    #expect(ParticleSystem(seed: 4, capacity: 10000).capacity == 4096)
    var none = ParticleSystem(seed: 5, capacity: -5)
    #expect(none.capacity == 0)
    none.burst(100)
    for _ in 0 ..< 10 {
        none.advance(by: 1.0 / 60, flowSpeed: 0.5, emissionRate: 1000)
    }
    #expect(none.count == 0)
    #expect(none.sparks().isEmpty)
}

@Test func sparksAreEmittedAtTheRate() {
    var fast = ParticleSystem(seed: 6)
    for _ in 0 ..< 100 {
        fast.advance(by: 1.0 / 60, flowSpeed: 0.1, emissionRate: 600)
    }
    #expect(abs(fast.count - 1000) <= 1, "\(fast.count) sparks")

    var slow = ParticleSystem(seed: 7)
    for _ in 0 ..< 120 {
        slow.advance(by: 1.0 / 60, flowSpeed: 0.1, emissionRate: 90)
    }
    #expect(abs(slow.count - 180) <= 1, "\(slow.count) sparks")
}

// MARK: - Birth, motion and death

@Test func sparksAreBornOnTheBirthRing() {
    var system = ParticleSystem(seed: 8)
    system.burst(1000)
    let sparks = system.sparks()
    #expect(sparks.count == 1000)
    var quadrants = [0, 0, 0, 0]
    for spark in sparks {
        #expect(abs(length(spark.head) - defaults.birthRadius) <= 1e-5, "\(spark.head)")
        #expect(spark.tail == spark.head)
        #expect(spark.brightness == 0)
        #expect(defaults.sizeRange.contains(spark.size), "\(spark.size)")
        let quadrant = (spark.head.x >= 0 ? 0 : 1) + (spark.head.y >= 0 ? 0 : 2)
        quadrants[quadrant] += 1
    }
    for count in quadrants {
        #expect(count >= 180 && count <= 320, "quadrants \(quadrants)")
    }
}

@Test func sparksMoveOutwardAtTheirShareOfTheFlow() {
    var system = ParticleSystem(seed: 9)
    system.burst(1000)
    system.advance(by: 0.5, flowSpeed: 1, emissionRate: 0)
    let b = defaults.birthRadius
    let farthest = b + 0.7 + 1e-4
    let nearest = (b * b + 0.09 + 0.6 * b * cos(Float(0.2))).squareRoot() - 1e-4
    let sparks = system.sparks()
    #expect(sparks.count == 1000)
    var worstDot: Float = 1
    var shortest: Float = .infinity
    var longest: Float = 0
    var outOfRange = 0
    for spark in sparks {
        let distance = length(spark.head)
        if distance > farthest || distance < nearest { outOfRange += 1 }
        let streak = spark.head - spark.tail
        let streakLength = length(streak)
        shortest = min(shortest, streakLength)
        longest = max(longest, streakLength)
        worstDot = min(worstDot, ((streak / streakLength) * (spark.head / distance)).sum())
    }
    #expect(outOfRange == 0, "\(outOfRange) heads outside \(nearest) ... \(farthest)")
    #expect(shortest >= 0.018 - 1e-5 && longest <= 0.042 + 1e-5, "streaks from \(shortest) to \(longest)")
    #expect(worstDot >= cos(Float(0.2)) - 1e-4, "worst dot \(worstDot)")
}

@Test func speedFollowsTheFlowSpeed() {
    var half = ParticleSystem(seed: 10)
    var full = ParticleSystem(seed: 10)
    half.burst(100)
    full.burst(100)
    for _ in 0 ..< 60 {
        half.advance(by: 1.0 / 60, flowSpeed: 0.5, emissionRate: 0)
    }
    for _ in 0 ..< 30 {
        full.advance(by: 1.0 / 60, flowSpeed: 1, emissionRate: 0)
    }
    let halfSparks = half.sparks()
    let fullSparks = full.sparks()
    #expect(halfSparks.count == 100 && fullSparks.count == 100)
    var worst: Float = 0
    for (a, b) in zip(halfSparks, fullSparks) {
        worst = max(worst, length(a.head - b.head))
    }
    #expect(worst <= 1e-4, "heads apart by up to \(worst)")

    let before = half.sparks().map(\.head)
    half.advance(by: 1.0 / 60, flowSpeed: 0, emissionRate: 0)
    #expect(half.sparks().map(\.head) == before)
}

@Test func sparksFadeOutAndDieAtTheReach() {
    var system = ParticleSystem(seed: 11)
    system.burst(500)
    let reach = defaults.reach
    var beyondReach = 0
    var brightNearReach = 0
    var brightest: Float = 0
    for _ in 0 ..< 240 {
        system.advance(by: 1.0 / 60, flowSpeed: 1, emissionRate: 0)
        for spark in system.sparks() {
            let distance = length(spark.head)
            if distance >= reach { beyondReach += 1 }
            if distance > 0.95 * reach {
                brightest = max(brightest, spark.brightness)
                if spark.brightness > 0.11 { brightNearReach += 1 }
            }
        }
    }
    #expect(beyondReach == 0)
    #expect(brightNearReach == 0, "brightest beyond 0.95 of the reach: \(brightest)")
    #expect(system.count == 0)
}

@Test func sparksFadeIn() {
    var system = ParticleSystem(seed: 12)
    system.burst(200)
    system.advance(by: 0.01, flowSpeed: 1, emissionRate: 0)
    let early = system.sparks().map(\.brightness)
    #expect(early.allSatisfy { $0 > 0 && $0 <= 0.2 }, "from \(early.min() ?? 0) to \(early.max() ?? 0)")
    system.advance(by: 0.1, flowSpeed: 1, emissionRate: 0)
    let later = system.sparks().map(\.brightness)
    #expect(later.allSatisfy { $0 >= 0.35 - 1e-5 && $0 <= 1 + 1e-5 }, "from \(later.min() ?? 0) to \(later.max() ?? 0)")
}

@Test func sparksAreBornAllThroughTheStep() {
    var system = ParticleSystem(seed: 13)
    system.advance(by: 0.1, flowSpeed: 1, emissionRate: 6000)
    #expect(abs(system.count - 600) <= 1, "\(system.count) sparks")
    let distances = system.sparks().map { length($0.head) }
    let b = defaults.birthRadius
    let nearest = distances.min() ?? 0
    let farthest = distances.max() ?? 0
    #expect(nearest < b + 0.02, "nearest \(nearest)")
    #expect(farthest > b + 0.1, "farthest \(farthest)")
}

@Test func badStepsRatesAndBurstsChangeNothing() {
    var system = ParticleSystem(seed: 14)
    system.burst(50)
    system.advance(by: 1.0 / 60, flowSpeed: 0.5, emissionRate: 100)
    let count = system.count
    let sparks = system.sparks()
    for dt: Float in [0, -1, .nan, .infinity] {
        system.advance(by: dt, flowSpeed: 0.5, emissionRate: 100)
        #expect(system.count == count, "dt \(dt)")
        #expect(system.sparks() == sparks, "dt \(dt)")
    }

    // A negative flow speed moves nothing; with no emission, nothing else changes either but the
    // streaks, which shrink to nothing at a flow speed of 0.
    system.advance(by: 1.0 / 60, flowSpeed: -1, emissionRate: 0)
    #expect(system.count == count)
    #expect(system.sparks().map(\.head) == sparks.map(\.head))

    // A negative emission rate emits nothing.
    system.advance(by: 1.0 / 60, flowSpeed: 0.5, emissionRate: -100)
    #expect(system.count == count)

    system.burst(0)
    system.burst(-3)
    #expect(system.count == count)
}

@Test func removeAllLeavesNoSparks() {
    var system = ParticleSystem(seed: 15)
    system.burst(50)
    for _ in 0 ..< 30 {
        system.advance(by: 1.0 / 60, flowSpeed: 0.5, emissionRate: 100)
    }
    #expect(system.count > 50)
    system.removeAll()
    #expect(system.count == 0)
    #expect(system.sparks().isEmpty)

    system.burst(10)
    #expect(system.count == 10)
    #expect(system.sparks().count == 10)
}

// MARK: - The reach from the displays

/// The reach that covers one display whose longer side is `aspect` times its shorter.
private func expectedReach(aspect: Double) -> Float {
    Float((1 + aspect * aspect).squareRoot() * 1.03)
}

@Test func theReachCoversTheFurthestCornerOfADisplay() {
    #expect(ParticleSettings.reachMargin == 1.03)
    let cases: [(SIMD2<Double>, Double)] = [
        (SIMD2(1728, 1117), 1728.0 / 1117),
        (SIMD2(1920, 1080), 1920.0 / 1080),
        (SIMD2(3440, 1440), 3440.0 / 1440),
        (SIMD2(1080, 1920), 1920.0 / 1080),
    ]
    for (size, aspect) in cases {
        let reach = ParticleSettings.reach(coveringDisplaySizes: [size])
        #expect(abs(reach - expectedReach(aspect: aspect)) <= 1e-6, "\(size): \(reach)")
    }
}

@Test func theReachOfSeveralDisplaysIsTheLargest() {
    let sizes: [SIMD2<Double>] = [SIMD2(1920, 1080), SIMD2(3440, 1440), SIMD2(1728, 1117)]
    let reach = ParticleSettings.reach(coveringDisplaySizes: sizes)
    #expect(abs(reach - expectedReach(aspect: 3440.0 / 1440)) <= 1e-6)
}

@Test func withNoValidDisplayTheReachIsTheDefault() {
    #expect(ParticleSettings.reach(coveringDisplaySizes: []) == ParticleSettings().reach)
    let invalid: [SIMD2<Double>] = [
        SIMD2(0, 1080), SIMD2(1920, 0), SIMD2(-1920, 1080), SIMD2(1920, -1080),
        SIMD2(.nan, 1080), SIMD2(1920, .nan), SIMD2(.infinity, 1080), SIMD2(1920, .infinity),
    ]
    #expect(ParticleSettings.reach(coveringDisplaySizes: invalid) == ParticleSettings().reach)
}

@Test func theReachOfASixteenByNineDisplayIsAboutTheDefault() {
    let reach = ParticleSettings.reach(coveringDisplaySizes: [SIMD2(1920, 1080)])
    #expect(abs(reach - ParticleSettings().reach) <= 0.01)
}
