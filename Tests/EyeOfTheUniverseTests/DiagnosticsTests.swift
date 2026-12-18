@testable import EyeOfTheUniverse
import EyeCore
import Foundation
import Security
import Testing

// The report is built from plain values here: no real display, clipboard or signature is read.

private let utc = TimeZone(identifier: "UTC")!

/// The given time of 14 December 2026, UTC.
private func december14(_ hour: Int, _ minute: Int, _ second: Int) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc
    let parts = DateComponents(year: 2026, month: 12, day: 14, hour: hour, minute: minute, second: second)
    return calendar.date(from: parts)!
}

private let drawingView = ViewDiagnostics(
    drawable: ViewDiagnostics.Drawable(format: "bgr10a2Unorm", width: 3024, height: 1964),
    framesPerSecond: 60,
    cpuTime: 0.0004,
    worstCPUTime: 0.0009,
    gpuTime: 0.0011,
    worstGPUTime: 0.0016,
    isSuspended: false,
    isPlaybackPaused: false,
    isDrawing: true
)

private let builtIn = DiagnosticsReport.Display(
    kind: .display(1),
    isBuiltIn: true,
    scale: 2,
    maximumRefreshRate: 120,
    visibility: .visible,
    view: drawingView
)

/// The example in the design, value for value.
private let example = DiagnosticsReport(
    date: december14(17, 40, 12),
    timeZone: utc,
    version: DiagnosticsReport.Version(shortVersion: "0.1.0", build: "1"),
    uptime: 2 * 3600 + 14 * 60 + 30,
    system: DiagnosticsReport.System(osVersion: "26.7.3", osBuild: "25G123", model: "Mac16,8", chip: "Apple M5 Pro"),
    launchFlags: [],
    displays: [builtIn],
    playback: .running,
    power: PowerConditions(),
    audio: ListeningController.Diagnostics(
        isListening: true,
        isTapRunning: true,
        format: AudioTapFormat(sampleRate: 48000, channelCount: 2, isInterleaved: true),
        callbacksPerSecond: 100,
        secondsSinceLastSound: 0.4,
        peak: Float(pow(10, -12.3 / 20)),
        rebuilds: 2,
        cannotHearAudio: false
    ),
    startAtLogin: DiagnosticsReport.StartAtLogin(state: .on, status: .enabled, isInApplicationsFolder: true),
    signature: .certificate,
    logEntries: [
        RecentLog.Entry(
            date: december14(17, 38, 2), category: "playback", level: .notice, message: "Playback changed: running"
        ),
        RecentLog.Entry(
            date: december14(17, 39, 40), category: "audio", level: .error, message: "Could not start the tap"
        ),
    ]
)

private let exampleText = """
    Eye of the Universe diagnostics, 2026-12-14 17:40:12
    App: version 0.1.0 (1), running 2 h 14 min
    System: macOS 26.7.3 (25G123), Mac16,8, Apple M5 Pro
    Launch flags: none

    Display 1 (built-in): 3024x1964 pixels, scale 2, 120 Hz, drawable bgr10a2Unorm, visible
      drawing 60.0 frames/s, CPU 0.4 ms (worst 0.9), GPU 1.1 ms (worst 1.6)

    Playback: running
    Power: mains, Low Power Mode off

    Audio: listening, 48000 Hz 2 ch
      100 callbacks/s, last sound 0.4 s ago, peak -12.3 dBFS over the last 10 s
      rebuilds: 2, can't hear audio: no
    Voice: off

    Start at Login: on (status enabled), in the Applications folder: yes, signature: certificate

    Last log lines:
      17:38:02 [playback] Playback changed: running
      17:39:40 [audio] error: Could not start the tap
    """

/// The report's lines.
private func lines(_ report: DiagnosticsReport) -> [String] {
    report.text.components(separatedBy: "\n")
}

/// The example with `change` made to it.
private func example(_ change: (inout DiagnosticsReport) -> Void) -> DiagnosticsReport {
    var report = example
    change(&report)
    return report
}

