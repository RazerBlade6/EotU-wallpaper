/// Why a display's wallpaper is hidden. The cases are in the fixed order reasons are reported in.
public enum HiddenReason: Sendable, Equatable, CaseIterable {
    /// The window's `occlusionState` does not contain `.visible`.
    case occluded
    case screensAsleep
    case sessionInactive

    /// The name printed in `--stats` lines.
    public var name: String {
        switch self {
        case .occluded: "occluded"
        case .screensAsleep: "screens asleep"
        case .sessionInactive: "session inactive"
        }
    }
}

/// The Mac-wide facts that decide, together with a display's window, whether the wallpaper is seen
/// (PLAN 4.4). They start as "nothing hides it". The lock is not one of them: the window's occlusion
/// state catches it.
public struct VisibilityConditions: Sendable, Equatable {
    public var screensAwake: Bool
    public var sessionActive: Bool

    public init(screensAwake: Bool = true, sessionActive: Bool = true) {
        self.screensAwake = screensAwake
        self.sessionActive = sessionActive
    }

    /// Every reason in force for a display whose window does or does not report itself visible,
    /// in the order of `HiddenReason`'s cases.
    public func hiddenReasons(windowVisible: Bool) -> [HiddenReason] {
        var reasons: [HiddenReason] = []
        if !windowVisible { reasons.append(.occluded) }
        if !screensAwake { reasons.append(.screensAsleep) }
        if !sessionActive { reasons.append(.sessionInactive) }
        return reasons
    }

    /// True exactly when nothing hides the display.
    public func isVisible(windowVisible: Bool) -> Bool {
        hiddenReasons(windowVisible: windowVisible).isEmpty
    }
}
