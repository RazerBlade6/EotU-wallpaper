import Darwin
import EyeCore
import Foundation
import Synchronization
import Testing

// MARK: Helpers

/// Writes `values` and returns how many were accepted.
@discardableResult
private func push(_ values: [Float], to ring: RingBuffer) -> Int {
    values.withUnsafeBufferPointer { ring.write($0) }
}

/// Reads up to `count` frames and returns what came out.
private func pull(_ count: Int, from ring: RingBuffer) -> [Float] {
    var out = [Float](repeating: -1, count: count)
    let read = out.withUnsafeMutableBufferPointer { ring.read(into: $0) }
    return Array(out.prefix(read))
}

/// `count` consecutive values from `start`.
private func run(from start: Int, count: Int) -> [Float] {
    (start ..< start + count).map(Float.init)
}

/// One call to a closure write's `fill`.
private struct Region: Equatable {
    var count: Int
    var offset: Int
}

/// Writes through the closure form, filling each frame with `base` plus its position in the write,
/// and returns the accepted count and the regions `fill` was given.
private func closureWrite(count: Int, base: Int, to ring: RingBuffer) -> (accepted: Int, regions: [Region]) {
    var regions: [Region] = []
    let accepted = ring.write(count: count) { destination, offset in
        regions.append(Region(count: destination.count, offset: offset))
        for i in destination.indices {
            destination[i] = Float(base + offset + i)
        }
    }
    return (accepted, regions)
}

// MARK: Basics

@Test func newBufferIsEmpty() {
    let ring = RingBuffer(capacity: 8)
    #expect(ring.capacity == 8)
    #expect(ring.availableToRead == 0)
    #expect(ring.droppedFrames == 0)
    #expect(pull(4, from: ring) == [])
}

@Test func defaultCapacityIs16384() {
    #expect(RingBuffer().capacity == 16_384)
}

@Test func samplesComeOutInOrder() {
    let ring = RingBuffer(capacity: 8)
    #expect(push([1, 2, 3], to: ring) == 3)
    #expect(push([4, 5], to: ring) == 2)
    #expect(ring.availableToRead == 5)
    #expect(pull(8, from: ring) == [1, 2, 3, 4, 5])
    #expect(ring.availableToRead == 0)
}

@Test func emptyWriteAndZeroLengthReadDoNothing() {
    let ring = RingBuffer(capacity: 8)
    #expect(push([], to: ring) == 0)
    #expect(ring.write(UnsafeBufferPointer(start: nil, count: 0)) == 0)
    #expect(ring.availableToRead == 0)

    push([1, 2, 3], to: ring)
    #expect(pull(0, from: ring) == [])
    #expect(ring.read(into: UnsafeMutableBufferPointer(start: nil, count: 0)) == 0)
    #expect(ring.availableToRead == 3)
    #expect(ring.droppedFrames == 0)
    #expect(pull(8, from: ring) == [1, 2, 3])
}

// MARK: Wrap-around

@Test func writeWrapsPastTheEnd() {
    let ring = RingBuffer(capacity: 8)
    #expect(push(run(from: 0, count: 6), to: ring) == 6)
    #expect(pull(6, from: ring) == run(from: 0, count: 6))
    #expect(push(run(from: 6, count: 6), to: ring) == 6)
    #expect(pull(6, from: ring) == run(from: 6, count: 6))
    #expect(ring.availableToRead == 0)
}

@Test func readWrapsPastTheEnd() {
    let ring = RingBuffer(capacity: 8)
    push(run(from: 0, count: 6), to: ring)
    #expect(pull(4, from: ring) == run(from: 0, count: 4))
    // Unread now runs from slot 4 to slot 1, across the end.
    #expect(push(run(from: 6, count: 4), to: ring) == 4)
    #expect(ring.availableToRead == 6)
    #expect(pull(6, from: ring) == run(from: 4, count: 6))
    #expect(ring.availableToRead == 0)
}

@Test func manyLapsKeepEverySampleInOrder() {
    let ring = RingBuffer(capacity: 16)
    var next = 0
    var mismatchedRounds = 0
    for _ in 0 ..< 1000 {
        let chunk = run(from: next, count: 5)
        let accepted = push(chunk, to: ring)
        let readBack = pull(5, from: ring)
        if accepted != 5 || readBack != chunk { mismatchedRounds += 1 }
        next += 5
    }
    #expect(mismatchedRounds == 0)
    #expect(ring.availableToRead == 0)
    #expect(ring.droppedFrames == 0)
}

// MARK: Full buffer

@Test func fillsToExactlyCapacity() {
    let ring = RingBuffer(capacity: 8)
    #expect(push(run(from: 0, count: 8), to: ring) == 8)
    #expect(ring.availableToRead == 8)
    #expect(ring.droppedFrames == 0)
    #expect(pull(8, from: ring) == run(from: 0, count: 8))
}

