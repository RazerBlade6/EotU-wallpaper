import EyeCore
import Foundation
import Testing

// MARK: Tolerances

/// An absolute level in dB: covers Float rounding and the little leakage a Hann window lets through.
private let levelTolerance: Float = 0.1
/// How far apart in dB the frames of a steady tone may read: the window catches it at different phases.
private let steadinessTolerance: Float = 0.05
/// How far below the band holding a tone the bands well away from it must be, in dB.
private let farBandSeparation: Float = 60
/// How far below the bass band the mid band must be for a bass tone, in dB: the Hann skirt of a
/// tone near 150 Hz reaches into the first mid bins.
private let nearBandSeparation: Float = 30
/// Relative error allowed between two Float sums of the same bins taken in a different order.
private let relativeSumTolerance: Float = 1e-4

// MARK: Helpers

/// One tone, made in Double and rounded to Float: `amplitude * sin(2π f n / fs + phase)`.
private func tone(
    _ frequency: Double,
    amplitude: Double = 1,
    phase: Double = 0,
    sampleRate: Double = 48000,
    count: Int = 2048
) -> [Float] {
    (0 ..< count).map { n in
        Float(amplitude * sin(2 * Double.pi * frequency * Double(n) / sampleRate + phase))
    }
}

private func analyze(_ frame: [Float], with analyzer: SpectrumAnalyzer) -> SpectrumFeatures {
    frame.withUnsafeBufferPointer { analyzer.analyze($0) }
}

private func analyze(
    _ frame: [Float],
    sampleRate: Double = 48000,
    configuration: SpectrumAnalyzer.Configuration = .init()
) -> SpectrumFeatures {
    analyze(frame, with: SpectrumAnalyzer(sampleRate: sampleRate, configuration: configuration))
}

private func spectrum(of analyzer: SpectrumAnalyzer) -> [Float] {
    analyzer.withPowerSpectrum { Array($0) }
}

/// "Within T dB": `abs(value - expected) < tolerance`.
private func isClose(_ value: Float, _ expected: Float, within tolerance: Float = levelTolerance) -> Bool {
    abs(value - expected) < tolerance
}

/// "At least `separation` dB below": negative infinity, a band with no power at all, passes.
private func isBelow(_ value: Float, _ reference: Float, by separation: Float) -> Bool {
    value <= reference - separation
}

private let fullScaleDB: Float = -3.0103
private let sixDB: Float = 6.0206

// MARK: Levels

@Test func silenceIsZero() {
    let features = analyze([Float](repeating: 0, count: 2048))
    #expect(features == .zero)
    #expect(features.loudnessDB == -.infinity)
}

@Test func fullScale1kHzSineIsMinus3dBInTheMidBand() {
    let features = analyze(tone(1000))
    #expect(isClose(features.loudnessDB, fullScaleDB))
    #expect(isClose(features.midDB, fullScaleDB))
    #expect(isBelow(features.bassDB, features.midDB, by: farBandSeparation))
    #expect(isBelow(features.highDB, features.midDB, by: farBandSeparation))
}

@Test func halfAmplitudeIs6dBLower() {
    let full = analyze(tone(1000))
    let half = analyze(tone(1000, amplitude: 0.5))
    #expect(isClose(full.loudnessDB - half.loudnessDB, sixDB))
    #expect(isClose(full.midDB - half.midDB, sixDB))
}

@Test func an80HzSineIsInTheBassBand() {
    let features = analyze(tone(80))
    #expect(isClose(features.bassDB, features.loudnessDB))
    #expect(isBelow(features.midDB, features.bassDB, by: nearBandSeparation))
    #expect(isBelow(features.highDB, features.bassDB, by: farBandSeparation))
}

@Test func a5kHzSineIsInTheHighBand() {
    let features = analyze(tone(5000))
    #expect(isClose(features.highDB, features.loudnessDB))
    #expect(isBelow(features.bassDB, features.highDB, by: farBandSeparation))
    #expect(isBelow(features.midDB, features.highDB, by: farBandSeparation))
}

