import EyeCore
import Foundation
import Testing

// MARK: Tolerances

/// An output, 0 ... 1, against its closed form: covers Float rounding over a few hundred hops.
private let outputTolerance: Float = 1e-4

// MARK: Helpers

private let hop = 512.0 / 48000

/// The hops in `seconds`, rounded to the nearest.
private func hops(_ seconds: Double) -> Int {
    Int((seconds / hop).rounded())
}

/// Gives `gate` the confidence `confidence` for `count` hops and returns its outputs.
@discardableResult
private func run(_ gate: inout VoiceGate, _ confidence: Float, for count: Int) -> [Float] {
    (0 ..< count).map { _ in gate.process(confidence: confidence) }
}

// MARK: Tests

@Test func theDefaultsAreTheTrialsLevels() {
    let configuration = VoiceGate.Configuration()
    #expect(configuration.openAt == 0.25)
    #expect(configuration.stayAt == 0.10)
    #expect(configuration.hold == 2.5)
    #expect(VoiceGate.rise == 0.1)
    #expect(VoiceGate.fall == 0.3)
}

@Test func itStaysClosedBelowTheOpeningLevel() {
    var gate = VoiceGate(hopDuration: hop)
    for confidence: Float in [0, 0.05, 0.1, 0.2, 0.2499] {
        #expect(run(&gate, confidence, for: hops(5)).allSatisfy { $0 == 0 }, "\(confidence)")
        #expect(!gate.isOpen)
    }
}

@Test func blipsBelowTheOpeningLevelNeverOpenIt() {
    var gate = VoiceGate(hopDuration: hop)
    for _ in 0 ..< 20 {
        run(&gate, 0.04, for: hops(0.5))
        run(&gate, 0.24, for: 3)
        #expect(!gate.isOpen)
    }
    #expect(gate.output == 0)
}

@Test func itOpensAtTheOpeningLevel() {
    var gate = VoiceGate(hopDuration: hop)
    run(&gate, 0.03, for: 50)
    #expect(gate.process(confidence: 0.25) > 0)
    #expect(gate.isOpen)
}

@Test func itStaysOpenThroughDipsAboveTheStayingLevel() {
    var gate = VoiceGate(hopDuration: hop)
    run(&gate, 0.6, for: 1)
    for _ in 0 ..< 10 {
        run(&gate, 0.1, for: hops(1))
        run(&gate, 0.15, for: hops(1))
        #expect(gate.isOpen)
    }
    #expect(gate.output > 0.999)
}

@Test func itBridgesADipShorterThanTheHold() {
    var gate = VoiceGate(hopDuration: hop)
    run(&gate, 0.5, for: hops(1))
    for _ in 0 ..< 5 {
        let dip = run(&gate, 0.02, for: hops(2.4))
        #expect(gate.isOpen)
        #expect(dip.allSatisfy { $0 > 0.99 })
        run(&gate, 0.12, for: 1)
    }
}

@Test func itClosesOnceTheHoldHasPassed() {
    var gate = VoiceGate(hopDuration: hop)
    run(&gate, 0.5, for: hops(1))
    run(&gate, 0.05, for: hops(2.45))
    #expect(gate.isOpen)
    run(&gate, 0.05, for: hops(0.1))
    #expect(!gate.isOpen)
    // Once closed, the staying level is not enough to open it again.
    run(&gate, 0.2, for: hops(3))
    #expect(!gate.isOpen)
    #expect(gate.output < 0.001)
    run(&gate, 0.25, for: 1)
    #expect(gate.isOpen)
}

@Test func aHoldOfZeroClosesAtTheFirstHopBelow() {
    var gate = VoiceGate(hopDuration: hop, configuration: VoiceGate.Configuration(hold: 0))
    run(&gate, 0.5, for: 10)
    #expect(gate.isOpen)
    run(&gate, 0.09, for: 1)
    #expect(!gate.isOpen)
}

@Test func aStayingLevelAboveTheOpeningLevelIsHeldToIt() {
    var gate = VoiceGate(hopDuration: hop, configuration: VoiceGate.Configuration(openAt: 0.3, stayAt: 0.5, hold: 1))
    run(&gate, 0.3, for: 1)
    #expect(gate.isOpen)
    // At the opening level but under the staying level as configured, for longer than the hold.
    run(&gate, 0.3, for: hops(5))
    #expect(gate.isOpen)
    run(&gate, 0.29, for: hops(1.1))
    #expect(!gate.isOpen)
}

@Test func aNaNConfidenceCountsAsNoSinging() {
    var gate = VoiceGate(hopDuration: hop, configuration: VoiceGate.Configuration(hold: 0))
    run(&gate, .nan, for: 10)
    #expect(!gate.isOpen)
    run(&gate, 1, for: 10)
    run(&gate, .nan, for: 1)
    #expect(!gate.isOpen)
    #expect(gate.output.isFinite)
}

@Test func resetClosesItAndClearsTheOutput() {
    var gate = VoiceGate(hopDuration: hop)
    run(&gate, 1, for: hops(1))
    #expect(gate.isOpen)
    gate.reset()
    #expect(!gate.isOpen)
    #expect(gate.output == 0)
    // Closed again: the staying level does not keep it open.
    run(&gate, 0.2, for: 1)
    #expect(!gate.isOpen)
}

@Test func itRisesWithATenthOfASecondAndFallsWithThreeTenths() {
    var gate = VoiceGate(hopDuration: hop, configuration: VoiceGate.Configuration(hold: 0))
    let rising = run(&gate, 1, for: hops(0.5))
    for (index, output) in rising.enumerated() {
        let expected = Float(1 - exp(-Double(index + 1) * hop / 0.1))
        #expect(abs(output - expected) <= outputTolerance, "hop \(index): \(output)")
    }
    run(&gate, 1, for: hops(2))
    let top = gate.output
    let falling = run(&gate, 0, for: hops(1))
    for (index, output) in falling.enumerated() {
        let expected = top * Float(exp(-Double(index + 1) * hop / 0.3))
        #expect(abs(output - expected) <= outputTolerance, "hop \(index): \(output)")
    }
}
