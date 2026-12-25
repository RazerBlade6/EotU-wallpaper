import EyeCore
import Foundation
import Testing

// MARK: Tolerances

/// A beat strength or a drama value, 0 ... 1: covers Float rounding between runs at different volumes.
private let valueTolerance: Float = 0.001

// MARK: Signals

private let sampleRate = 48000.0

/// A kick: its start in seconds and its amplitude relative to the track's.
private typealias Kick = (time: Double, scale: Double)

/// Decaying sine kicks over a steady sine bed, made in Double and rounded to Float.
private func kickTrack(
    duration: Double,
    kicks: [Kick],
    amplitude: Double = 0.3,
    frequency: Double = 60,
    decay: Double = 0.08,
    bed: Double = 0.4,
    bedFrequency: Double = 1000,
    gain: Double = 1
) -> [Float] {
    let n = Int(duration * sampleRate)
    var samples = [Double](repeating: 0, count: n)
    for kick in kicks {
        let i0 = Int((kick.time * sampleRate).rounded())
        for i in i0 ..< min(n, i0 + 28800) {
            let t = Double(i - i0) / sampleRate
            samples[i] += amplitude * kick.scale * exp(-t / decay) * sin(2 * Double.pi * frequency * t)
        }
    }
    for i in 0 ..< n {
        samples[i] += bed * sin(2 * Double.pi * bedFrequency * Double(i) / sampleRate)
    }
    return samples.map { Float(gain * $0) }
}

/// `count` samples of a full-scale sine.
private func sine(_ frequency: Double, count: Int) -> [Float] {
    (0 ..< count).map { j in Float(sin(2 * Double.pi * frequency * Double(j) / sampleRate)) }
}

/// Kicks at `0.25 + k * period`, for `k` in `0 ..< count`.
private func evenKicks(period: Double, count: Int, scale: (Int) -> Double = { _ in 1 }) -> [Kick] {
    (0 ..< count).map { k in (0.25 + Double(k) * period, scale(k)) }
}

/// 120 BPM for 10 s: 19 kicks.
private func track120() -> [Float] {
    kickTrack(duration: 10, kicks: evenKicks(period: 0.5, count: 19))
}

// MARK: Reading

/// Feeds `samples` in 512-sample chunks to `extractor` and reads after every chunk that adds a hop:
/// entry `f` is what was read after the extractor's `f`-th hop from here. A 512-sample chunk never
/// completes more than one hop.
private func read(
    _ samples: [Float],
    with extractor: FeatureExtractor = FeatureExtractor(sampleRate: sampleRate)
) -> [AudioFeatures] {
    let first = extractor.hopCount
    var hops: [AudioFeatures] = []
    feed(samples, to: extractor, inChunksOf: 512) {
        if first + hops.count < extractor.hopCount {
            hops.append(extractor.take())
        }
        #expect(first + hops.count == extractor.hopCount)
    }
    return hops
}

/// Feeds `samples` in chunks of `chunkSize`, calling `afterChunk` after each.
private func feed(
    _ samples: [Float],
    to extractor: FeatureExtractor,
    inChunksOf chunkSize: Int,
    afterChunk: () -> Void = {}
) {
    samples.withUnsafeBufferPointer { all in
        var start = 0
        while start < all.count {
            let end = min(start + chunkSize, all.count)
            extractor.process(UnsafeBufferPointer(rebasing: all[start ..< end]))
            afterChunk()
            start = end
        }
    }
}

/// The hops whose beat is above 0.
private func beatHops(_ hops: [AudioFeatures]) -> [Int] {
    hops.indices.filter { hops[$0].beat > 0 }
}

/// The sample a beat on hop `f` is reported at: the end of the frame that confirmed it.
private func reportedAt(_ hop: Int) -> Int {
    512 * hop + 2048
}

/// The first sample of a kick.
private func onset(_ kick: Kick) -> Int {
    Int((kick.time * sampleRate).rounded())
}

/// The beat hops reported within `window` samples after `onset`.
private func beats(_ hops: [AudioFeatures], within window: Int, of onset: Int) -> [Int] {
    beatHops(hops).filter { onset < reportedAt($0) && reportedAt($0) <= onset + window }
}