@Test func oversizedWriteKeepsTheFirstPart() {
    let ring = RingBuffer(capacity: 8)
    push([100, 101, 102], to: ring)
    #expect(push(run(from: 0, count: 9), to: ring) == 5)
    #expect(ring.droppedFrames == 4)
    #expect(ring.availableToRead == 8)
    #expect(pull(8, from: ring) == [100, 101, 102] + run(from: 0, count: 5))
}

@Test func writeWhenFullDropsEverythingAndKeepsContents() {
    let ring = RingBuffer(capacity: 8)
    push(run(from: 0, count: 8), to: ring)
    #expect(push([50, 51, 52], to: ring) == 0)
    #expect(ring.droppedFrames == 3)
    #expect(ring.availableToRead == 8)
    #expect(pull(8, from: ring) == run(from: 0, count: 8))

    #expect(push([60, 61], to: ring) == 2)
    #expect(pull(8, from: ring) == [60, 61])
    #expect(ring.droppedFrames == 3)
}

@Test func fullBufferStraddlingTheEnd() {
    let ring = RingBuffer(capacity: 8)
    push(run(from: 0, count: 5), to: ring)
    _ = pull(5, from: ring)
    // Filled from slot 5 round to slot 4.
    #expect(push(run(from: 10, count: 10), to: ring) == 8)
    #expect(ring.droppedFrames == 2)
    #expect(push([90], to: ring) == 0)
    #expect(ring.droppedFrames == 3)
    #expect(pull(8, from: ring) == run(from: 10, count: 8))

    #expect(push(run(from: 30, count: 8), to: ring) == 8)
    #expect(pull(8, from: ring) == run(from: 30, count: 8))
    #expect(ring.droppedFrames == 3)
}

// MARK: Partial reads

@Test func partialReadsLeaveTheRest() {
    let ring = RingBuffer(capacity: 16)
    push(run(from: 0, count: 10), to: ring)
    #expect(ring.availableToRead == 10)
    #expect(pull(3, from: ring) == run(from: 0, count: 3))
    #expect(ring.availableToRead == 7)
    #expect(pull(4, from: ring) == run(from: 3, count: 4))
    #expect(ring.availableToRead == 3)
    #expect(pull(16, from: ring) == run(from: 7, count: 3))
    #expect(ring.availableToRead == 0)
}

// MARK: discardAll

@Test func discardAllEmptiesTheBuffer() {
    let ring = RingBuffer(capacity: 8)
    #expect(ring.discardAll() == 0)

    push(run(from: 0, count: 6), to: ring)
    #expect(ring.discardAll() == 6)
    #expect(ring.availableToRead == 0)
    #expect(pull(8, from: ring) == [])
    #expect(ring.discardAll() == 0)

    // The next write starts at slot 6 and wraps.
    #expect(push(run(from: 20, count: 5), to: ring) == 5)
    #expect(pull(8, from: ring) == run(from: 20, count: 5))
    #expect(ring.droppedFrames == 0)
}

@Test func discardAllSkipsDataAcrossTheEnd() {
    let ring = RingBuffer(capacity: 8)
    push(run(from: 0, count: 6), to: ring)
    _ = pull(6, from: ring)
    push(run(from: 6, count: 8), to: ring)
    #expect(ring.discardAll() == 8)
    #expect(ring.availableToRead == 0)
    #expect(push(run(from: 40, count: 8), to: ring) == 8)
    #expect(pull(8, from: ring) == run(from: 40, count: 8))
}

// MARK: Closure write

@Test func closureWriteWithoutWrapFillsOnce() {
    let ring = RingBuffer(capacity: 8)
    let (accepted, regions) = closureWrite(count: 5, base: 100, to: ring)
    #expect(accepted == 5)
    #expect(regions == [Region(count: 5, offset: 0)])
    #expect(pull(8, from: ring) == run(from: 100, count: 5))
}

@Test func closureWriteAcrossTheEndFillsTwice() {
    let ring = RingBuffer(capacity: 8)
    push(run(from: 0, count: 6), to: ring)
    _ = pull(6, from: ring)
    let (accepted, regions) = closureWrite(count: 5, base: 100, to: ring)
    #expect(accepted == 5)
    #expect(regions == [Region(count: 2, offset: 0), Region(count: 3, offset: 2)])
    #expect(pull(8, from: ring) == run(from: 100, count: 5))
}

@Test func closureWriteThatDoesNotFitCoversOnlyThePrefix() {
    let ring = RingBuffer(capacity: 8)
    push(run(from: 0, count: 5), to: ring)
    let (accepted, regions) = closureWrite(count: 6, base: 100, to: ring)
    #expect(accepted == 3)
    #expect(regions == [Region(count: 3, offset: 0)])
    #expect(ring.droppedFrames == 3)
    #expect(pull(8, from: ring) == run(from: 0, count: 5) + run(from: 100, count: 3))
}

