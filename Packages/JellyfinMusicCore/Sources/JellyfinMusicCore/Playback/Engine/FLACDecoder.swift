import AudioToolbox
import Foundation

/// Why a `FLACDecoder` couldn't be made or couldn't decode a frame. A case names the call
/// that failed and carries Apple's status for it, so a report from a device says which step
/// the system refused.
public enum FLACDecoderError: Error, Equatable, Sendable, CustomStringConvertible {
    /// `AudioConverterNew` refused FLAC in, PCM out.
    case converterNotCreated(OSStatus)
    /// The converter was made, but refused the stream's magic cookie.
    case magicCookieRefused(OSStatus)
    /// The converter would give other PCM than asked for (AudioConverter.h: it "may change the
    /// formats"), or couldn't say which. The status is that of asking it; `noErr` when it
    /// answered with another format.
    case unexpectedOutputFormat(OSStatus)
    /// `AudioConverterFillComplexBuffer` failed for a frame.
    case decodeFailed(OSStatus)
    /// A frame gave another number of samples per channel than its block size. `decoded` is at
    /// most `expected + 1`: the decoder doesn't look further than one sample too many.
    case wrongLength(expected: Int, decoded: Int)
    /// Nothing was given to the converter: the frame is empty or longer than a frame of this
    /// stream can be, the block size isn't one the stream can have, or the memory for the PCM
    /// is too small.
    case unusableFrame
    /// A frame of more samples than the largest block the converter was told (`limit`: 32768
    /// at most when the sizes are adjusted). Refused before the converter is called: iOS 18.5
    /// decodes such a frame to no samples at all.
    case frameTooLarge(samples: Int, limit: Int)

    /// Apple's status, for the cases that have one.
    public var status: OSStatus? {
        switch self {
        case .converterNotCreated(let status), .magicCookieRefused(let status), .unexpectedOutputFormat(let status), .decodeFailed(let status): status
        case .wrongLength, .unusableFrame, .frameTooLarge: nil
        }
    }

    public var description: String {
        switch self {
        case .converterNotCreated(let status): "creating the converter failed: \(Self.text(for: status))"
        case .magicCookieRefused(let status): "setting the magic cookie failed: \(Self.text(for: status))"
        case .unexpectedOutputFormat(let status): "the converter's output isn't the PCM asked for: \(Self.text(for: status))"
        case .decodeFailed(let status): "decoding a frame failed: \(Self.text(for: status))"
        case .wrongLength(let expected, let decoded): "a frame of \(expected) samples decoded to \(decoded)"
        case .unusableFrame: "the frame, its block size or the memory for its PCM can't be right for this stream"
        case .frameTooLarge(let samples, let limit): "a frame of \(samples) samples is more than the \(limit) that Apple's converter decodes"
        }
    }

    /// A status as its number, with its four characters when it is made of four (Core Audio's
    /// own errors are, e.g. `fmt?`).
    public static func text(for status: OSStatus) -> String {
        let code = UInt32(bitPattern: status)
        let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }
        guard bytes.allSatisfy({ (0x20..<0x7F).contains($0) }) else { return "\(status)" }
        return "\(status) ('\(String(decoding: bytes, as: UTF8.self))')"
    }
}

/// Decodes the frames of one FLAC stream to PCM with Apple's `AudioConverter`: one frame in,
/// its samples out.
///
/// Part of the playback engine proof (Phase 33); nothing in the app's own playback uses it.
///
/// - **One owner.** It holds an `AudioConverterRef` and memory of its own, so it is not
///   `Sendable`: create it, use it and let go of it inside one isolation domain (later: the
///   actor that owns the audio output). Calls must not overlap.
/// - **What comes out:** interleaved signed integers in the device's byte order (`outputFormat`).
///   A stream of up to 16 bits gives 16 bit integers, a deeper one 32 bit integers with the
///   sample in the high bits (a 24 bit sample is `sample << 8`).
/// - **Tested:** stereo, 16 bit at 44.1 kHz and 24 bit at 96 kHz (the generated files, one of
///   them coded the way music is: LPC, the stereo pair as a difference), every sample compared;
///   3 to 8 channels (Phase 36): the converter gives them in the file's order, FLAC's fixed one,
///   and says so (`outputLayout`, the layout `EngineChannelLayout.flac(channels:)` carries),
///   compared with Apple's own read of the file channel by channel. **Not tested:** mono, and the
///   other bit depths.
/// - **Damage:** the decoder reports what the converter reports. Whether the converter notices
///   a damaged frame is its business, so the reader has to check a frame's checksums before it
///   gets here.
/// - **Block sizes:** Apple's converter takes only streams whose smallest and largest block are
///   from 192 to 32768 samples (`converterBlockSizes`), though FLAC allows 16 to 65535. So the
///   converter is told the stream's sizes clamped to that range, in its format and in the copy
///   of STREAMINFO in the cookie; `info`, which the reader uses, keeps the stream's own.
///   Frames of 16 to 191 samples, and streams of only such blocks, then decode bit for bit:
///   shown on iOS 18.5 (the device test) and macOS 27 (the package's tests).
///   A frame of more than 32768 samples decodes on macOS 27 with the converter told 32768, but
///   to no samples on iOS 18.5; so it is refused everywhere (`frameTooLarge`), one behaviour on
///   every system. FLAC's streamable subset never has such frames.
public final class FLACDecoder {
    /// The smallest and largest block Apple's FLAC converter takes, in its format's frames per
    /// packet and in the cookie's STREAMINFO. Seen on macOS 27 and iOS 18.5: frames per packet
    /// outside it fail `AudioConverterNew` with 'fmt?'; a cookie with a smallest or largest
    /// block outside it fails with '!dat'.
    public static let converterBlockSizes = 192...32768

