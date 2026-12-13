import EyeCore
import Foundation
import Testing

// MARK: Tolerances

/// A drama value, 0 ... 1: covers Float rounding summed over a thousand hops of envelope.
private let valueTolerance: Float = 0.001

// MARK: Helpers

/// The default hop duration: 512 samples at 48 kHz.
private let dt = 512.0 / 48000

/// "Within the tolerance": `abs(value - expected) < valueTolerance`.
private func isClose(_ value: Float, _ expected: Float) -> Bool {
    abs(value - expected) < valueTolerance
}

/// Hops `range` at level 1 with a full beat every 47th hop (about every half second). Returns what
/// each hop returned, indexed from the range's start.
@discardableResult
private func beatEveryHalfSecond(_ range: ClosedRange<Int>, _ meter: inout DramaMeter) -> [Float] {
    range.map { hop in meter.process(level: 1, beat: hop % 47 == 0 ? 1 : 0, isSilent: false) }
}

// MARK: Rising and falling

@Test func dramaBuildsUnderSteadyBeatsAndFadesWithoutThem() {
    var meter = DramaMeter(hopDuration: dt)
    let values = beatEveryHalfSecond(0 ... 936, &meter)
    #expect(isClose(values[187], 0.5586), "hop 187: \(values[187])")
    #expect(isClose(values[468], 0.8107), "hop 468: \(values[468])")
    #expect(isClose(values[936], 0.8894), "hop 936: \(values[936])")
    #expect(meter.value == values[936])

    var last: Float = 0
    for _ in 0 ..< 375 {
        last = meter.process(level: 1, beat: 0, isSilent: false)
    }
    #expect(isClose(last, 0.5116), "after the beats stop: \(last)")
}

@Test func dramaRisesByTheAttackTimeConstant() {
    var meter = DramaMeter(hopDuration: dt)
    let expected: [Float] = [0.005319, 0.010610, 0.015873]
    for (hop, value) in expected.enumerated() {
        let result = meter.process(level: 1, beat: 1, isSilent: false)
        #expect(isClose(result, value), "hop \(hop): \(result), expected \(value)")
    }
}

@Test func halfLoudnessHalvesTheTarget() {
    var meter = DramaMeter(hopDuration: dt)
    let result = meter.process(level: 0.75, beat: 1, isSilent: false)
    #expect(isClose(result, 0.0026596), "\(result)")
}

// MARK: No drama

@Test func noDramaWhenQuietBeatlessOrSilent() {
    let cases: [(level: Float, beat: Float, isSilent: Bool)] = [
        (0.6, 1, false),
        (1, 0, false),
        (1, 1, true),
    ]
    for input in cases {
        var meter = DramaMeter(hopDuration: dt)
        for hop in 0 ..< 500 {
            let result = meter.process(level: input.level, beat: input.beat, isSilent: input.isSilent)
            #expect(result == 0, "\(input), hop \(hop): \(result)")
        }
    }
}

@Test func silenceReleasesByTheReleaseTimeConstant() {
    var meter = DramaMeter(hopDuration: dt)
    let values = beatEveryHalfSecond(0 ... 468, &meter)
    let start = values[468]
    var last: Float = 0
    for _ in 0 ..< 100 {
        last = meter.process(level: 1, beat: 0, isSilent: true)
    }
    let expected = start * Float(exp(-100 * dt / 4))
    #expect(isClose(last, expected), "\(last), expected \(expected)")
}

// MARK: Bad input

@Test func dramaGarbageNeverLeavesTheRange() {
    var meter = DramaMeter(hopDuration: dt)
    let odd: [Float] = [.nan, .infinity, -.infinity, -1, -0.5, 0, 0.5, 0.95, 1, 1.5, 2, 1e30, -1e30]
    var random = SplitMix64(state: 0x4452_414D)
    for hop in 0 ..< 10_000 {
        let level = odd[Int(random.next() % UInt64(odd.count))]
        let beat = odd[Int(random.next() % UInt64(odd.count))]
        let result = meter.process(level: level, beat: beat, isSilent: random.next() % 10 == 0)
        #expect(result.isFinite && (0 ... 1).contains(result), "hop \(hop): level \(level), beat \(beat): \(result)")
    }
}