@Test func closureWriteThatWrapsAndDoesNotFit() {
    let ring = RingBuffer(capacity: 8)
    push(run(from: 0, count: 6), to: ring)
    _ = pull(4, from: ring)
    // Two unread frames in slots 4 and 5; six free from slot 6 round to slot 3.
    let (accepted, regions) = closureWrite(count: 9, base: 100, to: ring)
    #expect(accepted == 6)
    #expect(regions == [Region(count: 2, offset: 0), Region(count: 4, offset: 2)])
    #expect(ring.droppedFrames == 3)
    #expect(pull(8, from: ring) == [4, 5] + run(from: 100, count: 6))
}

@Test func closureWriteCallsNothingWhenNothingIsAccepted() {
    let ring = RingBuffer(capacity: 8)
    let zero = closureWrite(count: 0, base: 0, to: ring)
    #expect(zero.accepted == 0)
    #expect(zero.regions == [])
    let negative = closureWrite(count: -3, base: 0, to: ring)
    #expect(negative.accepted == 0)
    #expect(negative.regions == [])
    #expect(ring.droppedFrames == 0)
    #expect(ring.availableToRead == 0)

    push(run(from: 0, count: 8), to: ring)
    let full = closureWrite(count: 4, base: 100, to: ring)
    #expect(full.accepted == 0)
    #expect(full.regions == [])
    #expect(ring.droppedFrames == 4)
    #expect(pull(8, from: ring) == run(from: 0, count: 8))
}

// MARK: Two threads

/// What the writer thread reports back to the test.
private final class WriterReport: Sendable {
    /// Frames the writer offered and saw refused, each re-offered later.
    let refused = Atomic<UInt64>(0)
    let finished = Atomic<Bool>(false)
}

/// A writer thread pushes 0, 1, 2, … in irregular chunks, re-offering whatever part of a chunk was
/// refused; the reader drains in irregular chunks. Every value must arrive once and in order.
///
/// The writer offers whole chunks while the buffer is nearly full, so `droppedFrames` rises by
/// design. What is asserted is that it equals exactly the frames the writer saw refused: nothing is
/// counted as dropped that the writer did not later re-offer, and nothing refused went uncounted.
@Test func oneWriterAndOneReaderOnSeparateThreads() async {
    let total = 1 << 20  // Below 2^24, so every value is exact as a Float.
    let ring = RingBuffer(capacity: 1024)
    let report = WriterReport()

    let writer = Thread { [ring, report] in
        var chunkSizes = SplitMix64(state: 1)
        var chunk = [Float](repeating: 0, count: 700)
        var next = 0
        var refused: UInt64 = 0
        while next < total {
            let size = min(chunkSizes.chunk(upTo: 700), total - next)
            for i in 0 ..< size {
                chunk[i] = Float(next + i)
            }
            var sent = 0
            while sent < size {
                let accepted = chunk.withUnsafeBufferPointer { all in
                    ring.write(UnsafeBufferPointer(rebasing: all[sent ..< size]))
                }
                refused += UInt64(size - sent - accepted)
                sent += accepted
                if sent < size { sched_yield() }
            }
            next += size
        }
        report.refused.store(refused, ordering: .relaxed)
        report.finished.store(true, ordering: .releasing)
    }
    writer.start()

    var chunkSizes = SplitMix64(state: 2)
    var buffer = [Float](repeating: 0, count: 900)
    var expected = 0
    var mismatches = 0
    while expected < total {
        let size = chunkSizes.chunk(upTo: 900)
        let read = buffer.withUnsafeMutableBufferPointer { all in
            ring.read(into: UnsafeMutableBufferPointer(rebasing: all[0 ..< size]))
        }
        for i in 0 ..< read where buffer[i] != Float(expected + i) {
            mismatches += 1
        }
        expected += read
        if read == 0 {
            // Bounded: once the writer has finished and nothing is left, stop waiting.
            if report.finished.load(ordering: .acquiring) && ring.availableToRead == 0 { break }
            await Task.yield()
        }
    }

    #expect(expected == total)
    #expect(mismatches == 0)
    #expect(ring.availableToRead == 0)

    // The writer only finishes once every value is in, so wait for its report.
    while !report.finished.load(ordering: .acquiring) {
        await Task.yield()
    }
    #expect(ring.droppedFrames == report.refused.load(ordering: .relaxed))
}

// MARK: Stamps

/// The latest stamp as a plain pair, so it can be compared.
private func stamp(of ring: RingBuffer) -> [Double]? {
    ring.latestArrival.map { [Double($0.written), $0.time] }
}

