/// Decides when a silent tap is suspicious.
///
/// macOS reports a denied audio permission as silence, not as an error, so "the output device is in
/// use but we hear nothing" is the only sign available. After `silenceLimit` of that the tap is
/// rebuilt once; after the same again the "can't hear audio" condition is raised, and from then on
/// the tap is rebuilt every `rebuildInterval`, in case access is granted in System Settings meanwhile.
/// Any sound clears it all.
///
/// A pure value type: the caller ticks it about once a second and acts on what it returns.
public struct TapWatchdog: Sendable, Equatable {
    public struct Configuration: Sendable, Equatable {
        /// Seconds of silence with the output in use before the rebuild, and again before the condition is raised.
        public var silenceLimit = 5.0
        /// Seconds between rebuilds while the condition is raised.
        public var rebuildInterval = 30.0

        public init() {}
    }

    public enum Action: Sendable, Equatable {
        case none
        /// Rebuild the tap.
        case rebuild
        /// The condition has just been raised.
        case raise
        /// The condition has just been cleared.
        case clear
    }

    public let configuration: Configuration
    /// The "can't hear audio" condition, as far as silence goes.
    public private(set) var isRaised = false

    /// When the current stretch of silence with the output in use began; nil outside one.
    private var quietSince: Double?
    /// Whether the one rebuild before the condition is raised has been asked for.
    private var hasRebuilt = false
    /// When the last rebuild was asked for while raised.
    private var lastRebuild = 0.0

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    /// Call about once a second. `heardSound`: any non-zero sample since the last tick.
    /// `outputInUse`: the default output device is running somewhere.
    public mutating func tick(at time: Double, heardSound: Bool, outputInUse: Bool) -> Action {
        if heardSound {
            let wasRaised = isRaised
            quietSince = nil
            hasRebuilt = false
            isRaised = false
            return wasRaised ? .clear : .none
        }
        guard outputInUse else {
            // Silence with nothing playing is correct. The stage and the condition are kept.
            quietSince = nil
            return .none
        }
        if isRaised {
            guard time - lastRebuild >= configuration.rebuildInterval else { return .none }
            lastRebuild = time
            return .rebuild
        }
        guard let quietSince else {
            // A NaN start would make every later comparison false, so it is not taken as one.
            if !time.isNaN {
                self.quietSince = time
            }
            return .none
        }
        guard time - quietSince >= configuration.silenceLimit else { return .none }
        if !hasRebuilt {
            hasRebuilt = true
            self.quietSince = time
            return .rebuild
        }
        isRaised = true
        lastRebuild = time
        self.quietSince = nil
        return .raise
    }

    /// The tap was started or rebuilt: the count of silence starts again. The stage and the condition are kept.
    public mutating func tapRestarted() {
        quietSince = nil
    }
}
