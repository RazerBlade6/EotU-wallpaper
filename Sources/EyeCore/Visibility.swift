/// Why a display's wallpaper is hidden. The cases are in the fixed order reasons are reported in.
public enum HiddenReason: Sendable, Equatable, CaseIterable {
    /// The window's `occlusionState` does not contain `.visible`.
    case occluded
    case screensAsleep
    case sessionInactive
    case screenLocked

    /// The name printed in `--stats` lines.
    public var name: String {
        switch self {
        case .occluded: "occluded"
        case .screensAsleep: "screens asleep"
        case .sessionInactive: "session inactive"
        case .screenLocked: "screen locked"
        }
    }
}

/// The Mac-wide facts that decide, together with a display's window, whether the wallpaper is seen
/// (PLAN 4.4). They start as "nothing hides it".
public struct VisibilityConditions: Sendable, Equatable {
    public var screensAwake: Bool
    public var sessionActive: Bool
    public var screenLocked: Bool

    public init(screensAwake: Bool = true, sessionActive: Bool = true, screenLocked: Bool = false) {
        self.screensAwake = screensAwake
        self.sessionActive = sessionActive
        self.screenLocked = screenLocked
    }

    /// Every reason in force for a display whose window does or does not report itself visible,
    /// in the order of `HiddenReason`'s cases.
    public func hiddenReasons(windowVisible: Bool) -> [HiddenReason] {
        var reasons: [HiddenReason] = []
        if !windowVisible { reasons.append(.occluded) }
        if !screensAwake { reasons.append(.screensAsleep) }
        if !sessionActive { reasons.append(.sessionInactive) }
        if screenLocked { reasons.append(.screenLocked) }
        return reasons
    }

    /// True exactly when nothing hides the display.
    public func isVisible(windowVisible: Bool) -> Bool {
        hiddenReasons(windowVisible: windowVisible).isEmpty
    }
}
