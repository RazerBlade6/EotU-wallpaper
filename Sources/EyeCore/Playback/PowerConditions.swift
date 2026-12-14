/// The two power facts that decide whether the app pauses itself (PLAN 4.5). They start as "nothing
/// restricts it".
public struct PowerConditions: Sendable, Equatable {
    public var onBattery: Bool
    public var lowPowerMode: Bool

    public init(onBattery: Bool = false, lowPowerMode: Bool = false) {
        self.onBattery = onBattery
        self.lowPowerMode = lowPowerMode
    }

    /// Power is restricted when the Mac is on battery, or Low Power Mode is on, or both.
    public var isRestricted: Bool {
        onBattery || lowPowerMode
    }
}
