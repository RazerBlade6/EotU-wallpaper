import EyeCore
import Foundation

/// Holds the one scene every display draws and moves it on with the music: each view asks it for
/// the scene at its frame's timestamp, and the audio features are read only when the scene moves on.
/// With `--stats` it prints the scene's state about once a second.
@MainActor
final class SceneDriver {
    /// Where stats lines go; standard output in the app.
    typealias Output = ListeningController.Output
    /// Reads the latest audio features. Called once for each step the scene moves on by.
    typealias FeatureReader = @MainActor () -> AudioFeatures
    /// Reads when the sound behind the features just read arrived.
    typealias SoundTimingReader = @MainActor () -> SoundTiming?

    /// The scene and the Director that makes it.
    private(set) var live: LiveScene
    private let readFeatures: FeatureReader
    private let readSoundTiming: SoundTimingReader
    private let printsStats: Bool
    private let output: Output
    /// The timestamp of the last stats line, or of the first frame before there is one.
    private var lastStatsTimestamp: Double?
    /// The features read when the scene last moved on; silent before it first has.
    private(set) var lastFeatures: AudioFeatures = .silent
    /// When the sound behind `lastFeatures` arrived, read straight after them; `nil` before the scene
    /// first moves on, or when it is not known.
    private(set) var soundTiming: SoundTiming?
    /// The strongest beat read since the last meter reading, 0 if none.
    private var strongestBeatSinceReading: Float = 0

    /// Called when a frame brings the resting scene to the rest pose: once per arrival, and not for a
    /// scene that was already there or was put there by `settleAtOnce()`.
    var onSettled: (@MainActor () -> Void)?

    /// `readFeatures` is called once for each step the scene moves on by, and `readSoundTiming` straight
    /// after it. `printsStats` turns on the once-a-second line, written to `output`.
    init(
        live: LiveScene = LiveScene(),
        printsStats: Bool = false,
        output: @escaping Output = ListeningController.writeToStandardOutput,
        readSoundTiming: @escaping SoundTimingReader = { nil },
        readFeatures: @escaping FeatureReader
    ) {
        self.live = live
        self.printsStats = printsStats
        self.output = output
        self.readSoundTiming = readSoundTiming
        self.readFeatures = readFeatures
    }

    /// The distance from the centre, in scene units, at which sparks die: the Director's.
    var sparkReach: Float {
        get { live.director.sparkReach }
        set { live.director.sparkReach = newValue }
    }

    /// The points the embers are born on, in eye units: the Director's. Empty until the stencil has
    /// been read, and while it is empty no ember is born.
    var emberSources: [SIMD2<Float>] {
        get { live.director.emberSources }
        set { live.director.emberSources = newValue }
    }

    /// The routes through the eye's maze that the beams travel along, in eye units: the Director's.
    /// Empty until they have been loaded, and while it is empty no beam is launched.
    var mazeRoutes: [MazeRoute] {
        get { live.director.mazeRoutes }
        set { live.director.mazeRoutes = newValue }
    }

    /// The tuning the scene is made from: the Director's. A new one takes effect at the next frame.
    var tuning: Tuning {
        get { live.director.tuning }
        set { live.director.tuning = newValue }
    }

    /// Whether the scene is to rest: the Director's flag. While it is true the scene eases to the rest
    /// pose over `Tuning.restEaseOut`; while it is false it eases back over `Tuning.restEaseIn`.
    var isResting: Bool {
        get { live.director.isResting }
        set { live.director.isResting = newValue }
    }

    /// Whether the scene is at the rest pose: the Director's.
    var isAtRest: Bool { live.director.isAtRest }

    /// Puts the scene at rest now, without an ease, by moving the Director on in silence by the whole
    /// ease to rest. Does not call `onSettled`.
    func settleAtOnce() {
        live.director.isResting = true
        live.director.update(features: .silent, by: tuning.restEaseOut)
    }

    /// The scene at `timestamp`, in seconds: the live scene moved on to it, which reads the features
    /// only if it moves on. Prints the stats line if one is due, and calls `onSettled` if this brought
    /// the resting scene to the rest pose.
    func scene(at timestamp: Double) -> SceneState {
        let wasAtRest = live.director.isAtRest
        let readFeatures = readFeatures
        let readSoundTiming = readSoundTiming
        var read: AudioFeatures?
        var timing: SoundTiming?
        let scene = live.advance(to: timestamp) {
            let features = readFeatures()
            timing = readSoundTiming()
            read = features
            return features
        }
        if let read {
            lastFeatures = read
            soundTiming = timing
            strongestBeatSinceReading = max(strongestBeatSinceReading, read.beat)
        }
        printStatsIfDue(at: timestamp)
        if !wasAtRest, live.director.isResting, live.director.isAtRest {
            onSettled?()
        }
        return scene
    }

    /// The features for a meter: the last ones read, with the strongest beat read since the previous
    /// call in place of the last read's, so a beat between two readings is not missed. Silent before
    /// anything has been read.
    func takeMeterReading() -> AudioFeatures {
        var reading = lastFeatures
        reading.beat = strongestBeatSinceReading
        strongestBeatSinceReading = 0
        return reading
    }

    // MARK: - Stats

    /// Prints the line when a second or more has passed since the last one, by the timestamps given;
    /// the first timestamp only starts the count.
    private func printStatsIfDue(at timestamp: Double) {
        guard printsStats, timestamp.isFinite else { return }
        guard let last = lastStatsTimestamp else {
            lastStatsTimestamp = timestamp
            return
        }
        guard timestamp - last >= 1 else { return }
        lastStatsTimestamp = timestamp

        let director = live.director
        output(Self.statsLine(
            swell: director.swell,
            flowSpeed: director.flowSpeed,
            sparks: director.scene.sparks.count,
            embers: director.scene.embers.count,
            beams: director.beamCount,
            wake: director.wake
        ))
    }

    nonisolated static func statsLine(
        swell: Double, flowSpeed: Double, sparks: Int, embers: Int, beams: Int, wake: Double
    ) -> String {
        let values = String(format: "swell %.2f, flow %.2f", swell, flowSpeed)
        return "scene: \(values), \(sparks) sparks, \(embers) embers, \(beams) beams, "
            + String(format: "wake %.2f", wake)
    }
}
