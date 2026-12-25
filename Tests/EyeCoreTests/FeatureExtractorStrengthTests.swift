import EyeCore
import Foundation
import Testing

// The bass and the beats are read against the loudness of the whole track, so that how strong they
// are follows how strong they are in the music.

private let sampleRate = 48000.0

/// Ten seconds of a guitar-like part at 400 Hz, plucked twice a second at amplitude 0.4, with a
/// `low` Hz hit at each pluck, at amplitude `amplitude`, that fades in 80 ms.
private func track(lowAmplitude amplitude: Double, low: Double = 60, gain: Double = 1) -> [Float] {
    (0 ..< 480_000).map { i in
        let t = Double(i) / sampleRate
        let since = t.truncatingRemainder(dividingBy: 0.5)
        let pluck = 0.4 * exp(-since / 0.3) * sin(2 * Double.pi * 400 * t)
        let hit = amplitude * exp(-since / 0.08) * sin(2 * Double.pi * low * since)
        return Float(gain * (pluck + hit))
    }
}

/// What the analysis reads on every hop of `samples` after the first two seconds.
private func read(_ samples: [Float]) -> [AudioFeatures] {
    let extractor = FeatureExtractor(sampleRate: sampleRate)
    var hops: [AudioFeatures] = []
    samples.withUnsafeBufferPointer { all in
        for start in stride(from: 0, to: all.count - 511, by: 512) {
            extractor.process(UnsafeBufferPointer(rebasing: all[start ..< start + 512]))
            let features = extractor.take()
            if start >= 96000 { hops.append(features) }
        }
    }
    return hops
}

private func peak(_ hops: [AudioFeatures], _ value: KeyPath<AudioFeatures, Float>) -> Float {
    hops.map { $0[keyPath: value] }.max() ?? 0
}

@Test func aTrackWithFaintBassHasNeitherBassNorBeats() {
    // The low hits are 20 dB under the plucks: the body of a guitar, not a bass.
    let hops = read(track(lowAmplitude: 0.04))
    #expect(peak(hops, \.beat) == 0)
    #expect(peak(hops, \.bass) < 0.05, "\(peak(hops, \.bass))")

    // Against its own peak the same bass still moves, for the colour, and the drama still builds.
    #expect(peak(hops, \.ownBass) > 0.5, "\(peak(hops, \.ownBass))")
    #expect(peak(hops, \.drama) > 0.1, "\(peak(hops, \.drama))")
}

@Test func aTrackWithStrongBassHasBothStrong() {
    let hops = read(track(lowAmplitude: 0.8))
    #expect(peak(hops, \.beat) > 0.9, "\(peak(hops, \.beat))")
    // Under 1: a hit this short is over before the envelope has risen all the way.
    #expect(peak(hops, \.bass) > 0.8, "\(peak(hops, \.bass))")
    #expect(hops.filter { $0.beat > 0 }.count == 16)
}

@Test func theBassAndTheBeatsGrowWithTheBassInTheMusic() {
    let runs = [0.1, 0.15, 0.2, 0.3].map { read(track(lowAmplitude: $0)) }
    for (weaker, stronger) in zip(runs, runs.dropFirst()) {
        #expect(peak(stronger, \.bass) > peak(weaker, \.bass) + 0.05)
        #expect(peak(stronger, \.beat) > peak(weaker, \.beat) + 0.05)
    }
}

@Test func theStrengthOfTheBassDoesNotDependOnTheVolume() {
    let loud = read(track(lowAmplitude: 0.3))
    let quiet = read(track(lowAmplitude: 0.3, gain: 0.1))
    #expect(loud.count == quiet.count)
    for (hop, (a, b)) in zip(loud, quiet).enumerated() {
        #expect(abs(a.bass - b.bass) < 0.001, "hop \(hop): bass")
        #expect(abs(a.beat - b.beat) < 0.001, "hop \(hop): beat")
    }
}
