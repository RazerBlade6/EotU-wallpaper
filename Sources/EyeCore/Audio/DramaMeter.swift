import Foundation

/// How dramatic the music is, 0 ... 1: loud and beating hard.
///
/// Beats charge an energy that fades over a few seconds, so one beat is a memory rather than a
/// flash. The energy counts only above a loudness, and the result moves slowly, rising over
/// seconds and falling slower still, so the scene builds and settles instead of flickering.
///
/// A pure value type: `process` does not allocate.
public struct DramaMeter: Sendable {
    public struct Configuration: Sendable, Equatable {
        /// Normalised loudness at or below which there is no drama.
        public var levelStart: Float
        /// Normalised loudness at or above which the beats count in full.
        public var levelFull: Float
        /// Seconds, a time constant: how long a beat's energy lasts.
        public var beatMemory: Double
        /// Seconds, as time constants. 0 means instant.
        public var attack: Double
        public var release: Double

        public init(
            levelStart: Float = 0.6,
            levelFull: Float = 0.9,
            beatMemory: Double = 2,
            attack: Double = 2,
            release: Double = 4
        ) {
            self.levelStart = levelStart
            self.levelFull = levelFull
            self.beatMemory = beatMemory
            self.attack = attack
            self.release = release
        }
    }

    public let hopDuration: Double
    public let configuration: Configuration
    /// The last output.
    public private(set) var value: Float = 0

    /// What the energy is multiplied by each hop.
    private let memoryGain: Float
    /// The fraction of the gap to its target the value closes in one hop, rising and falling.
    private let attackGain: Float
    private let releaseGain: Float
    /// The strongest recent beat, fading.
    private var energy: Float = 0

    public init(hopDuration: Double, configuration: Configuration = Configuration()) {
        precondition(hopDuration.isFinite && hopDuration > 0, "hopDuration must be finite and positive")
        precondition(configuration.levelFull > configuration.levelStart, "levelFull must exceed levelStart")
        precondition(
            configuration.beatMemory.isFinite && configuration.beatMemory >= 0,
            "beatMemory must be finite and not negative"
        )
        precondition(
            configuration.attack.isFinite && configuration.attack >= 0,
            "attack must be finite and not negative"
        )
        precondition(
            configuration.release.isFinite && configuration.release >= 0,
            "release must be finite and not negative"
        )

        self.hopDuration = hopDuration
        self.configuration = configuration

        memoryGain = configuration.beatMemory > 0 ? Float(exp(-hopDuration / configuration.beatMemory)) : 0
        func gain(_ timeConstant: Double) -> Float {
            timeConstant > 0 ? Float(1 - exp(-hopDuration / timeConstant)) : 1
        }
        attackGain = gain(configuration.attack)
        releaseGain = gain(configuration.release)
    }

    /// Advances one hop with its normalised loudness and beat strength, and returns the new value.
    /// A value that is not finite counts as 0.
    public mutating func process(level: Float, beat: Float, isSilent: Bool) -> Float {
        let level = level.isFinite ? level : 0
        let beat = beat.isFinite ? min(max(beat, 0), 1) : 0

        energy = max(energy * memoryGain, beat)
        let start = configuration.levelStart
        let loud = min(max((level - start) / (configuration.levelFull - start), 0), 1)
        let target = isSilent ? 0 : loud * energy

        let gain = target > value ? attackGain : releaseGain
        value += (target - value) * gain
        value = min(max(value, 0), 1)
        return value
    }
}
