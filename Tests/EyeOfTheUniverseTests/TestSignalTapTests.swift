@testable import EyeOfTheUniverse
import EyeCore
import Testing

// A clock the test sets, starting at 100, moved in steps that are exact in binary, so every count
// is exact: 1/64 s is 750 samples. No timer is ever waited for; the tests pump by hand.

private let step = 1.0 / 64
private let samplesPerStep = 750

@MainActor
private final class Harness {
    var time: Double = 100
    var triggers = 0
    private(set) var tap: TestSignalTap!

    init() {
        tap = TestSignalTap(now: { [unowned self] in self.time })
        tap.onTrigger = { [unowned self] _ in self.triggers += 1 }
    }

    /// Moves the clock on by `seconds` and pumps.
    func advance(_ seconds: Double = step) {
        time += seconds
        tap.pump()
    }

    /// Everything unread in the ring.
    func readRing() -> [Float] {
        var samples = [Float](repeating: 0, count: tap.ring.availableToRead)
        let count = samples.withUnsafeMutableBufferPointer { tap.ring.read(into: $0) }
        return Array(samples[0 ..< count])
    }
}

/// The test signal at `positions`.
private func signal(_ positions: Range<Int>) -> [Float] {
    positions.map { TestSignal.sample(at: $0) }
}

@MainActor
@Test func testSignalTapStartsWithNothingWritten() throws {
    let harness = Harness()
    let tap = harness.tap!
    #expect(!tap.isRunning)
    #expect(tap.format == nil)
    harness.advance()
    #expect(tap.ring.availableToRead == 0)
    #expect(tap.counters.snapshot().callbacks == 0)

    harness.time = 100
    try tap.start()
    #expect(tap.isRunning)
    let format = try #require(tap.format)
    #expect(format == AudioTapFormat(sampleRate: 48000, channelCount: 1, isInterleaved: true))
    #expect(format.summary == "48000 Hz 1 ch")
    #expect(tap.position == 0)
    #expect(tap.ring.availableToRead == 0)

    // A second start neither restarts the clock nor the position.
    harness.time += step
    try tap.start()
    #expect(tap.position == 0)
    tap.pump()
    #expect(tap.position == samplesPerStep)
    #expect(harness.triggers == 0)
    tap.stop()
}

@MainActor
@Test func oneStepWritesItsSamples() throws {
    let harness = Harness()
    try harness.tap.start()
    harness.advance()
    #expect(harness.readRing() == signal(0 ..< 750))
    #expect(harness.tap.position == 750)
    let snapshot = harness.tap.counters.snapshot()
    #expect(snapshot.callbacks == 1)
    #expect(snapshot.frames == 750)
    #expect(harness.triggers == 0)
    harness.tap.stop()
}

@MainActor
@Test func theSignalIsContinuousAcrossPumps() throws {
    let harness = Harness()
    try harness.tap.start()
    var written: [Float] = []
    for _ in 0 ..< 320 {
        harness.advance()
        written += harness.readRing()
    }
    #expect(written == signal(0 ..< 240_000))
    #expect(harness.tap.position == 240_000)
    // The signal is non-zero after 4 s.
    #expect(harness.tap.counters.totalSumOfSquares > 0)
    #expect(harness.triggers == 0)
    harness.tap.stop()
}

@MainActor
@Test func afterAStallTheSignalLagsInsteadOfBursting() throws {
    let harness = Harness()
    try harness.tap.start()
    harness.advance()
    #expect(harness.readRing() == signal(0 ..< 750))

    harness.advance(5)
    #expect(harness.readRing() == signal(750 ..< 12_750))
    #expect(harness.tap.position == 12_750)

    harness.advance()
    #expect(harness.readRing() == signal(12_750 ..< 13_500))
    #expect(harness.tap.position == 13_500)
    #expect(harness.triggers == 0)
    harness.tap.stop()
}

