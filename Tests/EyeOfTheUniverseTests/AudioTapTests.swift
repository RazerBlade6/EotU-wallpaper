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

// MARK: - The mono mix

/// Reads everything `ring` holds.
private func drain(_ ring: RingBuffer) -> [Float] {
    var out = [Float](repeating: -9, count: ring.capacity)
    let count = out.withUnsafeMutableBufferPointer { ring.read(into: $0) }
    return Array(out.prefix(count))
}

/// Mixes `samples`, one interleaved buffer of `channels` channels, into `ring`.
private func mixInterleaved(_ samples: [Float], channels: Int, into ring: RingBuffer) {
    let format = AudioTapFormat(sampleRate: 48000, channelCount: channels, isInterleaved: true)
    var samples = samples
    samples.withUnsafeMutableBytes { bytes in
        var list = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(
                mNumberChannels: UInt32(channels), mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress
            )
        )
        AudioTap.mixDown(&list, format: format, into: ring)
    }
}

@Test func mixDownAveragesInterleavedChannels() {
    let ring = RingBuffer(capacity: 16)
    // Frames (0.5, 0.25), (1, -0.5), (0, 0), (-1, -1).
    mixInterleaved([0.5, 0.25, 1, -0.5, 0, 0, -1, -1], channels: 2, into: ring)
    #expect(drain(ring) == [0.375, 0.25, 0, -1])
}

@Test func mixDownAveragesNonInterleavedChannelsAndCountsDisabledOnes() {
    let format = AudioTapFormat(sampleRate: 48000, channelCount: 4, isInterleaved: false)
    var first: [Float] = [0.5, 1, -1]
    var second: [Float] = [0.5, 0, 0.5]
    var third: [Float] = [1, 1, 0.5]
    let ring = RingBuffer(capacity: 16)

    let list = AudioBufferList.allocate(maximumBuffers: 4)
    defer { free(list.unsafeMutablePointer) }
    first.withUnsafeMutableBytes { firstBytes in
        second.withUnsafeMutableBytes { secondBytes in
            third.withUnsafeMutableBytes { thirdBytes in
                let size = UInt32(firstBytes.count)
                list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: size, mData: firstBytes.baseAddress)
                list[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: size, mData: secondBytes.baseAddress)
                list[2] = AudioBuffer(mNumberChannels: 1, mDataByteSize: size, mData: thirdBytes.baseAddress)
                // A disabled stream: no data, but the size is still given.
                list[3] = AudioBuffer(mNumberChannels: 1, mDataByteSize: size, mData: nil)
                AudioTap.mixDown(list.unsafePointer, format: format, into: ring)
            }
        }
    }
    // The sum of all four channels times 0.25, the disabled one counting as zeros.
    #expect(drain(ring) == [0.5, 0.5, 0])
}

@Test func mixDownPassesMonoThrough() {
    let ring = RingBuffer(capacity: 16)
    let samples: [Float] = [0.1, -0.7, 0.333, 1, -1, 0]
    mixInterleaved(samples, channels: 1, into: ring)
    #expect(drain(ring) == samples)
}

@Test func mixDownWritesAcrossTheEndOfTheRing() {
    let ring = RingBuffer(capacity: 8)
    // Moves the indices six frames in, so the next four frames wrap.
    _ = [Float](repeating: 7, count: 6).withUnsafeBufferPointer { ring.write($0) }
    #expect(drain(ring).count == 6)

    mixInterleaved([0.5, 0.5, 1, 0, -0.5, -0.25, 0.25, 0.75], channels: 2, into: ring)
    #expect(drain(ring) == [0.5, 0.5, -0.375, 0.5])
}

@Test func mixDownIntoAFullRingDropsTheFrames() {
    let ring = RingBuffer(capacity: 8)
    let contents: [Float] = [1, 2, 3, 4, 5, 6, 7, 8]
    _ = contents.withUnsafeBufferPointer { ring.write($0) }

    mixInterleaved([0.5, 0.5, 1, 0, -0.5, -0.25, 0.25, 0.75], channels: 2, into: ring)
    #expect(ring.droppedFrames == 4)
    #expect(drain(ring) == contents)
}

/// A ring of eight whose every slot holds 7 and which is empty, so a write has to overwrite them.
private func dirtyRing() -> RingBuffer {
    let ring = RingBuffer(capacity: 8)
    _ = [Float](repeating: 7, count: 8).withUnsafeBufferPointer { ring.write($0) }
    _ = drain(ring)
    return ring
}

@Test func mixDownWritesZerosForAnInterleavedBufferWithNoData() {
    let format = AudioTapFormat(sampleRate: 48000, channelCount: 2, isInterleaved: true)
    let ring = dirtyRing()
    // Five stereo frames' worth of bytes, but no data.
    var list = AudioBufferList(
        mNumberBuffers: 1,
        mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 40, mData: nil)
    )
    AudioTap.mixDown(&list, format: format, into: ring)
    #expect(drain(ring) == [0, 0, 0, 0, 0])
}

