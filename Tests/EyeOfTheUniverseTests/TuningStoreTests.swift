@testable import EyeOfTheUniverse
import EyeCore
import Foundation
import Testing

// Every store here keeps its two files in a fresh temporary folder, never in Application Support, and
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

/// A store on two files in its own temporary folder, with what it applies recorded.
@MainActor
private final class Harness {
    let folder: URL
    let fileURL: URL
    let defaultFileURL: URL
    let scheduler = RecordingScheduler()
    var applied: [Tuning] = []
    var appliedAnalyses: [FeatureExtractor.Configuration] = []
    var changes = 0
    private(set) var store: TuningStore!

    /// The files are put in a folder inside the temporary one that does not exist yet, so a save
    /// has to make it. `defaultFileURL`, if given, is used in place of the default file beside the
    /// tuning file.
    init(folder: URL? = nil, defaultFileURL: URL? = nil) {
        self.folder = folder ?? FileManager.default.temporaryDirectory
            .appending(path: "TuningStoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        fileURL = self.folder.appending(path: "Support/tuning.json", directoryHint: .notDirectory)
        self.defaultFileURL = defaultFileURL
            ?? self.folder.appending(path: "Support/default-tuning.json", directoryHint: .notDirectory)
        store = makeStore()
    }

    /// A new store on the same file and scheduler, recording into the same lists.
    func makeStore() -> TuningStore {
        let store = TuningStore(
            fileURL: fileURL,
            defaultFileURL: defaultFileURL,
            schedule: { [unowned self] in self.scheduler.schedule($0, $1) },
            apply: { [unowned self] in self.applied.append($0) },
            applyAnalysis: { [unowned self] in self.appliedAnalyses.append($0) }
        )
        store.onChange = { [unowned self] in self.changes += 1 }
        return store
    }

    var fileExists: Bool { FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) }
    var defaultFileExists: Bool { FileManager.default.fileExists(atPath: defaultFileURL.path(percentEncoded: false)) }

    /// The file parsed as a JSON object.
    func fileMembers() throws -> [String: Double] {
        try Self.members(of: fileURL)
    }

    /// The default file parsed as a JSON object.
    func defaultFileMembers() throws -> [String: Double] {
        try Self.members(of: defaultFileURL)
    }

    func writeFile(_ text: String) throws {
        try Self.write(text, to: fileURL)
    }

    func writeDefaultFile(_ text: String) throws {
        try Self.write(text, to: defaultFileURL)
    }

    private static func members(of url: URL) throws -> [String: Double] {
        let data = try Data(contentsOf: url)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return object.compactMapValues { ($0 as? NSNumber)?.doubleValue }
    }

