import EyeCore

/// Swaps the listening controller between the real tap and the test signal while the app runs.
///
/// Each tap is made the first time it is needed and kept afterwards. Real audio is never captured
/// because of the switch: turning the test signal off goes back to listening to the real tap only if
/// listening was on when the test signal was turned on, and a listening that has been stopped
/// meanwhile stays stopped.
@MainActor
final class TestSignalSwitch {
    typealias TapFactory = @MainActor () -> any AudioTapping

    private let listening: ListeningController
    private let makeRealTap: TapFactory
    private let makeTestTap: TapFactory
    private var realTap: (any AudioTapping)?
    private var testTap: (any AudioTapping)?
    /// Whether listening was on when the test signal was last turned on. False for a switch that
    /// starts on.
    private var wasListeningBeforeTestSignal = false

    /// Whether the test signal is in place of the real tap.
    private(set) var isOn: Bool

    /// `currentTap` is the tap the controller already has: the test tap if `isOn`, the real one
    /// otherwise.
    init(
        listening: ListeningController,
        isOn: Bool,
        currentTap: any AudioTapping,
        makeRealTap: @escaping TapFactory,
        makeTestTap: @escaping TapFactory
    ) {
        self.listening = listening
        self.isOn = isOn
        self.makeRealTap = makeRealTap
        self.makeTestTap = makeTestTap
        if isOn {
            testTap = currentTap
        } else {
            realTap = currentTap
        }
    }

    /// Turns the test signal on or off. Nothing happens if it is already so.
    ///
    /// On, the test signal is listened to, and listening starts if it was not running. Off, the real
    /// tap is put back; listening stops first if it was not running when the test signal came on.
    func set(_ on: Bool) {
        guard on != isOn else { return }
        if on {
            wasListeningBeforeTestSignal = listening.isListening
            let tap = testTap ?? makeTestTap()
            testTap = tap
            listening.replaceTap(tap)
            listening.start()
        } else {
            if !wasListeningBeforeTestSignal {
                listening.stop()
            }
            let tap = realTap ?? makeRealTap()
            realTap = tap
            listening.replaceTap(tap)
        }
        isOn = on
    }
}