@Test func mixDownWritesZerosWhenEveryStreamIsDisabled() {
    let format = AudioTapFormat(sampleRate: 48000, channelCount: 2, isInterleaved: false)
    let ring = dirtyRing()
    let list = AudioBufferList.allocate(maximumBuffers: 2)
    defer { free(list.unsafeMutablePointer) }
    // Three frames' worth of bytes in each stream, but no data in either.
    list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 12, mData: nil)
    list[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 12, mData: nil)
    AudioTap.mixDown(list.unsafePointer, format: format, into: ring)
    #expect(drain(ring) == [0, 0, 0])
}

@Test func theIOBlockCountsAndMixes() {
    let format = AudioTapFormat(sampleRate: 48000, channelCount: 2, isInterleaved: true)
    let counters = LevelCounters()
    let ring = RingBuffer(capacity: 16)
    let block = AudioTap.makeIOBlock(counters: counters, ring: ring, format: format)

    // Frames (0.5, 0.25), (1, -0.5), (0, 0), (-1, -1).
    var samples: [Float] = [0.5, 0.25, 1, -0.5, 0, 0, -1, -1]
    var now = AudioTimeStamp()
    var inputTime = AudioTimeStamp()
    var outputTime = AudioTimeStamp()
    var output = AudioBufferList(mNumberBuffers: 0, mBuffers: AudioBuffer())
    samples.withUnsafeMutableBytes { bytes in
        var input = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress)
        )
        block(&now, &input, &inputTime, &output, &outputTime)
    }

    let snapshot = counters.snapshot()
    #expect(snapshot.callbacks == 1)
    #expect(snapshot.frames == 4)
    #expect(drain(ring) == [0.375, 0.25, 0, -1])
}

@Test func mixDownStampsTheRingWithATime() {
    let format = AudioTapFormat(sampleRate: 48000, channelCount: 2, isInterleaved: true)
    var samples: [Float] = [0.5, 0.25, 1, -0.5, 0, 0, -1, -1]
    let stamped = RingBuffer(capacity: 16)
    let unstamped = RingBuffer(capacity: 16)
    samples.withUnsafeMutableBytes { bytes in
        var list = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress)
        )
        AudioTap.mixDown(&list, format: format, into: stamped, at: 7.5)
        AudioTap.mixDown(&list, format: format, into: unstamped)
    }
    #expect(stamped.latestArrival?.written == 4)
    #expect(stamped.latestArrival?.time == 7.5)
    #expect(unstamped.latestArrival == nil)
    #expect(unstamped.availableToRead == 4)
}

@Test func theIOBlockStampsWithTheHostTime() {
    let format = AudioTapFormat(sampleRate: 48000, channelCount: 1, isInterleaved: true)
    let ring = RingBuffer(capacity: 16)
    let block = AudioTap.makeIOBlock(counters: LevelCounters(), ring: ring, format: format)

    var samples: [Float] = [0.1, 0.2, 0.3]
    var now = AudioTimeStamp()
    now.mHostTime = 1_000_000_000
    now.mFlags = .hostTimeValid
    var inputTime = AudioTimeStamp()
    var outputTime = AudioTimeStamp()
    var output = AudioBufferList(mNumberBuffers: 0, mBuffers: AudioBuffer())
    samples.withUnsafeMutableBytes { bytes in
        var input = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress)
        )
        block(&now, &input, &inputTime, &output, &outputTime)
    }
    #expect(ring.latestArrival?.written == 3)
    #expect(ring.latestArrival?.time == 1_000_000_000 * AudioTap.hostTimeSeconds)
}

// MARK: - The side signal

/// Mixes `samples`, one interleaved buffer of `channels` channels, into `ring` as the side signal.
private func sideInterleaved(_ samples: [Float], channels: Int, into ring: RingBuffer) {
    let format = AudioTapFormat(sampleRate: 48000, channelCount: channels, isInterleaved: true)
    var samples = samples
    samples.withUnsafeMutableBytes { bytes in
        var list = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(
                mNumberChannels: UInt32(channels), mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress
            )
        )
        AudioTap.mixSide(&list, format: format, into: ring)
    }
}

@Test func theSideIsHalfTheDifferenceOfInterleavedChannels() {
    let ring = RingBuffer(capacity: 16)
    // Frames (0.5, 0.25), (1, -0.5), (0, 0), (-1, -1).
    sideInterleaved([0.5, 0.25, 1, -0.5, 0, 0, -1, -1], channels: 2, into: ring)
    #expect(drain(ring) == [0.125, 0.75, 0, 0])
}

@Test func theSideOfMoreThanTwoInterleavedChannelsIsOfTheFirstTwo() {
    let ring = RingBuffer(capacity: 16)
    // Frames (1, 0.5, 9, 9), (-0.5, 0.5, -9, 9).
    sideInterleaved([1, 0.5, 9, 9, -0.5, 0.5, -9, 9], channels: 4, into: ring)
    #expect(drain(ring) == [0.25, -0.5])
}

