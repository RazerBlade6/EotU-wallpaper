import EyeCore
import Foundation
import Testing

// MARK: Signals

private let sampleRate = 48000.0

/// `count` samples of a sine of `amplitude`, made in Double and rounded to Float.
private func sine(_ frequency: Double, count: Int, amplitude: Double = 0.5) -> [Float] {
    (0 ..< count).map { n in Float(amplitude * sin(2 * Double.pi * frequency * Double(n) / sampleRate)) }
}

/// A stereo mix: a centred tone at 700 Hz, a louder tone at 1900 Hz in the left channel only and
/// kicks in the centre, given as its mono and side signals.
private func stereoMix(seconds: Double) -> (mono: [Float], side: [Float]) {
    let count = Int(seconds * sampleRate)
    let centre = sine(700, count: count, amplitude: 0.3)
    let left = sine(1900, count: count, amplitude: 0.6)
    var kicks = [Float](repeating: 0, count: count)
    for start in stride(from: 12000, to: count, by: 24000) {
        for i in start ..< min(count, start + 14400) {
            let t = Double(i - start) / sampleRate
            kicks[i] = Float(0.3 * exp(-t / 0.08) * sin(2 * Double.pi * 60 * t))
        }
    }
    // Left = centre + kick + left-only; right = centre + kick.
    let mono = (0 ..< count).map { centre[$0] + kicks[$0] + 0.5 * left[$0] }
    let side = left.map { 0.5 * $0 }
    return (mono, side)
}

/// Feeds `mono`, and `side` if given, in chunks of 512, setting the confidence before each chunk to
/// `confidence(chunk)`, and returns what was read after each chunk that completed a hop.
private func read(
    mono: [Float],
    side: [Float]?,
    extractor: FeatureExtractor = FeatureExtractor(sampleRate: sampleRate),
    confidence: (Int) -> Float = { _ in 0 }
) -> [AudioFeatures] {
    var hops: [AudioFeatures] = []
    var chunk = 0
    var start = 0
    while start < mono.count {
        let range = start ..< min(start + 512, mono.count)
        extractor.voiceConfidence = confidence(chunk)
        let before = extractor.hopCount
        mono.withUnsafeBufferPointer { mono in
            if let side {
                side.withUnsafeBufferPointer { side in
                    extractor.process(
                        UnsafeBufferPointer(rebasing: mono[range]),
                        side: UnsafeBufferPointer(rebasing: side[range])
                    )
                }
            } else {
                extractor.process(UnsafeBufferPointer(rebasing: mono[range]))
            }
        }
        if extractor.hopCount > before {
            hops.append(extractor.take())
        }
        chunk += 1
        start = range.upperBound
    }
    return hops
}

/// The features without the voice and the classifier's confidence.
private func withoutVoice(_ features: AudioFeatures) -> AudioFeatures {
    var copy = features
    copy.voice = 0
    copy.singing = 0
    return copy
}

// MARK: Tests

@Test func theVoiceIsTheCentreTimesTheGate() {
    let (mono, side) = stereoMix(seconds: 9)
    // No singing for a second, then singing, then only enough to keep the gate open, then none, so
    // that the gate closes 2.5 s later and its output fades.
    let confidence: (Int) -> Float = { chunk in
        switch chunk {
        case ..<94: 0.02
        case ..<188: 0.8
        case ..<375: 0.12
        default: 0
        }
    }
    let hops = read(mono: mono, side: side, confidence: confidence)

    // The same analysis built from its parts, hop by hop.
    let configuration = FeatureExtractor.Configuration()
    let hopDuration = 512 / sampleRate
    var monoFramer = HopFramer()
    var sideFramer = HopFramer()
    let monoAnalyzer = SpectrumAnalyzer(sampleRate: sampleRate)
    let sideAnalyzer = SpectrumAnalyzer(sampleRate: sampleRate)
    var normalizer = Normalizer(hopDuration: hopDuration)
    var band = VoiceBand(
        sampleRate: sampleRate, windowSize: 2048, hopDuration: hopDuration,
        referenceHalfLife: configuration.normalizer.referenceHalfLife, window: configuration.normalizer.window
    )
    var gate = VoiceGate(hopDuration: hopDuration)
    var monoFrames: [[Float]] = []
    var sideFrames: [[Float]] = []
    mono.withUnsafeBufferPointer { monoFramer.append($0) { monoFrames.append(Array($0)) } }
    side.withUnsafeBufferPointer { sideFramer.append($0) { sideFrames.append(Array($0)) } }
    #expect(monoFrames.count == hops.count)
    #expect(sideFrames.count == hops.count)

    var sawOpen = false
    var sawPartial = false
    for hop in 0 ..< min(hops.count, monoFrames.count) {
        let features = monoFrames[hop].withUnsafeBufferPointer { monoAnalyzer.analyze($0) }
        let isSilent = normalizer.process(features).isSilent
        _ = sideFrames[hop].withUnsafeBufferPointer { sideAnalyzer.analyze($0) }
        let centre = monoAnalyzer.withPowerSpectrum { mid in
            sideAnalyzer.withPowerSpectrum { side in band.process(mid: mid, side: side, isSilent: isSilent) }
        }
        // Hop `hop` ends with chunk `hop + 3`, whose confidence it was given.
        let open = gate.process(confidence: isSilent ? 0 : confidence(hop + 3))
        #expect(hops[hop].voice == centre * open, "hop \(hop)")
        #expect(hops[hop].singing == confidence(hop + 3), "hop \(hop)")
        sawOpen = sawOpen || open > 0.99
        sawPartial = sawPartial || (centre > 0.05 && centre < 0.95)
    }
    #expect(sawOpen)
    #expect(sawPartial)
    #expect(hops.contains { $0.voice > 0.5 })
    #expect(hops.last.map { $0.voice < 1e-3 } ?? false, "\(hops.last?.voice ?? -1)")
}

