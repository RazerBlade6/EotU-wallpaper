import CoreAudio
@testable import EyeOfTheUniverse
import EyeCore
import Testing

// Nothing here creates a tap, an aggregate device or an IOProc, or starts a device: only the pure
// parts of AudioTap are exercised.

// MARK: - The aggregate description

@Test func tapOnlyAggregateDescription() throws {
    let description = AudioTap.aggregateDescription(tapUID: "TAP-UID", aggregateUID: "AGG-UID")

    #expect(description[kAudioAggregateDeviceUIDKey] as? String == "AGG-UID")
    #expect(description[kAudioAggregateDeviceNameKey] as? String == "Eye of the Universe")
    #expect(description[kAudioAggregateDeviceIsPrivateKey] as? Int == 1)
    #expect(description[kAudioAggregateDeviceIsStackedKey] as? Int == 0)
    #expect(description[kAudioAggregateDeviceTapAutoStartKey] == nil)

    let taps = try #require(description[kAudioAggregateDeviceTapListKey] as? [[String: Any]])
    #expect(taps.count == 1)
    let tap = try #require(taps.first)
    #expect(tap[kAudioSubTapUIDKey] as? String == "TAP-UID")
    #expect(tap[kAudioSubTapDriftCompensationKey] as? Int == 1)

    #expect(description[kAudioAggregateDeviceMainSubDeviceKey] == nil)
    #expect(description[kAudioAggregateDeviceSubDeviceListKey] == nil)
}

@Test func aggregateDescriptionWithMainSubDevice() throws {
    let description = AudioTap.aggregateDescription(
        tapUID: "TAP-UID",
        aggregateUID: "AGG-UID",
        mainSubDeviceUID: "OUTPUT-UID"
    )

    #expect(description[kAudioAggregateDeviceMainSubDeviceKey] as? String == "OUTPUT-UID")
    let subDevices = try #require(description[kAudioAggregateDeviceSubDeviceListKey] as? [[String: Any]])
    #expect(subDevices.count == 1)
    #expect(subDevices.first?[kAudioSubDeviceUIDKey] as? String == "OUTPUT-UID")

    // Everything else is as in the tap-only case.
    #expect(description[kAudioAggregateDeviceIsPrivateKey] as? Int == 1)
    #expect(description[kAudioAggregateDeviceIsStackedKey] as? Int == 0)
    #expect(description[kAudioAggregateDeviceTapAutoStartKey] == nil)
    let taps = try #require(description[kAudioAggregateDeviceTapListKey] as? [[String: Any]])
    #expect(taps.first?[kAudioSubTapUIDKey] as? String == "TAP-UID")
    #expect(taps.first?[kAudioSubTapDriftCompensationKey] as? Int == 1)
}

// MARK: - Errors

@Test func errorDescriptions() {
    // 'who?' is kAudioHardwareIllegalOperationError.
    let whoStatus = OSStatus(bitPattern: 0x77686F3F)
    #expect(
        AudioTapError.coreAudio(.createTap, whoStatus).description
            == "creating the process tap failed: OSStatus 2003332927 ('who?')"
    )
    #expect(
        AudioTapError.coreAudio(.startDevice, -50).description
            == "starting the aggregate device failed: OSStatus -50"
    )
    #expect(
        AudioTapError.coreAudio(.translatePID, 1).description
            == "translating the app's PID to an audio process object failed: OSStatus 1"
    )
    #expect(
        AudioTapError.noDefaultOutputDevice.description
            == "reading the default output device failed: there is no default output device"
    )
    #expect(AudioTapError.unsupportedFormat("16-bit").description == "unsupported format: 16-bit")
}

@Test func everyStepHasAName() {
    let steps: [AudioTapError.Step] = [
        .translatePID, .createTap, .readOutputDevice, .createAggregateDevice, .readFormat, .createIOProc, .startDevice,
    ]
    let names = steps.map(\.name)
    #expect(Set(names).count == steps.count)
    #expect(names.allSatisfy { !$0.isEmpty && !$0.contains("\n") })
}

// MARK: - The stream format

private func floatFormat(rate: Double = 48000, channels: UInt32 = 2, interleaved: Bool) -> AudioStreamBasicDescription {
    let bytesPerFrame = UInt32(4) * (interleaved ? channels : 1)
    return AudioStreamBasicDescription(
        mSampleRate: rate,
        mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked
            | (interleaved ? 0 : kAudioFormatFlagIsNonInterleaved),
        mBytesPerPacket: bytesPerFrame,
        mFramesPerPacket: 1,
        mBytesPerFrame: bytesPerFrame,
        mChannelsPerFrame: channels,
        mBitsPerChannel: 32,
        mReserved: 0
    )
}

@Test func acceptsInterleavedAndNonInterleavedFloat() throws {
    let interleaved = try AudioTapFormat(floatFormat(interleaved: true))
    #expect(interleaved == AudioTapFormat(sampleRate: 48000, channelCount: 2, isInterleaved: true))
    #expect(interleaved.bytesPerFrame == 8)

    let planar = try AudioTapFormat(floatFormat(rate: 44100, channels: 6, interleaved: false))
    #expect(planar == AudioTapFormat(sampleRate: 44100, channelCount: 6, isInterleaved: false))
    #expect(planar.bytesPerFrame == 4)
}

