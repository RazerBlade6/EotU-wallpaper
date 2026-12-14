import Synchronization

/// A fixed-size queue of mono samples from the audio thread to the main thread.
///
/// The audio thread is the only writer and the main thread the only reader. Neither side ever
/// waits, locks or allocates: the writer runs on a real-time thread.
///
/// When the buffer is full the writer drops the newest frames: a write keeps as many of its first
/// frames as fit, counts the rest in `droppedFrames`, and never touches data the reader has yet to
/// read, so the two threads never use the same slot at once. A reader that sees `droppedFrames`
/// rise treats it as a break in the stream and discards what it holds rather than join the two
/// sides of the gap.
///
/// A write can be stamped with the time it arrived. The writer keeps the latest stamp, with the count
/// of frames written up to it, for the reader to read as one consistent pair in `latestArrival`.
///
/// `@unchecked Sendable` because the storage is a raw pointer. Sharing it is safe under the
/// one-writer, one-reader contract: the writer only ever touches free slots and the reader only
/// ever touches filled ones, and each hands slots to the other only by a releasing store of its
/// index that the other side loads with acquiring ordering.
public final class RingBuffer: @unchecked Sendable {
    /// The number of frames the buffer holds. Every slot is usable.
    public let capacity: Int

    private let storage: UnsafeMutablePointer<Float>
    /// `capacity - 1`, which maps an index to its slot since the capacity is a power of two.
    private let mask: UInt64
    /// Frames ever written and ever read. Neither wraps at the capacity; the fill level is their
    /// difference.
    private let writeIndex = Atomic<UInt64>(0)
    private let readIndex = Atomic<UInt64>(0)
    private let droppedCount = Atomic<UInt64>(0)
    /// The latest stamp, guarded by a sequence counter: odd while the writer is storing the pair, even
    /// otherwise, and 0 until the first stamp. The writer never waits on it; the reader retries.
    private let stampSequence = Atomic<UInt64>(0)
    private let stampWritten = Atomic<UInt64>(0)
    private let stampTime = Atomic<Double>(0)

    /// A buffer of `capacity` frames, all zero. The capacity must be a power of two.
    ///
    /// This is the only place the buffer allocates, so create it off the audio thread.
    public init(capacity: Int = 16_384) {
        precondition(capacity > 0 && capacity & (capacity - 1) == 0, "capacity must be a power of two")
        self.capacity = capacity
        mask = UInt64(capacity - 1)
        storage = .allocate(capacity: capacity)
        storage.initialize(repeating: 0, count: capacity)
    }

    deinit {
        storage.deinitialize(count: capacity)
        storage.deallocate()
    }

    // MARK: Writer

    /// Appends as many of `samples` as fit, from the front, and returns how many that was. The rest
    /// are dropped and counted in `droppedFrames`. With a `time`, in seconds, the write is stamped
    /// with it if it accepted anything.
    ///
    /// Audio thread only.
    @discardableResult
    public func write(_ samples: UnsafeBufferPointer<Float>, at time: Double? = nil) -> Int {
        guard let source = samples.baseAddress, !samples.isEmpty else { return 0 }
        return write(count: samples.count, at: time) { destination, offset in
            guard let target = destination.baseAddress else { return }
            target.update(from: source + offset, count: destination.count)
        }
    }

    /// Appends up to `count` frames that `fill` writes in place, and returns how many were accepted.
    /// Frames beyond what fits are dropped from the end and counted in `droppedFrames`.
    ///
    /// `fill` is called once for each contiguous stretch of storage to fill: once, or twice when the
    /// write wraps past the end, or not at all when nothing fits or `count` is not positive. It gets
    /// the stretch and how many frames of this write come before it; the stretches cover exactly the
    /// accepted frames. The reader sees none of them until `fill` has returned for every stretch.
    ///
    /// With a `time`, in seconds, a write that accepted anything is stamped with it: the stamp pairs
    /// the time with the count of frames ever written, this write's included.
    ///
    /// Audio thread only. `fill` must not allocate, lock or log either.
    @discardableResult
    public func write(
        count: Int,
        at time: Double? = nil,
        _ fill: (_ destination: UnsafeMutableBufferPointer<Float>, _ offset: Int) -> Void
    ) -> Int {
        guard count > 0 else { return 0 }
        // Acquiring: the reader has finished with every slot it has released.
        let read = readIndex.load(ordering: .acquiring)
        let written = writeIndex.load(ordering: .relaxed)
        let free = capacity - Int(written &- read)
        let accepted = min(count, free)
        if count > accepted {
            droppedCount.wrappingAdd(UInt64(count - accepted), ordering: .relaxed)
        }
        guard accepted > 0 else { return 0 }

        let start = Int(written & mask)
        let first = min(accepted, capacity - start)
        fill(UnsafeMutableBufferPointer(start: storage + start, count: first), 0)
        if accepted > first {
            fill(UnsafeMutableBufferPointer(start: storage, count: accepted - first), first)
        }
        // Releasing: a reader that sees the new index also sees the frames.
        let newIndex = written &+ UInt64(accepted)
        writeIndex.store(newIndex, ordering: .releasing)
        if let time {
            stamp(written: newIndex, time: time)
        }
        return accepted
    }

