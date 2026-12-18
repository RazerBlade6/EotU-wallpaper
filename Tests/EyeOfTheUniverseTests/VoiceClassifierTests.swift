@testable import EyeOfTheUniverse
import Testing

// The one test here that uses the real classifier waits only for its own queue to finish the work
// handed to it, never for an answer, so it cannot be flaky on timing.

@Test func theOverlapGivesAnAnswerFourTimesASecond() {
    #expect(VoiceClassifier.overlapFactor(window: 1) == 0.75)
    #expect(VoiceClassifier.overlapFactor(window: 0.5) == 0.5)
    #expect(VoiceClassifier.overlapFactor(window: 0.25) == 0)
    #expect(VoiceClassifier.overlapFactor(window: 0.1) == 0)
    #expect(VoiceClassifier.sungLabels == ["singing", "choir_singing", "rapping", "humming"])
}

@MainActor
@Test func theRealClassifierStartsAt48kHzWithoutFailing() {
    let classifier = VoiceClassifier()
    #expect(classifier.status == .off)
    #expect(classifier.confidence == 0)
    // Not started: samples are ignored.
    let samples = [Float](repeating: 0, count: 4800)
    samples.withUnsafeBufferPointer { classifier.analyse($0) }

    for window in [1.0, 0.5] {
        classifier.start(sampleRate: 48000, window: window)
        #expect(classifier.status == .running)
        classifier.waitUntilIdle()
        #expect(classifier.status == .running, "window \(window)")

        // Half a second of silence, in the chunks the feed reads.
        for _ in 0 ..< 47 {
            [Float](repeating: 0, count: 512).withUnsafeBufferPointer { classifier.analyse($0) }
        }
        classifier.waitUntilIdle()
        #expect(classifier.status == .running, "window \(window)")
        #expect((0 ... 1).contains(classifier.confidence))

        classifier.clear()
        #expect(classifier.confidence == 0)
        classifier.stop()
        #expect(classifier.status == .off)
        #expect(classifier.confidence == 0)
        classifier.waitUntilIdle()
    }
}