@Test func aMixSplitsIntoItsBands() {
    let bass = tone(80, amplitude: 0.5)
    let mid = tone(1000, amplitude: 0.25, phase: 0.7)
    let high = tone(5000, amplitude: 0.125, phase: 2.1)
    let mix = (0 ..< 2048).map { bass[$0] + mid[$0] + high[$0] }
    let features = analyze(mix)
    // Each tone's mean square is amplitude² / 2; the loudness is their sum.
    #expect(isClose(features.bassDB, -9.0309))
    #expect(isClose(features.midDB, -15.0515))
    #expect(isClose(features.highDB, -21.0721))
    #expect(isClose(features.loudnessDB, -7.8499))
}

@Test func powerOutsideEveryBandCountsOnlyAsLoudness() {
    let treble = analyze(tone(15000))
    #expect(isClose(treble.loudnessDB, fullScaleDB))
    #expect(isBelow(treble.bassDB, treble.loudnessDB, by: farBandSeparation))
    #expect(isBelow(treble.midDB, treble.loudnessDB, by: farBandSeparation))
    #expect(isBelow(treble.highDB, treble.loudnessDB, by: farBandSeparation))

    let offset = analyze([Float](repeating: 0.5, count: 2048))
    #expect(isClose(offset.loudnessDB, -sixDB))
    #expect(isBelow(offset.bassDB, offset.loudnessDB, by: farBandSeparation))
    #expect(isBelow(offset.midDB, offset.loudnessDB, by: farBandSeparation))
    #expect(isBelow(offset.highDB, offset.loudnessDB, by: farBandSeparation))
}

// MARK: Sample rates and band edges

@Test(arguments: [
    (44100.0, 2 ..< 7, 7 ..< 93, 93 ..< 558),
    (48000.0, 2 ..< 7, 7 ..< 86, 86 ..< 512),
    (96000.0, 1 ..< 4, 4 ..< 43, 43 ..< 256),
])
func bandsFollowTheSampleRate(sampleRate: Double, bass: Range<Int>, mid: Range<Int>, high: Range<Int>) {
    let analyzer = SpectrumAnalyzer(sampleRate: sampleRate)
    #expect(analyzer.bassBins == bass)
    #expect(analyzer.midBins == mid)
    #expect(analyzer.highBins == high)

    let midTone = analyze(tone(1000, sampleRate: sampleRate), with: analyzer)
    #expect(isClose(midTone.midDB, fullScaleDB))
    #expect(isBelow(midTone.bassDB, midTone.midDB, by: farBandSeparation))
    #expect(isBelow(midTone.highDB, midTone.midDB, by: farBandSeparation))

    let bassTone = analyze(tone(100, sampleRate: sampleRate), with: analyzer)
    #expect(isClose(bassTone.bassDB, fullScaleDB))
    #expect(isBelow(bassTone.midDB, bassTone.bassDB, by: nearBandSeparation))
    #expect(isBelow(bassTone.highDB, bassTone.bassDB, by: farBandSeparation))
}

@Test func aBandAboveNyquistIsEmpty() {
    let low = SpectrumAnalyzer(sampleRate: 3000)
    #expect(low.highBins.isEmpty)
    #expect(analyze(tone(1000, sampleRate: 3000), with: low).high == 0)

    let eight = SpectrumAnalyzer(sampleRate: 8000)
    #expect(eight.highBins == 512 ..< 1024)
}

@Test func configurationSetsTheBandsAndTheWindow() {
    let narrowMid = SpectrumAnalyzer(sampleRate: 48000, configuration: .init(mid: 500 ..< 2000))
    #expect(narrowMid.midBins == 22 ..< 86)

    let small = SpectrumAnalyzer(sampleRate: 48000, configuration: .init(windowSize: 1024))
    #expect(small.windowSize == 1024)
    let features = analyze(tone(1000, count: 1024), with: small)
    #expect(isClose(features.loudnessDB, fullScaleDB))
    #expect(isClose(features.midDB, fullScaleDB))
    #expect(spectrum(of: small).count == 512)
}

