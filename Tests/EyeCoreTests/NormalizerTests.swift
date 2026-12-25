import EyeCore
import Foundation
import Testing

// MARK: Tolerances

/// A normalised value, 0 ... 1: covers Float rounding in the mapping and the envelopes.
private let valueTolerance: Float = 0.001
/// A reference in dB: covers Float rounding summed over thousands of hops of decay.
private let referenceTolerance: Float = 0.05

// MARK: Helpers

/// The default hop duration: 512 samples at 48 kHz.
private let dt = 512.0 / 48000

/// A power on the analyser's scale from a level in dB.
private func power(_ dB: Double) -> Float {
    Float(pow(10, dB / 10))
}

/// A hop with all four fields at one level in dB.
private func features(_ dB: Double) -> SpectrumFeatures {
    let value = power(dB)
    return SpectrumFeatures(power: value, bass: value, mid: value, high: value)
}

/// The four values of one output that are read against their own references, in the order level,
/// bass, mid, high.
private func values(_ output: NormalizedFeatures) -> [Float] {
    [output.level, output.ownBass, output.mid, output.high]
}

/// `values(_:)` and then the bass read against the loudness.
private func allValues(_ output: NormalizedFeatures) -> [Float] {
    values(output) + [output.bass]
}

private func references(_ normalizer: Normalizer) -> [Float] {
    let references = normalizer.references
    return [references.level, references.bass, references.mid, references.high]
}

/// "Within T": `abs(value - expected) < tolerance`.
private func isClose(_ value: Float, _ expected: Float, within tolerance: Float = valueTolerance) -> Bool {
    abs(value - expected) < tolerance
}

private func allClose(_ output: NormalizedFeatures, to expected: Float) -> Bool {
    values(output).allSatisfy { isClose($0, expected) }
}

/// Feeds `hops` copies of `input` and returns the last output.
@discardableResult
private func feed(_ input: SpectrumFeatures, hops: Int, to normalizer: inout Normalizer) -> NormalizedFeatures {
    var output = NormalizedFeatures(level: 0, bass: 0, ownBass: 0, mid: 0, high: 0, isSilent: normalizer.isSilent)
    for _ in 0 ..< hops {
        output = normalizer.process(input)
    }
    return output
}

/// From a new normaliser, `hops` hops at -12 dBFS: hop n reads `1 - exp(-n dt / attack)`.
private func checkAttack(hopDuration: Double, hops: Int) {
    var normalizer = Normalizer(hopDuration: hopDuration)
    for n in 1 ... hops {
        let output = normalizer.process(features(-12))
        let expected = Float(1 - exp(-Double(n) * hopDuration / 0.015))
        #expect(allClose(output, to: expected), "attack hop \(n): \(values(output)), expected \(expected)")
        #expect(isClose(output.bass, expected), "attack hop \(n): bass \(output.bass), expected \(expected)")
    }
}

/// After `steady` hops at -12 dBFS, `hops` hops of silence: hop n reads `exp(-n dt / release)`.
/// Returns the last output.
@discardableResult
private func checkRelease(hopDuration: Double, steady: Int, hops: Int) -> NormalizedFeatures {
    var normalizer = Normalizer(hopDuration: hopDuration)
    feed(features(-12), hops: steady, to: &normalizer)
    var output = NormalizedFeatures(level: 0, bass: 0, ownBass: 0, mid: 0, high: 0, isSilent: false)
    for n in 1 ... hops {
        output = normalizer.process(.zero)
        let expected = Float(exp(-Double(n) * hopDuration / 0.25))
        #expect(allClose(output, to: expected), "release hop \(n): \(values(output)), expected \(expected)")
        #expect(isClose(output.bass, expected), "release hop \(n): bass \(output.bass), expected \(expected)")
    }
    return output
}

// MARK: Start and mapping

@Test func aNewNormalizerIsSilentWithReferencesAtTheFloor() {
    var normalizer = Normalizer(hopDuration: dt)
    #expect(normalizer.isSilent)
    #expect(references(normalizer) == [-35, -50, -50, -50])
    #expect(normalizer.loudnessFloor == -35)

    let output = normalizer.process(.zero)
    #expect(allValues(output) == [0, 0, 0, 0, 0])
    #expect(output.isSilent)
}

