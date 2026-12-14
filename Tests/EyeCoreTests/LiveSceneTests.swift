import EyeCore
import Testing

private let frame = 1.0 / 60

/// Lively music: a loud level, strong bass and highs and some drama, with the beat `beat`.
private func lively(beat: Float = 0) -> AudioFeatures {
    AudioFeatures(level: 0.9, bass: 0.8, mid: 0, high: 0.7, beat: beat, drama: 0.5, isSilent: false)
}

/// A features closure that counts its calls.
private final class Reader {
    var calls = 0
    let features: AudioFeatures

    init(_ features: AudioFeatures = lively()) {
        self.features = features
    }

    func read() -> AudioFeatures {
        calls += 1
        return features
    }
}

@Test func aNewLiveSceneIsAtTheRestPose() {
    let live = LiveScene()
    #expect(live.scene == Tuning.defaults.restScene)
    #expect(live.director.isAtRest)
    #expect(live.clock.time == nil)
}

@Test func theFirstAdvanceReadsNothingAndTheSecondReadsOnce() {
    var live = LiveScene()
    let reader = Reader()

    let first = live.advance(to: 100, features: reader.read)
    #expect(reader.calls == 0)
    #expect(first == Tuning.defaults.restScene)
    #expect(live.director == Director(atRest: true))

    live.advance(to: 100 + frame, features: reader.read)
    #expect(reader.calls == 1)
}

@Test func theSameOrAnEarlierTimestampReadsNothingAndGivesTheSameScene() {
    var live = LiveScene()
    let reader = Reader()
    live.advance(to: 100, features: reader.read)
    let scene = live.advance(to: 100 + frame, features: reader.read)
    let before = live
    #expect(reader.calls == 1)

    #expect(live.advance(to: 100 + frame, features: reader.read) == scene)
    #expect(reader.calls == 1)
    #expect(live == before)

    #expect(live.advance(to: 100, features: reader.read) == scene)
    #expect(reader.calls == 1)
    #expect(live == before)
}

@Test func offsetDisplaysEachMoveTheSceneOnByTheTimeBetweenThem() {
    let timestamps = [100, 100 + 0.005, 100 + frame, 100 + frame + 0.005]
    var live = LiveScene()
    let reader = Reader()
    live.advance(to: 99.99, features: reader.read)
    for timestamp in timestamps {
        live.advance(to: timestamp, features: reader.read)
    }
    #expect(reader.calls == 4)

    var clock = SceneClock()
    clock.advance(to: 99.99)
    var director = Director(atRest: true)
    for timestamp in timestamps {
        let step = clock.advance(to: timestamp)
        #expect(step > 0)
        director.update(features: lively(), by: step)
    }
    #expect(live.director == director)
    #expect(live.clock == clock)
}

@Test func aGapMovesTheSceneOnByTheLongestStep() {
    var live = LiveScene()
    let reader = Reader()
    live.advance(to: 100, features: reader.read)
    live.advance(to: 100 + frame, features: reader.read)
    live.advance(to: 110 + frame, features: reader.read)
    #expect(reader.calls == 2)

    var director = Director(atRest: true)
    director.update(features: lively(), by: (100 + frame) - 100)
    director.update(features: lively(), by: SceneClock.maximumStep)
    #expect(live.director == director)
}

@Test func aBeatIsUsedOnceWhenTwoDisplaysAskForTheSameFrames() {
    var live = LiveScene()
    var calls = 0
    // As `take()` does, the beat is given once and then cleared.
    let read: () -> AudioFeatures = {
        calls += 1
        return lively(beat: calls == 1 ? 1 : 0)
    }
    var clock = SceneClock()
    var director = Director(atRest: true)
    for index in 0 ... 10 {
        let timestamp = 100 + Double(index) * frame
        // Two displays draw the same frame.
        live.advance(to: timestamp, features: read)
        live.advance(to: timestamp, features: read)
        let step = clock.advance(to: timestamp)
        if step > 0 {
            director.update(features: lively(beat: index == 1 ? 1 : 0), by: step)
        }
    }
    #expect(calls == 10)
    #expect(director.flash > 0)
    #expect(live.director.flash == director.flash)
    #expect(live.scene.sparks.count == director.scene.sparks.count)
}

@Test func aTimestampThatIsNotFiniteChangesNothing() {
    var live = LiveScene()
    let reader = Reader()
    live.advance(to: 100, features: reader.read)
    live.advance(to: 100 + frame, features: reader.read)
    let before = live

    for timestamp in [Double.nan, .infinity, -.infinity] {
        live.advance(to: timestamp, features: reader.read)
        #expect(live == before)
    }
    #expect(reader.calls == 1)
}

@Test func silenceEasesTheSceneInFromTheRestPose() {
    var live = LiveScene()
    live.advance(to: 100) { .silent }
    for index in 1 ... 31 {
        live.advance(to: 100 + Double(index) * frame) { .silent }
    }
    #expect(live.director.wake == 1)
}
