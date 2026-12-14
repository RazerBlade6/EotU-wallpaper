import EyeCore
import Testing

private let turn = 2 * Double.pi

/// The distance between two angles on the circle, in radians: 0 ... pi.
private func distanceOnCircle(_ a: Double, _ b: Double) -> Double {
    let d = abs(a - b).truncatingRemainder(dividingBy: turn)
    return min(d, turn - d)
}

/// A value uniform in [0, 1).
private func unit(_ generator: inout SplitMix64) -> Double {
    Double(generator.next() >> 11) * 0x1p-53
}

/// Checks that `phase.radians` is at least 0 and, widened, less than 2 pi, and that it is the angle
/// narrowed whenever that narrowing stays below 2 pi.
private func expectRadiansInRange(_ phase: Phase) {
    let radians = phase.radians
    #expect(radians >= 0)
    #expect(Double(radians) < turn)
    let narrowed = Float(phase.angle)
    if Double(narrowed) < turn {
        #expect(radians == narrowed)
    } else {
        #expect(radians == 0)
    }
}

@Test func aStepAddsTheRateTimesTheStep() {
    var phase = Phase()
    phase.advance(rate: 2, by: 0.25)
    #expect(phase.angle == 0.5)
}

@Test func theAngleStaysWrappedAndMatchesTheSumOfItsSteps() {
    for rate in [3.1, -2.7] {
        var generator = SplitMix64(state: 7)
        var phase = Phase()
        var sum = 0.0
        for _ in 0 ..< 4000 {
            // Steps from 0 to half a second, so some move the phase on by more than a turn.
            let dt = unit(&generator) * 0.5
            phase.advance(rate: rate, by: dt)
            sum += rate * dt
            #expect(phase.angle >= 0)
            #expect(phase.angle < turn)
        }
        let expected = sum.truncatingRemainder(dividingBy: turn)
        #expect(distanceOnCircle(phase.angle, expected) <= 1e-9)
    }
}

@Test func eightHoursOfFramesKeepThePhasePrecise() {
    for rate in [1.7, -1.3] {
        var phase = Phase()
        for _ in 0 ..< 1_728_000 {
            phase.advance(rate: rate, by: 1.0 / 60)
        }
        let expected = (rate * 28800).truncatingRemainder(dividingBy: turn)
        #expect(distanceOnCircle(phase.angle, expected) <= 1e-6)
    }
}

@Test func radiansStayBelowTwoPiInFloat() {
    expectRadiansInRange(Phase())
    expectRadiansInRange(Phase(angle: turn.nextDown))

    var generator = SplitMix64(state: 11)
    var phase = Phase()
    for _ in 0 ..< 4000 {
        let rate = unit(&generator) * 20 - 10
        let dt = unit(&generator) * 0.1
        phase.advance(rate: rate, by: dt)
        expectRadiansInRange(phase)
    }
}

@Test func initWrapsTheAngle() {
    #expect(Phase(angle: turn).angle == 0)
    #expect(abs(Phase(angle: -1).angle - (turn - 1)) <= 1e-12)
    #expect(abs(Phase(angle: 1 + 6 * turn).angle - 1) <= 1e-12)
    #expect(abs(Phase(angle: -1 - 3 * turn).angle - (turn - 1)) <= 1e-12)
    #expect(Phase(angle: .nan).angle == 0)
    #expect(Phase(angle: .infinity).angle == 0)
    #expect(Phase(angle: -.infinity).angle == 0)
}

@Test func aTinyNegativeSumWrapsToZeroRatherThanTwoPi() {
    var phase = Phase()
    phase.advance(rate: -1, by: 1e-300)
    #expect(phase.angle == 0)
    #expect(Phase(angle: -1e-300).angle == 0)
}

@Test func aChangeOfRateDoesNotJump() {
    var generator = SplitMix64(state: 23)
    var phase = Phase()
    let dt = 1.0 / 60
    for _ in 0 ..< 4000 {
        let rate = unit(&generator) * 10 - 5
        let before = phase.angle
        phase.advance(rate: rate, by: dt)
        #expect(distanceOnCircle(phase.angle, before) <= abs(rate) * dt + 1e-12)
    }
}

@Test func aRateOrAStepThatIsNotFiniteChangesNothing() {
    var phase = Phase(angle: 1.25)
    let before = phase
    let notFinite = [Double.nan, .infinity, -.infinity]
    for value in notFinite {
        phase.advance(rate: value, by: 1.0 / 60)
        #expect(phase == before)
        phase.advance(rate: 2, by: value)
        #expect(phase == before)
    }
    // Finite, but their product is not.
    phase.advance(rate: 1e200, by: 1e200)
    #expect(phase == before)
    phase.advance(rate: 0, by: .infinity)
    #expect(phase == before)
}