// MARK: - The text

@Test func theReportReadsAsTheExample() {
    #expect(example.text == exampleText)
}

@Test func theDateAndTheLogTimesAreInTheReportsTimeZone() {
    let report = example { $0.timeZone = TimeZone(secondsFromGMT: 3600)! }
    #expect(lines(report)[0] == "Eye of the Universe diagnostics, 2026-12-14 18:40:12")
    #expect(lines(report).suffix(2) == [
        "  18:38:02 [playback] Playback changed: running",
        "  18:39:40 [audio] error: Could not start the tap",
    ])
}

@Test func theVersionLineFollowsTheMenusRule() {
    func appLine(_ short: String?, _ build: String?) -> String {
        lines(example { $0.version = DiagnosticsReport.Version(shortVersion: short, build: build) })[1]
    }
    #expect(appLine("0.1.0", nil) == "App: version 0.1.0, running 2 h 14 min")
    #expect(appLine("0.1.0", "") == "App: version 0.1.0, running 2 h 14 min")
    #expect(appLine(nil, "1") == "App: version unknown, running 2 h 14 min")
}

@Test func unreadableSystemFactsReadNA() {
    let report = example {
        $0.system = DiagnosticsReport.System(osVersion: "26.7", osBuild: nil, model: nil, chip: nil)
    }
    #expect(lines(report)[2] == "System: macOS 26.7 (n/a), n/a, n/a")
}

@Test func theLaunchFlagsAreListedInOrder() {
    let report = example { $0.launchFlags = ["--stats", "--window", "--print-diagnostics"] }
    #expect(lines(report)[3] == "Launch flags: --stats --window --print-diagnostics")
}

@Test func withNoDisplaysTheReportSaysSo() {
    let report = example { $0.displays = [] }
    #expect(lines(report)[4...6] == ["", "Displays: none", ""])
    #expect(lines(report)[7] == "Playback: running")
}

@Test func anExternalDisplayIsNotMarkedBuiltIn() {
    var external = builtIn
    external.kind = .display(723_458_934)
    external.isBuiltIn = false
    external.scale = 1
    external.maximumRefreshRate = 60
    external.view?.drawable = ViewDiagnostics.Drawable(format: "bgr10a2Unorm", width: 2560, height: 1440)
    let report = example { $0.displays = [builtIn, external] }
    #expect(lines(report)[5...8] == [
        "Display 1 (built-in): 3024x1964 pixels, scale 2, 120 Hz, drawable bgr10a2Unorm, visible",
        "  drawing 60.0 frames/s, CPU 0.4 ms (worst 0.9), GPU 1.1 ms (worst 1.6)",
        "Display 723458934: 2560x1440 pixels, scale 1, 60 Hz, drawable bgr10a2Unorm, visible",
        "  drawing 60.0 frames/s, CPU 0.4 ms (worst 0.9), GPU 1.1 ms (worst 1.6)",
    ])
    #expect(lines(report)[9] == "")
}

@Test func aHiddenDisplayNamesItsReasonsAndIsNotDrawing() {
    var hidden = builtIn
    hidden.visibility = .hidden([.occluded, .screensAsleep])
    hidden.view?.isSuspended = true
    hidden.view?.isDrawing = false
    let report = example { $0.displays = [hidden] }
    #expect(lines(report)[5...6] == [
        "Display 1 (built-in): 3024x1964 pixels, scale 2, 120 Hz, drawable bgr10a2Unorm, "
            + "hidden (occluded, screens asleep)",
        "  not drawing: hidden",
    ])
}

@Test func aPausedViewThatHasShownItsStillIsNotDrawing() {
    var paused = builtIn
    paused.view?.isPlaybackPaused = true
    paused.view?.isDrawing = false
    let report = example {
        $0.displays = [paused]
        $0.playback = .pausedByUser
    }
    #expect(lines(report)[6] == "  not drawing: paused")
}

