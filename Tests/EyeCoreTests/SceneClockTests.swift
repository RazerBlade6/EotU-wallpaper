import EyeCore
import Testing

@Test func theFirstCallStartsTheClockAndALaterOneGivesTheDifference() {
    var clock = SceneClock()
    #expect(clock.time == nil)
    #expect(clock.elapsed == 0)

    #expect(clock.advance(to: 100) == 0)
    #expect(clock.time == 100)
    #expect(clock.elapsed == 0)

    // A sixty-fourth of a second is exact in binary, and so is the difference.
    #expect(clock.advance(to: 100.015625) == 0.015625)
    #expect(clock.time == 100.015625)
    #expect(clock.elapsed == 0.015625)
}

@Test func theSameOrAnEarlierTimestampGivesNoStepAndChangesNothing() {
    var clock = SceneClock()
    clock.advance(to: 50)
    clock.advance(to: 50.03125)
    let before = clock

    #expect(clock.advance(to: 50.03125) == 0)
    #expect(clock == before)
    #expect(clock.advance(to: 50.015625) == 0)
    #expect(clock == before)
    #expect(clock.advance(to: 10) == 0)
    #expect(clock.time == 50.03125)
    #expect(clock.elapsed == 0.03125)
}

@Test func aLongGapGivesTheLongestStepAndThenOrdinaryOnes() {
    var clock = SceneClock()
    clock.advance(to: 100)

    #expect(clock.advance(to: 110) == SceneClock.maximumStep)
    #expect(clock.time == 110)
    #expect(clock.elapsed == SceneClock.maximumStep)

    let step = clock.advance(to: 110 + 1.0 / 60)
    #expect(abs(step - 1.0 / 60) <= 1e-12)
    #expect(clock.time == 110 + 1.0 / 60)
}

@Test func twoDisplaysInterleavedMoveTheSceneOnOnceThroughTheirSpan() {
    let start = 1000.0
    var timestamps: [Double] = []
    for frame in 0 ..< 300 {
        timestamps.append(start + Double(frame) / 60)
        timestamps.append(start + 0.005 + Double(frame) / 60)
    }
    timestamps.sort()

    var clock = SceneClock()
    #expect(clock.advance(to: timestamps[0]) == 0)
    var total = 0.0
    for timestamp in timestamps.dropFirst() {
        let step = clock.advance(to: timestamp)
        #expect(step > 0)
        total += step
    }
    let span = timestamps[timestamps.count - 1] - timestamps[0]
    #expect(abs(total - span) <= 1e-9)
    #expect(clock.elapsed == total)
    #expect(clock.time == timestamps[timestamps.count - 1])
}

@Test func anInstantAskedForTwiceMovesTheSceneOnOnce() {
    let timestamps = (0 ..< 300).map { 20 + Double($0) / 60 }

    var single = SceneClock()
    var singleTotal = 0.0
    for timestamp in timestamps {
        singleTotal += single.advance(to: timestamp)
    }

    var doubled = SceneClock()
    var doubledTotal = 0.0
    for timestamp in timestamps {
        doubledTotal += doubled.advance(to: timestamp)
        #expect(doubled.advance(to: timestamp) == 0)
    }

    #expect(doubledTotal == singleTotal)
    #expect(doubled == single)
}

@Test func aTimestampThatIsNotFiniteGivesNoStepAndChangesNothing() {
    let notFinite = [Double.nan, .infinity, -.infinity]

    var clock = SceneClock()
    for timestamp in notFinite {
        #expect(clock.advance(to: timestamp) == 0)
        #expect(clock.time == nil)
        #expect(clock.elapsed == 0)
    }

    clock.advance(to: 5)
    clock.advance(to: 5.03125)
    let before = clock
    for timestamp in notFinite {
        #expect(clock.advance(to: timestamp) == 0)
        #expect(clock == before)
    }
}