@Test func withTheVoiceOffItReadsZero() {
    let (mono, side) = stereoMix(seconds: 3)
    let extractor = FeatureExtractor(sampleRate: sampleRate)
    extractor.isVoiceEnabled = false
    let off = read(mono: mono, side: side, extractor: extractor) { _ in 1 }
    #expect(off.allSatisfy { $0.voice == 0 && $0.singing == 0 })

    // Turned back on, the gate starts closed and opens with the next hop's confidence.
    extractor.isVoiceEnabled = true
    let on = read(mono: mono, side: side, extractor: extractor) { _ in 1 }
    #expect(on.first.map { $0.voice > 0 && $0.voice < 0.2 } ?? false, "\(on.first?.voice ?? -1)")
    #expect(on.last.map { $0.voice > 0.3 } ?? false)
    #expect(on.allSatisfy { $0.singing == 1 })

    // Turned off between hops, the next read is already without the voice.
    extractor.isVoiceEnabled = false
    let read = extractor.take()
    #expect(read.voice == 0)
    #expect(read.singing == 0)
}

@Test func silentHopsCloseTheGate() {
    let (mono, side) = stereoMix(seconds: 2)
    let silence = [Float](repeating: 0, count: Int(6 * sampleRate))

    // Open, then six seconds of silence with the confidence still high, then sound with only enough
    // confidence to keep an open gate open: it stays shut, and what is left of its output fades.
    let extractor = FeatureExtractor(sampleRate: sampleRate)
    let opened = read(mono: mono, side: side, extractor: extractor) { _ in 1 }
    #expect(opened.last.map { $0.voice > 0.3 } ?? false)
    let quiet = read(mono: silence, side: silence, extractor: extractor) { _ in 1 }
    #expect(quiet.suffix(200).allSatisfy { $0.isSilent && $0.voice == 0 })
    let after = read(mono: mono, side: side, extractor: extractor) { _ in 0.15 }
    #expect(after.allSatisfy { $0.voice < 1e-4 }, "\(after.map(\.voice).max() ?? 0)")

    // Without the silence it would have stayed open.
    let twin = FeatureExtractor(sampleRate: sampleRate)
    _ = read(mono: mono, side: side, extractor: twin) { _ in 1 }
    let held = read(mono: mono, side: side, extractor: twin) { _ in 0.15 }
    #expect(held.allSatisfy { $0.voice > 0.3 }, "\(held.map(\.voice).min() ?? 0)")
}

@Test func theSideChangesNothingButTheVoice() {
    let (mono, side) = stereoMix(seconds: 5)
    let noisySide = (0 ..< side.count).map { n in side[n] + Float(0.2 * sin(Double(n) * 0.37)) }

    for confidence: Float in [0, 1] {
        let without = read(mono: mono, side: nil) { _ in confidence }
        let with = read(mono: mono, side: side) { _ in confidence }
        let noisy = read(mono: mono, side: noisySide) { _ in confidence }
        #expect(without.count == with.count)
        #expect(without.count == noisy.count)
        #expect(without.map(withoutVoice) == with.map(withoutVoice))
        #expect(without.map(withoutVoice) == noisy.map(withoutVoice))
        if confidence == 0 {
            // A closed gate lets nothing through, whatever the side.
            #expect(with.allSatisfy { $0.voice == 0 })
            #expect(without == with)
        } else {
            #expect(with.map(\.voice) != noisy.map(\.voice))
        }
    }
}

@Test func theSideCanComeInChunksOfAnySize() {
    let (mono, side) = stereoMix(seconds: 3)
    let results = [mono.count, 480, 512, 4096, 7].map { chunkSize in
        let extractor = FeatureExtractor(sampleRate: sampleRate)
        extractor.voiceConfidence = 1
        mono.withUnsafeBufferPointer { mono in
            side.withUnsafeBufferPointer { side in
                var start = 0
                while start < mono.count {
                    let range = start ..< min(start + chunkSize, mono.count)
                    extractor.process(
                        UnsafeBufferPointer(rebasing: mono[range]),
                        side: UnsafeBufferPointer(rebasing: side[range])
                    )
                    start = range.upperBound
                }
            }
        }
        return (extractor.hopCount, extractor.take())
    }
    for (hopCount, features) in results {
        #expect(hopCount == results[0].0)
        #expect(features == results[0].1)
    }
    #expect(results[0].1.voice > 0)
}

@Test func theConfigurationCarriesTheGateAndTheWindow() {
    let configuration = FeatureExtractor.Configuration()
    #expect(configuration.voiceGate == VoiceGate.Configuration())
    #expect(configuration.voiceWindow == 1.0)
    #expect(AudioFeatures.silent.voice == 0)
    #expect(AudioFeatures.silent.singing == 0)
}