@Test func aViewThatHasDrawnNothingHasNothingToReport() {
    var fresh = builtIn
    fresh.view = ViewDiagnostics(isSuspended: false, isPlaybackPaused: false, isDrawing: true)
    let report = example { $0.displays = [fresh] }
    #expect(lines(report)[5...6] == [
        "Display 1 (built-in): n/a pixels, scale 2, 120 Hz, drawable n/a, visible",
        "  drawing n/a frames/s, CPU n/a (worst n/a), GPU n/a (worst n/a)",
    ])
}

@Test func aWindowWithoutAViewAndUnknownFactsReadNA() {
    var plain = builtIn
    plain.view = nil
    plain.scale = nil
    plain.maximumRefreshRate = nil
    plain.visibility = .unknown
    let report = example { $0.displays = [plain] }
    #expect(lines(report)[5...6] == [
        "Display 1 (built-in): n/a pixels, scale n/a, n/a Hz, drawable n/a, visibility n/a",
        "  not drawing: no renderer",
    ])
}

@Test func thePreviewWindowIsListedAsSuch() {
    var preview = builtIn
    preview.kind = .preview
    preview.isBuiltIn = false
    preview.scale = 1.5
    preview.view?.drawable = ViewDiagnostics.Drawable(format: "bgr10a2Unorm", width: 1600, height: 1000)
    let report = example { $0.displays = [preview] }
    #expect(lines(report)[5] == "Preview window: 1600x1000 pixels, scale 1.5, 120 Hz, drawable bgr10a2Unorm, visible")
}

@Test func thePlaybackAndPowerLinesNameEachState() {
    #expect(lines(example { $0.playback = .pausedByUser })[8] == "Playback: paused by user")
    #expect(lines(example { $0.playback = .pausedByPower })[8] == "Playback: paused by power")
    #expect(lines(example { $0.power = PowerConditions(onBattery: true) })[9] == "Power: battery, Low Power Mode off")
    #expect(
        lines(example { $0.power = PowerConditions(onBattery: true, lowPowerMode: true) })[9]
            == "Power: battery, Low Power Mode on"
    )
}

@Test func whileNotListeningTheAudioSectionIsOneLine() {
    let report = example {
        $0.audio = ListeningController.Diagnostics(
            isListening: false, isTapRunning: false, rebuilds: 3, cannotHearAudio: false
        )
    }
    #expect(lines(report)[10...14] == [
        "",
        "Audio: not listening",
        "Voice: off",
        "",
        "Start at Login: on (status enabled), in the Applications folder: yes, signature: certificate",
    ])
}

@Test func listeningWithTheTapDownSaysSo() {
    let report = example {
        $0.audio = ListeningController.Diagnostics(
            isListening: true, isTapRunning: false, rebuilds: 4, cannotHearAudio: true
        )
    }
    #expect(lines(report)[11...13] == [
        "Audio: listening, tap not running",
        "  n/a callbacks/s, last sound: none yet, peak n/a over the last 10 s",
        "  rebuilds: 4, can't hear audio: yes",
    ])
}

@Test func noSoundYetAndASilentPeakAreSaidInWords() {
    let report = example {
        $0.audio.secondsSinceLastSound = nil
        $0.audio.peak = 0
    }
    #expect(lines(report)[12] == "  100 callbacks/s, last sound: none yet, peak: silent over the last 10 s")
}

@Test func theVoiceLineSaysWhatTheClassifierIsDoing() {
    #expect(lines(example)[14] == "Voice: off")
    #expect(lines(example { $0.audio.voice = .running })[14] == "Voice: classifier running")
    #expect(
        lines(example { $0.audio.voice = .failed("the model could not be loaded from /System/Library/x") })[14]
            == "Voice: classifier failed: the model could not be loaded from <path>"
    )
    // While not listening the classifier is off, and the line follows the audio's one line.
    let notListening = example {
        $0.audio = ListeningController.Diagnostics(
            isListening: false, isTapRunning: false, rebuilds: 0, cannotHearAudio: false
        )
    }
    #expect(lines(notListening)[11...12] == ["Audio: not listening", "Voice: off"])
}