@Test func theSideOfOneChannelIsZeros() {
    let ring = dirtyRing()
    sideInterleaved([0.1, -0.7, 0.333, 1, -1], channels: 1, into: ring)
    #expect(drain(ring) == [0, 0, 0, 0, 0])

    let format = AudioTapFormat(sampleRate: 48000, channelCount: 1, isInterleaved: false)
    var samples: [Float] = [0.5, 1, -1]
    let other = dirtyRing()
    samples.withUnsafeMutableBytes { bytes in
        var list = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress)
        )
        AudioTap.mixSide(&list, format: format, into: other)
    }
    #expect(drain(other) == [0, 0, 0])
}

/// Mixes the non-interleaved streams `first` and `second`, either of which may be disabled, into a
/// ring as the side signal and returns what it holds.
private func sideNonInterleaved(_ first: [Float]?, _ second: [Float]?, frames: Int) -> [Float] {
    let format = AudioTapFormat(sampleRate: 48000, channelCount: 2, isInterleaved: false)
    let ring = dirtyRing()
    let list = AudioBufferList.allocate(maximumBuffers: 2)
    defer { free(list.unsafeMutablePointer) }
    var firstSamples = first ?? []
    var secondSamples = second ?? []
    let size = UInt32(frames * MemoryLayout<Float>.size)
    firstSamples.withUnsafeMutableBytes { firstBytes in
        secondSamples.withUnsafeMutableBytes { secondBytes in
            let firstData = first == nil ? nil : firstBytes.baseAddress
            let secondData = second == nil ? nil : secondBytes.baseAddress
            list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: size, mData: firstData)
            list[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: size, mData: secondData)
            AudioTap.mixSide(list.unsafePointer, format: format, into: ring)
        }
    }
    return drain(ring)
}

@Test func theSideIsHalfTheDifferenceOfNonInterleavedChannels() {
    #expect(sideNonInterleaved([0.5, 1, -1], [0.5, 0, 0.5], frames: 3) == [0, 0.5, -0.75])
    // A disabled stream counts as zeros.
    #expect(sideNonInterleaved([0.5, 1, -1], nil, frames: 3) == [0.25, 0.5, -0.5])
    #expect(sideNonInterleaved(nil, [0.5, 0, 0.5], frames: 3) == [-0.25, 0, -0.25])
    #expect(sideNonInterleaved(nil, nil, frames: 3) == [0, 0, 0])
}

@Test func theSideOfAnInterleavedBufferWithNoDataIsZeros() {
    let format = AudioTapFormat(sampleRate: 48000, channelCount: 2, isInterleaved: true)
    let ring = dirtyRing()
    var list = AudioBufferList(
        mNumberBuffers: 1,
        mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 40, mData: nil)
    )
    AudioTap.mixSide(&list, format: format, into: ring)
    #expect(drain(ring) == [0, 0, 0, 0, 0])
}

@Test func theSideWritesAcrossTheEndOfTheRing() {
    let ring = RingBuffer(capacity: 8)
    _ = [Float](repeating: 7, count: 6).withUnsafeBufferPointer { ring.write($0) }
    #expect(drain(ring).count == 6)

    sideInterleaved([0.5, 0.5, 1, 0, -0.5, -0.25, 0.25, 0.75], channels: 2, into: ring)
    #expect(drain(ring) == [0, 0.5, -0.125, -0.25])
}

@Test func theIOBlockWritesTheSideAndTheMono() {
    let format = AudioTapFormat(sampleRate: 48000, channelCount: 2, isInterleaved: true)
    let counters = LevelCounters()
    let ring = RingBuffer(capacity: 16)
    let sideRing = RingBuffer(capacity: 16)
    let block = AudioTap.makeIOBlock(counters: counters, ring: ring, sideRing: sideRing, format: format)

    var samples: [Float] = [0.5, 0.25, 1, -0.5, 0, 0, -1, -1]
    var now = AudioTimeStamp()
    now.mHostTime = 1_000_000_000
    var inputTime = AudioTimeStamp()
    var outputTime = AudioTimeStamp()
    var output = AudioBufferList(mNumberBuffers: 0, mBuffers: AudioBuffer())
    samples.withUnsafeMutableBytes { bytes in
        var input = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress)
        )
        block(&now, &input, &inputTime, &output, &outputTime)
    }

    #expect(counters.snapshot().frames == 4)
    // The mono ring is stamped as before; the side ring is not.
    #expect(ring.latestArrival?.written == 4)
    #expect(sideRing.latestArrival == nil)
    #expect(drain(ring) == [0.375, 0.25, 0, -1])
    #expect(drain(sideRing) == [0.125, 0.75, 0, 0])
}

@MainActor
@Test func theRealTapHasASideRingAndTheTestSignalHasNone() throws {
    let tap = AudioTap()
    let sideRing = try #require(tap.sideRing)
    #expect(sideRing !== tap.ring)
    #expect(sideRing.capacity == tap.ring.capacity)
    #expect(TestSignalTap().sideRing == nil)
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
