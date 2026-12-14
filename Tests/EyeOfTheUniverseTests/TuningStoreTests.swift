@testable import EyeOfTheUniverse
import EyeCore
import Foundation
import Testing

// Every store here keeps its file in a fresh temporary folder, never in Application Support, and
// runs on a scheduler that keeps the delayed work until the test fires it.

/// Keeps scheduled work, with its delay, until a test fires it.
@MainActor
private final class RecordingScheduler {
    private(set) var work: [(delay: Double, block: @MainActor () -> Void)] = []

    func schedule(_ delay: Double, _ block: @escaping @MainActor () -> Void) {
        work.append((delay, block))
    }

    /// Takes and runs every piece of work scheduled with `delay`, oldest first, calling `before`
    /// ahead of the last.
    func fire(delay: Double, beforeLast: () -> Void = {}) {
        let due = work.filter { $0.delay == delay }
        work.removeAll { $0.delay == delay }
        for (index, item) in due.enumerated() {
            if index == due.count - 1 {
                beforeLast()
            }
            item.block()
        }
    }

    /// Takes and runs every piece of work scheduled, oldest first.
    func fireAll() {
        let due = work
        work = []
        for item in due {
            item.block()
        }
    }
}

/// A store on a file in its own temporary folder, with what it applies recorded.
@MainActor
private final class Harness {
    let folder: URL
    let fileURL: URL
    let scheduler = RecordingScheduler()
    var applied: [Tuning] = []
    var appliedAnalyses: [FeatureExtractor.Configuration] = []
    var changes = 0
    private(set) var store: TuningStore!

    /// The file is put in a folder inside the temporary one that does not exist yet, so a save has
    /// to make it.
    init(folder: URL? = nil) {
        self.folder = folder ?? FileManager.default.temporaryDirectory
            .appending(path: "TuningStoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        fileURL = self.folder.appending(path: "Support/tuning.json", directoryHint: .notDirectory)
        store = makeStore()
    }

    /// A new store on the same file and scheduler, recording into the same lists.
    func makeStore() -> TuningStore {
        let store = TuningStore(
            fileURL: fileURL,
            schedule: { [unowned self] in self.scheduler.schedule($0, $1) },
            apply: { [unowned self] in self.applied.append($0) },
            applyAnalysis: { [unowned self] in self.appliedAnalyses.append($0) }
        )
        store.onChange = { [unowned self] in self.changes += 1 }
        return store
    }

    var fileExists: Bool { FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) }

    /// The file parsed as a JSON object.
    func fileMembers() throws -> [String: Double] {
        let data = try Data(contentsOf: fileURL)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return object.compactMapValues { ($0 as? NSNumber)?.doubleValue }
    }

    func writeFile(_ text: String) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(text.utf8).write(to: fileURL)
    }

    func removeFolder() {
        try? FileManager.default.removeItem(at: folder)
    }
}

private func parameter(_ key: String) throws -> TuningParameter {
    try #require(Tuning.parameters.first { $0.key == key })
}

@MainActor
@Test func aStoreWithNoFileHoldsTheDefaults() {
    let harness = Harness()
    defer { harness.removeFolder() }
    #expect(harness.store.tuning == .defaults)
    #expect(harness.applied.isEmpty)
    #expect(harness.appliedAnalyses.isEmpty)
    #expect(harness.changes == 0)
    #expect(harness.scheduler.work.isEmpty)
    #expect(!harness.fileExists)
}

@MainActor
@Test func aChangeIsAppliedAtOnceAndTheAnalysisAndTheSaveLater() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    harness.store.set(try parameter("eyeScale"), to: 1.2)

    var expected = Tuning.defaults
    expected.eyeScale = 1.2
    #expect(harness.store.tuning == expected)
    #expect(harness.applied == [expected])
    #expect(harness.changes == 1)
    #expect(harness.appliedAnalyses.isEmpty)
    #expect(!harness.fileExists)
    #expect(Set(harness.scheduler.work.map(\.delay)) == [TuningStore.analysisDelay, TuningStore.saveDelay])

    harness.scheduler.fire(delay: TuningStore.analysisDelay)
    #expect(harness.appliedAnalyses == [expected.analysis])
    #expect(!harness.fileExists)

    harness.scheduler.fire(delay: TuningStore.saveDelay)
    #expect(try harness.fileMembers() == ["eyeScale": 1.2])
    #expect(harness.applied.count == 1)
    #expect(harness.changes == 1)
}

