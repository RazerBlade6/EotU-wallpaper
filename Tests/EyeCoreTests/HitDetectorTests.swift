import EyeCore
import Foundation
import Testing

/// A hop of 10 ms, with windows that span 4 hops.
private let hop = 0.01

private func power(_ dB: Double) -> Float { Float(pow(10, dB / 10)) }

private func detector(_ configuration: HitDetector.Configuration = .init()) -> HitDetector {
    HitDetector(hopDuration: hop, overlapHops: 4, configuration: configuration)
}

/// The hits of a run of hops with the low band at `levels`, in dB: each hop that gave one, with its
/// strength.
private func hits(
    _ levels: [Double], weight: Float = 1, with detector: inout HitDetector
) -> [(hop: Int, strength: Float)] {
    levels.enumerated().compactMap { index, level in
        let strength = detector.process(power: power(level), weight: weight, isSilent: false)
        return strength > 0 ? (index, strength) : nil
    }
}

private func held(_ level: Double, _ hops: Int) -> [Double] { [Double](repeating: level, count: hops) }

@Test func aHeldNoteIsNeverAHitHoweverLoud() {
    for level in [-60.0, -10, 0] {
        var hitDetector = detector()
        #expect(hits(held(level, 500), with: &hitDetector).isEmpty)
    }
}

@Test func theDipsWithinAHeldNoteAreNotHits() {
    // A dip of 10 dB for 50 ms every half second, coming back to where it was: a legato bass line.
    var hitDetector = detector()
    let line = (0 ..< 10).flatMap { _ in held(-10, 45) + held(-20, 5) }
    let found = hits(held(-10, 50) + line, with: &hitDetector)
    #expect(found.isEmpty, "\(found)")
}

@Test func aJumpIsAHitAsStrongAsItIsHigh() {
    // 3.5 dB is half way from 1 to 6. A full hit is given at once, and another when its rise slows.
    for (jump, strength, at) in [(3.5, Float(0.5), 61), (6, 1, 60), (20, 1, 60)] {
        var hitDetector = detector()
        let found = hits(held(-30, 60) + held(-30 + jump, 5), with: &hitDetector)
        #expect(found.count == 1)
        #expect(found.first?.hop == at, "\(jump) dB: \(found)")
        #expect(abs((found.first?.strength ?? 0) - strength) < 0.001, "\(jump) dB: \(found)")
    }
    var hitDetector = detector()
    #expect(hits(held(-30, 60) + held(-29, 60), with: &hitDetector).isEmpty)
}

@Test func theWeightScalesAHitAndAWeakOneIsNone() throws {
    let jump = held(-30, 60) + held(-20, 5)
    var half = detector()
    #expect(abs(try #require(hits(jump, weight: 0.5, with: &half).first).strength - 0.5) < 0.001)
    for weight in [Float(0.1), 0, .nan, -1] {
        var weak = detector()
        #expect(hits(jump, weight: weight, with: &weak).isEmpty, "\(weight)")
    }
}

@Test func aHitIsGivenWhenItsRiseSlowsAndNotAtItsPeak() throws {
    // The power climbs by less and less: the steps are 2, 4, 2, 1 and 0.5 times the floor.
    let floor = power(-30)
    var hitDetector = detector(.init(riseFull: 12))
    _ = hits(held(-30, 60), with: &hitDetector)
    let climb: [Float] = [3, 7, 9, 10, 10.5]
    let found = climb.map { hitDetector.process(power: $0 * floor, weight: 1, isSilent: false) }
    #expect(found.firstIndex { $0 > 0 } == 2, "\(found)")
    #expect(abs(found[2] - (10 * log10(9) - 1) / 11) < 0.001, "\(found)")
    #expect(found.filter { $0 > 0 }.count == 1)
}

@Test func oneRiseIsOneHitHoweverLongTheNoteStandsOut() {
    // Looking back 2 s, a note stands out for longer than the gap.
    var hitDetector = detector(.init(lookBack: 2))
    let found = hits(held(-40, 250) + held(-10, 300), with: &hitDetector)
    #expect(found.map(\.hop) == [250])
}

@Test func hitsKeepTheirGap() {
    // A hit of 20 ms every 100 ms, over a quiet floor.
    let quick = held(-60, 60) + (0 ..< 30).flatMap { _ in held(-10, 2) + held(-60, 8) }
    for gap in [0.05, 0.3] {
        var hitDetector = detector(.init(lookBack: 0.03, gap: gap))
        let found = hits(quick, with: &hitDetector).map(\.hop)
        let least = zip(found, found.dropFirst()).map { $1 - $0 }.min() ?? 0
        #expect(least >= Int((gap / hop).rounded()), "gap \(gap): \(found)")
        #expect(found.count == (gap == 0.05 ? 30 : 10), "gap \(gap): \(found)")
    }
}

@Test func thereIsNoHitInSilenceNorRightAfterABreak() {
    var hitDetector = detector()
    for level in held(-30, 60) + held(-10, 10) {
        #expect(hitDetector.process(power: power(level), weight: 1, isSilent: true) == 0)
    }
    hitDetector = detector()
    _ = hits(held(-60, 60), with: &hitDetector)
    hitDetector.reset()
    #expect(hits(held(-10, 100), with: &hitDetector).isEmpty)
    // Its hearing is back: a jump is a hit again.
    #expect(hits(held(0, 5), with: &hitDetector).count == 1)
}

@Test func aBadPowerIsNoHitAndLeavesNothingBehind() {
    var hitDetector = detector()
    _ = hits(held(-20, 60), with: &hitDetector)
    for bad in [Float.nan, .infinity, -1] {
        #expect(hitDetector.process(power: bad, weight: 1, isSilent: false) == 0)
    }
    #expect(hits(held(-20, 100), with: &hitDetector).isEmpty)
}