    private static func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(text.utf8).write(to: url)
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

// MARK: - The saved default

@MainActor
@Test func withNeitherFileTheDefaultAndTheTuningAreTheBakedValues() {
    let harness = Harness()
    defer { harness.removeFolder() }
    #expect(harness.store.defaultTuning == .defaults)
    #expect(harness.store.tuning == .defaults)
    #expect(!harness.fileExists)
    #expect(!harness.defaultFileExists)
}

@MainActor
@Test func withOnlyATuningFileTheDefaultIsTheBakedValues() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    try harness.writeFile(#"{"eyeScale": 1.2}"#)

    let store = harness.makeStore()
    var expected = Tuning.defaults
    expected.eyeScale = 1.2
    #expect(store.tuning == expected)
    #expect(store.defaultTuning == .defaults)
}

@MainActor
@Test func withOnlyADefaultFileTheTuningIsTheDefault() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    try harness.writeDefaultFile(#"{"eyeScale": 1.2, "flowGain": 1.5}"#)

    let store = harness.makeStore()
    var expected = Tuning.defaults
    expected.eyeScale = 1.2
    expected.flowGain = 1.5
    #expect(store.defaultTuning == expected)
    #expect(store.tuning == expected)
    #expect(harness.applied.isEmpty)
    #expect(harness.appliedAnalyses.isEmpty)
    #expect(!harness.fileExists)
}

@MainActor
@Test func withBothFilesTheTuningIsReadRelativeToTheBakedValues() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    try harness.writeDefaultFile(#"{"eyeScale": 1.2}"#)
    try harness.writeFile(#"{"flowGain": 1.5}"#)

    let store = harness.makeStore()
    var expectedDefault = Tuning.defaults
    expectedDefault.eyeScale = 1.2
    var expectedTuning = Tuning.defaults
    expectedTuning.flowGain = 1.5
    #expect(store.defaultTuning == expectedDefault)
    #expect(store.tuning == expectedTuning)

    // An empty object is the baked values, not the default.
    try harness.writeFile("{}")
    let empty = harness.makeStore()
    #expect(empty.tuning == .defaults)
    #expect(empty.defaultTuning == expectedDefault)
}

@MainActor
@Test func aTuningFileThatIsNotJSONGivesTheSavedDefault() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    try harness.writeDefaultFile(#"{"eyeScale": 1.2}"#)
    try harness.writeFile("not json")

    let store = harness.makeStore()
    #expect(store.tuning == store.defaultTuning)
    #expect(store.tuning.eyeScale == 1.2)
    #expect(try String(contentsOf: harness.fileURL, encoding: .utf8) == "not json")
}

@MainActor
@Test func aDefaultFileThatIsNotAJSONObjectGivesTheBakedValuesAndIsLeftAlone() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    for text in ["not json", "[1, 2]", "1.5"] {
        try harness.writeDefaultFile(text)
        let store = harness.makeStore()
        #expect(store.defaultTuning == .defaults)
        #expect(store.tuning == .defaults)
        #expect(try String(contentsOf: harness.defaultFileURL, encoding: .utf8) == text)
    }
    #expect(harness.applied.isEmpty)
    #expect(harness.appliedAnalyses.isEmpty)
}

@MainActor
@Test func aDefaultFileThatCannotBeReadGivesTheBakedValuesAndIsLeftAlone() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    // A folder where the file should be: it is there but cannot be read as a file.
    try FileManager.default.createDirectory(at: harness.defaultFileURL, withIntermediateDirectories: true)

    let store = harness.makeStore()
    #expect(store.defaultTuning == .defaults)
    #expect(store.tuning == .defaults)
    #expect(harness.defaultFileExists)
}

@MainActor
@Test func saveAsDefaultWritesTheDefaultAndRemovesTheTuningFile() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    let store: TuningStore = harness.store
    store.set(try parameter("eyeScale"), to: 1.2)
    harness.scheduler.fireAll()
    #expect(harness.fileExists)

    // A second change, whose analysis and save are still scheduled.
    store.set(try parameter("flowGain"), to: 1.5)
    let applied = harness.applied.count
    let analyses = harness.appliedAnalyses.count
    let changes = harness.changes

    #expect(store.saveAsDefault())
    #expect(try harness.defaultFileMembers() == ["eyeScale": 1.2, "flowGain": 1.5])
    #expect(store.defaultTuning == store.tuning)
    #expect(store.tuning.eyeScale == 1.2)
    #expect(store.tuning.flowGain == 1.5)
    #expect(!harness.fileExists)
    #expect(harness.applied.count == applied)
    #expect(harness.appliedAnalyses.count == analyses)
    #expect(harness.changes == changes + 1)

    // The scheduled save is cancelled; the analysis still gets the last change.
    harness.scheduler.fire(delay: TuningStore.saveDelay)
    #expect(!harness.fileExists)
    harness.store.flush()
    #expect(!harness.fileExists)
    harness.scheduler.fire(delay: TuningStore.analysisDelay)
    #expect(harness.appliedAnalyses.count == analyses + 1)
    #expect(harness.appliedAnalyses.last == store.tuning.analysis)
    #expect(harness.applied.count == applied)
}

@MainActor
@Test func saveAsDefaultAtTheBakedValuesRemovesTheDefaultFile() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    try harness.writeDefaultFile(#"{"eyeScale": 1.2}"#)
    let store = harness.makeStore()
    store.resetToBaked()
    #expect(store.tuning == .defaults)
    #expect(harness.fileExists)
    let applied = harness.applied.count
    let analyses = harness.appliedAnalyses.count

    #expect(store.saveAsDefault())
    #expect(store.defaultTuning == .defaults)
    #expect(!harness.defaultFileExists)
    #expect(!harness.fileExists)
    #expect(harness.applied.count == applied)
    #expect(harness.appliedAnalyses.count == analyses)

    let reloaded = harness.makeStore()
    #expect(reloaded.defaultTuning == .defaults)
    #expect(reloaded.tuning == .defaults)
}

