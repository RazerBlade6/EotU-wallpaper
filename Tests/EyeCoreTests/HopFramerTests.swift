import EyeCore
import Testing

// MARK: Helpers

/// 0, 1, 2, … up to `count`. Every value is exact as a Float.
private func ramp(_ count: Int) -> [Float] {
    (0 ..< count).map(Float.init)
}

/// Appends `samples` in one call and returns the frames that came out.
private func append(_ samples: [Float], to framer: inout HopFramer) -> [[Float]] {
    var frames: [[Float]] = []
    samples.withUnsafeBufferPointer { buffer in
        framer.append(buffer) { frames.append(Array($0)) }
    }
    return frames
}

/// Appends `samples` in chunks of `chunkSize` and returns every frame that came out, in order.
private func append(_ samples: [Float], inChunksOf chunkSize: Int, to framer: inout HopFramer) -> [[Float]] {
    var frames: [[Float]] = []
    var start = 0
    while start < samples.count {
        let end = min(start + chunkSize, samples.count)
        frames += append(Array(samples[start ..< end]), to: &framer)
        start = end
    }
    return frames
}

/// The frames the rule says `samples` make: frame k is `samples[k * hop ..< k * hop + window]`.
private func expectedFrames(_ samples: [Float], window: Int, hop: Int) -> [[Float]] {
    stride(from: 0, through: samples.count - window, by: hop).map { Array(samples[$0 ..< $0 + window]) }
}

// MARK: Tests

@Test func defaultSizesAre2048And512() {
    let framer = HopFramer()
    #expect(framer.windowSize == 2048)
    #expect(framer.hopSize == 512)
}

@Test func noFrameUntilAFullWindow() {
    var framer = HopFramer()
    let samples = ramp(2048)
    #expect(append(Array(samples[0 ..< 2047]), to: &framer).isEmpty)
    let frames = append([samples[2047]], to: &framer)
    #expect(frames.count == 1)
    #expect(frames.first == samples)
}

@Test func oneLargeAppendCutsEveryFrame() {
    var framer = HopFramer()
    let samples = ramp(10_000)
    let frames = append(samples, to: &framer)
    #expect(frames.count == 16)
    for (k, frame) in frames.enumerated() {
        #expect(frame == Array(samples[k * 512 ..< k * 512 + 2048]))
    }
}

@Test func framesDoNotDependOnChunkSize() {
    let samples = ramp(10_000)
    var whole = HopFramer()
    let reference = append(samples, to: &whole)
    #expect(reference == expectedFrames(samples, window: 2048, hop: 512))
    for chunkSize in [1, 7, 480, 512, 4096] {
        var framer = HopFramer()
        #expect(append(samples, inChunksOf: chunkSize, to: &framer) == reference, "chunks of \(chunkSize)")
    }
}

@Test func resetNeedsAFullWindowAgain() {
    var framer = HopFramer()
    #expect(append(ramp(3000), to: &framer).count == 2)
    framer.reset()

    // Distinct from everything before the reset, so a stale sample would show.
    let after = (0 ..< 2048).map { Float(100_000 + $0) }
    #expect(append(Array(after[0 ..< 2047]), to: &framer).isEmpty)
    let frames = append([after[2047]], to: &framer)
    #expect(frames == [after])
}

@Test func smallCustomSizesFollowTheSameRule() {
    let samples = ramp(50)
    // 50 samples hold (50 - 8) / hop + 1 whole frames. Hop 8 is no overlap.
    for (hop, frameCount) in [(2, 22), (3, 15), (8, 6)] {
        var framer = HopFramer(windowSize: 8, hopSize: hop)
        #expect(framer.windowSize == 8)
        #expect(framer.hopSize == hop)
        let frames = append(samples, to: &framer)
        #expect(frames.count == frameCount, "hop \(hop)")
        for (k, frame) in frames.enumerated() {
            #expect(frame == Array(samples[k * hop ..< k * hop + 8]), "hop \(hop), frame \(k)")
        }

        var chunked = HopFramer(windowSize: 8, hopSize: hop)
        #expect(append(samples, inChunksOf: 3, to: &chunked) == frames, "hop \(hop), chunks of 3")
    }
}

