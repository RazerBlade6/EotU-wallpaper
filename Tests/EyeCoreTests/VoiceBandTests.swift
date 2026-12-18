import EyeCore
import Foundation
import Testing

// MARK: Tolerances

/// A level, 0 ... 1, worked out by hand from dB: covers Float rounding in the logarithms.
private let levelTolerance: Float = 1e-4

// MARK: Spectra

private let sampleRate = 48000.0
private let windowSize = 2048
private let hopDuration = 512.0 / 48000

/// A band with the analysis's defaults: a half-life of 10 s and a window of 30 dB.
private func makeBand() -> VoiceBand {
    VoiceBand(
        sampleRate: sampleRate, windowSize: windowSize, hopDuration: hopDuration, referenceHalfLife: 10, window: 30
    )
}

/// A spectrum of `windowSize / 2` bins, zero except for `bins`.
private func spectrum(_ bins: [Int: Float] = [:]) -> [Float] {
    var values = [Float](repeating: 0, count: windowSize / 2)
    for (bin, value) in bins {
        values[bin] = value
    }
    return values
}

/// One hop of `band` on the two spectra.
private func process(_ band: inout VoiceBand, mid: [Float], side: [Float], isSilent: Bool = false) -> Float {
    mid.withUnsafeBufferPointer { mid in
        side.withUnsafeBufferPointer { side in
            band.process(mid: mid, side: side, isSilent: isSilent)
        }
    }
}

// MARK: Spectra tests

@Test func theBandRunsFrom300HzTo3400Hz() {
    let band = makeBand()
    // 23.4375 Hz a bin: bin 13 is at 304.7 Hz and bin 145 at 3398.4 Hz.
    #expect(band.bins == 13 ..< 146)
    #expect(VoiceBand.medianHops == 15)
    #expect(VoiceBand.medianHops % 2 == 1)
}

@Test func whatIsAsLoudInTheSideAsInTheMiddleIsNotInTheCentre() {
    var band = makeBand()
    let mid = spectrum([20: 0.01, 80: 0.02])
    for _ in 0 ..< 30 {
        #expect(process(&band, mid: mid, side: mid) == 0)
    }
    // The side louder than the middle counts as no centre, never as less than none.
    for _ in 0 ..< 30 {
        #expect(process(&band, mid: mid, side: spectrum([20: 0.05, 80: 0.05])) == 0)
    }
}

@Test func whatIsOnlyInTheMiddleReadsOneAtOnce() {
    var band = makeBand()
    let mid = spectrum([40: 0.01])
    #expect(process(&band, mid: mid, side: spectrum()) == 1)
    #expect(abs(band.reference - 10 * log10(Float(0.01))) <= 1e-5)
    for _ in 0 ..< 30 {
        #expect(process(&band, mid: mid, side: spectrum()) == 1)
    }
}

@Test func theCentreIsReadAgainstTheWholeBand() {
    var band = makeBand()
    // The centre is 3a - a = 2a and the whole band 3a + a = 4a: the centre is 3.0103 dB under it.
    let level = process(&band, mid: spectrum([60: 0.003]), side: spectrum([60: 0.001]))
    #expect(abs(level - (30 - 10 * log10(Float(2))) / 30) <= levelTolerance, "\(level)")
}

@Test func onlyTheBandsBinsCount() {
    var band = makeBand()
    // Below 300 Hz and from 3400 Hz up: nothing in the band.
    let outside = spectrum([12: 1, 146: 1, 500: 1])
    for _ in 0 ..< 20 {
        #expect(process(&band, mid: outside, side: spectrum()) == 0)
    }
    #expect(band.reference == -.infinity)
}

@Test func theMedianDropsWhatIsStruckAndKeepsWhatIsHeld() {
    var band = makeBand()
    let quiet = spectrum()
    let hit = spectrum([30: 0.1, 90: 0.1])
    // Silence between, but not silent hops: the normaliser hears the hits.
    for _ in 0 ..< 20 {
        #expect(process(&band, mid: quiet, side: quiet) == 0)
    }
    // A hit lasting four hops, as a click does in four overlapping frames, is under half the hops.
    for _ in 0 ..< 4 {
        #expect(process(&band, mid: hit, side: quiet) == 0)
    }
    for _ in 0 ..< 20 {
        #expect(process(&band, mid: quiet, side: quiet) == 0)
    }
    // Held for eight hops, more than half of fifteen, it is the median, and is kept.
    var levels: [Float] = []
    for _ in 0 ..< 8 {
        levels.append(process(&band, mid: hit, side: quiet))
    }
    #expect(levels.prefix(7).allSatisfy { $0 == 0 }, "\(levels)")
    #expect(levels[7] == 1, "\(levels)")
}

@Test func aSilentHopReadsZeroAndLeavesTheReference() {
    var band = makeBand()
    let mid = spectrum([40: 0.01])
    _ = process(&band, mid: mid, side: spectrum())
    let reference = band.reference
    for _ in 0 ..< 200 {
        #expect(process(&band, mid: mid, side: spectrum(), isSilent: true) == 0)
        #expect(band.level == 0)
    }
    #expect(band.reference == reference)
    #expect(process(&band, mid: mid, side: spectrum()) == 1)
}

