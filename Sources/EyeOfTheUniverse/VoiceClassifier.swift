import AVFoundation
import EyeCore
import Foundation
import SoundAnalysis
import Synchronization

/// What the sound classifier is doing.
enum VoiceClassifierStatus: Sendable, Equatable {
    /// Not started, or stopped.
    case off
    /// Started and listening.
    case running
    /// Started but could not listen; the text says why.
    case failed(String)
}

/// What the listening control needs from the sound classifier, so that it can be tested with a fake.
@MainActor
protocol VoiceClassifying: AnyObject {
    /// The latest confidence that it hears singing, from 0 to 1; 0 while not running.
    var confidence: Float { get }
    var status: VoiceClassifierStatus { get }
    /// Starts listening to a stream of mono samples at `sampleRate`, in windows of `window`
    /// seconds, in place of whatever it listened to before.
    func start(sampleRate: Double, window: Double)
    /// Does nothing if not started.
    func stop()
    /// Takes the stream's next mono samples. Ignored while not started.
    func analyse(_ samples: UnsafeBufferPointer<Float>)
    /// Puts the confidence back to 0 until the next answer.
    func clear()
}

/// Apple's on-device sound classifier, listening for singing.
///
/// It wraps an `SNAudioStreamAnalyzer` with one `SNClassifySoundRequest` of the built-in classifier,
/// in windows of the given length with a new answer about four times a second, whatever the window.
/// Its confidence is the highest of its confidences in `sungLabels`.
///
/// The samples are taken on the main thread, copied, and analysed on a serial queue of its own in
/// chunks of about a tenth of a second, so the main thread never waits for it. The confidence and the
/// status are kept under a lock, and read from any thread. A request that cannot be made, or a
/// failure the analyser reports, leaves the confidence at 0 and the status failed, and is logged;
/// nothing else is affected.
@MainActor
final class VoiceClassifier: VoiceClassifying {
    /// The classifier's labels for the sounds of a sung voice.
    nonisolated static let sungLabels = ["singing", "choir_singing", "rapping", "humming"]
    /// Seconds of samples gathered before they are handed to the queue.
    static let chunkDuration = 0.1
    /// Seconds between two answers, whatever the window.
    nonisolated static let answerInterval = 0.25
    nonisolated private static let logger = AppLog(category: "voice")

    private let shared = SharedState()
    private let queue = DispatchQueue(label: "\(AppIdentity.bundleIdentifier).voice", qos: .utility)
    /// The analysis begun by the last `start`; `nil` while stopped.
    private var session: Session?
    /// Samples taken but not yet handed to the queue.
    private var pending: [Float] = []
    /// How many samples make a chunk at the session's rate.
    private var chunkSize = 1

    init() {}

    nonisolated var confidence: Float { shared.confidence }
    nonisolated var status: VoiceClassifierStatus { shared.status }

    func start(sampleRate: Double, window: Double) {
        stop()
        let generation = shared.begin()
        let observer = Observer(shared: shared, generation: generation)
        let session = Session(sampleRate: sampleRate, window: window, observer: observer)
        self.session = session
        chunkSize = max(1, Int((sampleRate * Self.chunkDuration).rounded()))
        pending.removeAll(keepingCapacity: true)
        pending.reserveCapacity(chunkSize * 2)
        // Making the request loads the classifier's model, which takes a while: off the main thread.
        queue.async { session.prepare() }
    }

    func stop() {
        guard let session else { return }
        self.session = nil
        pending.removeAll(keepingCapacity: true)
        shared.end()
        queue.async { session.finish() }
    }

    func analyse(_ samples: UnsafeBufferPointer<Float>) {
        guard let session, !samples.isEmpty else { return }
        pending.append(contentsOf: samples)
        guard pending.count >= chunkSize else { return }
        let chunk = pending
        pending.removeAll(keepingCapacity: true)
        queue.async { session.analyse(chunk) }
    }

    func clear() {
        shared.clear()
    }

    /// Waits until the queue has done the work handed to it so far. For tests: the app never waits
    /// for the classifier.
    func waitUntilIdle() {
        queue.sync {}
    }

    /// The overlap of one window with the next that gives a new answer every `answerInterval`: none
    /// for a window no longer than that.
    nonisolated static func overlapFactor(window: Double) -> Double {
        max(1 - answerInterval / window, 0)
    }

    /// Logs a failure of the classifier.
    nonisolated fileprivate static func logFailure(_ description: String) {
        logger.error("The sound classifier failed: \(description)")
    }

    // MARK: - The parts

