/// Whether the wallpaper is running, and if not, why (PLAN 4.5).
public enum PlaybackState: Sendable, Equatable, CaseIterable {
    /// Animating and listening.
    case running
    /// The user chose Pause.
    case pausedByUser
    /// The app paused itself because power is restricted.
    case pausedByPower

    /// True in both paused states.
    public var isPaused: Bool {
        self != .running
    }
}

/// Something that can move the playback state.
public enum PlaybackEvent: Sendable, Equatable {
    /// The system reported the power facts. It may report the same facts again, for instance when only
    /// the charge level changed.
    case powerChanged(PowerConditions)
    /// The user chose Pause.
    case userPause
    /// The user chose Resume.
    case userResume
}

/// Decides when the wallpaper runs and when it is paused (PLAN 4.5).
///
/// It starts running, or paused by power if power is restricted at launch. The user's Pause and Resume
/// always win: Resume runs whatever the power. A manual resume on restricted power lasts until the
/// next restriction arrives (going on battery, or Low Power Mode turning on); a restriction going away
/// keeps it running. A manual pause is never undone by power. A pause by power ends by itself as soon
/// as power is no longer restricted, so `pausedByPower` only ever holds while power is restricted.
///
/// A pure value type: the caller feeds it events and acts on the state. Every state change crosses
/// between running and paused, so `handle` only says whether one happened.
public struct PlaybackStateMachine: Sendable, Equatable {
    public private(set) var state: PlaybackState
    /// The power facts last reported.
    public private(set) var power: PowerConditions

    /// The state at launch: running, unless power is restricted.
    public init(power: PowerConditions) {
        self.power = power
        state = power.isRestricted ? .pausedByPower : .running
    }

    /// Applies one event. Returns true exactly when `state` changed.
    @discardableResult
    public mutating func handle(_ event: PlaybackEvent) -> Bool {
        let before = state
        switch event {
        case .userPause:
            if state == .running {
                state = .pausedByUser
            }
        case .userResume:
            state = .running
        case let .powerChanged(new):
            // A report of the same facts changes nothing, so a manual resume on battery survives it.
            guard new != power else { return false }
            let old = power
            power = new
            switch state {
            case .running:
                let restrictionArrived = (new.onBattery && !old.onBattery) || (new.lowPowerMode && !old.lowPowerMode)
                if restrictionArrived {
                    state = .pausedByPower
                }
            case .pausedByPower:
                if !new.isRestricted {
                    state = .running
                }
            case .pausedByUser:
                break
            }
        }
        return state != before
    }
}