@MainActor
@Test func aFailedSaveAsDefaultChangesNothing() throws {
    let folder = FileManager.default.temporaryDirectory
        .appending(path: "TuningStoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    // The default file's folder is a regular file, so it can be neither made nor written into.
    let blocker = folder.appending(path: "blocker", directoryHint: .notDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("in the way".utf8).write(to: blocker)
    let harness = Harness(
        folder: folder,
        defaultFileURL: blocker.appending(path: "default-tuning.json", directoryHint: .notDirectory)
    )
    defer { harness.removeFolder() }
    let store: TuningStore = harness.store
    store.set(try parameter("eyeScale"), to: 1.2)
    harness.scheduler.fireAll()
    store.set(try parameter("flowGain"), to: 1.5)
    let changes = harness.changes
    let applied = harness.applied.count

    #expect(!store.saveAsDefault())
    #expect(store.defaultTuning == .defaults)
    #expect(store.tuning.flowGain == 1.5)
    #expect(try harness.fileMembers() == ["eyeScale": 1.2])
    #expect(harness.changes == changes)
    #expect(harness.applied.count == applied)
    #expect(try String(contentsOf: blocker, encoding: .utf8) == "in the way")

    // The scheduled save still goes ahead.
    harness.scheduler.fire(delay: TuningStore.saveDelay)
    #expect(try harness.fileMembers() == ["eyeScale": 1.2, "flowGain": 1.5])
}

@MainActor
@Test func resetGoesBackToTheSavedDefault() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    try harness.writeDefaultFile(#"{"eyeScale": 1.2}"#)
    let store = harness.makeStore()
    let saved = store.defaultTuning
    store.set(try parameter("flowGain"), to: 1.5)
    harness.scheduler.fireAll()
    #expect(harness.fileExists)

    store.set(try parameter("hueRange"), to: 20)
    let analyses = harness.appliedAnalyses.count
    store.reset()
    #expect(store.tuning == saved)
    #expect(store.defaultTuning == saved)
    #expect(harness.applied.last == saved)
    #expect(harness.appliedAnalyses.count == analyses + 1)
    #expect(harness.appliedAnalyses.last == saved.analysis)
    #expect(!harness.fileExists)
    #expect(try harness.defaultFileMembers() == ["eyeScale": 1.2])

    harness.scheduler.fireAll()
    #expect(harness.appliedAnalyses.count == analyses + 1)
    #expect(!harness.fileExists)
}

@MainActor
@Test func resetToBakedWithASavedDefaultWritesAnEmptyObject() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    try harness.writeDefaultFile(#"{"eyeScale": 1.2}"#)
    let store = harness.makeStore()
    let saved = store.defaultTuning
    store.set(try parameter("flowGain"), to: 1.5)
    let analyses = harness.appliedAnalyses.count
    let changes = harness.changes

    store.resetToBaked()
    #expect(store.tuning == .defaults)
    #expect(store.defaultTuning == saved)
    #expect(harness.applied.last == .defaults)
    #expect(harness.appliedAnalyses.count == analyses + 1)
    #expect(harness.appliedAnalyses.last == Tuning.defaults.analysis)
    #expect(harness.changes == changes + 1)
    #expect(try String(contentsOf: harness.fileURL, encoding: .utf8) == "{}\n")
    #expect(try harness.defaultFileMembers() == ["eyeScale": 1.2])

    // What was scheduled before is cancelled.
    harness.scheduler.fireAll()
    #expect(harness.appliedAnalyses.count == analyses + 1)
    #expect(try String(contentsOf: harness.fileURL, encoding: .utf8) == "{}\n")

    let reloaded = harness.makeStore()
    #expect(reloaded.tuning == .defaults)
    #expect(reloaded.defaultTuning == saved)
}

@MainActor
@Test func resetToBakedWithoutASavedDefaultRemovesTheFile() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    let store: TuningStore = harness.store
    store.set(try parameter("flowGain"), to: 1.5)
    harness.scheduler.fireAll()
    #expect(harness.fileExists)

    store.resetToBaked()
    #expect(store.tuning == .defaults)
    #expect(store.defaultTuning == .defaults)
    #expect(harness.applied.last == .defaults)
    #expect(harness.appliedAnalyses.last == Tuning.defaults.analysis)
    #expect(!harness.fileExists)
    #expect(!harness.defaultFileExists)
}

@MainActor
@Test func savingTheSavedDefaultRemovesTheFile() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    try harness.writeDefaultFile(#"{"eyeScale": 1.2}"#)
    let store = harness.makeStore()
    let eyeScale = try parameter("eyeScale")
    store.set(eyeScale, to: 1.0)
    harness.scheduler.fireAll()
    #expect(try harness.fileMembers() == ["eyeScale": 1.0])

    store.set(eyeScale, to: 1.2)
    harness.scheduler.fireAll()
    #expect(store.tuning == store.defaultTuning)
    #expect(!harness.fileExists)

    // Back at the baked value, which is no longer the default, so it is saved.
    store.set(eyeScale, to: eyeScale.defaultValue)
    harness.scheduler.fireAll()
    #expect(try String(contentsOf: harness.fileURL, encoding: .utf8) == "{}\n")
}

@MainActor
@Test func aSecondStoreOnTheSameFilesHoldsTheSameTuningAndDefault() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    let store: TuningStore = harness.store
    store.set(try parameter("eyeScale"), to: 1.2)
    store.set(try parameter("hueRange"), to: 22.5)
    #expect(store.saveAsDefault())
    store.set(try parameter("flowGain"), to: 1.5)
    store.set(try parameter("hueRange"), to: 10)
    harness.scheduler.fireAll()
    #expect(try harness.fileMembers() == ["eyeScale": 1.2, "flowGain": 1.5, "hueRange": 10])
    #expect(try harness.defaultFileMembers() == ["eyeScale": 1.2, "hueRange": 22.5])

    let applied = harness.applied.count
    let reloaded = harness.makeStore()
    #expect(reloaded.tuning == store.tuning)
    #expect(reloaded.defaultTuning == store.defaultTuning)
    #expect(reloaded.defaultTuning != .defaults)
    #expect(reloaded.tuning != reloaded.defaultTuning)
    #expect(harness.applied.count == applied)

    reloaded.reset()
    #expect(reloaded.tuning == store.defaultTuning)
    #expect(!harness.fileExists)
    let again = harness.makeStore()
    #expect(again.tuning == store.defaultTuning)
}