@Test func theReferenceFallsByHalfItsPowerEveryHalfLife() {
    var band = makeBand()
    for _ in 0 ..< VoiceBand.medianHops {
        _ = process(&band, mid: spectrum([40: 0.04]), side: spectrum())
    }
    let loud = band.reference
    // A quarter of the power is 6.0206 dB down. The median takes eight hops to reach it; then it
    // reads 0.8, and 1 once the reference has fallen to it, one half-life of hops after it began.
    let quieter = spectrum([40: 0.01])
    let hopsPerHalfLife = Int((10 / hopDuration).rounded(.up))
    let decay = Float(6.0206 * hopDuration / 10)
    var levels: [Float] = []
    for _ in 0 ..< hopsPerHalfLife + 1 {
        levels.append(process(&band, mid: quieter, side: spectrum()))
    }
    let medianReached = VoiceBand.medianHops / 2
    #expect(levels.prefix(medianReached).allSatisfy { $0 == 1 })
    let first = (30 - (loud - Float(medianReached + 1) * decay - 10 * log10(Float(0.01)))) / 30
    #expect(abs(levels[medianReached] - first) <= levelTolerance, "\(levels[medianReached])")
    #expect(abs(levels[medianReached] - 0.8) <= 0.002, "\(levels[medianReached])")
    #expect(levels[hopsPerHalfLife / 2] < 1)
    #expect(levels.last == 1)
    let after = levels.dropFirst(medianReached)
    #expect(zip(after, after.dropFirst()).allSatisfy { $0 <= $1 })
}

// MARK: Signals through the extractor

/// A sine that repeats exactly every 512 samples: 1031.25 Hz is 11 cycles a hop.
private func periodicTone(count: Int, amplitude: Float = 0.5) -> [Float] {
    (0 ..< count).map { n in amplitude * Float(sin(2 * Double.pi * 11 * Double(n % 512) / 512)) }
}

/// Feeds the stereo signal `left`, `right` to `extractor` as the tap does, mono and side, in chunks
/// of 512, with the classifier's confidence at 1, and returns the voice after each chunk.
private func voices(
    left: [Float],
    right: [Float],
    extractor: FeatureExtractor = FeatureExtractor(sampleRate: 48000)
) -> [Float] {
    let mono = zip(left, right).map { 0.5 * ($0 + $1) }
    let side = zip(left, right).map { 0.5 * ($0 - $1) }
    extractor.voiceConfidence = 1
    var voices: [Float] = []
    mono.withUnsafeBufferPointer { mono in
        side.withUnsafeBufferPointer { side in
            var start = 0
            while start < mono.count {
                let range = start ..< min(start + 512, mono.count)
                extractor.process(
                    UnsafeBufferPointer(rebasing: mono[range]),
                    side: UnsafeBufferPointer(rebasing: side[range])
                )
                voices.append(extractor.take().voice)
                start = range.upperBound
            }
        }
    }
    return voices
}

@Test func aToneInOneChannelOnlyHasNoCentre() {
    let tone = periodicTone(count: 96000)
    let silence = [Float](repeating: 0, count: tone.count)
    #expect(voices(left: tone, right: silence).allSatisfy { $0 == 0 })
    #expect(voices(left: silence, right: tone).allSatisfy { $0 == 0 })
}

@Test func theSameToneInBothChannelsReadsOneOnceTheReferenceHasIt() {
    let tone = periodicTone(count: 96000)
    let read = voices(left: tone, right: tone)
    // The gate opens at the first hop and rises with a time constant of 0.1 s.
    #expect(read.last.map { $0 > 0.999 } ?? false, "\(read.last ?? 0)")
    #expect(zip(read, read.dropFirst()).allSatisfy { $0 <= $1 })
}

@Test func shortCentredClicksAreDropped() {
    // A click of 3 ms of 1 kHz, the same in both channels, every quarter of a second: often enough
    // that the analysis never reads silent between them.
    var clicks = [Float](repeating: 0, count: 96000)
    for start in stride(from: 4800, to: clicks.count - 144, by: 12000) {
        for i in 0 ..< 144 {
            let envelope = 0.5 * (1 - cos(2 * Double.pi * Double(i) / 144))
            clicks[start + i] = Float(0.8 * envelope * sin(2 * Double.pi * 1000 * Double(i) / 48000))
        }
    }
    let extractor = FeatureExtractor(sampleRate: 48000)
    let read = voices(left: clicks, right: clicks, extractor: extractor)
    #expect(read.allSatisfy { $0 == 0 }, "\(read.max() ?? 0)")
    #expect(!extractor.take().isSilent)
}

@Test func silenceHasNoVoice() {
    let silence = [Float](repeating: 0, count: 96000)
    #expect(voices(left: silence, right: silence).allSatisfy { $0 == 0 })
}