@Test func rejectsOtherFormats() {
    var integer = floatFormat(interleaved: true)
    integer.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked
    integer.mBitsPerChannel = 16
    integer.mBytesPerFrame = 4

    var notPCM = floatFormat(interleaved: true)
    notPCM.mFormatID = kAudioFormatMPEG4AAC

    var noChannels = floatFormat(interleaved: true)
    noChannels.mChannelsPerFrame = 0

    var noRate = floatFormat(interleaved: true)
    noRate.mSampleRate = 0

    var bigEndian = floatFormat(interleaved: true)
    bigEndian.mFormatFlags |= kAudioFormatFlagIsBigEndian

    for description in [integer, notPCM, noChannels, noRate, bigEndian] {
        #expect {
            _ = try AudioTapFormat(description)
        } throws: { error in
            guard case .unsupportedFormat = error as? AudioTapError else { return false }
            return (error as? AudioTapError)?.description.hasPrefix("unsupported format: ") == true
        }
    }
}

@Test func formatSummary() {
    #expect(AudioTapFormat(sampleRate: 48000, channelCount: 2, isInterleaved: true).summary == "48000 Hz 2 ch")
    #expect(AudioTapFormat(sampleRate: 44100, channelCount: 1, isInterleaved: false).summary == "44100 Hz 1 ch")
    #expect(AudioTapFormat(sampleRate: 22050.5, channelCount: 2, isInterleaved: true).summary == "22050.5 Hz 2 ch")
}

// MARK: - What the IOProc adds

@Test func accumulateReadsAnInterleavedBuffer() {
    let format = AudioTapFormat(sampleRate: 48000, channelCount: 2, isInterleaved: true)
    // Four stereo frames.
    var samples: [Float] = [0.5, -0.5, 0.25, -0.25, 0, 0, 1, -0.75]
    let counters = LevelCounters()

    samples.withUnsafeMutableBytes { bytes in
        var list = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress)
        )
        AudioTap.accumulate(&list, format: format, into: counters)
    }

    let snapshot = counters.snapshot()
    #expect(snapshot.callbacks == 1)
    #expect(snapshot.frames == 4)
    // Every value is exact in binary, so the sum of squares is too.
    #expect(snapshot.sumOfSquares == 0.25 + 0.25 + 0.0625 + 0.0625 + 1 + 0.5625)
    #expect(snapshot.peak == 1)
}

@Test func accumulateReadsNonInterleavedBuffersAndSkipsDisabledOnes() {
    let format = AudioTapFormat(sampleRate: 48000, channelCount: 3, isInterleaved: false)
    var left: [Float] = [0.5, 0.5, 0.5]
    var right: [Float] = [-0.25, 0, 0.75]
    let counters = LevelCounters()

    let list = AudioBufferList.allocate(maximumBuffers: 3)
    defer { free(list.unsafeMutablePointer) }
    left.withUnsafeMutableBytes { leftBytes in
        right.withUnsafeMutableBytes { rightBytes in
            let size = UInt32(leftBytes.count)
            list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: size, mData: leftBytes.baseAddress)
            list[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: size, mData: rightBytes.baseAddress)
            // A disabled stream: no data, but the size is still given.
            list[2] = AudioBuffer(mNumberChannels: 1, mDataByteSize: size, mData: nil)
            AudioTap.accumulate(list.unsafePointer, format: format, into: counters)
        }
    }

    let snapshot = counters.snapshot()
    #expect(snapshot.callbacks == 1)
    #expect(snapshot.frames == 3)
    #expect(snapshot.sumOfSquares == 0.75 + 0.0625 + 0.5625)
    #expect(snapshot.peak == 0.75)
}

@Test func accumulateCountsACallbackOfSilence() {
    let format = AudioTapFormat(sampleRate: 48000, channelCount: 2, isInterleaved: true)
    var samples = [Float](repeating: 0, count: 1024)
    let counters = LevelCounters()
    samples.withUnsafeMutableBytes { bytes in
        var list = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress)
        )
        AudioTap.accumulate(&list, format: format, into: counters)
    }
    #expect(counters.snapshot() == LevelCounters.Snapshot(callbacks: 1, frames: 512, sumOfSquares: 0, peak: 0))
}

// MARK: - The output device

@Test func transportKinds() {
    let kinds: [(UInt32, String)] = [
        (kAudioDeviceTransportTypeBuiltIn, "built-in"),
        (kAudioDeviceTransportTypeBluetooth, "bluetooth"),
        (kAudioDeviceTransportTypeBluetoothLE, "bluetooth"),
        (kAudioDeviceTransportTypeUSB, "usb"),
        (kAudioDeviceTransportTypeHDMI, "hdmi"),
        (kAudioDeviceTransportTypeDisplayPort, "displayport"),
        (kAudioDeviceTransportTypeAirPlay, "airplay"),
        (kAudioDeviceTransportTypeThunderbolt, "thunderbolt"),
        (kAudioDeviceTransportTypeVirtual, "virtual"),
        (kAudioDeviceTransportTypeAggregate, "aggregate"),
        (kAudioDeviceTransportTypeAutoAggregate, "aggregate"),
        (kAudioDeviceTransportTypeUnknown, "other"),
        (kAudioDeviceTransportTypePCI, "other"),
        (kAudioDeviceTransportTypeFireWire, "other"),
        (kAudioDeviceTransportTypeAVB, "other"),
        (0x7A7A_7A7A, "other"),
    ]
    for (transport, word) in kinds {
        #expect(AudioTap.transportKind(transport) == word)
    }
}

@Test func outputDeviceDescriptions() {
    #expect(
        AudioTap.describeOutputDevice(transportType: kAudioDeviceTransportTypeBuiltIn, sampleRate: 48000)
            == "built-in, 48000 Hz"
    )
    #expect(
        AudioTap.describeOutputDevice(transportType: kAudioDeviceTransportTypeBluetooth, sampleRate: 44100)
            == "bluetooth, 44100 Hz"
    )
    #expect(
        AudioTap.describeOutputDevice(transportType: kAudioDeviceTransportTypeUSB, sampleRate: 22050.5)
            == "usb, 22050.5 Hz"
    )
}
