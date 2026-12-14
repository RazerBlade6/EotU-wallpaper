import EyeCore

/// Swaps the listening controller between the real tap and the test signal while the app runs.
///
/// Each tap is made the first time it is needed and kept afterwards. The switch only swaps the taps:
/// listening is started and stopped by the playback controller alone, so the switch never starts or
/// stops it.
@MainActor
final class TestSignalSwitch {
    typealias TapFactory = @MainActor () -> any AudioTapping

    private let listening: ListeningController
    private let makeRealTap: TapFactory
    private let makeTestTap: TapFactory
    private var realTap: (any AudioTapping)?
    private var testTap: (any AudioTapping)?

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
    /// On, the test tap is put in place of the real one; off, the real tap is put back. While
    /// listening, the new tap is started in place of the old; while not, nothing is started.
    func set(_ on: Bool) {
        guard on != isOn else { return }
        let tap: any AudioTapping
        if on {
            tap = testTap ?? makeTestTap()
            testTap = tap
        } else {
            tap = realTap ?? makeRealTap()
            realTap = tap
        }
        listening.replaceTap(tap)
        isOn = on
    }
}
