import CoreAudio
import EyeCore
import Foundation
import os

/// What the listening control needs from a tap, so that it can be tested with a fake.
@MainActor
protocol AudioTapping: AnyObject {
    var isRunning: Bool { get }
    /// The running tap's stream format; `nil` when not running.
    var format: AudioTapFormat? { get }
    var counters: LevelCounters { get }
    /// Does nothing if already running.
    func start() throws(AudioTapError)
    /// Does nothing if not running.
    func stop()
}

/// Why a tap could not start.
enum AudioTapError: Error, Equatable, CustomStringConvertible {
    /// The setup steps that call into Core Audio, in the order they run.
    enum Step: Equatable, Sendable {
        case translatePID
        case createTap
        case readOutputDevice
        case createAggregateDevice
        case readFormat
        case createIOProc
        case startDevice

        var name: String {
            switch self {
            case .translatePID: "translating the app's PID to an audio process object"
            case .createTap: "creating the process tap"
            case .readOutputDevice: "reading the default output device"
            case .createAggregateDevice: "creating the aggregate device"
            case .readFormat: "reading the tap's stream format"
            case .createIOProc: "creating the IOProc"
            case .startDevice: "starting the aggregate device"
            }
        }
    }

    /// A Core Audio call returned an error.
    case coreAudio(Step, OSStatus)
    /// There is no default output device to make the main sub-device.
    case noDefaultOutputDevice
    /// The tap delivers something other than 32-bit float linear PCM; the text describes it.
    case unsupportedFormat(String)

    var description: String {
        switch self {
        case let .coreAudio(step, status):
            "\(step.name) failed: \(Self.describe(status))"
        case .noDefaultOutputDevice:
            "\(Step.readOutputDevice.name) failed: there is no default output device"
        case let .unsupportedFormat(format):
            "unsupported format: \(format)"
        }
    }

    /// The status as a number, plus its four-character code when it is one, as most Core Audio
    /// errors are.
    static func describe(_ status: OSStatus) -> String {
        let bits = UInt32(bitPattern: status)
        let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: bits >> $0) }
        guard bytes.allSatisfy({ (0x20...0x7E).contains($0) }) else { return "OSStatus \(status)" }
        return "OSStatus \(status) ('\(String(decoding: bytes, as: UTF8.self))')"
    }
}

/// The facts about a tap's stream that the IOProc and the readout need. Only 32-bit float
/// linear PCM is accepted, interleaved or not; the rate and channel count are whatever the tap says.
struct AudioTapFormat: Sendable, Equatable {
    let sampleRate: Double
    let channelCount: Int
    let isInterleaved: Bool
    /// Bytes per frame in one buffer: every channel when interleaved, one when not.
    let bytesPerFrame: Int

    init(sampleRate: Double, channelCount: Int, isInterleaved: Bool) {
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.isInterleaved = isInterleaved
        bytesPerFrame = MemoryLayout<Float>.size * (isInterleaved ? channelCount : 1)
    }

    /// Accepts `description` if the IOProc can read it.
    init(_ description: AudioStreamBasicDescription) throws(AudioTapError) {
        let flags = description.mFormatFlags
        let isFloat = flags & kAudioFormatFlagIsFloat != 0
        let isBigEndian = flags & kAudioFormatFlagIsBigEndian != 0
        let isInterleaved = flags & kAudioFormatFlagIsNonInterleaved == 0
        let channels = Int(description.mChannelsPerFrame)
        let rate = description.mSampleRate
        let expectedBytesPerFrame = MemoryLayout<Float>.size * (isInterleaved ? channels : 1)

        guard description.mFormatID == kAudioFormatLinearPCM,
              isFloat, !isBigEndian,
              description.mBitsPerChannel == 32,
              channels > 0,
              rate.isFinite, rate > 0,
              Int(description.mBytesPerFrame) == expectedBytesPerFrame
        else {
            throw .unsupportedFormat(Self.describe(description))
        }
        self.init(sampleRate: rate, channelCount: channels, isInterleaved: isInterleaved)
    }

    /// "48000 Hz 2 ch"; the rate keeps a decimal only if it has one.
    var summary: String {
        let rate = sampleRate == sampleRate.rounded()
            ? String(format: "%.0f", sampleRate)
            : String(format: "%.1f", sampleRate)
        return "\(rate) Hz \(channelCount) ch"
    }