@MainActor
@Test func aRunOfChangesAppliesTheAnalysisAndSavesOnce() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    let eyeScale = try parameter("eyeScale")
    let flowGain = try parameter("flowGain")
    let bassToMid = try parameter("bassToMid")
    harness.store.set(eyeScale, to: 1.0)
    harness.store.set(flowGain, to: 1.1)
    harness.store.set(eyeScale, to: 1.1)
    harness.store.set(bassToMid, to: 200)
    harness.store.set(flowGain, to: 1.3)
    #expect(harness.applied.count == 5)
    #expect(harness.changes == 5)

    harness.scheduler.fire(delay: TuningStore.analysisDelay)
    #expect(harness.appliedAnalyses == [harness.store.tuning.analysis])

    var existedBeforeTheLastSave = true
    harness.scheduler.fire(delay: TuningStore.saveDelay) {
        existedBeforeTheLastSave = harness.fileExists
    }
    #expect(!existedBeforeTheLastSave)
    #expect(try harness.fileMembers() == ["eyeScale": 1.1, "flowGain": 1.3, "bassToMid": 200])
    #expect(harness.scheduler.work.isEmpty)
}

@MainActor
@Test func aSetThatChangesNothingDoesNothing() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    let eyeScale = try parameter("eyeScale")
    let sparkBrightnessHigh = try parameter("sparkBrightnessHigh")
    #expect(sparkBrightnessHigh.defaultValue == sparkBrightnessHigh.range.upperBound)

    harness.store.set(eyeScale, to: eyeScale.defaultValue)
    harness.store.set(eyeScale, to: .nan)
    harness.store.set(eyeScale, to: .infinity)
    harness.store.set(sparkBrightnessHigh, to: 3)
    #expect(harness.store.tuning == .defaults)
    #expect(harness.applied.isEmpty)
    #expect(harness.appliedAnalyses.isEmpty)
    #expect(harness.changes == 0)
    #expect(harness.scheduler.work.isEmpty)
}

@MainActor
@Test func aNewStoreLoadsTheSavedTuning() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    harness.store.set(try parameter("eyeScale"), to: 1.15)
    harness.store.set(try parameter("hueRange"), to: 22.5)
    harness.store.set(try parameter("silenceThreshold"), to: -70.25)
    harness.scheduler.fireAll()

    let applied = harness.applied.count
    let reloaded = harness.makeStore()
    #expect(reloaded.tuning == harness.store.tuning)
    #expect(reloaded.tuning != .defaults)
    #expect(harness.applied.count == applied)
}

@MainActor
@Test func resetGoesBackToTheDefaultsAndCancelsWhatIsScheduled() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    harness.store.set(try parameter("eyeScale"), to: 1.2)
    harness.scheduler.fireAll()
    #expect(harness.fileExists)

    harness.store.set(try parameter("flowGain"), to: 1.5)
    let analysesBefore = harness.appliedAnalyses.count
    harness.store.reset()
    #expect(harness.store.tuning == .defaults)
    #expect(harness.applied.last == .defaults)
    #expect(harness.appliedAnalyses.count == analysesBefore + 1)
    #expect(harness.appliedAnalyses.last == Tuning.defaults.analysis)
    #expect(!harness.fileExists)
    #expect(harness.changes == 3)

    let applied = harness.applied.count
    harness.scheduler.fireAll()
    #expect(harness.applied.count == applied)
    #expect(harness.appliedAnalyses.count == analysesBefore + 1)
    #expect(!harness.fileExists)
}

@MainActor
@Test func savingTheDefaultsRemovesTheFile() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    let eyeScale = try parameter("eyeScale")
    harness.store.set(eyeScale, to: 1.2)
    harness.scheduler.fireAll()
    #expect(harness.fileExists)

    harness.store.set(eyeScale, to: eyeScale.defaultValue)
    harness.scheduler.fireAll()
    #expect(harness.store.tuning == .defaults)
    #expect(!harness.fileExists)
}

@MainActor
@Test func aFileThatIsNotJSONGivesTheDefaultsAndIsLeftAlone() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    try harness.writeFile("not json")

    let store = harness.makeStore()
    #expect(store.tuning == .defaults)
    #expect(harness.applied.isEmpty)
    #expect(harness.appliedAnalyses.isEmpty)
    #expect(try String(contentsOf: harness.fileURL, encoding: .utf8) == "not json")
}

@MainActor
@Test func flushSavesAPendingSaveAtOnceAndOnlyOnce() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    harness.store.flush()
    #expect(!harness.fileExists)

    harness.store.set(try parameter("eyeScale"), to: 1.2)
    harness.store.flush()
    #expect(try harness.fileMembers() == ["eyeScale": 1.2])

    // Changed by hand, so a second save would show.
    try harness.writeFile("changed")
    harness.scheduler.fireAll()
    #expect(try String(contentsOf: harness.fileURL, encoding: .utf8) == "changed")

    harness.store.flush()
    #expect(try String(contentsOf: harness.fileURL, encoding: .utf8) == "changed")
}

@MainActor
@Test func valuesSavedOutOfRangeLoadHeldToTheirRanges() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    try harness.writeFile(#"{"eyeScale": 9, "ringSpeed": -1, "hueRange": 20}"#)

    let store = harness.makeStore()
    var expected = Tuning.defaults
    expected.eyeScale = try parameter("eyeScale").range.upperBound
    expected.ringSpeed = try parameter("ringSpeed").range.lowerBound
    expected.hueRange = 20
    #expect(store.tuning == expected)
}
