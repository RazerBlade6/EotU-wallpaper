import EyeCore
import Foundation
import Testing

// MARK: Tolerances

/// A beat strength, 0 ... 1: covers Float rounding in the flux and the square root.
private let strengthTolerance: Float = 0.001

// MARK: Helpers

/// The default hop duration: 512 samples at 48 kHz.
private let dt = 512.0 / 48000

/// "Within the tolerance": `abs(value - expected) < strengthTolerance`.
private func isClose(_ value: Float, _ expected: Float) -> Bool {
    abs(value - expected) < strengthTolerance
}

/// One call with bins `[v, 0, 0, 0, 0]`.
private func step(
    _ detector: inout OnsetDetector,
    _ v: Float,
    referencePower: Float = 1,
    isSilent: Bool = false
) -> Float {
    let bins: [Float] = [v, 0, 0, 0, 0]
    return bins.withUnsafeBufferPointer {
        detector.process(bins: $0, referencePower: referencePower, isSilent: isSilent)
    }
}

/// Feeds one call per value to a new detector and returns what each call returned.
private func run(
    _ values: [Float],
    configuration: OnsetDetector.Configuration = .init(),
    referencePower: Float = 1,
    isSilent: Bool = false
) -> [Float] {
    var detector = OnsetDetector(hopDuration: dt, binCount: 5, configuration: configuration)
    return values.map { step(&detector, $0, referencePower: referencePower, isSilent: isSilent) }
}

/// Checks that `results` beat exactly at the given calls, with the given strengths, and are exactly
/// 0 everywhere else.
private func expectBeats(_ results: [Float], _ expected: [Int: Float], sourceLocation: SourceLocation = #_sourceLocation) {
    for (call, result) in results.enumerated() {
        if let strength = expected[call] {
            #expect(isClose(result, strength), "call \(call): \(result), expected \(strength)", sourceLocation: sourceLocation)
        } else {
            #expect(result == 0, "call \(call): \(result), expected no beat", sourceLocation: sourceLocation)
        }
    }
}

// MARK: Peaks and strengths

@Test func aRiseBeatsOnTheHopAfterIt() {
    expectBeats(run([0, 0, 0.3, 0.3, 0.3]), [3: 0.7071])
}

@Test func aBeatIsTheFluxPeakNotTheFirstCrossing() {
    expectBeats(run([0, 0.1, 0.4, 0.9, 0.9, 0.9]), [4: 0.9129])
}

@Test func fluxAtOrBelowTheMinimumNeverBeats() {
    expectBeats(run([0, 0.03, 0.03, 0.03]), [:])
    expectBeats(run([0, 0.05, 0.05, 0.05]), [2: 0.2887])
}

@Test func theFluxIsReadAgainstTheReferencePower() {
    let full = run([0, 0.3, 0.3], referencePower: 0.5)
    expectBeats(full, [2: 1])
    #expect(full[2] == 1)
    expectBeats(run([0, 0.3, 0.3], referencePower: 2), [2: 0.5])
}

// MARK: Refractory time and trace

/// `[0, 0.3]`, then `gap - 1` values of 0.3, then three of 0.6.
private func refractorySequence(gap: Int) -> [Float] {
    [0, 0.3] + [Float](repeating: 0.3, count: gap - 1) + [0.6, 0.6, 0.6]
}

@Test func aSecondBeatWithinTheRefractoryTimeIsDropped() {
    let configuration = OnsetDetector.Configuration(thresholdDecay: 0)
    expectBeats(run(refractorySequence(gap: 10), configuration: configuration), [2: 0.7071])
    expectBeats(run(refractorySequence(gap: 11), configuration: configuration), [2: 0.7071, 13: 0.7071])
}

/// `[0, 0.6]`, then `gap - 1` values of 0.6, then three of 0.8.
private func traceSequence(gap: Int) -> [Float] {
    [0, 0.6] + [Float](repeating: 0.6, count: gap - 1) + [0.8, 0.8, 0.8]
}

@Test func aWeakerBeatMustWaitForTheTraceToFade() {
    expectBeats(run(traceSequence(gap: 15)), [2: 1])
    expectBeats(run(traceSequence(gap: 16)), [2: 1, 18: 0.5774])
}

// MARK: Median threshold

/// 300 calls rising by 0.1 each, one rising by `extra`, then three rising by 0.1.
///
/// The flux must be exactly constant, or the last bit of each Float difference decides which of two
/// equal peaks is confirmed. So every rise is rounded to a multiple of 2⁻¹⁹, which Float holds
/// exactly for every value below 32, and every value and difference is then exact.
private func medianSequence(extra: Double) -> [Float] {
    func onGrid(_ value: Double) -> Double { (value * 524_288).rounded() / 524_288 }
    let rise = onGrid(0.1)
    var values = (0 ..< 300).map { h in rise * Double(h) }
    for step in [onGrid(extra), rise, rise, rise] {
        values.append(values[values.count - 1] + step)
    }
    precondition(values.allSatisfy { $0 < 32 })
    return values.map { Float($0) }
}

@Test func aBeatMustRiseAboveTheMedianFlux() {
    expectBeats(run(medianSequence(extra: 0.2)), [2: 0.4082, 13: 0.4082, 24: 0.4082, 301: 0.5774])
    expectBeats(run(medianSequence(extra: 0.14)), [2: 0.4082, 13: 0.4082, 24: 0.4082])
}

// MARK: Silence, reset and bad input

@Test func silentHopsNeverBeat() {
    expectBeats(run([0, 0, 0.3, 0.3, 0.3], isSilent: true), [:])
}

@Test func theFirstCallAfterAResetOnlyPrimes() {
    var detector = OnsetDetector(hopDuration: dt, binCount: 5)
    var results: [Float] = []
    for _ in 0 ..< 10 {
        results.append(step(&detector, 0.5))
    }
    detector.reset()
    for _ in 0 ..< 3 {
        results.append(step(&detector, 0.9))
    }
    expectBeats(results, [:])
}

@Test func badInputGivesAValueInRangeAndDoesNotStick() {
    var detector = OnsetDetector(hopDuration: dt, binCount: 5)
    let bad: [(Float, Float)] = [
        (0, 1),
        (.nan, 1),
        (.infinity, 1),
        (1, 0),
        (1.5, .nan),
        (2, .infinity),
        (-.infinity, 1),
        (2, -1),
    ]
    for (v, referencePower) in bad {
        let result = step(&detector, v, referencePower: referencePower)
        #expect(result.isFinite && (0 ... 1).contains(result), "\(v) against \(referencePower): \(result)")
    }
    // No call above has beaten, so the refractory count is full.
    let results = [2, 2, 2.3, 2.3].map { step(&detector, $0) }
    expectBeats(results, [3: 0.7071])
}

@Test func noBinsNeverBeat() {
    var detector = OnsetDetector(hopDuration: dt, binCount: 0)
    let empty: [Float] = []
    for call in 0 ..< 100 {
        let result = empty.withUnsafeBufferPointer {
            detector.process(bins: $0, referencePower: 1, isSilent: false)
        }
        #expect(result == 0, "call \(call)")
    }
}