    /// A one-line account of a format, for the unsupported-format error.
    static func describe(_ description: AudioStreamBasicDescription) -> String {
        let id = AudioTapError.describe(OSStatus(bitPattern: description.mFormatID))
            .replacingOccurrences(of: "OSStatus ", with: "format ")
        return "\(id), flags 0x\(String(description.mFormatFlags, radix: 16)), "
            + "\(description.mBitsPerChannel) bits, \(description.mChannelsPerFrame) ch, "
            + "\(description.mBytesPerFrame) bytes/frame, \(description.mSampleRate) Hz"
    }
}

/// A Core Audio process tap on everything the Mac plays, except this app, read through a private
/// aggregate device. Its IOProc only adds to `counters`.
@MainActor
final class AudioTap: AudioTapping {
    private static let logger = Logger(subsystem: AppIdentity.bundleIdentifier, category: "audio")

    let counters = LevelCounters()
    private(set) var format: AudioTapFormat?
    var isRunning: Bool { deviceStarted }

    /// Whether the aggregate device also holds the default output device as its main sub-device.
    /// Which arrangement works on this macOS is still to be settled on the first real run.
    private let includesOutputDevice: Bool

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var deviceStarted = false

    /// Touches no Core Audio: nothing happens until `start()`.
    init(includesOutputDevice: Bool = false) {
        self.includesOutputDevice = includesOutputDevice
    }

    // MARK: - Start and stop

    /// Builds the chain in PLAN 4.7's order. The first start raises the system permission prompt.
    /// On a failure, whatever was already built is torn down before the error is thrown.
    func start() throws(AudioTapError) {
        guard !deviceStarted else { return }
        do throws(AudioTapError) {
            try build()
        } catch {
            Self.logger.error("Could not start listening: \(error.description, privacy: .public)")
            tearDown()
            throw error
        }
        let layout = format.map { $0.isInterleaved ? "interleaved" : "non-interleaved" } ?? "unknown layout"
        let arrangement = includesOutputDevice ? "with the output device" : "tap only"
        Self.logger.notice(
            "Listening started: \(self.format?.summary ?? "unknown format", privacy: .public), \(layout, privacy: .public), \(arrangement, privacy: .public)"
        )
    }

    func stop() {
        guard deviceStarted else { return }
        tearDown()
        Self.logger.notice("Listening stopped")
    }

    private func build() throws(AudioTapError) {
        // 1. This app plays no audio, so not finding its process object is no reason to fail.
        let ownProcess = try Self.processObject(for: getpid())
        var excluded: [AudioObjectID] = []
        if ownProcess == kAudioObjectUnknown {
            Self.logger.notice("This process has no audio process object; tapping with nothing excluded")
        } else {
            excluded.append(ownProcess)
        }

        // 2.
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: excluded)
        description.name = AppIdentity.name
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .unmuted

        // 3.
        var newTap = AudioObjectID(kAudioObjectUnknown)
        try Self.check(AudioHardwareCreateProcessTap(description, &newTap), .createTap)
        tapID = newTap

