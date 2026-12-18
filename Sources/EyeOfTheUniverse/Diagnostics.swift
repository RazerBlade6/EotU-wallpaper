import AppKit
import CoreGraphics
import EyeCore
import Foundation
import Security

/// Everything Copy Diagnostics reports, as plain values, and the text made from them.
///
/// The text is a pure function of the values, so every variant is tested without the app. It holds
/// no audio, no device or display names and no file paths: displays are known by their number, and
/// the log lines are redacted.
struct DiagnosticsReport: Sendable, Equatable {
    /// The bundle's version and build, as in its Info.plist.
    struct Version: Sendable, Equatable {
        var shortVersion: String?
        var build: String?
    }

    /// The Mac and its system. Each value is `nil` when it cannot be read.
    struct System: Sendable, Equatable {
        /// For example `26.7.3`.
        var osVersion: String
        /// For example `25G123`.
        var osBuild: String?
        /// For example `Mac16,8`.
        var model: String?
        /// For example `Apple M5 Pro`.
        var chip: String?
    }

    /// One wallpaper display, or the `--window` preview.
    struct Display: Sendable, Equatable {
        enum Kind: Sendable, Equatable {
            /// A wallpaper display, by its display ID: the number the `display N:` stats lines and
            /// the logs use.
            case display(CGDirectDisplayID)
            /// The `--window` preview, which has no wallpaper window.
            case preview
        }

        enum Visibility: Sendable, Equatable {
            case visible
            /// With every reason in force, in the order of `HiddenReason`'s cases.
            case hidden([HiddenReason])
            /// Nothing has decided it yet.
            case unknown
        }

        var kind: Kind
        var isBuiltIn: Bool
        /// Pixels per point.
        var scale: Double?
        /// The screen's highest refresh rate, in frames per second.
        var maximumRefreshRate: Int?
        var visibility: Visibility
        /// `nil` for a window without a Metal view: without a renderer the windows are plain black.
        var view: ViewDiagnostics?
    }

    struct StartAtLogin: Sendable, Equatable {
        var state: LoginItemController.State
        var status: LoginItemStatus
        var isInApplicationsFolder: Bool
    }

    /// How the running app is signed. The certificate's name is never reported.
    enum Signature: Sendable, Equatable {
        case certificate
        case adHoc
        case unsigned
        /// The signature could not be read.
        case unknown

        var name: String {
            switch self {
            case .certificate: "certificate"
            case .adHoc: "ad-hoc"
            case .unsigned: "unsigned"
            case .unknown: "unknown"
            }
        }
    }

    var date: Date
    /// The time zone the date and the log lines' times are written in.
    var timeZone: TimeZone
    var version: Version
    /// Seconds since launch.
    var uptime: Double
    var system: System
    /// The arguments that start with `--`, in order.
    var launchFlags: [String]
    /// The wallpaper displays in ascending order of ID, or the one preview.
    var displays: [Display]
    var playback: PlaybackState
    var power: PowerConditions
    var audio: ListeningController.Diagnostics
    var startAtLogin: StartAtLogin
    var signature: Signature
    /// Oldest first.
    var logEntries: [RecentLog.Entry]

    // MARK: - The text

