import EyeCore
import Foundation

/// Stands in for `AudioTap` with `--test-signal`: writes `TestSignal` into its ring at the rate real
/// audio would arrive, so everything from the ring onward is the real path.
///
/// It makes no sound and never touches Core Audio, so there is no permission prompt and no
/// recording indicator.
@MainActor
final class TestSignalTap: AudioTapping {
    /// How often the signal is written.
    static let pumpInterval = 0.01
    /// The most samples one pump writes: a quarter of a second. After a longer stall the signal lags
    /// instead of bursting.
    static let maximumCatchUp = 12_000
    /// The samples written through the scratch buffer at a time.
    private static let chunkSize = 4096

    let counters = LevelCounters()
    let ring = RingBuffer()
    /// `nil`: the test signal is mono, so its side is zeros.
    var sideRing: RingBuffer? { nil }
    /// 48000 Hz, one channel, interleaved, while running.
    private(set) var format: AudioTapFormat?
    var isRunning: Bool { format != nil }
    /// Never called: nothing here needs a rebuild.
    var onTrigger: (@MainActor (AudioTapTrigger) -> Void)?
    /// The next signal position to write; back to 0 on every start.
    private(set) var position = 0

    private let now: @MainActor () -> Double
    /// The time at which `position` 0 was due, moved on after a stall.
    private var epoch = 0.0
    private var timer: Timer?
    /// Allocated here, so that a pump allocates nothing.
    private let scratch: UnsafeMutableBufferPointer<Float>

    init(now: @escaping @MainActor () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
        scratch = .allocate(capacity: Self.chunkSize)
        scratch.initialize(repeating: 0)
    }

    isolated deinit {
        timer?.invalidate()
        scratch.deallocate()
    }

    /// Never throws: there is nothing here that can fail.
    func start() throws(AudioTapError) {
        guard !isRunning else { return }
        position = 0
        epoch = now()
        format = AudioTapFormat(sampleRate: TestSignal.sampleRate, channelCount: 1, isInterleaved: true)
        let timer = Timer(timeInterval: Self.pumpInterval, repeats: true) { [weak self] _ in
            // Scheduled on the main run loop, so this runs on the main thread.
            MainActor.assumeIsolated { self?.pump() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        format = nil
    }

    /// Writes whatever is owed since the start, stamped with the time of the pump. Called by the timer.
    func pump() {
        guard isRunning else { return }
        let time = now()
        let elapsed = time - epoch
        // A clock that went backwards or gave a NaN owes nothing.
        guard elapsed.isFinite, elapsed > 0 else { return }
        // In `Double`, so that a huge gap cannot overflow an `Int`.
        let owed = elapsed * TestSignal.sampleRate - Double(position)
        guard owed >= 1 else { return }
        if owed > Double(Self.maximumCatchUp) {
            write(count: Self.maximumCatchUp, at: time)
            // The backlog is forgotten: the signal carries on from where it was, late.
            epoch = time - Double(position) / TestSignal.sampleRate
        } else {
            write(count: Int(owed), at: time)
        }
    }

    /// Writes the next `count` samples to the ring, each chunk stamped with `time`, and counts them as
    /// one callback. What the ring refuses it counts itself as dropped; the position moves on
    /// regardless, as real audio would.
    private func write(count: Int, at time: Double) {
        var sumOfSquares = 0.0
        var peak: Float = 0
        var remaining = count
        while remaining > 0 {
            let length = min(remaining, scratch.count)
            let chunk = UnsafeMutableBufferPointer(rebasing: scratch[0 ..< length])
            TestSignal.render(from: position, into: chunk)
            ring.write(UnsafeBufferPointer(chunk), at: time)
            let measured = AudioLevel.measure(UnsafeBufferPointer(chunk))
            sumOfSquares += measured.sumOfSquares
            peak = max(peak, measured.peak)
            position += length
            remaining -= length
        }
        counters.add(frames: count, sumOfSquares: sumOfSquares, peak: peak)
    }

    func outputDeviceDescription() -> String? { nil }

    /// False: the watchdog has nothing to watch here.
    func isOutputDeviceInUse() -> Bool? { false }
}