    /// The smallest and largest block the converter is told for a stream with these: each
    /// clamped to `converterBlockSizes`, the smallest no larger than the largest.
    public static func clampedForConverter(minimum: Int, maximum: Int) -> ClosedRange<Int> {
        let range = Self.converterBlockSizes
        let largest = min(max(maximum, range.lowerBound), range.upperBound)
        let smallest = min(max(minimum, range.lowerBound), largest)
        return smallest...largest
    }

    /// What the input callback answers when the converter asks for a second frame ('more').
    /// Zero frames with no error would mean the end of the stream to the converter; with an
    /// error of the callback's own it returns what it has decoded and asks again next time
    /// (AudioConverter.h describes this for "temporarily run out of data").
    private static let noMoreInputNow: OSStatus = 0x6D6F_7265

    /// What the input callback reads: the frame of the call that is running.
    private struct Input {
        var bytes: UnsafeMutableRawPointer?
        var count: UInt32
        /// Whether the frame is still to be handed to the converter.
        var isWaiting: Bool
        var description: UnsafeMutablePointer<AudioStreamPacketDescription>
    }

    public let info: FLACStreamInfo
    /// The smallest and largest block the converter was told (see `converterBlockSizes`).
    public let converterBlocks: ClosedRange<Int>
    /// The PCM that `decode` gives: enough to build a `CMAudioFormatDescription` from.
    public let outputFormat: AudioStreamBasicDescription
    /// Bytes of one sample of every channel.
    public let bytesPerFrame: Int
    /// Bits of one channel's sample in the output: 16 or 32.
    public var bitsPerChannel: Int { Int(outputFormat.mBitsPerChannel) }
    /// What the converter says of its output's channels (`kAudioConverterOutputChannelLayout`),
    /// read once: the tests' check of FLAC's fixed order, which the reader carries.
    let outputLayout: EngineChannelLayout

    private let converter: AudioConverterRef
    /// The decoder's own copy of the frame being decoded, the packet's description and the
    /// decoded samples: allocated once, so a frame costs no allocation here.
    private let packet: UnsafeMutableRawBufferPointer
    private let packetDescription: UnsafeMutablePointer<AudioStreamPacketDescription>
    private let input: UnsafeMutablePointer<Input>
    private let pcm: UnsafeMutableRawBufferPointer