    var text: String {
        var lines = [
            "\(AppIdentity.name) diagnostics, \(Self.dateTime(date, timeZone: timeZone))",
            "App: version \(Self.versionText(version)), running \(Self.uptimeText(uptime))",
            "System: macOS \(system.osVersion) (\(system.osBuild ?? "n/a")), "
                + "\(system.model ?? "n/a"), \(system.chip ?? "n/a")",
            "Launch flags: \(launchFlags.isEmpty ? "none" : launchFlags.joined(separator: " "))",
            "",
        ]
        if displays.isEmpty {
            lines.append("Displays: none")
        } else {
            for display in displays {
                lines += Self.lines(for: display)
            }
        }
        lines += [
            "",
            "Playback: \(Self.playbackText(playback))",
            "Power: \(power.onBattery ? "battery" : "mains"), Low Power Mode \(power.lowPowerMode ? "on" : "off")",
            "",
        ]
        lines += Self.lines(for: audio)
        lines.append(Self.voiceLine(audio.voice))
        lines += [
            "",
            "Start at Login: \(Self.loginStateText(startAtLogin.state)) (status \(startAtLogin.status.name)), "
                + "in the Applications folder: \(startAtLogin.isInApplicationsFolder ? "yes" : "no"), "
                + "signature: \(signature.name)",
            "",
        ]
        if logEntries.isEmpty {
            lines.append("Last log lines: none")
        } else {
            lines.append("Last log lines:")
            for entry in logEntries {
                let time = ListeningController.clockTime(entry.date, timeZone: timeZone)
                let level = entry.level == .error ? "error: " : ""
                lines.append("  \(time) [\(entry.category)] \(level)\(Self.redacted(entry.message))")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// A display's two lines: what it is, then how its view is drawing.
    private static func lines(for display: Display) -> [String] {
        let label = switch display.kind {
        case let .display(id): display.isBuiltIn ? "Display \(id) (built-in)" : "Display \(id)"
        case .preview: "Preview window"
        }
        let drawable = display.view?.drawable
        let pixels = drawable.map { "\($0.width)x\($0.height)" } ?? "n/a"
        let scale = display.scale.map { String(format: "%g", $0) } ?? "n/a"
        let refresh = display.maximumRefreshRate.map(String.init) ?? "n/a"
        let visibility = switch display.visibility {
        case .visible: "visible"
        case let .hidden(reasons) where reasons.isEmpty: "hidden"
        case let .hidden(reasons): "hidden (\(reasons.map(\.name).joined(separator: ", ")))"
        case .unknown: "visibility n/a"
        }
        let first = "\(label): \(pixels) pixels, scale \(scale), \(refresh) Hz, "
            + "drawable \(drawable?.format ?? "n/a"), \(visibility)"

        let second: String
        if let view = display.view {
            if view.isDrawing {
                let rate = view.framesPerSecond.map { String(format: "%.1f", $0) } ?? "n/a"
                second = "drawing \(rate) frames/s, CPU \(time(view.cpuTime, worst: view.worstCPUTime)), "
                    + "GPU \(time(view.gpuTime, worst: view.worstGPUTime))"
            } else {
                second = view.isSuspended ? "not drawing: hidden" : "not drawing: paused"
            }
        } else {
            second = "not drawing: no renderer"
        }
        return [first, "  \(second)"]
    }

    /// `0.4 ms (worst 0.9)`, with `n/a` for either value not measured.
    private static func time(_ mean: Double?, worst: Double?) -> String {
        let meanText = mean.map { String(format: "%.1f ms", $0 * 1000) } ?? "n/a"
        let worstText = worst.map { String(format: "%.1f", $0 * 1000) } ?? "n/a"
        return "\(meanText) (worst \(worstText))"
    }

    /// One line while not listening; otherwise three.
    private static func lines(for audio: ListeningController.Diagnostics) -> [String] {
        guard audio.isListening else { return ["Audio: not listening"] }
        let first = audio.isTapRunning
            ? "Audio: listening, \(audio.format?.summary ?? "n/a")"
            : "Audio: listening, tap not running"
        let rate = audio.callbacksPerSecond.map { String(format: "%.0f", $0) } ?? "n/a"
        let lastSound = audio.secondsSinceLastSound.map { String(format: "last sound %.1f s ago", $0) }
            ?? "last sound: none yet"
        let window = String(format: "%.0f", ListeningHealth.peakWindow)
        let peak: String
        if let value = audio.peak {
            peak = value > 0
                ? String(format: "peak %.1f dBFS", AudioLevel.dBFS(amplitude: Double(value)))
                : "peak: silent"
        } else {
            peak = "peak n/a"
        }
        return [
            first,
            "  \(rate) callbacks/s, \(lastSound), \(peak) over the last \(window) s",
            "  rebuilds: \(audio.rebuilds), can't hear audio: \(audio.cannotHearAudio ? "yes" : "no")",
        ]
    }

    /// The sound classifier's line: off, running, or failed with the reason, redacted as the log
    /// lines are.
    private static func voiceLine(_ status: VoiceClassifierStatus) -> String {
        switch status {
        case .off: "Voice: off"
        case .running: "Voice: classifier running"
        case let .failed(reason): "Voice: classifier failed: \(redacted(reason))"
        }
    }

    private static func playbackText(_ state: PlaybackState) -> String {
        switch state {
        case .running: "running"
        case .pausedByUser: "paused by user"
        case .pausedByPower: "paused by power"
        }
    }

    private static func loginStateText(_ state: LoginItemController.State) -> String {
        switch state {
        case .on: "on"
        case .off: "off"
        case .needsApproval: "needs approval"
        case .unavailable: "unavailable"
        }
    }

    // MARK: - Pieces

    /// `2026-12-14 17:40:12` in `timeZone`, in 24-hour form whatever the user's locale.
    static func dateTime(_ date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let day = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        return "\(day) \(ListeningController.clockTime(date, timeZone: timeZone))"
    }

    /// `0.1.0 (1)`, by the rule of the menu's version line.
    static func versionText(_ version: Version) -> String {
        guard let short = version.shortVersion, !short.isEmpty else { return "unknown" }
        guard let build = version.build, !build.isEmpty else { return short }
        return "\(short) (\(build))"
    }

    /// How long the app has run, to the two largest units that matter: `45 s`, `3 min`,
    /// `2 h 14 min`, `3 d 4 h`. Rounded down.
    static func uptimeText(_ seconds: Double) -> String {
        let total = seconds.isFinite && seconds > 0 ? Int(seconds) : 0
        switch total {
        case ..<60: return "\(total) s"
        case ..<3600: return "\(total / 60) min"
        case ..<86400: return "\(total / 3600) h \(total % 3600 / 60) min"
        default: return "\(total / 86400) d \(total % 86400 / 3600) h"
        }
    }

    /// The arguments that start with `--`, in order: the flags the app was launched with, without
    /// anything else on the command line, such as a path.
    static func launchFlags(in arguments: [String]) -> [String] {
        arguments.filter { $0.hasPrefix("--") }
    }

    /// A log message with anything that might be private taken out: the text between straight or
    /// curly double quotes (file and display names) becomes `…`, the quotes kept, and every
    /// whitespace-separated word that starts with `/`, `~/` or `file:` becomes `<path>`.
    static func redacted(_ message: String) -> String {
        let unquoted = message
            .replacing(/"[^"]+"/, with: "\"…\"")
            .replacing(/“[^”]+”/, with: "“…”")
        var result = ""
        var word = ""
        func flush() {
            let isPath = word.hasPrefix("/") || word.hasPrefix("~/") || word.hasPrefix("file:")
            result += isPath ? "<path>" : word
            word = ""
        }
        for character in unquoted {
            if character.isWhitespace {
                flush()
                result.append(character)
            } else {
                word.append(character)
            }
        }
        flush()
        return result
    }

    /// The ad-hoc flag wins, as an ad-hoc signature has no certificate; then any certificate.
    /// Signing information read without failure but without an identifier is code with no
    /// signature at all. `status` is the first failure in reading it, or success.
    static func classifySignature(
        status: OSStatus, flags: UInt32?, certificateCount: Int, hasIdentifier: Bool
    ) -> Signature {
        if status == errSecCSUnsigned { return .unsigned }
        guard status == errSecSuccess else { return .unknown }
        if let flags, flags & SecCodeSignatureFlags.adhoc.rawValue != 0 { return .adHoc }
        if certificateCount > 0 { return .certificate }
        return hasIdentifier ? .unknown : .unsigned
    }

    // MARK: - Reading the system

    /// The running app's signature, read from its own code.
    static func readSignature() -> Signature {
        var code: SecCode?
        var status = SecCodeCopySelf([], &code)
        guard status == errSecSuccess, let code else {
            return classifySignature(status: status, flags: nil, certificateCount: 0, hasIdentifier: false)
        }
        var staticCode: SecStaticCode?
        status = SecCodeCopyStaticCode(code, [], &staticCode)
        guard status == errSecSuccess, let staticCode else {
            return classifySignature(status: status, flags: nil, certificateCount: 0, hasIdentifier: false)
        }
        var information: CFDictionary?
        status = SecCodeCopySigningInformation(
            staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information
        )
        guard status == errSecSuccess else {
            return classifySignature(status: status, flags: nil, certificateCount: 0, hasIdentifier: false)
        }
        guard let values = information as? [String: Any] else { return .unknown }
        return classifySignature(
            status: status,
            flags: (values[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value,
            certificateCount: (values[kSecCodeInfoCertificates as String] as? [Any])?.count ?? 0,
            hasIdentifier: values[kSecCodeInfoIdentifier as String] != nil
        )
    }

    /// The macOS version, its build, the Mac's model and its chip.
    static func readSystem() -> System {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        var osVersion = "\(version.majorVersion).\(version.minorVersion)"
        if version.patchVersion != 0 {
            osVersion += ".\(version.patchVersion)"
        }
        return System(
            osVersion: osVersion,
            osBuild: sysctlString("kern.osversion"),
            model: sysctlString("hw.model"),
            chip: sysctlString("machdep.cpu.brand_string")
        )
    }

    /// A string `sysctl` value, or `nil` if it cannot be read or is empty.
    static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let text = String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

/// Gathers the diagnostics report from the app, and copies it to the clipboard for the user to
/// paste into a message. With `--stats` it prints, and it always logs, one line per copy.
@MainActor
final class Diagnostics {
    /// Where stats lines go; standard output in the app.
    typealias Output = ListeningController.Output

    /// Where each value comes from. The real ones are supplied by the app delegate; tests supply
    /// fakes, so the real clipboard is never touched from them.
    struct Collaborators {
        var now: @MainActor () -> Date
        /// Seconds since launch.
        var uptime: @MainActor () -> Double
        var version: @MainActor () -> DiagnosticsReport.Version
        var system: @MainActor () -> DiagnosticsReport.System
        var launchFlags: @MainActor () -> [String]
        var displays: @MainActor () -> [DiagnosticsReport.Display]
        var playback: @MainActor () -> PlaybackState
        var power: @MainActor () -> PowerConditions
        var audio: @MainActor () -> ListeningController.Diagnostics
        var startAtLogin: @MainActor () -> DiagnosticsReport.StartAtLogin
        var signature: @MainActor () -> DiagnosticsReport.Signature
        /// The app's last log lines, oldest first.
        var logEntries: @MainActor () -> [RecentLog.Entry]
        /// Replaces what the clipboard holds with the text.
        var setClipboard: @MainActor (String) -> Void
    }

    /// The stats and log lines.
    enum StatsEvent: Equatable {
        case copied(lines: Int)
    }

    private let collaborators: Collaborators
    private let timeZone: TimeZone
    private let printsStats: Bool
    private let output: Output
    private let log: AppLog

    init(
        collaborators: Collaborators,
        timeZone: TimeZone = .current,
        printsStats: Bool,
        output: @escaping Output = ListeningController.writeToStandardOutput,
        log: AppLog = AppLog(category: "diagnostics")
    ) {
        self.collaborators = collaborators
        self.timeZone = timeZone
        self.printsStats = printsStats
        self.output = output
        self.log = log
    }

    /// The report as things stand now.
    func report() -> DiagnosticsReport {
        DiagnosticsReport(
            date: collaborators.now(),
            timeZone: timeZone,
            version: collaborators.version(),
            uptime: collaborators.uptime(),
            system: collaborators.system(),
            launchFlags: collaborators.launchFlags(),
            displays: collaborators.displays(),
            playback: collaborators.playback(),
            power: collaborators.power(),
            audio: collaborators.audio(),
            startAtLogin: collaborators.startAtLogin(),
            signature: collaborators.signature(),
            logEntries: collaborators.logEntries()
        )
    }

    /// Puts the report's text on the clipboard. The line it logs comes after the report is made,
    /// so it shows in the next copy, not in this one.
    func copy() {
        let text = report().text
        collaborators.setClipboard(text)
        emit(.copied(lines: text.split(separator: "\n", omittingEmptySubsequences: false).count))
    }

    private func emit(_ event: StatsEvent) {
        let line = Self.statsLine(event)
        log.notice(line)
        if printsStats {
            output(line)
        }
    }

    nonisolated static func statsLine(_ event: StatsEvent) -> String {
        switch event {
        case let .copied(lines): "diagnostics: copied, \(lines) lines"
        }
    }

    // MARK: - The app's collaborators

    /// The general pasteboard, cleared first so the report is all it holds.
    static func setGeneralPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