@Test func startAtLoginNamesItsStateAndTheRawStatus() {
    func line(
        _ state: LoginItemController.State,
        _ status: LoginItemStatus,
        inApplications: Bool,
        _ signature: DiagnosticsReport.Signature
    ) -> String {
        let report = example {
            $0.startAtLogin = DiagnosticsReport.StartAtLogin(
                state: state, status: status, isInApplicationsFolder: inApplications
            )
            $0.signature = signature
        }
        return lines(report)[16]
    }
    #expect(line(.off, .notRegistered, inApplications: true, .adHoc)
        == "Start at Login: off (status not registered), in the Applications folder: yes, signature: ad-hoc")
    #expect(line(.needsApproval, .requiresApproval, inApplications: true, .unsigned)
        == "Start at Login: needs approval (status requires approval), in the Applications folder: yes, "
        + "signature: unsigned")
    #expect(line(.unavailable, .notFound, inApplications: false, .unknown)
        == "Start at Login: unavailable (status not found), in the Applications folder: no, signature: unknown")
}

@Test func withNoLogLinesTheReportSaysSo() {
    let report = example { $0.logEntries = [] }
    #expect(lines(report).last == "Last log lines: none")
    #expect(lines(report)[lines(report).count - 2] == "")
}

@Test func infoLinesHaveNoLevelAndEveryLineIsRedacted() {
    let report = example {
        $0.logEntries = [
            RecentLog.Entry(
                date: december14(9, 5, 0), category: "windows", level: .info, message: "Created window for display 1"
            ),
            RecentLog.Entry(
                date: december14(9, 5, 1), category: "still", level: .error,
                message: "still: failed: Could not write \"Eye - Studio Display.png\": denied"
            ),
        ]
    }
    #expect(lines(report).suffix(3) == [
        "Last log lines:",
        "  09:05:00 [windows] Created window for display 1",
        "  09:05:01 [still] error: still: failed: Could not write \"…\": denied",
    ])
}

// MARK: - The pieces

@Test func theRedactionTakesOutQuotedTextAndPaths() {
    let redact = DiagnosticsReport.redacted
    #expect(redact("still: saved \"Eye of the Universe - Studio Display 5120x2880.png\", 5120x2880")
        == "still: saved \"…\", 5120x2880")
    #expect(redact("Could not write “My Display.png”: denied") == "Could not write “…”: denied")
    #expect(redact("one \"a\" two \"b\"") == "one \"…\" two \"…\"")
    #expect(redact("Could not read /Users/someone/Library/tuning.json now") == "Could not read <path> now")
    #expect(redact("in ~/Library/Application Support") == "in <path> Support")
    #expect(redact("at file:///Users/someone/x.png") == "at <path>")
    #expect(redact("/private/var/x") == "<path>")
    // Words with a slash inside, rates among them, are left alone, and so is the spacing.
    #expect(redact("94 callbacks/s,  48000 frames/s") == "94 callbacks/s,  48000 frames/s")
    #expect(redact("a/b ~user") == "a/b ~user")
    // An unpaired quote has nothing between it and another.
    #expect(redact("He said \"hello") == "He said \"hello")
    #expect(redact("") == "")
}

@Test func theUptimeIsSaidInItsTwoLargestUnits() {
    let uptime = DiagnosticsReport.uptimeText
    #expect(uptime(0) == "0 s")
    #expect(uptime(45) == "45 s")
    #expect(uptime(59.9) == "59 s")
    #expect(uptime(60) == "1 min")
    #expect(uptime(3 * 60 + 59) == "3 min")
    #expect(uptime(3599) == "59 min")
    #expect(uptime(3600) == "1 h 0 min")
    #expect(uptime(2 * 3600 + 14 * 60 + 5) == "2 h 14 min")
    #expect(uptime(86399) == "23 h 59 min")
    #expect(uptime(86400) == "1 d 0 h")
    #expect(uptime(3 * 86400 + 4 * 3600 + 59 * 60) == "3 d 4 h")
    #expect(uptime(-5) == "0 s")
    #expect(uptime(.nan) == "0 s")
}

