import EyeCore
import Foundation

/// Starts and stops the audio tap on request, and with `--stats` prints its level once a second.
///
/// Temporary, with the menu item that drives it, until the playback controller takes over capture at M6.
@MainActor
final class ListeningController {
    /// Where stats lines go; standard output in the app.
    typealias Output = @MainActor (String) -> Void
    /// A monotonic clock in seconds.
    typealias Clock = @MainActor () -> Double

    /// The `--stats` lines, one per event.
    enum StatsEvent: Equatable {
        case started(AudioTapFormat)
        case reading(AudioLevel.Reading, AudioTapFormat)
        case stopped
        case startFailed(String)
    }

    private let tap: any AudioTapping
    private let printsStats: Bool
    private let output: Output
    private let now: Clock

    private var timer: Timer?
    /// The snapshot the next reading is measured from, and when it was taken.
    private var baseline: (snapshot: LevelCounters.Snapshot, time: Double)?

    /// Nothing is started here: listening never begins by itself.
    init(
        tap: any AudioTapping,
        printsStats: Bool,
        output: @escaping Output = ListeningController.writeToStandardOutput,
        now: @escaping Clock = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.tap = tap
        self.printsStats = printsStats
        self.output = output
        self.now = now
    }

    isolated deinit {
        timer?.invalidate()
    }

    var isListening: Bool { tap.isRunning }

    func toggle() {
        if isListening {
            stop()
        } else {
            start()
        }
    }

    /// Starts the tap. Returns whether it is running afterwards. The tap logs its own failures.
    @discardableResult
    func start() -> Bool {
        guard !tap.isRunning else { return true }
        do {
            try tap.start()
        } catch {
            emit(.startFailed(error.description))
            return false
        }
        guard printsStats, let format = tap.format else { return true }
        emit(.started(format))
        baseline = (tap.counters.snapshot(), now())
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            // Scheduled on the main run loop, so this runs on the main thread.
            MainActor.assumeIsolated { self?.printReading() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        return true
    }

    func stop() {
        guard tap.isRunning else { return }
        tap.stop()
        timer?.invalidate()
        timer = nil
        baseline = nil
        emit(.stopped)
    }

    /// Prints the reading since the previous one. Called by the once-a-second timer.
    func printReading() {
        guard printsStats, tap.isRunning, let format = tap.format, let baseline else { return }
        let snapshot = tap.counters.snapshot()
        let time = now()
        let reading = AudioLevel.reading(
            from: baseline.snapshot,
            to: snapshot,
            elapsed: time - baseline.time,
            channelCount: format.channelCount
        )
        self.baseline = (snapshot, time)
        emit(.reading(reading, format))
    }

    private func emit(_ event: StatsEvent) {
        guard printsStats else { return }
        output(Self.statsLine(event))
    }

    nonisolated static func statsLine(_ event: StatsEvent) -> String {
        func rate(_ value: Double?) -> String {
            value.map { String(format: "%.0f", $0) } ?? "n/a"
        }
        switch event {
        case let .started(format):
            return "audio: listening started, \(format.summary)"
        case .stopped:
            return "audio: listening stopped"
        case let .startFailed(reason):
            return "audio: start failed: \(reason)"
        case let .reading(reading, format):
            let rates = "\(rate(reading.callbacksPerSecond)) callbacks/s, \(rate(reading.framesPerSecond)) frames/s"
            switch reading.level {
            case .noCallbacks:
                return "audio: no callbacks, \(format.summary)"
            case .silent:
                return "audio: silent (all zeros), \(rates), \(format.summary)"
            case let .sound(rms, peak):
                let levels = String(format: "rms %.1f dBFS, peak %.1f dBFS", rms, peak)
                return "audio: \(levels), \(rates), \(format.summary)"
            }
        }
    }

    /// Written straight to the descriptor, like the display lines: unbuffered, so nothing is lost
    /// when the process is killed.
    static func writeToStandardOutput(_ line: String) {
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }
}