@Test func featuresMapLinearlyInDecibelsAcrossTheWindow() {
    let configuration = Normalizer.Configuration(referenceHalfLife: .infinity, attack: 0, release: 0)
    var normalizer = Normalizer(hopDuration: dt, configuration: configuration)
    #expect(allClose(normalizer.process(features(-10)), to: 1))
    #expect(allClose(normalizer.process(features(-25)), to: 0.5))
    #expect(allClose(normalizer.process(features(-40)), to: 0))
    #expect(allClose(normalizer.process(features(-55)), to: 0))
    #expect(allClose(normalizer.process(features(-5)), to: 1))
    #expect(isClose(normalizer.references.level, -5, within: referenceTolerance))
}

// MARK: Envelopes

@Test func attackFollowsItsTimeConstant() {
    checkAttack(hopDuration: dt, hops: 12)
}

@Test func releaseFollowsItsTimeConstant() {
    let last = checkRelease(hopDuration: dt, steady: 200, hops: 188)
    #expect(values(last).allSatisfy { $0 < 0.001 })
}

@Test(arguments: [512.0 / 44100, 512.0 / 96000])
func envelopesFollowTheHopDuration(hopDuration: Double) {
    checkAttack(hopDuration: hopDuration, hops: 12)
    checkRelease(hopDuration: hopDuration, steady: 200, hops: 60)
}

// MARK: References

@Test func referencesFallByTheirHalfLife() {
    var normalizer = Normalizer(hopDuration: dt)
    _ = normalizer.process(features(-10))
    feed(features(-30), hops: 938, to: &normalizer)
    #expect(references(normalizer).allSatisfy { isClose($0, -16.0238, within: referenceTolerance) })

    let output = feed(features(-30), hops: 3750 - 938, to: &normalizer)
    #expect(isClose(normalizer.references.level, -30, within: referenceTolerance))
    #expect(isClose(output.level, 1))
}

@Test func theLoudnessReferenceStopsAtTheFloor() {
    var normalizer = Normalizer(hopDuration: dt)
    let output = feed(features(-50), hops: 30, to: &normalizer)
    #expect(normalizer.references.level == -35)
    #expect(isClose(output.level, 0.5))
}

/// 30 hops with loudness, bass and mid at -10 dBFS and the given high band.
private func weakHigh(_ high: Float) -> (NormalizedFeatures, Normalizer) {
    var normalizer = Normalizer(hopDuration: dt)
    let loud = power(-10)
    let output = feed(SpectrumFeatures(power: loud, bass: loud, mid: loud, high: high), hops: 30, to: &normalizer)
    #expect(isClose(output.level, 1))
    #expect(isClose(output.bass, 1))
    #expect(isClose(output.ownBass, 1))
    #expect(isClose(output.mid, 1))
    return (output, normalizer)
}

@Test func aWeakBandIsReadAgainstTheLoudness() {
    let (weak, normalizer) = weakHigh(power(-50))
    #expect(isClose(weak.high, 0.1667))
    #expect(isClose(normalizer.references.high, -25, within: referenceTolerance))

    #expect(weakHigh(power(-60)).0.high == 0)
    #expect(weakHigh(0).0.high == 0)
}

/// One hop with the loudness at -10 dBFS and the bass at `bass` dBFS, with no envelopes.
private func bassUnderTheLoudness(_ bass: Double) -> NormalizedFeatures {
    let configuration = Normalizer.Configuration(attack: 0, release: 0)
    var normalizer = Normalizer(hopDuration: dt, configuration: configuration)
    return normalizer.process(SpectrumFeatures(power: power(-10), bass: power(bass), mid: power(-10), high: 0))
}

@Test func theBassIsReadAgainstTheLoudnessAndNotItsOwnPeak() {
    #expect(isClose(bassUnderTheLoudness(-10).bass, 1))
    #expect(isClose(bassUnderTheLoudness(-12).bass, 1))
    #expect(isClose(bassUnderTheLoudness(-15).bass, 0.75))
    #expect(isClose(bassUnderTheLoudness(-18).bass, 0.5))
    #expect(isClose(bassUnderTheLoudness(-24).bass, 0))
    #expect(bassUnderTheLoudness(-40).bass == 0)

    // Bass at its own peak reads full there, however weak it is in the music.
    #expect(isClose(bassUnderTheLoudness(-24).ownBass, 1))
}

// MARK: Silence gate

@Test func theGateClosesAfterHalfASecondOfQuiet() {
    for quiet in [SpectrumFeatures.zero, features(-70)] {
        var normalizer = Normalizer(hopDuration: dt)
        feed(features(-12), hops: 100, to: &normalizer)
        for hop in 1 ... 57 {
            let output = normalizer.process(quiet)
            #expect(output.isSilent == (hop >= 47), "quiet hop \(hop)")
            #expect(normalizer.isSilent == output.isSilent)
        }
    }
}