/// Checks that there is one beat hop per kick, each within `window` samples of its kick. Returns the
/// beat hop of each kick, or nil where the check failed.
@discardableResult
private func expectOneBeatPerKick(
    _ hops: [AudioFeatures],
    _ kicks: [Kick],
    within window: Int,
    sourceLocation: SourceLocation = #_sourceLocation
) -> [Int?] {
    #expect(beatHops(hops).count == kicks.count, "beat hops \(beatHops(hops))", sourceLocation: sourceLocation)
    return kicks.map { kick in
        let found = beats(hops, within: window, of: onset(kick))
        #expect(found.count == 1, "kick at \(kick.time) s: beats on hops \(found)", sourceLocation: sourceLocation)
        return found.count == 1 ? found[0] : nil
    }
}

// MARK: Beats

@Test(arguments: [(90.0, 14), (120.0, 19), (150.0, 23)])
func oneBeatPerKickAtEachTempo(bpm: Double, kickCount: Int) {
    let period = 60 / bpm
    let kicks = evenKicks(period: period, count: Int(9.5 / period))
    #expect(kicks.count == kickCount)
    // The bed is well under the kicks, so that they are full beats in the music.
    let hops = read(kickTrack(duration: 10, kicks: kicks, bed: 0.1))
    #expect(hops.count == 934)
    expectOneBeatPerKick(hops, kicks, within: 2304)
    for hop in beatHops(hops) {
        #expect(hops[hop].beat >= 0.9, "hop \(hop): \(hops[hop].beat)")
    }
}

@Test func weakKicksGiveWeakerBeats() {
    let kicks = evenKicks(period: 0.5, count: 19) { $0 % 2 == 0 ? 1 : 0.5 }
    let hops = read(kickTrack(duration: 10, kicks: kicks, bed: 0.1))
    let found = expectOneBeatPerKick(hops, kicks, within: 2304)
    for (k, hop) in found.enumerated() {
        guard let hop else { continue }
        let strength = hops[hop].beat
        if k % 2 == 0 {
            #expect(strength >= 0.9, "strong kick \(k): \(strength)")
        } else {
            #expect(strength >= 0.45 && strength <= 0.62, "weak kick \(k): \(strength)")
        }
    }
}

@Test(arguments: [(0.06, 2), (0.13, 2), (0.25, 2), (0.35, 3), (0.45, 3)])
func closeHitsMergeWithinTheLeastGap(gap: Double, beatCount: Int) {
    let kicks: [Kick] = [(0.25, 1), (1.25, 1), (1.25 + gap, 1)]
    let hops = read(kickTrack(duration: 2.5, kicks: kicks, decay: 0.02))
    #expect(beatHops(hops).count == beatCount, "beat hops \(beatHops(hops))")
}

@Test(arguments: [(70.0, 45.0), (55.0, 110.0)])
func kicksStandOutOverASustainedBassNote(frequency: Double, bedFrequency: Double) {
    let kicks = evenKicks(period: 0.5, count: 19)
    let samples = kickTrack(duration: 10, kicks: kicks, frequency: frequency, bed: 0.2, bedFrequency: bedFrequency)
    let hops = read(samples)
    expectOneBeatPerKick(hops, kicks, within: 24000)
    for hop in beatHops(hops) {
        #expect(hops[hop].beat >= 0.6, "hop \(hop): \(hops[hop].beat)")
    }
}

@Test(arguments: [50.0, 100.0, 1000.0])
func aSteadyToneNeverBeats(frequency: Double) {
    let hops = read(sine(frequency, count: 5 * 48000))
    #expect(beatHops(hops).isEmpty, "beat hops \(beatHops(hops))")
    for (hop, features) in hops.enumerated() {
        #expect(features.drama == 0, "hop \(hop): drama \(features.drama)")
    }
}

@Test func aToneAfterSilenceBeatsOnce() {
    let samples = [Float](repeating: 0, count: 24000) + sine(100, count: 96000)
    let hops = read(samples)
    #expect(beatHops(hops).count == 1, "beat hops \(beatHops(hops))")
    #expect(beats(hops, within: 2304, of: 24000).count == 1)
}

@Test func silenceReadsSilent() {
    let hops = read([Float](repeating: 0, count: 96000))
    #expect(!hops.isEmpty)
    for (hop, features) in hops.enumerated() {
        #expect(features == .silent, "hop \(hop): \(features)")
    }
}