@MainActor
@Test func aClockThatGoesBackwardsOrGivesNaNWritesNothing() throws {
    let harness = Harness()
    try harness.tap.start()
    harness.advance()
    #expect(harness.readRing() == signal(0 ..< 750))

    harness.time = 99
    harness.tap.pump()
    harness.time = .nan
    harness.tap.pump()
    #expect(harness.tap.ring.availableToRead == 0)
    #expect(harness.tap.position == 750)

    harness.time = 100 + 2 * step
    harness.tap.pump()
    #expect(harness.readRing() == signal(750 ..< 1500))
    #expect(harness.tap.position == 1500)
    #expect(harness.triggers == 0)
    harness.tap.stop()
}

@MainActor
@Test func stopEndsTheSignalAndAStartBeginsItAgain() throws {
    let harness = Harness()
    try harness.tap.start()
    for _ in 0 ..< 10 {
        harness.advance()
    }
    _ = harness.readRing()
    harness.tap.stop()
    #expect(!harness.tap.isRunning)
    #expect(harness.tap.format == nil)
    harness.advance()
    #expect(harness.tap.ring.availableToRead == 0)

    try harness.tap.start()
    #expect(harness.tap.position == 0)
    harness.advance()
    #expect(harness.readRing() == signal(0 ..< 750))
    #expect(harness.triggers == 0)
    harness.tap.stop()
}

@MainActor
@Test func withNoReaderTheRingFillsAndDrops() throws {
    let harness = Harness()
    try harness.tap.start()
    for _ in 0 ..< 64 {
        harness.advance()
    }
    #expect(harness.tap.ring.droppedFrames > 0)
    #expect(harness.tap.position == 48_000)
    #expect(harness.triggers == 0)
    harness.tap.stop()
}

@MainActor
@Test func thereIsNoOutputDeviceToWatch() throws {
    let harness = Harness()
    #expect(harness.tap.outputDeviceDescription() == nil)
    #expect(harness.tap.isOutputDeviceInUse() == false)
    try harness.tap.start()
    #expect(harness.tap.outputDeviceDescription() == nil)
    #expect(harness.tap.isOutputDeviceInUse() == false)
    harness.tap.stop()
    #expect(harness.triggers == 0)
}

// MARK: - With the listening control

/// The tap feeding a `ListeningController`, on the same clock, with a scheduler that only records.
@MainActor
private final class ListeningHarness {
    var time: Double = 100
    var scheduled: [Double] = []
    private(set) var tap: TestSignalTap!
    private(set) var controller: ListeningController!

    init() {
        tap = TestSignalTap(now: { [unowned self] in self.time })
        controller = ListeningController(
            tap: tap,
            printsStats: false,
            now: { [unowned self] in self.time },
            schedule: { [unowned self] delay, _ in self.scheduled.append(delay) }
        )
    }

    /// Runs `steps` steps of 1/64 s, pumping and draining at each, and returns how many drains read a beat.
    func run(steps: Int) -> Int {
        var beats = 0
        for _ in 0 ..< steps {
            time += step
            tap.pump()
            controller.readFeatures()
            if controller.features.beat > 0 {
                beats += 1
            }
        }
        return beats
    }
}

@MainActor
@Test func theListeningControlHearsTheKicks() {
    let harness = ListeningHarness()
    #expect(harness.controller.start())
    // 20 s: the kicks from 12 s to 19.5 s.
    let beats = harness.run(steps: 1280)
    #expect(beats == 16)
    #expect(!harness.controller.features.isSilent)
    #expect(!harness.controller.cannotHearAudio)
    #expect(harness.controller.feed.sampleRate == 48000)
    harness.controller.stop()
}

@MainActor
@Test func theListeningControlHearsTheOpeningSilence() {
    let harness = ListeningHarness()
    #expect(harness.controller.start())
    // The first 4 s are zeros.
    let beats = harness.run(steps: 256)
    #expect(beats == 0)
    #expect(harness.controller.features.isSilent)
    harness.controller.stop()
}

@MainActor
@Test func aPumpStampsTheRingWithItsTime() throws {
    let harness = Harness()
    // From 1, 0.1 s is exactly 4800 samples; from 100 it would fall a hair short.
    harness.time = 1
    try harness.tap.start()
    harness.advance(0.1)
    #expect(harness.tap.ring.latestArrival?.written == 4800)
    #expect(harness.tap.ring.latestArrival?.time == harness.time)
    harness.tap.stop()
}