@Test func theSignatureIsClassifiedFromItsSigningInformation() {
    let classify = DiagnosticsReport.classifySignature
    let adhoc = SecCodeSignatureFlags.adhoc.rawValue
    let runtime = SecCodeSignatureFlags.runtime.rawValue
    #expect(classify(errSecSuccess, adhoc, 0, true) == .adHoc)
    #expect(classify(errSecSuccess, adhoc | runtime, 0, true) == .adHoc)
    #expect(classify(errSecSuccess, runtime, 3, true) == .certificate)
    #expect(classify(errSecSuccess, nil, 1, true) == .certificate)
    #expect(classify(errSecSuccess, nil, 0, false) == .unsigned)
    #expect(classify(errSecCSUnsigned, nil, 0, false) == .unsigned)
    #expect(classify(errSecSuccess, 0, 0, true) == .unknown)
    #expect(classify(errSecCSStaticCodeNotFound, nil, 0, false) == .unknown)
    #expect(classify(errSecParam, adhoc, 2, true) == .unknown)
}

@Test func theLaunchFlagsAreTheArgumentsThatStartWithTwoHyphens() {
    #expect(DiagnosticsReport.launchFlags(in: []) == [])
    #expect(DiagnosticsReport.launchFlags(in: ["--stats"]) == ["--stats"])
    #expect(
        DiagnosticsReport.launchFlags(
            in: ["--window", "/Users/someone/file", "-NSDocumentRevisionsDebugMode", "YES", "--stats"]
        ) == ["--window", "--stats"]
    )
}

// MARK: - Copying

@MainActor
private final class CopyHarness {
    var clipboard: [String] = []
    var lines: [String] = []
    let recent = RecentLog()

    func makeDiagnostics(printsStats: Bool) -> Diagnostics {
        let report = example
        return Diagnostics(
            collaborators: Diagnostics.Collaborators(
                now: { report.date },
                uptime: { report.uptime },
                version: { report.version },
                system: { report.system },
                launchFlags: { report.launchFlags },
                displays: { report.displays },
                playback: { report.playback },
                power: { report.power },
                audio: { report.audio },
                startAtLogin: { report.startAtLogin },
                signature: { report.signature },
                logEntries: { report.logEntries },
                setClipboard: { [unowned self] in self.clipboard.append($0) }
            ),
            timeZone: utc,
            printsStats: printsStats,
            output: { [unowned self] in self.lines.append($0) },
            log: AppLog(category: "diagnostics", recent: recent, clock: { report.date })
        )
    }
}

@MainActor
@Test func theReportIsGatheredFromTheCollaborators() {
    let harness = CopyHarness()
    #expect(harness.makeDiagnostics(printsStats: false).report() == example)
}

@MainActor
@Test func copyingPutsTheTextOnTheClipboardAndLogsIt() {
    let harness = CopyHarness()
    let diagnostics = harness.makeDiagnostics(printsStats: true)
    diagnostics.copy()
    #expect(harness.clipboard == [exampleText])
    #expect(harness.lines == ["diagnostics: copied, 21 lines"])
    #expect(harness.recent.entries == [
        RecentLog.Entry(
            date: example.date, category: "diagnostics", level: .notice, message: "diagnostics: copied, 21 lines"
        ),
    ])
}

@MainActor
@Test func withoutStatsCopyingPrintsNothingButStillLogs() {
    let harness = CopyHarness()
    harness.makeDiagnostics(printsStats: false).copy()
    #expect(harness.clipboard == [exampleText])
    #expect(harness.lines.isEmpty)
    #expect(harness.recent.entries.map(\.message) == ["diagnostics: copied, 21 lines"])
}

@Test func theCopiedStatsLineCountsTheLines() {
    #expect(Diagnostics.statsLine(.copied(lines: 20)) == "diagnostics: copied, 20 lines")
}