@Test func aBreakInTheStreamIsNotABeat() {
    let samples = sine(100, count: 60000)
    let extractor = FeatureExtractor(sampleRate: sampleRate)
    var hops = read(Array(samples[0 ..< 23552]), with: extractor)
    extractor.reset()
    hops += read(Array(samples[30000 ..< 54576]), with: extractor)
    #expect(hops.count == extractor.hopCount)
    #expect(beatHops(hops).isEmpty, "beat hops \(beatHops(hops))")
}

// MARK: Volume and drama

@Test func beatsAndDramaDoNotDependOnTheVolume() {
    let kicks = evenKicks(period: 0.5, count: 19) { $0 % 3 == 0 ? 0.6 : 1 }
    let runs = [1.0, 0.3, 0.1].map { gain in
        read(kickTrack(duration: 10, kicks: kicks, gain: gain))
    }
    for run in runs {
        #expect(beatHops(run).count == 19, "beat hops \(beatHops(run))")
    }
    let reference = runs[0]
    for run in runs.dropFirst() {
        #expect(beatHops(run) == beatHops(reference))
        #expect(run.count == reference.count)
        for hop in 0 ..< min(run.count, reference.count) {
            #expect(abs(run[hop].beat - reference[hop].beat) < valueTolerance, "hop \(hop): beat")
            #expect(abs(run[hop].drama - reference[hop].drama) < valueTolerance, "hop \(hop): drama")
        }
    }
}

@Test func dramaBuildsOverAKickTrackAndFadesAfterIt() {
    let steady = read(track120())
    #expect(steady.count == 934)
    if steady.count == 934 {
        #expect(steady[187].drama > 0.4 && steady[187].drama < 0.6, "hop 187: \(steady[187].drama)")
        #expect(steady[928].drama > 0.8, "hop 928: \(steady[928].drama)")
    }

    let hops = read(kickTrack(duration: 14, kicks: evenKicks(period: 0.5, count: 12)))
    #expect(beatHops(hops).count == 12, "beat hops \(beatHops(hops))")
    let peak = hops.map(\.drama).max() ?? 0
    #expect(peak > 0.8, "peak \(peak)")
    #expect(hops.count > 1303)
    if hops.count > 1303 {
        #expect(hops[1303].drama < 0.3, "hop 1303: \(hops[1303].drama)")
    }
}

// MARK: Reads

@Test func aNewExtractorReadsSilent() {
    let extractor = FeatureExtractor(sampleRate: sampleRate)
    #expect(extractor.take() == .silent)
    #expect(extractor.hopCount == 0)
}

@Test func aReadKeepsTheStrongestBeatSinceTheLastRead() {
    let samples = track120()
    let a = FeatureExtractor(sampleRate: sampleRate)
    let b = FeatureExtractor(sampleRate: sampleRate)
    var everyHop: [AudioFeatures] = []
    var sparse: [(hop: Int, features: AudioFeatures)] = []

    samples.withUnsafeBufferPointer { all in
        var start = 0
        while start < all.count {
            let chunk = UnsafeBufferPointer(rebasing: all[start ..< min(start + 512, all.count)])
            let before = a.hopCount
            a.process(chunk)
            if a.hopCount > before {
                let features = a.take()
                everyHop.append(features)
                var again = features
                again.beat = 0
                #expect(a.take() == again, "hop \(a.hopCount - 1): a second read")
            }
            let beforeB = b.hopCount
            b.process(chunk)
            if b.hopCount > beforeB, b.hopCount % 47 == 0 {
                let features = b.take()
                sparse.append((b.hopCount - 1, features))
                var again = features
                again.beat = 0
                #expect(b.take() == again, "hop \(b.hopCount - 1): a second read")
            }
            start += 512
        }
    }
    #expect(everyHop.count == 934)
    #expect(sparse.count == 934 / 47)

    var previous = -1
    for (hop, features) in sparse {
        let strongest = everyHop[(previous + 1) ... hop].map(\.beat).max() ?? 0
        var expected = everyHop[hop]
        expected.beat = strongest
        #expect(features == expected, "read after hop \(hop)")
        previous = hop
    }
}

@Test func theChunkSizeDoesNotMatter() {
    let samples = track120()
    let results = [samples.count, 480, 512, 4096].map { chunkSize in
        let extractor = FeatureExtractor(sampleRate: sampleRate)
        feed(samples, to: extractor, inChunksOf: chunkSize)
        return (extractor.hopCount, extractor.take())
    }
    for (hopCount, features) in results {
        #expect(hopCount == 934)
        #expect(features == results[0].1)
    }
}
