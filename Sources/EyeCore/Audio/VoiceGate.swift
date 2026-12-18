import Foundation

/// Opens while the sound classifier hears singing, and gives how open it is, from 0 to 1.
///
/// It has two levels. Closed, it opens when the confidence reaches `openAt`. Open, it stays open
/// while the confidence has been at or above `stayAt` within the last `hold` seconds, and closes
/// once it has not; so a phrase the classifier loses for a moment is not cut, and a blip in an
/// instrumental passage that never reaches `openAt` never opens it. `stayAt` is taken as no more
/// than `openAt`. The output moves towards 1 while open and towards 0 while closed, faster on the
/// way up than on the way down.
///
/// Time advances by `hopDuration` with each confidence given. A pure value type: `process` does
/// not allocate.
public struct VoiceGate: Sendable {
    public struct Configuration: Sendable, Equatable {
        /// The confidence at or above which the closed gate opens.
        public var openAt: Float
        /// The confidence at or above which the open gate counts as still hearing singing.
        public var stayAt: Float
        /// Seconds. How long the open gate stays open after the confidence was last at or above
        /// `stayAt`.
        public var hold: Double

        public init(openAt: Float = 0.25, stayAt: Float = 0.10, hold: Double = 2.5) {
            self.openAt = openAt
            self.stayAt = stayAt
            self.hold = hold
        }
    }

    /// Seconds, as time constants: how fast the output rises while open and falls while closed.
    public static let rise = 0.1
    public static let fall = 0.3

    public let hopDuration: Double
    public let configuration: Configuration
    /// Whether the gate is open.
    public private(set) var isOpen = false
    /// The last output.
    public private(set) var output: Float = 0

    /// Seconds since the confidence was last at or above `stayAt` while open.
    private var sinceHeard = 0.0
    /// The fraction of the gap to its target the output closes in one hop, rising and falling.
    private let riseGain: Float
    private let fallGain: Float

    public init(hopDuration: Double, configuration: Configuration = Configuration()) {
        precondition(hopDuration.isFinite && hopDuration > 0, "hopDuration must be finite and positive")
        precondition(!configuration.hold.isNaN && configuration.hold >= 0, "hold must not be negative")
        self.hopDuration = hopDuration
        self.configuration = configuration
        riseGain = Float(1 - exp(-hopDuration / Self.rise))
        fallGain = Float(1 - exp(-hopDuration / Self.fall))
    }

    /// Advances the gate by one hop with the classifier's latest `confidence` and returns its output.
    /// A confidence that is not a number counts as below both levels.
    public mutating func process(confidence: Float) -> Float {
        let stayAt = min(configuration.stayAt, configuration.openAt)
        if isOpen {
            if confidence >= stayAt {
                sinceHeard = 0
            } else {
                sinceHeard += hopDuration
                if sinceHeard > configuration.hold {
                    isOpen = false
                }
            }
        } else if confidence >= configuration.openAt {
            isOpen = true
            sinceHeard = 0
        }
        let target: Float = isOpen ? 1 : 0
        output += (target - output) * (target > output ? riseGain : fallGain)
        output = min(max(output, 0), 1)
        return output
    }

    /// Closes the gate and puts its output back to 0, as it was made.
    public mutating func reset() {
        isOpen = false
        output = 0
        sinceHeard = 0
    }
}