// MARK: - Switches

@MainActor
@Test func aSwitchIsAppliedAtOnceAndSavedLaterButNeverReachesTheAnalysis() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    harness.store.set(.glow, to: false)

    var expected = Tuning.defaults
    expected[effect: .glow] = false
    #expect(harness.store.tuning == expected)
    #expect(harness.applied == [expected])
    #expect(harness.changes == 1)
    #expect(harness.scheduler.work.map(\.delay) == [TuningStore.saveDelay])
    #expect(!harness.fileExists)

    harness.scheduler.fireAll()
    #expect(try String(contentsOf: harness.fileURL, encoding: .utf8) == "{\n  \"glowOn\": false\n}\n")
    #expect(harness.appliedAnalyses.isEmpty)

    harness.store.set(.glow, to: true)
    #expect(harness.store.tuning == .defaults)
    #expect(harness.applied == [expected, .defaults])
    #expect(harness.changes == 2)
    harness.scheduler.fireAll()
    #expect(!harness.fileExists)
    #expect(harness.appliedAnalyses.isEmpty)
}

@MainActor
@Test func aSwitchThatChangesNothingDoesNothing() {
    let harness = Harness()
    defer { harness.removeFolder() }
    for effect in Effect.allCases {
        harness.store.set(effect, to: true)
    }
    #expect(harness.store.tuning == .defaults)
    #expect(harness.applied.isEmpty)
    #expect(harness.changes == 0)
    #expect(harness.scheduler.work.isEmpty)
}

@MainActor
@Test func aSwitchLeavesAPendingAnalysisToGoAhead() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    harness.store.set(try parameter("bassToMid"), to: 200)
    harness.store.set(.pulse, to: false)
    harness.store.set(.sparks, to: false)
    #expect(harness.appliedAnalyses.isEmpty)

    harness.scheduler.fire(delay: TuningStore.analysisDelay)
    #expect(harness.appliedAnalyses == [harness.store.tuning.analysis])
    #expect(harness.store.tuning.bassToMid == 200)

    // The saves of the three changes come to one, with all three in it.
    var existedBeforeTheLastSave = true
    harness.scheduler.fire(delay: TuningStore.saveDelay) {
        existedBeforeTheLastSave = harness.fileExists
    }
    #expect(!existedBeforeTheLastSave)
    #expect(
        try String(contentsOf: harness.fileURL, encoding: .utf8)
            == "{\n  \"bassToMid\": 200.0,\n  \"sparksOn\": false,\n  \"pulseOn\": false\n}\n"
    )
    #expect(harness.scheduler.work.isEmpty)
}

