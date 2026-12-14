/// The one scene every display draws: a `Director` moved on by a `SceneClock`.
///
/// Each display asks for the scene at its own frame's timestamp. The clock turns the timestamp into
/// a step, and only a step above 0 reads the audio features and moves the Director on, so a second
/// display asking for the same instant, or an earlier one, gets the same scene and the audio is not
/// read again. Displays whose callbacks are offset each move the scene on by the time between them,
/// and a gap moves it on by at most `SceneClock.maximumStep`.
public struct LiveScene: Sendable, Equatable {
    /// The clock the timestamps go through.
    public private(set) var clock: SceneClock
    /// The Director that makes the scene.
    public var director: Director

    /// A scene not yet advanced. By default the Director starts at the rest pose, and eases in from
    /// its first update.
    public init(director: Director = Director(atRest: true)) {
        clock = SceneClock()
        self.director = director
    }

    /// The scene to draw: the Director's.
    public var scene: SceneState { director.scene }

    /// Moves the scene on to `timestamp`, in seconds, and returns it.
    ///
    /// The step comes from the clock. Only if it is above 0 is `features` called, once, and the
    /// Director updated with what it returns by that step; otherwise nothing changes. So the first
    /// call only starts the clock.
    @discardableResult
    public mutating func advance(to timestamp: Double, features: () -> AudioFeatures) -> SceneState {
        let step = clock.advance(to: timestamp)
        if step > 0 {
            director.update(features: features(), by: step)
        }
        return director.scene
    }
}