    /// - Parameters:
    ///   - usesMagicCookie: `false` leaves out the stream's magic cookie. Only for finding out
    ///     what a device needs; the app always sets it.
    ///   - adjustsBlockSizes: `false` tells the converter the stream's own block sizes, as they
    ///     are. Only for finding out what a device refuses; the app always adjusts them.
    public init(info: FLACStreamInfo, usesMagicCookie: Bool = true, adjustsBlockSizes: Bool = true) throws {
        let blocks = adjustsBlockSizes
            ? Self.clampedForConverter(minimum: info.minBlockSize, maximum: info.maxBlockSize)
            : info.minBlockSize...info.maxBlockSize
        // The flags of FLAC name the source's bit depth (CoreAudioBaseTypes.h), with the values
        // of Apple Lossless. The frames per packet must be the largest block the converter is
        // told: 0 fails.
        let depth: AudioFormatFlags = switch info.bitsPerSample {
        case 16: kAppleLosslessFormatFlag_16BitSourceData
        case 20: kAppleLosslessFormatFlag_20BitSourceData
        case 24: kAppleLosslessFormatFlag_24BitSourceData
        case 32: kAppleLosslessFormatFlag_32BitSourceData
        default: 0
        }
        var source = AudioStreamBasicDescription(
            mSampleRate: Double(info.sampleRate), mFormatID: kAudioFormatFLAC, mFormatFlags: depth,
            mBytesPerPacket: 0, mFramesPerPacket: UInt32(blocks.upperBound), mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(info.channels), mBitsPerChannel: 0, mReserved: 0
        )
        let bytesPerSample = info.bitsPerSample > 16 ? 4 : 2
        let bytesPerFrame = bytesPerSample * info.channels
        var destination = AudioStreamBasicDescription(
            mSampleRate: Double(info.sampleRate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(bytesPerFrame), mFramesPerPacket: 1, mBytesPerFrame: UInt32(bytesPerFrame),
            mChannelsPerFrame: UInt32(info.channels), mBitsPerChannel: UInt32(bytesPerSample * 8), mReserved: 0
        )
        var made: AudioConverterRef?
        let status = AudioConverterNew(&source, &destination, &made)
        guard status == noErr, let made else { throw FLACDecoderError.converterNotCreated(status) }
        if usesMagicCookie {
            // The cookie is a whole 'dfLa' box, as an MP4 file holds it: the box's length and
            // name, a version, then the STREAMINFO block with its 4-byte header. In this copy
            // only, the smallest and largest block (its first four bytes) are the converter's.
            var block = [UInt8](info.block)
            block[0] = UInt8(blocks.lowerBound >> 8)
            block[1] = UInt8(blocks.lowerBound & 0xFF)
            block[2] = UInt8(blocks.upperBound >> 8)
            block[3] = UInt8(blocks.upperBound & 0xFF)
            var cookie: [UInt8] = [0, 0, 0, 50]
            cookie.append(contentsOf: "dfLa".utf8)
            cookie.append(contentsOf: [0, 0, 0, 0, 0x80, 0, 0, 34])
            cookie.append(contentsOf: block)
            let status = AudioConverterSetProperty(made, kAudioConverterDecompressionMagicCookie, UInt32(cookie.count), cookie)
            guard status == noErr else {
                AudioConverterDispose(made)
                throw FLACDecoderError.magicCookieRefused(status)
            }
        }
        // The format the converter really gives, not the one asked for: `outputFormat` is what
        // the output code builds its format description from.
        var actual = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let asked = AudioConverterGetProperty(made, kAudioConverterCurrentOutputStreamDescription, &size, &actual)
        guard asked == noErr,
              actual.mFormatID == destination.mFormatID, actual.mFormatFlags == destination.mFormatFlags,
              actual.mSampleRate == destination.mSampleRate, actual.mChannelsPerFrame == destination.mChannelsPerFrame,
              actual.mBitsPerChannel == destination.mBitsPerChannel, actual.mBytesPerFrame == destination.mBytesPerFrame,
              actual.mFramesPerPacket == 1
        else {
            AudioConverterDispose(made)
            throw FLACDecoderError.unexpectedOutputFormat(asked)
        }
        // Nothing throws from here on, so `deinit` frees all of it.
        // A frame is never much longer than its samples as they are (at most 33 bits each); more
        // than this is no frame of the stream.
        let packet = UnsafeMutableRawBufferPointer.allocate(
            byteCount: max(info.maxFrameSize, info.maxBlockSize * info.channels * 5 + 1024), alignment: 16
        )
        // One sample more than the largest block the converter is told, which no decoded frame
        // exceeds (larger ones are refused): see `decodeIntoOwnMemory`.
        let pcm = UnsafeMutableRawBufferPointer.allocate(byteCount: (blocks.upperBound + 1) * bytesPerFrame, alignment: 16)
        let packetDescription = UnsafeMutablePointer<AudioStreamPacketDescription>.allocate(capacity: 1)
        packetDescription.initialize(to: AudioStreamPacketDescription())
        let input = UnsafeMutablePointer<Input>.allocate(capacity: 1)
        input.initialize(to: Input(bytes: packet.baseAddress, count: 0, isWaiting: false, description: packetDescription))
        self.info = info
        self.converterBlocks = blocks
        self.outputFormat = actual
        outputLayout = .converterOutput(made)
        self.bytesPerFrame = bytesPerFrame
        self.converter = made
        self.packet = packet
        self.packetDescription = packetDescription
        self.input = input
        self.pcm = pcm
    }

    deinit {
        AudioConverterDispose(converter)
        input.deinitialize(count: 1)
        input.deallocate()
        packetDescription.deinitialize(count: 1)
        packetDescription.deallocate()
        packet.deallocate()
        pcm.deallocate()
    }

    /// Forgets the stream so far. Call it after a seek, when the next frame given is not the
    /// one that followed the last.
    public func reset() {
        input.pointee.isWaiting = false
        AudioConverterReset(converter)
    }

    /// Decodes one frame: all of its bytes, from the sync code to the end of its checksum.
    /// - Parameter blockSize: the samples per channel the frame's header says it holds.
    /// - Returns: `blockSize * bytesPerFrame` bytes of interleaved PCM.
    public func decode(_ frame: Data, blockSize: Int) throws -> Data {
        try Data(decodeIntoOwnMemory(frame, blockSize: blockSize))
    }

    /// The same, written to memory of the caller's (for a buffer that is filled in place).
    /// Nothing is written when the frame fails.
    /// - Returns: the bytes written, `blockSize * bytesPerFrame`.
    @discardableResult
    public func decode(_ frame: Data, blockSize: Int, into output: UnsafeMutableRawBufferPointer) throws -> Int {
        guard (1...info.maxBlockSize).contains(blockSize) else { throw FLACDecoderError.unusableFrame }
        // A frame too large for the converter says so, whatever memory it was given.
        try refuseIfTooLarge(blockSize)
        guard output.count >= blockSize * bytesPerFrame else { throw FLACDecoderError.unusableFrame }
        let decoded = try decodeIntoOwnMemory(frame, blockSize: blockSize)
        output.copyMemory(from: decoded)
        return decoded.count
    }

    /// Refuses a frame larger than the converter was told. Nothing reaches the converter, so
    /// the stream goes on with the next frame as it was.
    private func refuseIfTooLarge(_ blockSize: Int) throws {
        guard blockSize <= converterBlocks.upperBound else {
            throw FLACDecoderError.frameTooLarge(samples: blockSize, limit: converterBlocks.upperBound)
        }
    }

    /// One frame as one packet in one call of the converter. The samples are in the decoder's
    /// own memory and stay as they are until the next call.
    ///
    /// The converter is given room for one sample more than the frame should hold. So it
    /// always asks for a second frame, gets `noMoreInputNow` and returns with what the first
    /// one gave: a frame that holds more than its header said shows as one sample too many
    /// instead of staying in the converter and shifting all that follows. And the callback has
    /// been "called again", which is when the header lets the input's memory be reused.
    private func decodeIntoOwnMemory(_ frame: Data, blockSize: Int) throws -> UnsafeRawBufferPointer {
        guard !frame.isEmpty, frame.count <= packet.count, (1...info.maxBlockSize).contains(blockSize) else {
            throw FLACDecoderError.unusableFrame
        }
        try refuseIfTooLarge(blockSize)
        frame.withUnsafeBytes { packet.copyMemory(from: $0) }
        input.pointee.count = UInt32(frame.count)
        input.pointee.isWaiting = true
        var decoded = UInt32(blockSize + 1)
        var list = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(
                mNumberChannels: outputFormat.mChannelsPerFrame,
                mDataByteSize: UInt32((blockSize + 1) * bytesPerFrame), mData: pcm.baseAddress
            )
        )
        let status = AudioConverterFillComplexBuffer(converter, { _, packetCount, buffers, descriptions, context in
            guard let next = context?.assumingMemoryBound(to: Input.self), next.pointee.isWaiting else {
                packetCount.pointee = 0
                return FLACDecoder.noMoreInputNow
            }
            next.pointee.isWaiting = false
            // A FLAC packet always needs its description; 0 frames means "as the format says".
            next.pointee.description.pointee = AudioStreamPacketDescription(
                mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: next.pointee.count
            )
            buffers.pointee.mNumberBuffers = 1
            buffers.pointee.mBuffers.mData = next.pointee.bytes
            buffers.pointee.mBuffers.mDataByteSize = next.pointee.count
            descriptions?.pointee = next.pointee.description
            packetCount.pointee = 1
            return noErr
        }, input, &decoded, &list, nil)
        input.pointee.isWaiting = false
        // A frame that failed leaves a gap, and the converter may hold a part of it: start afresh.
        guard status == noErr || status == FLACDecoder.noMoreInputNow else {
            AudioConverterReset(converter)
            throw FLACDecoderError.decodeFailed(status)
        }
        guard Int(decoded) == blockSize else {
            AudioConverterReset(converter)
            throw FLACDecoderError.wrongLength(expected: blockSize, decoded: Int(decoded))
        }
        return UnsafeRawBufferPointer(start: pcm.baseAddress, count: blockSize * bytesPerFrame)
    }
}