@MainActor
@Test func aLaterValueStillReplacesTheAnalysisOfAnEarlierOne() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    harness.store.set(try parameter("bassToMid"), to: 200)
    harness.store.set(.glow, to: false)
    harness.store.set(try parameter("bassToMid"), to: 250)

    harness.scheduler.fire(delay: TuningStore.analysisDelay)
    #expect(harness.appliedAnalyses.count == 1)
    #expect(harness.appliedAnalyses.last == harness.store.tuning.analysis)
    #expect(harness.store.tuning.bassToMid == 250)
}

@MainActor
@Test func aNewStoreLoadsTheSavedSwitches() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    harness.store.set(.rays, to: false)
    harness.store.set(.colour, to: false)
    harness.scheduler.fireAll()

    let reloaded = harness.makeStore()
    #expect(reloaded.tuning == harness.store.tuning)
    #expect(!reloaded.tuning[effect: .rays])
    #expect(!reloaded.tuning[effect: .colour])
    #expect(reloaded.tuning[effect: .glow])
}

@MainActor
@Test func resetSwitchesEveryEffectBackOn() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    harness.store.set(.glow, to: false)
    harness.scheduler.fireAll()
    harness.store.set(.warp, to: false)
    #expect(harness.fileExists)

    harness.store.reset()
    #expect(harness.store.tuning == .defaults)
    #expect(Effect.allCases.allSatisfy { harness.store.tuning[effect: $0] })
    #expect(harness.applied.last == .defaults)
    #expect(!harness.fileExists)

    harness.scheduler.fireAll()
    #expect(!harness.fileExists)
}

@MainActor
@Test func saveAsDefaultKeepsTheSwitchesAndResetReturnsToThem() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    let store: TuningStore = harness.store
    store.set(.sparks, to: false)
    store.set(try parameter("eyeScale"), to: 1.2)
    #expect(store.saveAsDefault())
    #expect(
        try String(contentsOf: harness.defaultFileURL, encoding: .utf8)
            == "{\n  \"eyeScale\": 1.2,\n  \"sparksOn\": false\n}\n"
    )
    #expect(!store.defaultTuning[effect: .sparks])
    #expect(store.tuning == store.defaultTuning)

    // Switched back on, then reset: back to the default, with the sparks off.
    store.set(.sparks, to: true)
    store.set(.glow, to: false)
    #expect(store.tuning != store.defaultTuning)
    store.reset()
    #expect(store.tuning == store.defaultTuning)
    #expect(!store.tuning[effect: .sparks])
    #expect(store.tuning[effect: .glow])

    // Back at the default, so nothing is saved.
    harness.scheduler.fireAll()
    #expect(!harness.fileExists)

    // The baked values have every switch on; the default keeps its own.
    store.resetToBaked()
    #expect(store.tuning == .defaults)
    #expect(!store.defaultTuning[effect: .sparks])
    #expect(try String(contentsOf: harness.fileURL, encoding: .utf8) == "{}\n")

    let reloaded = harness.makeStore()
    #expect(!reloaded.defaultTuning[effect: .sparks])
    #expect(reloaded.tuning == .defaults)
}

@MainActor
@Test func aSwitchBackToTheDefaultRemovesTheFile() throws {
    let harness = Harness()
    defer { harness.removeFolder() }
    try harness.writeDefaultFile(#"{"highsOn": false}"#)
    let store = harness.makeStore()
    #expect(!store.tuning[effect: .highs])

    store.set(.highs, to: true)
    harness.scheduler.fireAll()
    #expect(try String(contentsOf: harness.fileURL, encoding: .utf8) == "{}\n")

    store.set(.highs, to: false)
    harness.scheduler.fireAll()
    #expect(store.tuning == store.defaultTuning)
    #expect(!harness.fileExists)
}