@Test func stampedWritesKeepTheLatestStamp() {
    let ring = RingBuffer(capacity: 256)
    #expect(ring.latestArrival == nil)

    let hundred = [Float](repeating: 1, count: 100)
    hundred.withUnsafeBufferPointer { _ = ring.write($0, at: 5.0) }
    #expect(stamp(of: ring) == [100, 5.0])

    let fifty = [Float](repeating: 2, count: 50)
    fifty.withUnsafeBufferPointer { _ = ring.write($0, at: 5.5) }
    #expect(stamp(of: ring) == [150, 5.5])

    // Without a time the stamp is left as it was.
    push(run(from: 0, count: 10), to: ring)
    #expect(stamp(of: ring) == [150, 5.5])
}

@Test func theClosureWriteStampsToo() {
    let ring = RingBuffer(capacity: 8)
    let accepted = ring.write(count: 6, at: 2.25) { destination, _ in
        for i in destination.indices { destination[i] = 0 }
    }
    #expect(accepted == 6)
    #expect(stamp(of: ring) == [6, 2.25])
}

@Test func aWriteThatAcceptsNothingLeavesTheStamp() {
    let ring = RingBuffer(capacity: 8)
    run(from: 0, count: 8).withUnsafeBufferPointer { _ = ring.write($0, at: 1.0) }
    #expect(stamp(of: ring) == [8, 1.0])
    run(from: 8, count: 3).withUnsafeBufferPointer { _ = ring.write($0, at: 2.0) }
    #expect(ring.droppedFrames == 3)
    #expect(stamp(of: ring) == [8, 1.0])
    let none = ring.write(count: 4, at: 3.0) { _, _ in }
    #expect(none == 0)
    #expect(stamp(of: ring) == [8, 1.0])
}

@Test func totalReadCountsWhatIsReadAndDiscarded() {
    let ring = RingBuffer(capacity: 16)
    #expect(ring.totalRead == 0)
    push(run(from: 0, count: 10), to: ring)
    _ = pull(3, from: ring)
    #expect(ring.totalRead == 3)
    _ = pull(4, from: ring)
    #expect(ring.totalRead == 7)
    push(run(from: 10, count: 5), to: ring)
    ring.discardAll()
    #expect(ring.totalRead == 15)
    run(from: 0, count: 1).withUnsafeBufferPointer { _ = ring.write($0, at: 9.0) }
    #expect(ring.latestArrival?.written == 16)
}

@Test func theCountsRunPastTheCapacity() {
    let ring = RingBuffer(capacity: 8)
    var time = 0.0
    for round in 0 ..< 10 {
        time += 0.5
        run(from: round * 5, count: 5).withUnsafeBufferPointer { _ = ring.write($0, at: time) }
        _ = pull(5, from: ring)
    }
    #expect(stamp(of: ring) == [50, 5.0])
    #expect(ring.totalRead == 50)
    #expect(ring.droppedFrames == 0)
}

/// Tells the stamping writer to stop, and reports that it has.
private final class StampWriterFlags: Sendable {
    let stop = Atomic<Bool>(false)
    let finished = Atomic<Bool>(false)
}

/// A writer thread stamps every write with its `written` count divided by 1000 while this thread
/// reads the stamp 100 000 times: every reading must be one consistent pair.
@Test func theStampIsReadAsOneConsistentPair() async {
    let ring = RingBuffer(capacity: 1024)
    let flags = StampWriterFlags()

    let writer = Thread { [ring, flags] in
        var chunkSizes = SplitMix64(state: 3)
        var written: UInt64 = 0
        while !flags.stop.load(ordering: .relaxed) {
            let size = chunkSizes.chunk(upTo: 64)
            // The writer thread also empties the ring, so that every write fits whole and its stamp
            // is exactly the count it ends at. This thread touches only the stamp.
            ring.discardAll()
            written += UInt64(size)
            ring.write(count: size, at: Double(written) / 1000) { destination, _ in
                for i in destination.indices { destination[i] = 0 }
            }
        }
        flags.finished.store(true, ordering: .releasing)
    }
    writer.start()
    // Bounded by the writer, which stamps on its first pass.
    while ring.latestArrival == nil {
        await Task.yield()
    }

    var inconsistent = 0
    var seen = 0
    for _ in 0 ..< 100_000 {
        guard let arrival = ring.latestArrival else { continue }
        seen += 1
        if arrival.time != Double(arrival.written) / 1000 {
            inconsistent += 1
        }
    }
    flags.stop.store(true, ordering: .relaxed)
    while !flags.finished.load(ordering: .acquiring) {
        await Task.yield()
    }
    #expect(inconsistent == 0)
    #expect(seen > 0)
}
