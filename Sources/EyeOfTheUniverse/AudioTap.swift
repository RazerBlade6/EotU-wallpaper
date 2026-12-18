import Accelerate
import CoreAudio
import EyeCore
import Foundation

/// What the listening control needs from a tap, so that it can be tested with a fake.
@MainActor
protocol AudioTapping: AnyObject {
    var isRunning: Bool { get }
    /// The running tap's stream format; `nil` when not running.
    var format: AudioTapFormat? { get }
    var counters: LevelCounters { get }
    /// The mono samples the IOProc writes, for the main thread to read.
    var ring: RingBuffer { get }
    /// The side samples, half the difference of the first two channels, frame for frame with `ring`
    /// and written before it; `nil` for a tap that has none, whose side is then zeros.
    var sideRing: RingBuffer? { get }
    /// Called on the main thread when something happens that may need the tap rebuilt. The tap
    /// only reports; deciding what to do is the caller's job.
    var onTrigger: (@MainActor (AudioTapTrigger) -> Void)? { get set }
    /// Does nothing if already running.
    func start() throws(AudioTapError)
    /// Does nothing if not running.
    func stop()
    /// The current default output device without its name, as "built-in, 48000 Hz";
    /// `nil` if it cannot be read.
    func outputDeviceDescription() -> String?
    /// Whether the default output device is running in any process; nil if it cannot be read.
    func isOutputDeviceInUse() -> Bool?
}