        // 4.
        var mainSubDevice: String?
        if includesOutputDevice {
            mainSubDevice = try Self.defaultOutputDeviceUID()
        }
        let aggregate = Self.aggregateDescription(
            tapUID: description.uuid.uuidString,
            aggregateUID: UUID().uuidString,
            mainSubDeviceUID: mainSubDevice
        )
        var newAggregate = AudioObjectID(kAudioObjectUnknown)
        try Self.check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &newAggregate), .createAggregateDevice)
        aggregateID = newAggregate

        // 5.
        let streamFormat = try AudioTapFormat(Self.streamDescription(ofTap: tapID))
        format = streamFormat

        // 6.
        var newIOProc: AudioDeviceIOProcID?
        let block = Self.makeIOBlock(counters: counters, format: streamFormat)
        try Self.check(AudioDeviceCreateIOProcIDWithBlock(&newIOProc, aggregateID, nil, block), .createIOProc)
        ioProcID = newIOProc
        try Self.check(AudioDeviceStart(aggregateID, ioProcID), .startDevice)
        deviceStarted = true
    }

    /// Strictly the reverse of `build()`, undoing only what was done. Failures are logged and the
    /// teardown carries on, so nothing is left behind that could be undone.
    private func tearDown() {
        if deviceStarted {
            logIfFailed(AudioDeviceStop(aggregateID, ioProcID), "stopping the aggregate device")
            deviceStarted = false
        }
        if let ioProcID {
            logIfFailed(AudioDeviceDestroyIOProcID(aggregateID, ioProcID), "destroying the IOProc")
            self.ioProcID = nil
        }
        if aggregateID != kAudioObjectUnknown {
            logIfFailed(AudioHardwareDestroyAggregateDevice(aggregateID), "destroying the aggregate device")
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            logIfFailed(AudioHardwareDestroyProcessTap(tapID), "destroying the process tap")
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
        format = nil
    }

    private func logIfFailed(_ status: OSStatus, _ what: String) {
        guard status != noErr else { return }
        Self.logger.error("\(what, privacy: .public) failed: \(AudioTapError.describe(status), privacy: .public)")
    }

    private static func check(_ status: OSStatus, _ step: AudioTapError.Step) throws(AudioTapError) {
        guard status == noErr else { throw .coreAudio(step, status) }
    }

    // MARK: - The IOProc

    /// The IOProc. Built here, in a nonisolated function, on purpose: a closure formed inside a
    /// main-actor method inherits main-actor isolation, and Swift 6 then traps when Core Audio calls
    /// it on its own IO thread. It captures only `Sendable` values: the counters and the format.
    nonisolated static func makeIOBlock(counters: LevelCounters, format: AudioTapFormat) -> AudioDeviceIOBlock {
        { _, inputData, _, _, _ in
            accumulate(inputData, format: format, into: counters)
        }
    }

    /// Adds one callback's input to `counters`. Runs on the real-time thread: it allocates nothing,
    /// takes no locks and logs nothing. Disabled streams, whose data pointer is null, are skipped.
    nonisolated static func accumulate(
        _ inputData: UnsafePointer<AudioBufferList>,
        format: AudioTapFormat,
        into counters: LevelCounters
    ) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
        guard buffers.count > 0 else { return }

        // Every buffer holds the same number of frames, and the byte size is given even for a disabled stream.
        let frames = Int(buffers[0].mDataByteSize) / format.bytesPerFrame
        var sumOfSquares: Double = 0
        var peak: Float = 0
        for buffer in buffers {
            guard let data = buffer.mData else { continue }
            let samples = UnsafeBufferPointer(
                start: data.assumingMemoryBound(to: Float.self),
                count: Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            )
            let measured = AudioLevel.measure(samples)
            sumOfSquares += measured.sumOfSquares
            peak = max(peak, measured.peak)
        }
        counters.add(frames: frames, sumOfSquares: sumOfSquares, peak: peak)
    }

    // MARK: - The aggregate device

    /// The description of the private aggregate device that carries the tap.
    ///
    /// Drift compensation is on for the tap. There is deliberately no "tapautostart" key: the device
    /// starts at once rather than waiting for the first audio. With `mainSubDeviceUID` the device is
    /// also listed as the main sub-device and in the sub-device list; without it the aggregate holds
    /// only the tap.
    nonisolated static func aggregateDescription(
        tapUID: String,
        aggregateUID: String,
        mainSubDeviceUID: String? = nil
    ) -> [String: Any] {
        var description: [String: Any] = [
            kAudioAggregateDeviceNameKey: AppIdentity.name,
            kAudioAggregateDeviceUIDKey: aggregateUID,
            kAudioAggregateDeviceIsPrivateKey: 1,
            kAudioAggregateDeviceIsStackedKey: 0,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUID,
                    kAudioSubTapDriftCompensationKey: 1,
                ] as [String: Any],
            ],
        ]
        if let mainSubDeviceUID {
            description[kAudioAggregateDeviceMainSubDeviceKey] = mainSubDeviceUID
            description[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: mainSubDeviceUID]]
        }
        return description
    }

    // MARK: - Property reads

    /// The process object for `pid`; `kAudioObjectUnknown` if it has none.
    private static func processObject(for pid: pid_t) throws(AudioTapError) -> AudioObjectID {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var qualifier = pid
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address,
            UInt32(MemoryLayout<pid_t>.size), &qualifier, &size, &object
        )
        try check(status, .translatePID)
        return object
    }

    /// The UID of the current default output device.
    static func defaultOutputDeviceUID() throws(AudioTapError) -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        try check(
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device),
            .readOutputDevice
        )
        guard device != kAudioObjectUnknown else { throw .noDefaultOutputDevice }

        address.mSelector = kAudioDevicePropertyDeviceUID
        // The property hands over a retained CFString, which the caller releases.
        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        try check(AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid), .readOutputDevice)
        guard let uid else { throw .noDefaultOutputDevice }
        return uid.takeRetainedValue() as String
    }

    private static func streamDescription(ofTap tap: AudioObjectID) throws(AudioTapError) -> AudioStreamBasicDescription {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var description = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &description), .readFormat)
        return description
    }
}
