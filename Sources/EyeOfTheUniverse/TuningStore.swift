import EyeCore
import Foundation
import os

/// Holds the tuning the user has set, applies each change of it, and keeps it in a JSON file.
///
/// A change reaches the scene at once, through `apply`. The analysis is given its new configuration
/// through `applyAnalysis` only once the changes have paused for `analysisDelay`, since a new one
/// makes it learn the level again; and the file is saved once they have paused for `saveDelay`. The
/// file holds only the values that differ from their defaults, and there is none while the tuning
/// is the defaults.
@MainActor
final class TuningStore {
    /// How long after the last change the analysis is given its new configuration, in seconds.
    static let analysisDelay = 0.3
    /// How long after the last change the tuning is saved, in seconds.
    static let saveDelay = 0.5

    /// `tuning.json`, beside the instance lock in the app's Application Support folder.
    static var defaultURL: URL {
        InstanceLock.defaultURL
            .deletingLastPathComponent()
            .appending(path: "tuning.json", directoryHint: .notDirectory)
    }

    private static let logger = Logger(subsystem: AppIdentity.bundleIdentifier, category: "tuning")

    let fileURL: URL
    private let schedule: ListeningController.Scheduler
    private let apply: @MainActor (Tuning) -> Void
    private let applyAnalysis: @MainActor (FeatureExtractor.Configuration) -> Void

    /// The tuning as the user has set it, every value in range.
    private(set) var tuning: Tuning

    /// Called after every change of `tuning`.
    var onChange: (@MainActor () -> Void)?

    /// Bumped by each change and by `reset()`. Scheduled work cannot be taken back from the
    /// scheduler, so when it fires it compares this with the value it was scheduled under, and only
    /// the work of the last change does anything.
    private var generation = 0
    /// Whether a save is scheduled and has not yet been made, by itself or by `flush()`.
    private var savePending = false

    /// Loads the tuning from `fileURL`. No file gives the defaults; a file that cannot be read or does
    /// not hold a JSON object gives the defaults too, is logged, and is left in place. Neither `apply`
    /// nor `applyAnalysis` is called: whoever makes the scene and the analysis starts them from
    /// `tuning`.
    init(
        fileURL: URL,
        schedule: @escaping ListeningController.Scheduler = ListeningController.scheduleOnMainQueue,
        apply: @escaping @MainActor (Tuning) -> Void,
        applyAnalysis: @escaping @MainActor (FeatureExtractor.Configuration) -> Void
    ) {
        self.fileURL = fileURL
        self.schedule = schedule
        self.apply = apply
        self.applyAnalysis = applyAnalysis
        tuning = Self.load(from: fileURL)
    }

    private static func load(from fileURL: URL) -> Tuning {
        guard FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) else {
            return .defaults
        }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            logger.error(
                "Could not read the tuning; using the defaults: \(error.localizedDescription, privacy: .public)"
            )
            return .defaults
        }
        guard let tuning = Tuning.decoding(data) else {
            logger.error("The tuning file does not hold a JSON object; using the defaults.")
            return .defaults
        }
        return tuning
    }

    /// Sets `parameter` to `value`, held to its range; a value that is not finite is ignored.
    ///
    /// If that changes the tuning, it is applied to the scene at once, to the analysis
    /// `analysisDelay` after the last change and saved `saveDelay` after it; then `onChange` is called.
    func set(_ parameter: TuningParameter, to value: Double) {
        var changed = tuning
        changed[parameter] = value
        guard changed != tuning else { return }
        tuning = changed
        apply(tuning)

        generation += 1
        let scheduled = generation
        schedule(Self.analysisDelay) { [weak self] in
            guard let self, self.generation == scheduled else { return }
            self.applyAnalysis(self.tuning.analysis)
        }
        savePending = true
        schedule(Self.saveDelay) { [weak self] in
            guard let self, self.generation == scheduled, self.savePending else { return }
            self.savePending = false
            self.save()
        }
        onChange?()
    }

    /// Goes back to the defaults: applies them to the scene and the analysis at once, cancels any
    /// scheduled work, removes the file, and calls `onChange`.
    func reset() {
        tuning = .defaults
        apply(tuning)
        applyAnalysis(tuning.analysis)
        generation += 1
        savePending = false
        removeFile()
        onChange?()
    }

    /// Writes the values that differ from their defaults to the file, atomically, making its folder
    /// if need be. While the tuning is the defaults, the file is removed instead. A failure is logged.
    func save() {
        guard tuning != .defaults else {
            removeFile()
            return
        }
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data(tuning.jsonText(changesOnly: true).utf8).write(to: fileURL, options: .atomic)
        } catch {
            Self.logger.error("Could not save the tuning: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Saves now if a save is scheduled, and cancels it. For when the app quits.
    func flush() {
        guard savePending else { return }
        savePending = false
        save()
    }

    /// Removes the file if there is one. A failure is logged.
    private func removeFile() {
        guard FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) else { return }
        do {
            try FileManager.default.removeItem(at: fileURL)
        } catch {
            Self.logger.error("Could not remove the tuning file: \(error.localizedDescription, privacy: .public)")
        }
    }
}