    /// Stores the pair under the sequence counter: odd while storing, even again after.
    private func stamp(written: UInt64, time: Double) {
        let sequence = stampSequence.load(ordering: .relaxed)
        stampSequence.store(sequence &+ 1, ordering: .relaxed)
        // Releasing: a reader that sees either new value also sees the sequence made odd.
        atomicMemoryFence(ordering: .releasing)
        stampWritten.store(written, ordering: .relaxed)
        stampTime.store(time, ordering: .relaxed)
        // Releasing: a reader that sees the sequence even again also sees both values.
        stampSequence.store(sequence &+ 2, ordering: .releasing)
    }

    // MARK: Reader

    /// Copies up to `destination.count` of the oldest unread frames into `destination`, in order,
    /// and returns how many were copied.
    ///
    /// Main thread only.
    public func read(into destination: UnsafeMutableBufferPointer<Float>) -> Int {
        guard let target = destination.baseAddress, !destination.isEmpty else { return 0 }
        // Acquiring: every frame the writer has published is visible.
        let written = writeIndex.load(ordering: .acquiring)
        let read = readIndex.load(ordering: .relaxed)
        let count = min(Int(written &- read), destination.count)
        guard count > 0 else { return 0 }

        let start = Int(read & mask)
        let first = min(count, capacity - start)
        target.update(from: storage + start, count: first)
        if count > first {
            (target + first).update(from: storage, count: count - first)
        }
        // Releasing: the writer reuses these slots only after the copy above.
        readIndex.store(read &+ UInt64(count), ordering: .releasing)
        return count
    }

    /// Skips every unread frame and returns how many there were.
    ///
    /// Main thread only.
    @discardableResult
    public func discardAll() -> Int {
        let written = writeIndex.load(ordering: .acquiring)
        let read = readIndex.load(ordering: .relaxed)
        readIndex.store(written, ordering: .releasing)
        return Int(written &- read)
    }

    /// Frames ever read or discarded: the same count as the `written` of `latestArrival`.
    ///
    /// Main thread only.
    public var totalRead: UInt64 {
        readIndex.load(ordering: .relaxed)
    }

    /// The latest stamp: the count of frames ever written up to and including the stamped write, and
    /// its time. `nil` before any write has been stamped, or if the writer kept changing it while it
    /// was read.
    ///
    /// Main thread only.
    public var latestArrival: (written: UInt64, time: Double)? {
        for _ in 0 ..< 8 {
            let before = stampSequence.load(ordering: .acquiring)
            guard before & 1 == 0 else { continue }
            guard before != 0 else { return nil }
            let written = stampWritten.load(ordering: .relaxed)
            let time = stampTime.load(ordering: .relaxed)
            // Acquiring: the second load of the sequence comes after the two values.
            atomicMemoryFence(ordering: .acquiring)
            if stampSequence.load(ordering: .relaxed) == before {
                return (written, time)
            }
        }
        return nil
    }

    /// The number of unread frames.
    ///
    /// On the main thread this is exact as a lower bound: the writer can only add to it. From
    /// anywhere else it is a snapshot that may already be out of date.
    public var availableToRead: Int {
        // The read index first: it never passes the write index, so loading the write index after it
        // keeps the difference from going negative when read from a third thread.
        let read = readIndex.load(ordering: .acquiring)
        let written = writeIndex.load(ordering: .acquiring)
        return Int(written &- read)
    }

    // MARK: Either thread

    /// The total number of frames refused because the buffer was full.
    public var droppedFrames: UInt64 {
        droppedCount.load(ordering: .relaxed)
    }
}