@Test func oneLoudHopRestartsTheQuietCount() {
    var normalizer = Normalizer(hopDuration: dt)
    feed(features(-12), hops: 100, to: &normalizer)
    for _ in 0 ..< 30 {
        #expect(!normalizer.process(.zero).isSilent)
    }
    #expect(!normalizer.process(features(-12)).isSilent)
    for hop in 1 ... 47 {
        #expect(normalizer.process(.zero).isSilent == (hop == 47), "quiet hop \(hop)")
    }
}

/// A normaliser that heard music and then went silent.
private func silencedNormalizer() -> Normalizer {
    var normalizer = Normalizer(hopDuration: dt)
    feed(features(-12), hops: 100, to: &normalizer)
    let output = feed(.zero, hops: 47, to: &normalizer)
    #expect(output.isSilent)
    return normalizer
}

@Test func theGateOpensOnTheFirstHopAboveTheThreshold() {
    var above = silencedNormalizer()
    #expect(!above.process(features(-64.5)).isSilent)

    var below = silencedNormalizer()
    #expect(below.process(features(-65.5)).isSilent)
}

@Test func quietHopsFreezeTheReferences() {
    let music = SpectrumFeatures(power: power(-12), bass: power(-15), mid: power(-13), high: power(-20))
    func prepared() -> Normalizer {
        var normalizer = Normalizer(hopDuration: dt)
        feed(music, hops: 100, to: &normalizer)
        return normalizer
    }
    let recorded = prepared().references

    var silent = prepared()
    feed(.zero, hops: 2813, to: &silent)
    #expect(silent.references == recorded)

    var noise = prepared()
    feed(features(-70), hops: 2813, to: &noise)
    #expect(noise.references == recorded)

    var quietMusic = prepared()
    feed(features(-40), hops: 2813, to: &quietMusic)
    #expect(isClose(quietMusic.references.level, -30.065, within: referenceTolerance))
}

// MARK: Bad and extreme input

@Test func aNaNHopIsTreatedAsSilence() {
    var withNaN = Normalizer(hopDuration: dt)
    var withZero = Normalizer(hopDuration: dt)
    feed(features(-12), hops: 100, to: &withNaN)
    feed(features(-12), hops: 100, to: &withZero)

    let nan = SpectrumFeatures(power: .nan, bass: .nan, mid: .nan, high: .nan)
    #expect(withNaN.process(nan) == withZero.process(.zero))
    #expect(withNaN.references == withZero.references)
}

@Test func aHugeHopIsCappedAtTheCeiling() {
    var normalizer = Normalizer(hopDuration: dt)
    feed(features(-12), hops: 100, to: &normalizer)
    let output = normalizer.process(SpectrumFeatures(power: 1e30, bass: 1e30, mid: 1e30, high: 1e30))
    #expect(allValues(output).allSatisfy { (0 ... 1).contains($0) })
    #expect(normalizer.references.level <= 6)
}

@Test func garbageNeverLeavesTheRange() {
    var normalizer = Normalizer(hopDuration: dt)
    func check(_ output: NormalizedFeatures) {
        #expect(allValues(output).allSatisfy { $0.isFinite && (0 ... 1).contains($0) }, "\(allValues(output))")
        #expect(references(normalizer).allSatisfy { $0.isFinite }, "\(references(normalizer))")
    }

    let odd: [SpectrumFeatures] = [
        SpectrumFeatures(power: .nan, bass: 0.1, mid: 0.1, high: 0.1),
        SpectrumFeatures(power: .infinity, bass: .nan, mid: 1e30, high: -1),
        SpectrumFeatures(power: 0.1, bass: -.infinity, mid: .infinity, high: 1e-30),
        SpectrumFeatures(power: -1, bass: 1e30, mid: .nan, high: .infinity),
        SpectrumFeatures(power: 1e30, bass: 1e-30, mid: -.infinity, high: .nan),
        SpectrumFeatures(power: 1e-30, bass: .infinity, mid: -1, high: 1e30),
        SpectrumFeatures(power: -.infinity, bass: 1e30, mid: 1e30, high: 1e30),
        SpectrumFeatures(power: 0.5, bass: .nan, mid: .nan, high: .nan),
    ]
    for input in odd {
        check(normalizer.process(input))
    }

    var random = SplitMix64(state: 0x4E4F_524D)
    func field() -> Float {
        if random.next() % 20 == 0 { return 0 }
        let unit = Double(random.next() >> 11) / Double(UInt64(1) << 53)
        return power(-120 + 140 * unit)
    }
    for _ in 0 ..< 10_000 {
        check(normalizer.process(SpectrumFeatures(power: field(), bass: field(), mid: field(), high: field())))
    }
}