    /// The confidence and the status, shared by the main thread and the observer under one lock.
    ///
    /// Each start begins a new generation; answers and failures of an older one are ignored, so a
    /// stopped analysis cannot set anything.
    private final class SharedState: Sendable {
        private struct State {
            var confidence: Float = 0
            var status = VoiceClassifierStatus.off
            var generation = 0
        }

        private let state = Mutex(State())

        var confidence: Float { state.withLock { $0.confidence } }
        var status: VoiceClassifierStatus { state.withLock { $0.status } }

        /// A new analysis is starting: running, with no answer yet. Returns its generation.
        func begin() -> Int {
            state.withLock { state in
                state.generation += 1
                state.status = .running
                state.confidence = 0
                return state.generation
            }
        }

        /// The analysis has stopped.
        func end() {
            state.withLock { state in
                state.generation += 1
                state.status = .off
                state.confidence = 0
            }
        }

        func clear() {
            state.withLock { $0.confidence = 0 }
        }

        /// An answer of `generation`, kept only while it is the running one.
        func answer(_ confidence: Float, generation: Int) {
            state.withLock { state in
                guard state.generation == generation, state.status == .running else { return }
                state.confidence = confidence
            }
        }

        /// A failure of `generation`. Returns whether it was the running one, and so took effect.
        func fail(_ description: String, generation: Int) -> Bool {
            state.withLock { state in
                guard state.generation == generation, state.status == .running else { return false }
                state.status = .failed(description)
                state.confidence = 0
                return true
            }
        }
    }

    /// Takes the classifier's answers and failures, on whatever thread it gives them.
    private final class Observer: NSObject, SNResultsObserving, Sendable {
        private let shared: SharedState
        private let generation: Int

        init(shared: SharedState, generation: Int) {
            self.shared = shared
            self.generation = generation
        }

        func request(_ request: any SNRequest, didProduce result: any SNResult) {
            guard let result = result as? SNClassificationResult else { return }
            let confidences = VoiceClassifier.sungLabels.map { label in
                result.classification(forIdentifier: label)?.confidence ?? 0
            }
            shared.answer(Float(confidences.max() ?? 0), generation: generation)
        }

        func request(_ request: any SNRequest, didFailWithError error: any Error) {
            fail(error.localizedDescription)
        }

        /// Fails the analysis, and logs it if it was the running one.
        func fail(_ description: String) {
            if shared.fail(description, generation: generation) {
                VoiceClassifier.logFailure(description)
            }
        }
    }

    /// One analysis, from one `start` to its `stop`. Everything but `init` runs on the queue, one
    /// call at a time, which is what makes the unchecked `Sendable` safe.
    private final class Session: @unchecked Sendable {
        private let sampleRate: Double
        private let window: Double
        private let observer: Observer
        private var analyzer: SNAudioStreamAnalyzer?
        private var format: AVAudioFormat?
        /// The frame position of the next chunk in the stream.
        private var position: AVAudioFramePosition = 0

        init(sampleRate: Double, window: Double, observer: Observer) {
            self.sampleRate = sampleRate
            self.window = window
            self.observer = observer
        }

        /// Makes the analyser and its request.
        func prepare() {
            guard sampleRate.isFinite, sampleRate > 0, window.isFinite, window > 0,
                  let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)
            else {
                observer.fail("no mono format at \(sampleRate) Hz with a window of \(window) s")
                return
            }
            let analyzer = SNAudioStreamAnalyzer(format: format)
            do {
                let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
                request.windowDuration = CMTime(seconds: window, preferredTimescale: 48000)
                request.overlapFactor = VoiceClassifier.overlapFactor(window: window)
                try analyzer.add(request, withObserver: observer)
            } catch {
                observer.fail(error.localizedDescription)
                return
            }
            self.analyzer = analyzer
            self.format = format
        }

        /// Analyses the stream's next samples. Nothing happens if the analyser could not be made.
        func analyse(_ chunk: [Float]) {
            guard let analyzer, let format, !chunk.isEmpty,
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(chunk.count)),
                  let channel = buffer.floatChannelData?[0]
            else { return }
            buffer.frameLength = AVAudioFrameCount(chunk.count)
            chunk.withUnsafeBufferPointer { samples in
                if let base = samples.baseAddress {
                    channel.update(from: base, count: samples.count)
                }
            }
            analyzer.analyze(buffer, atAudioFramePosition: position)
            position += AVAudioFramePosition(chunk.count)
        }

        /// Lets the analyser go.
        func finish() {
            analyzer?.removeAllRequests()
            analyzer = nil
            format = nil
        }
    }
}