@Test func emptyAppendDoesNothing() {
    var framer = HopFramer()
    #expect(append([], to: &framer).isEmpty)
    var calls = 0
    framer.append(UnsafeBufferPointer(start: nil, count: 0)) { _ in calls += 1 }
    #expect(calls == 0)

    // Still needs a full window, and empty appends partway through change nothing.
    let samples = ramp(2048)
    #expect(append(Array(samples[0 ..< 1000]), to: &framer).isEmpty)
    #expect(append([], to: &framer).isEmpty)
    #expect(append(Array(samples[1000 ..< 2047]), to: &framer).isEmpty)
    #expect(append([], to: &framer).isEmpty)
    #expect(append([samples[2047]], to: &framer) == [samples])
}

// MARK: Samples since the last frame

/// Appends `count` zeros in chunks of `chunkSize`.
private func appendZeros(_ count: Int, inChunksOf chunkSize: Int, to framer: inout HopFramer) {
    _ = append([Float](repeating: 0, count: count), inChunksOf: chunkSize, to: &framer)
}

@Test func samplesSinceLastFrameIsNilBeforeTheFirstFrame() {
    var framer = HopFramer()
    #expect(framer.samplesSinceLastFrame == nil)
    appendZeros(2047, inChunksOf: 2047, to: &framer)
    #expect(framer.samplesSinceLastFrame == nil)
    appendZeros(1, inChunksOf: 1, to: &framer)
    #expect(framer.samplesSinceLastFrame == 0)
    framer.reset()
    #expect(framer.samplesSinceLastFrame == nil)
}

@Test func samplesSinceLastFrameCountsFromTheLastFrame() {
    for chunkSize in [10_000, 1, 100, 333] {
        var framer = HopFramer()
        appendZeros(2047, inChunksOf: chunkSize, to: &framer)
        #expect(framer.samplesSinceLastFrame == nil)
        appendZeros(1, inChunksOf: chunkSize, to: &framer)
        #expect(framer.samplesSinceLastFrame == 0)
        appendZeros(100, inChunksOf: chunkSize, to: &framer)
        #expect(framer.samplesSinceLastFrame == 100)
        appendZeros(412, inChunksOf: chunkSize, to: &framer)
        #expect(framer.samplesSinceLastFrame == 0)
    }
}

@Test func samplesSinceLastFrameIsTheSameInOneCallOrMany() {
    for total in [2047, 2048, 2148, 2560] {
        var whole = HopFramer()
        appendZeros(total, inChunksOf: total, to: &whole)
        var pieces = HopFramer()
        appendZeros(total, inChunksOf: 37, to: &pieces)
        #expect(whole.samplesSinceLastFrame == pieces.samplesSinceLastFrame)
    }
    var framer = HopFramer()
    appendZeros(2148, inChunksOf: 2148, to: &framer)
    #expect(framer.samplesSinceLastFrame == 100)
    framer = HopFramer()
    appendZeros(2560, inChunksOf: 2560, to: &framer)
    #expect(framer.samplesSinceLastFrame == 0)
}

@Test func samplesToNextFrameCountsDownToEachFrame() {
    var framer = HopFramer()
    #expect(framer.samplesToNextFrame == 2048)
    appendZeros(2000, inChunksOf: 2000, to: &framer)
    #expect(framer.samplesToNextFrame == 48)
    var frames = 0
    let zeros = [Float](repeating: 0, count: 48)
    zeros.withUnsafeBufferPointer { framer.append($0) { _ in frames += 1 } }
    #expect(frames == 1)
    // After a frame only a hop is needed.
    #expect(framer.samplesToNextFrame == 512)
    appendZeros(511, inChunksOf: 100, to: &framer)
    #expect(framer.samplesToNextFrame == 1)
    framer.reset()
    #expect(framer.samplesToNextFrame == 2048)
}