/// What a running tap watches for: the PLAN 4.7 rebuild triggers it can see itself.
enum AudioTapTrigger: Equatable, Sendable {
    /// The system's default output device changed.
    case outputDeviceChanged
    /// The tap's own stream format changed, as it does when the output device's rate changes.
    case formatChanged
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
        "\(Self.describeRate(sampleRate)) \(channelCount) ch"
    }

    /// "48000 Hz", or "22050.5 Hz" when the rate has a fraction.
    static func describeRate(_ rate: Double) -> String {
        let number = rate == rate.rounded() ? String(format: "%.0f", rate) : String(format: "%.1f", rate)
        return "\(number) Hz"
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
/// aggregate device. Its IOProc adds to `counters`, writes the side signal to `sideRing` and then
/// the mono mix to `ring`.
@MainActor
final class AudioTap: AudioTapping {
    private static let logger = AppLog(category: "audio")

    let counters = LevelCounters()
    /// Made once and kept across rebuilds, so the reader never has to be handed a new one.
    let ring = RingBuffer()
    /// Made once and kept across rebuilds, as `ring` is.
    private let side = RingBuffer()
    var sideRing: RingBuffer? { side }
    private(set) var format: AudioTapFormat?
    var isRunning: Bool { deviceStarted }
    var onTrigger: (@MainActor (AudioTapTrigger) -> Void)?

    /// A registered property listener, kept so that exactly it can be removed again.
    private struct Listener {
        let object: AudioObjectID
        let address: AudioObjectPropertyAddress
        let proc: AudioObjectPropertyListenerProc
        let what: String
    }

    /// Whether the aggregate device also holds the default output device as its main sub-device.
    /// Which arrangement works on this macOS is still to be settled on the first real run.
    private let includesOutputDevice: Bool

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var deviceStarted = false
    /// In the order they were added.
    private var listeners: [Listener] = []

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
            Self.logger.error("Could not start listening: \(error.description)")
            tearDown()
            throw error
        }
        addListeners()
        let layout = format.map { $0.isInterleaved ? "interleaved" : "non-interleaved" } ?? "unknown layout"
        let arrangement = includesOutputDevice ? "with the output device" : "tap only"
        Self.logger.notice(
            "Listening started: \(self.format?.summary ?? "unknown format"), \(layout), \(arrangement)"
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
        let block = Self.makeIOBlock(counters: counters, ring: ring, sideRing: side, format: streamFormat)
        try Self.check(AudioDeviceCreateIOProcIDWithBlock(&newIOProc, aggregateID, nil, block), .createIOProc)
        ioProcID = newIOProc
        try Self.check(AudioDeviceStart(aggregateID, ioProcID), .startDevice)
        deviceStarted = true
    }

    /// Strictly the reverse of `build()` and `addListeners()`, undoing only what was done. Failures
    /// are logged and the teardown carries on, so nothing is left behind that could be undone.
    private func tearDown() {
        removeListeners()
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
        Self.logger.error("\(what) failed: \(AudioTapError.describe(status))")
    }

    private static func check(_ status: OSStatus, _ step: AudioTapError.Step) throws(AudioTapError) {
        guard status == noErr else { throw .coreAudio(step, status) }
    }

    // MARK: - Rebuild triggers

    // The listeners use the function-pointer API, not AudioObjectAddPropertyListenerBlock: Swift
    // imports the block type as a Swift closure and wraps it in a new block on every call, so
    // AudioObjectRemovePropertyListenerBlock never finds the block that was added (it still
    // returns noErr), and every start would leave one more listener behind. A function pointer
    // and a context pointer are passed through unchanged, so removal finds them.

    /// Watches the default output device and the tap's format. Added only once the tap runs; a
    /// listener that cannot be added is logged and done without, since the tap still works.
    private func addListeners() {
        addListener(
            on: AudioObjectID(kAudioObjectSystemObject),
            selector: kAudioHardwarePropertyDefaultOutputDevice,
            proc: Self.outputDeviceListener,
            what: "the default output device listener"
        )
        addListener(on: tapID, selector: kAudioTapPropertyFormat, proc: Self.formatListener, what: "the tap format listener")
    }

    /// Each registered listener holds a retain on the tap, released when it is removed, so the
    /// context pointer it carries can never outlive the tap.
    private func addListener(
        on object: AudioObjectID,
        selector: AudioObjectPropertySelector,
        proc: AudioObjectPropertyListenerProc,
        what: String
    ) {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let context = Unmanaged.passRetained(self)
        let status = AudioObjectAddPropertyListener(object, &address, proc, context.toOpaque())
        guard status == noErr else {
            context.release()
            logIfFailed(status, "adding \(what)")
            return
        }
        listeners.append(Listener(object: object, address: address, proc: proc, what: what))
    }

    /// In the reverse order of adding, with the same function and context, as removal requires.
    private func removeListeners() {
        let context = Unmanaged.passUnretained(self)
        for listener in listeners.reversed() {
            var address = listener.address
            logIfFailed(
                AudioObjectRemovePropertyListener(listener.object, &address, listener.proc, context.toOpaque()),
                "removing \(listener.what)"
            )
            context.release()
        }
        listeners = []
    }

    // The listeners themselves. Core Audio calls them on a thread of its own, so they are C
    // functions, isolated to nothing, that only hand the trigger to the main queue.
    nonisolated private static let outputDeviceListener: AudioObjectPropertyListenerProc = { _, _, _, context in
        deliver(.outputDeviceChanged, context: context)
        return noErr
    }

    nonisolated private static let formatListener: AudioObjectPropertyListenerProc = { _, _, _, context in
        deliver(.formatChanged, context: context)
        return noErr
    }

    /// Hops to the main queue. Built here, in a nonisolated function, for the same reason as the
    /// IOProc: a closure formed in a main-actor method would trap when called off the main thread.
    nonisolated private static func deliver(_ trigger: AudioTapTrigger, context: UnsafeMutableRawPointer?) {
        guard let context else { return }
        let tap = Unmanaged<AudioTap>.fromOpaque(context).takeUnretainedValue()
        DispatchQueue.main.async {
            MainActor.assumeIsolated { tap.report(trigger) }
        }
    }

    /// A trigger already queued when its listener was removed may still arrive; it is dropped.
    private func report(_ trigger: AudioTapTrigger) {
        guard deviceStarted else { return }
        Self.logger.notice("Rebuild trigger: \(String(describing: trigger))")
        onTrigger?(trigger)
    }

    // MARK: - The IOProc

    /// The IOProc. Built here, in a nonisolated function, on purpose: a closure formed inside a
    /// main-actor method inherits main-actor isolation, and Swift 6 then traps when Core Audio calls
    /// it on its own IO thread. It captures only `Sendable` values: the counters, the rings, the format
    /// and the timebase.
    ///
    /// The side samples, with a `sideRing`, are written before the mono ones, so a reader that reads
    /// the mono ring first always finds at least as many side frames. Each callback's mono samples are
    /// stamped with the callback's current time, in seconds on the `mach_absolute_time` clock, or
    /// with that clock read in the callback if Core Audio gives no host time.
    nonisolated static func makeIOBlock(
        counters: LevelCounters,
        ring: RingBuffer,
        sideRing: RingBuffer? = nil,
        format: AudioTapFormat
    ) -> AudioDeviceIOBlock {
        let secondsPerTick = hostTimeSeconds
        return { inNow, inputData, _, _, _ in
            accumulate(inputData, format: format, into: counters)
            let hostTime = inNow.pointee.mHostTime
            let time = Double(hostTime != 0 ? hostTime : mach_absolute_time()) * secondsPerTick
            if let sideRing {
                mixSide(inputData, format: format, into: sideRing)
            }
            mixDown(inputData, format: format, into: ring, at: time)
        }
    }

    /// Seconds per tick of `mach_absolute_time`, which host times count in.
    nonisolated static var hostTimeSeconds: Double {
        var timebase = mach_timebase_info_data_t()
        guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom != 0 else { return 1e-9 }
        return Double(timebase.numer) / Double(timebase.denom) / 1e9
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

    /// Writes one callback's input to `ring` as mono: the mean of the channels, straight into the
    /// ring's storage. Runs on the real-time thread: it allocates nothing, takes no locks and logs
    /// nothing. A disabled stream, whose data pointer is null, adds nothing but still counts in the
    /// divisor, so the level does not jump when one turns off. No buffer is read past its own size.
    /// With a `time`, in seconds, the write is stamped with it.
    nonisolated static func mixDown(
        _ inputData: UnsafePointer<AudioBufferList>,
        format: AudioTapFormat,
        into ring: RingBuffer,
        at time: Double? = nil
    ) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
        guard buffers.count > 0 else { return }
        let frames = Int(buffers[0].mDataByteSize) / format.bytesPerFrame
        let channels = format.channelCount
        ring.write(count: frames, at: time) { destination, offset in
            guard let target = destination.baseAddress else { return }
            let count = destination.count
            var scale = 1 / Float(channels)

            /// How many of this region's frames `buffer` holds.
            func available(in buffer: AudioBuffer) -> Int {
                let held = Int(buffer.mDataByteSize) / format.bytesPerFrame
                return max(0, min(count, held - offset))
            }

            if format.isInterleaved {
                // Channel `c` of frame `i` is at `i * channels + c`.
                let buffer = buffers[0]
                var filled = 0
                if let data = buffer.mData {
                    filled = available(in: buffer)
                    let source = data.assumingMemoryBound(to: Float.self) + offset * channels
                    let stride = vDSP_Stride(channels)
                    if filled > 0 {
                        vDSP_vsmul(source, stride, &scale, target, 1, vDSP_Length(filled))
                        for channel in 1 ..< channels {
                            vDSP_vsma(source + channel, stride, &scale, target, 1, target, 1, vDSP_Length(filled))
                        }
                    }
                }
                if filled < count {
                    vDSP_vclr(target + filled, 1, vDSP_Length(count - filled))
                }
            } else {
                var started = false
                for buffer in buffers {
                    guard let data = buffer.mData else { continue }
                    let taken = available(in: buffer)
                    guard taken > 0 else { continue }
                    let source = data.assumingMemoryBound(to: Float.self) + offset
                    if started {
                        vDSP_vsma(source, 1, &scale, target, 1, target, 1, vDSP_Length(taken))
                    } else {
                        // The first stream sets every frame: those it does not hold are zero.
                        vDSP_vsmul(source, 1, &scale, target, 1, vDSP_Length(taken))
                        if taken < count {
                            vDSP_vclr(target + taken, 1, vDSP_Length(count - taken))
                        }
                        started = true
                    }
                }
                if !started {
                    vDSP_vclr(target, 1, vDSP_Length(count))
                }
            }
        }
    }

    /// Writes one callback's input to `ring` as the side signal: half the difference of the first two
    /// channels, straight into the ring's storage, one frame for each frame `mixDown` writes. With one
    /// channel the side is zeros. Runs on the real-time thread: it allocates nothing, takes no locks
    /// and logs nothing. A disabled stream, whose data pointer is null, counts as zeros. No buffer is
    /// read past its own size. With a `time`, in seconds, the write is stamped with it.
    nonisolated static func mixSide(
        _ inputData: UnsafePointer<AudioBufferList>,
        format: AudioTapFormat,
        into ring: RingBuffer,
        at time: Double? = nil
    ) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
        guard buffers.count > 0 else { return }
        let frames = Int(buffers[0].mDataByteSize) / format.bytesPerFrame
        let channels = format.channelCount
        ring.write(count: frames, at: time) { destination, offset in
            guard let target = destination.baseAddress else { return }
            let count = destination.count
            vDSP_vclr(target, 1, vDSP_Length(count))
            guard channels > 1 else { return }
            var half: Float = 0.5
            var minusHalf: Float = -0.5

            /// How many of this region's frames `buffer` holds.
            func available(in buffer: AudioBuffer) -> Int {
                let held = Int(buffer.mDataByteSize) / format.bytesPerFrame
                return max(0, min(count, held - offset))
            }

            if format.isInterleaved {
                // Channel `c` of frame `i` is at `i * channels + c`.
                let buffer = buffers[0]
                guard let data = buffer.mData else { return }
                let filled = available(in: buffer)
                guard filled > 0 else { return }
                let source = data.assumingMemoryBound(to: Float.self) + offset * channels
                let stride = vDSP_Stride(channels)
                vDSP_vsmul(source, stride, &half, target, 1, vDSP_Length(filled))
                vDSP_vsma(source + 1, stride, &minusHalf, target, 1, target, 1, vDSP_Length(filled))
            } else {
                /// Adds `scale` times the stream at `index` to the zeros, as far as it holds frames.
                func add(_ index: Int, _ scale: inout Float) {
                    guard index < buffers.count, let data = buffers[index].mData else { return }
                    let taken = available(in: buffers[index])
                    guard taken > 0 else { return }
                    let source = data.assumingMemoryBound(to: Float.self) + offset
                    vDSP_vsma(source, 1, &scale, target, 1, target, 1, vDSP_Length(taken))
                }
                // One stream per channel: the first adds, the second takes away.
                add(0, &half)
                add(1, &minusHalf)
            }
        }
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

    /// The current default output device.
    private static func defaultOutputDevice() throws(AudioTapError) -> AudioObjectID {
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
        return device
    }

    /// The UID of the current default output device.
    static func defaultOutputDeviceUID() throws(AudioTapError) -> String {
        let device = try defaultOutputDevice()
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        // The property hands over a retained CFString, which the caller releases.
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        try check(AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid), .readOutputDevice)
        guard let uid else { throw .noDefaultOutputDevice }
        return uid.takeRetainedValue() as String
    }

    func outputDeviceDescription() -> String? {
        Self.currentOutputDeviceDescription()
    }

    /// Reads the default output device's transport type and nominal rate. The name is left out on
    /// purpose: these lines end up in trial notes, and the kind of device is what matters.
    static func currentOutputDeviceDescription() -> String? {
        guard let device = try? defaultOutputDevice() else { return nil }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport) == noErr else { return nil }

        address.mSelector = kAudioDevicePropertyNominalSampleRate
        var rate: Float64 = 0
        size = UInt32(MemoryLayout<Float64>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rate) == noErr else { return nil }
        return describeOutputDevice(transportType: transport, sampleRate: rate)
    }

    func isOutputDeviceInUse() -> Bool? {
        Self.isOutputDeviceRunningSomewhere()
    }

    /// Reads whether the default output device is running in any process. Our own tap does not
    /// make it read as running; anything playing does, even digital silence.
    static func isOutputDeviceRunningSomewhere() -> Bool? {
        guard let device = try? defaultOutputDevice() else { return nil }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr else { return nil }
        return running != 0
    }

    /// "built-in, 48000 Hz".
    nonisolated static func describeOutputDevice(transportType: UInt32, sampleRate: Double) -> String {
        "\(transportKind(transportType)), \(AudioTapFormat.describeRate(sampleRate))"
    }

    /// A word for a `kAudioDevicePropertyTransportType` value. Kinds with no word of their own,
    /// including unknown, are "other".
    nonisolated static func transportKind(_ transportType: UInt32) -> String {
        switch transportType {
        case kAudioDeviceTransportTypeBuiltIn: "built-in"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: "bluetooth"
        case kAudioDeviceTransportTypeUSB: "usb"
        case kAudioDeviceTransportTypeHDMI: "hdmi"
        case kAudioDeviceTransportTypeDisplayPort: "displayport"
        case kAudioDeviceTransportTypeAirPlay: "airplay"
        case kAudioDeviceTransportTypeThunderbolt: "thunderbolt"
        case kAudioDeviceTransportTypeVirtual: "virtual"
        case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate: "aggregate"
        default: "other"
        }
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