// MARK: End to end

/// Runs `samples` at 48 kHz through a default framer, analyser and normaliser, appending in chunks
/// of `chunkSize`. Returns each hop's output and the loudness reference after it.
private func normalize(_ samples: [Float], inChunksOf chunkSize: Int) -> [(NormalizedFeatures, Float)] {
    var framer = HopFramer()
    let analyzer = SpectrumAnalyzer(sampleRate: 48000)
    var normalizer = Normalizer(hopDuration: dt)
    var hops: [(NormalizedFeatures, Float)] = []
    samples.withUnsafeBufferPointer { all in
        var start = 0
        while start < all.count {
            let end = min(start + chunkSize, all.count)
            framer.append(UnsafeBufferPointer(rebasing: all[start ..< end])) { frame in
                let output = normalizer.process(analyzer.analyze(frame))
                hops.append((output, normalizer.references.level))
            }
            start = end
        }
    }
    return hops
}

/// Each tone and the index of its own band in `values(_:)`.
@Test(arguments: [(60.0, 1), (1000.0, 2), (5000.0, 3)])
func aPureToneFillsOnlyItsOwnBand(frequency: Double, band: Int) {
    let samples = (0 ..< 48000).map { n in Float(sin(2 * Double.pi * frequency * Double(n) / 48000)) }
    let hops = normalize(samples, inChunksOf: samples.count)
    #expect(hops.count == 90)
    for (index, (output, _)) in hops.enumerated() {
        let read = values(output)
        if index >= 20 {
            #expect(read[0] > 0.999, "frame \(index): level \(read[0])")
            #expect(read[band] > 0.999, "frame \(index): band \(read[band])")
        }
        for other in 1 ... 3 where other != band {
            #expect(read[other] < 0.001, "frame \(index): band \(other) reads \(read[other])")
        }
    }
}

/// A bed at 1 kHz that swells and fades, a 60 Hz kick twice a second and a 5 kHz tick four times a
/// second. `i` counts samples at 48 kHz from the start of the section.
private func music(_ i: Int) -> Double {
    let t = Double(i) / 48000
    let bed = (0.275 + 0.125 * sin(2 * Double.pi * 0.4 * t)) * sin(2 * Double.pi * 1000 * t)
    let kick = 0.35 * exp(-t.truncatingRemainder(dividingBy: 0.5) / 0.08) * sin(2 * Double.pi * 60 * t)
    let tick = 0.2 * exp(-t.truncatingRemainder(dividingBy: 0.25) / 0.02) * sin(2 * Double.pi * 5000 * t)
    return bed + kick + tick
}

@Test func theOutputDoesNotDependOnTheVolume() {
    let signal = (0 ..< 122_880).map(music)
        + [Double](repeating: 0, count: 73728)
        + (0 ..< 196_608).map(music)
    #expect(signal.count == 393_216)

    let runs = [1.0, 0.3, 0.1].map { gain in
        normalize(signal.map { Float(gain * $0) }, inChunksOf: 480)
    }
    for run in runs {
        #expect(run.count == 765)
        #expect(run.allSatisfy { $0.1 > -35 })
    }
    guard runs.allSatisfy({ $0.count == 765 }) else { return }

    let reference = runs[0]
    for run in runs.dropFirst() {
        for hop in 0 ..< 765 {
            let (output, _) = run[hop]
            let (expected, _) = reference[hop]
            #expect(zip(allValues(output), allValues(expected)).allSatisfy { isClose($0, $1) }, "hop \(hop)")
            #expect(output.isSilent == expected.isSilent, "hop \(hop)")
        }
    }

    for (hop, (output, _)) in reference.enumerated() {
        #expect(output.isSilent == (286 ... 380).contains(hop), "hop \(hop)")
    }

    let sounding = reference.map(\.0).filter { !$0.isSilent }.map(allValues)
    for feature in 0 ..< 5 {
        let column = sounding.map { $0[feature] }
        let range = (column.max() ?? 0) - (column.min() ?? 0)
        #expect(range > 0.5, "feature \(feature) moves only \(range)")
    }
}
