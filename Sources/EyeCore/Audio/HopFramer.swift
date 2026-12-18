/// Cuts a stream of mono samples into overlapping frames for the analyser.
///
/// Numbering the samples appended since creation, or since the last `reset()`, from 0, frame k is
/// samples `k * hopSize ..< k * hopSize + windowSize`. There is no zero padding: nothing comes out
/// until `windowSize` real samples have arrived.
///
/// The storage is allocated once, in `init`, so appending never allocates.
public struct HopFramer: Sendable {
    public let windowSize: Int
    public let hopSize: Int

    /// The samples of the frame being filled, from the front.
    private var buffer: [Float]
    private var filled = 0
    /// Whether a frame has been handed out since creation or the last `reset()`.
    private var hasFramed = false

    /// A framer for frames of `windowSize` samples that start `hopSize` samples apart.
    public init(windowSize: Int = 2048, hopSize: Int = 512) {
        precondition(windowSize > 0, "windowSize must be positive")
        precondition(hopSize > 0, "hopSize must be positive")
        precondition(hopSize <= windowSize, "hopSize must not exceed windowSize")
        self.windowSize = windowSize
        self.hopSize = hopSize
        buffer = [Float](repeating: 0, count: windowSize)
    }

    /// How many samples have been appended since the last frame was handed out; `nil` if none has
    /// been since creation or the last `reset()`.
    public var samplesSinceLastFrame: Int? {
        // After a frame the overlap is kept, so what is buffered beyond it came after that frame.
        hasFramed ? filled - (windowSize - hopSize) : nil
    }

    /// How many more samples complete the next frame: from 1 to `windowSize`.
    public var samplesToNextFrame: Int {
        windowSize - filled
    }

    /// Adds `samples` to the stream and calls `onFrame` once for each frame they complete, in order.
    ///
    /// One append can complete no frame, one or many. The pointer `onFrame` gets is valid only during
    /// that call.
    public mutating func append(
        _ samples: UnsafeBufferPointer<Float>,
        _ onFrame: (UnsafeBufferPointer<Float>) -> Void
    ) {
        guard let source = samples.baseAddress, !samples.isEmpty else { return }
        let windowSize = windowSize
        let overlap = windowSize - hopSize
        var filled = filled
        var hasFramed = hasFramed
        buffer.withUnsafeMutableBufferPointer { storage in
            guard let frame = storage.baseAddress else { return }
            var taken = 0
            while taken < samples.count {
                let count = min(samples.count - taken, windowSize - filled)
                (frame + filled).update(from: source + taken, count: count)
                filled += count
                taken += count
                if filled == windowSize {
                    onFrame(UnsafeBufferPointer(storage))
                    // The next frame starts one hop in: move the overlap to the front. The two
                    // regions can overlap, which `copyMemory` allows (it is a memmove).
                    UnsafeMutableRawPointer(frame).copyMemory(
                        from: frame + hopSize,
                        byteCount: overlap * MemoryLayout<Float>.stride
                    )
                    filled = overlap
                    hasFramed = true
                }
            }
        }
        self.filled = filled
        self.hasFramed = hasFramed
    }

    /// Forgets every buffered sample, so a full window is needed again before the next frame.
    public mutating func reset() {
        filled = 0
        hasFramed = false
    }
}
