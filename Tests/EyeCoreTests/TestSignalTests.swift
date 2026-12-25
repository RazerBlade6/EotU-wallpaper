import EyeCore
import Testing

// MARK: The signal

@Test func testSignalWrapsAroundTheLoop() {
    let period = TestSignal.period
    for n in stride(from: 0, to: period, by: 9973) {
        #expect(TestSignal.sample(at: n) == TestSignal.sample(at: n + period))
        #expect(TestSignal.sample(at: n) == TestSignal.sample(at: n - period))
    }
    #expect(TestSignal.sample(at: -1) == TestSignal.sample(at: period - 1))
}

@Test func testSignalIsSilentAtTheStartAndTheEnd() {
    // 0–4 s, and 31–32 s once the pad has faded out.
    #expect((0 ..< 192_000).allSatisfy { TestSignal.sample(at: $0) == 0 })
    #expect((1_488_000 ..< 1_536_000).allSatisfy { TestSignal.sample(at: $0) == 0 })
}

@Test(arguments: [1, 7, 512, 750, 4096])
func renderingInChunksGivesTheSamples(chunkSize: Int) {
    let start = 570_000
    let count = 48_000
    let expected = (start ..< start + count).map { TestSignal.sample(at: $0) }
    var rendered = [Float](repeating: .nan, count: count)
    rendered.withUnsafeMutableBufferPointer { buffer in
        var offset = 0
        while offset < count {
            let length = min(chunkSize, count - offset)
            TestSignal.render(from: start + offset, into: UnsafeMutableBufferPointer(rebasing: buffer[offset ..< offset + length]))
            offset += length
        }
    }
    #expect(rendered == expected)
}

@Test func testSignalPeakIsBelowFullScale() {
    var peak: Float = 0
    for n in 0 ..< TestSignal.period {
        peak = max(peak, abs(TestSignal.sample(at: n)))
    }
    // Reference: 0.6565501.
    #expect(peak > 0.6)
    #expect(peak < 0.7)
}

// MARK: Through the analysis

@Test func testSignalExercisesTheAnalysis() {
    let extractor = FeatureExtractor(sampleRate: 48000)
    let chunkSize = 512
    let loops = 3
    let chunk = UnsafeMutableBufferPointer<Float>.allocate(capacity: chunkSize)
    defer { chunk.deallocate() }

    /// What was read after one chunk: its loop, where it ended in that loop, and the features.
    struct Read {
        var loop: Int
        var position: Int
        var features: AudioFeatures
        var time: Double { Double(position) / 48000 }
    }
    var reads: [Read] = []
    var fed = 0
    for loop in 0 ..< loops {
        while fed < (loop + 1) * TestSignal.period {
            TestSignal.render(from: fed, into: chunk)
            extractor.process(UnsafeBufferPointer(chunk))
            fed += chunkSize
            reads.append(Read(loop: loop, position: fed - loop * TestSignal.period, features: extractor.take()))
        }
    }

    /// The mean of `value` over the reads in `loop` with `after < t <= upTo`.
    func mean(_ value: (AudioFeatures) -> Float, loop: Int, after start: Double, upTo end: Double) -> Double {
        let picked = reads.filter { $0.loop == loop && $0.time > start && $0.time <= end }
        return picked.map { Double(value($0.features)) }.reduce(0, +) / Double(picked.count)
    }

    for loop in 0 ..< loops {
        let inLoop = reads.filter { $0.loop == loop }

        // The kicks, from 12 s to 27.5 s; a beat is read up to a little after its kick.
        let beats = inLoop.filter { $0.features.beat > 0 }
        #expect(beats.count == 32, "loop \(loop)")
        #expect(beats.allSatisfy { 12 <= $0.time && $0.time < 28.1 }, "loop \(loop)")

        #expect(inLoop.first { $0.position == 192_000 }?.features.isSilent == true, "loop \(loop)")
        #expect(inLoop.allSatisfy { !(5 <= $0.time && $0.time <= 31) || !$0.features.isSilent }, "loop \(loop)")

        // Reference: 0.017 in the groove and 0.834 in the loud passage.
        let grooveDrama = inLoop.first { $0.position == 576_000 }?.features.drama ?? .nan
        let loudDrama = inLoop.first { $0.position == 1_344_000 }?.features.drama ?? .nan
        #expect(grooveDrama < 0.1, "loop \(loop)")
        #expect(loudDrama > 0.7, "loop \(loop)")

        // Reference: bass 0.833, high 0.437, level 0.896 in the loud passage; no bass in the intro.
        #expect(mean(\.ownBass, loop: loop, after: 20, upTo: 28) > 0.6, "loop \(loop)")
        #expect(mean(\.high, loop: loop, after: 20, upTo: 28) > 0.3, "loop \(loop)")
        #expect(mean(\.level, loop: loop, after: 20, upTo: 28) > 0.8, "loop \(loop)")
        #expect(mean(\.bass, loop: loop, after: 4, upTo: 12) < 0.05, "loop \(loop)")

        // Not in the first loop: the normaliser has heard nothing louder than the intro yet, so it
        // reads the intro as loud (0.83). From the second loop on it has heard the loud passage.
        if loop > 0 {
            // Reference: 0.195.
            #expect(mean(\.level, loop: loop, after: 4, upTo: 12) < 0.4, "loop \(loop)")
        }
    }
}