// MARK: Noise and the spectrum

@Test func noiseSpreadsAcrossTheBands() {
    var random = SplitMix64(state: 7)
    let noise = (0 ..< 2048).map { _ in
        // The top 53 bits as a value in 0 ..< 1, mapped to -1 ..< 1.
        Float(Double(random.next() >> 11) / Double(1 << 53) * 2 - 1)
    }
    let features = analyze(noise)
    #expect(features.power > 0)
    #expect(features.bass > 0)
    #expect(features.mid > 0)
    #expect(features.high > 0)
    // Half the noise lies above 12 kHz, so the bands hold clearly less than the whole.
    #expect(features.bass + features.mid + features.high <= features.power)
}

@Test func powerSpectrumAddsUpToTheBandsAndTheLoudness() {
    let analyzer = SpectrumAnalyzer(sampleRate: 48000)
    let before = spectrum(of: analyzer)
    #expect(before.count == 1024)
    #expect(before.allSatisfy { $0 == 0 })

    let features = analyze(tone(1000), with: analyzer)
    let bins = spectrum(of: analyzer)
    #expect(bins.count == 1024)
    // 1 kHz is bin 42.67, so bin 43 is the nearest.
    #expect(bins.indices.max(by: { bins[$0] < bins[$1] }) == 43)
    let midSum = bins[analyzer.midBins].reduce(0, +)
    #expect(abs(midSum - features.mid) < relativeSumTolerance * features.mid)
    #expect(isClose(10 * log10(bins.reduce(0, +)), features.loudnessDB))
}

// MARK: Bad input

@Test func aNonFiniteSampleGivesZeroAndDoesNotStick() {
    let clean = tone(1000)
    let analyzer = SpectrumAnalyzer(sampleRate: 48000)
    for bad in [Float.nan, .infinity] {
        var frame = clean
        frame[1000] = bad
        #expect(analyze(frame, with: analyzer) == .zero, "\(bad)")
        #expect(spectrum(of: analyzer).allSatisfy { $0 == 0 }, "\(bad)")
    }
    let fresh = SpectrumAnalyzer(sampleRate: 48000)
    #expect(analyze(clean, with: analyzer) == analyze(clean, with: fresh))
    #expect(spectrum(of: analyzer) == spectrum(of: fresh))
}

@Test func analyzeLeavesTheFrameAlone() {
    let frame = tone(1000, amplitude: 0.5, phase: 0.3)
    var copy = frame
    let analyzer = SpectrumAnalyzer(sampleRate: 48000)
    _ = copy.withUnsafeMutableBufferPointer { analyzer.analyze(UnsafeBufferPointer($0)) }
    #expect(copy == frame)
}

// MARK: With the framer

@Test func framedSteadyToneReadsTheSameInEveryFrame() {
    let samples = tone(1000, amplitude: 0.5, count: 48000)
    var framer = HopFramer()
    let analyzer = SpectrumAnalyzer(sampleRate: 48000)
    var frames: [SpectrumFeatures] = []
    samples.withUnsafeBufferPointer { all in
        var start = 0
        while start < all.count {
            let end = min(start + 480, all.count)
            framer.append(UnsafeBufferPointer(rebasing: all[start ..< end])) { frame in
                frames.append(analyzer.analyze(frame))
            }
            start = end
        }
    }
    #expect(frames.count == 90)
    guard let first = frames.first else { return }
    for (k, features) in frames.enumerated() {
        #expect(isClose(features.loudnessDB, first.loudnessDB, within: steadinessTolerance), "frame \(k)")
        #expect(isClose(features.midDB, first.midDB, within: steadinessTolerance), "frame \(k)")
    }
}
