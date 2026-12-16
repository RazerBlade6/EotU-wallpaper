import EyeCore
import Foundation

/// Holds the tuning the user has set, applies each change of it, and keeps it in two JSON files.
///
/// A change reaches the scene at once, through `apply`. The analysis is given its new configuration
/// through `applyAnalysis` only once the changes of values have paused for `analysisDelay`, since a
/// new one makes it learn the level again; a change of a switch never reaches the analysis. The
/// tuning is saved once the changes have paused for `saveDelay`.
///
/// The default is the tuning the user saved as the default on this Mac, kept in `defaultFileURL`;
/// with none saved, it is the baked values, `Tuning.defaults`. The tuning is kept in `fileURL`, and
/// there is no such file while the tuning is the default. Both files hold only the values that
/// differ from the baked values and the switches that are off, so `{}` is the baked values.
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

    /// `default-tuning.json`, beside `tuning.json`.
    static var defaultTuningURL: URL {
        InstanceLock.defaultURL
            .deletingLastPathComponent()
            .appending(path: "default-tuning.json", directoryHint: .notDirectory)
    }

    private static let logger = AppLog(category: "tuning")

    /// Where the tuning is kept.
    let fileURL: URL
    /// Where the default the user saved is kept.
    let defaultFileURL: URL
    private let schedule: ListeningController.Scheduler
    private let apply: @MainActor (Tuning) -> Void
    private let applyAnalysis: @MainActor (FeatureExtractor.Configuration) -> Void

    /// The tuning as the user has set it, every value in range.
    private(set) var tuning: Tuning

    /// The default: what the user saved with `saveAsDefault()`, or the baked values if nothing is
    /// saved. `reset()` goes back to it.
    private(set) var defaultTuning: Tuning

    /// Called after every change of `tuning` or of `defaultTuning`.
    var onChange: (@MainActor () -> Void)?

    /// Bumped by each change of a value and by `reset()` and `resetToBaked()`. Scheduled work cannot
    /// be taken back from the scheduler, so when the analysis's work fires it compares this with the
    /// value it was scheduled under, and only the work of the last such change does anything. A
    /// switch does not bump it, since it leaves the analysis as it is.
    private var analysisGeneration = 0
    /// Bumped by each change of a value or a switch and by `reset()` and `resetToBaked()`, and
    /// compared in the same way by the save's work, so that only the last change's save is made.
    private var saveGeneration = 0
    /// Whether a save is scheduled and has not yet been made, by itself or by `flush()`, nor
    /// cancelled.
    private var savePending = false

    /// Loads the default from `defaultFileURL`, then the tuning from `fileURL`. No default file gives
    /// the baked values as the default; no tuning file gives the default as the tuning. A file that
    /// cannot be read or does not hold a JSON object is treated as missing, is logged, and is left in
    /// place. Neither `apply` nor `applyAnalysis` is called: whoever makes the scene and the analysis
    /// starts them from `tuning`.
    init(
        fileURL: URL,
        defaultFileURL: URL,
        schedule: @escaping ListeningController.Scheduler = ListeningController.scheduleOnMainQueue,
        apply: @escaping @MainActor (Tuning) -> Void,
        applyAnalysis: @escaping @MainActor (FeatureExtractor.Configuration) -> Void
    ) {
        self.fileURL = fileURL
        self.defaultFileURL = defaultFileURL
        self.schedule = schedule
        self.apply = apply
        self.applyAnalysis = applyAnalysis
        let defaultTuning = Self.load(from: defaultFileURL, named: "the default tuning") ?? .defaults
        self.defaultTuning = defaultTuning
        tuning = Self.load(from: fileURL, named: "the tuning") ?? defaultTuning
    }

    /// The tuning the file at `fileURL` holds, read relative to the baked values; `nil` if there is
    /// no file, or if it cannot be read or does not hold a JSON object, which is logged. `name` is
    /// what the log calls it.
    private static func load(from fileURL: URL, named name: String) -> Tuning? {
        guard FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) else {
            return nil
        }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            logger.error("Could not read \(name); ignoring it: \(error.localizedDescription)")
            return nil
        }
        guard let tuning = Tuning.decoding(data) else {
            logger.error("The file of \(name) does not hold a JSON object; ignoring it.")
            return nil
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

        analysisGeneration += 1
        let scheduled = analysisGeneration
        schedule(Self.analysisDelay) { [weak self] in
            guard let self, self.analysisGeneration == scheduled else { return }
            self.applyAnalysis(self.tuning.analysis)
        }
        scheduleSave()
        onChange?()
    }

    /// Switches `effect` on or off.
    ///
    /// If that changes the tuning, it is applied to the scene at once and saved `saveDelay` after the
    /// last change; then `onChange` is called. The analysis is not given the tuning, since the switches
    /// do not change it and a new configuration would make it learn the level again; an analysis
    /// still waiting for an earlier change is left to go ahead.
    func set(_ effect: Effect, to isOn: Bool) {
        var changed = tuning
        changed[effect: effect] = isOn
        guard changed != tuning else { return }
        tuning = changed
        apply(tuning)
        scheduleSave()
        onChange?()
    }

    /// Schedules a save `saveDelay` from now, in place of any save scheduled before.
    private func scheduleSave() {
        saveGeneration += 1
        let scheduled = saveGeneration
        savePending = true
        schedule(Self.saveDelay) { [weak self] in
            guard let self, self.saveGeneration == scheduled, self.savePending else { return }
            self.savePending = false
            self.save()
        }
    }

    /// Goes back to the default: applies it to the scene and the analysis at once, cancels any
    /// scheduled work, removes the tuning file, and calls `onChange`.
    func reset() {
        tuning = defaultTuning
        apply(tuning)
        applyAnalysis(tuning.analysis)
        analysisGeneration += 1
        saveGeneration += 1
        savePending = false
        removeFile()
        onChange?()
    }

    /// Goes back to the baked values, leaving the default as it is: applies them to the scene and
    /// the analysis at once, cancels any scheduled work, saves at once, and calls `onChange`. The
    /// save removes the tuning file if the default is the baked values, and otherwise writes `{}`.
    func resetToBaked() {
        tuning = .defaults
        apply(tuning)
        applyAnalysis(tuning.analysis)
        analysisGeneration += 1
        saveGeneration += 1
        savePending = false
        save()
        onChange?()
    }

    /// Makes the tuning the default: writes the values that differ from the baked values and the
    /// switches that are off to the default file, atomically, making its folder if need be, or
    /// removes that file if the tuning is the baked values. Only if that worked is the tuning made
    /// the default, a scheduled save cancelled, the tuning file removed, and `onChange` called.
    /// Neither `apply` nor `applyAnalysis` is called, since the tuning stays as it is.
    ///
    /// - Returns: Whether it worked. A failure is logged and changes nothing.
    @discardableResult
    func saveAsDefault() -> Bool {
        do {
            if tuning == .defaults {
                try Self.removeItem(at: defaultFileURL)
            } else {
                try FileManager.default.createDirectory(
                    at: defaultFileURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try Data(tuning.jsonText(changesOnly: true).utf8).write(to: defaultFileURL, options: .atomic)
            }
        } catch {
            Self.logger.error("Could not save the default tuning: \(error.localizedDescription)")
            return false
        }
        defaultTuning = tuning
        // The analysis may still be waiting for this tuning, so only the save is cancelled.
        savePending = false
        removeFile()
        onChange?()
        return true
    }

    /// Writes the values that differ from the baked values and the switches that are off to the
    /// tuning file, atomically, making its folder if need be. While the tuning is the default, the
    /// file is removed instead. A failure is logged.
    func save() {
        guard tuning != defaultTuning else {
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
            Self.logger.error("Could not save the tuning: \(error.localizedDescription)")
        }
    }

    /// Saves now if a save is scheduled, and cancels it. For when the app quits.
    func flush() {
        guard savePending else { return }
        savePending = false
        save()
    }

    /// Removes the tuning file if there is one. A failure is logged.
    private func removeFile() {
        do {
            try Self.removeItem(at: fileURL)
        } catch {
            Self.logger.error("Could not remove the tuning file: \(error.localizedDescription)")
        }
    }

    /// Removes the file at `url` if there is one.
    private static func removeItem(at url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return }
        try FileManager.default.removeItem(at: url)
    }
}
