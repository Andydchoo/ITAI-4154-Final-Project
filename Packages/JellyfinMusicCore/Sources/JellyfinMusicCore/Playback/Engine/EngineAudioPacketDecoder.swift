import AudioToolbox
import Foundation

/// Decodes the packets of one MP3 or AAC stream with Apple's `AudioConverter`: one packet in per
/// call, 16-bit interleaved signed integers out, or 32-bit ones (the sample in the high bits) for
/// Apple Lossless of more than 16 bits (Phase 35, increment 5). A format whose packets all have
/// the same size (µ-law, A-law, IMA4, DVI and Microsoft ADPCM, GSM 6.10: Phase 36, increment 3)
/// may be given up to `packetsPerCall` packets in one call (`decode(_:packets:)`).
///
/// - **One owner** (an `AudioConverterRef` and memory of its own): not `Sendable`; the reader that
///   holds it lives on the output's actor. Calls must not overlap.
/// - **What a call gives** is whatever the converter gives for that packet, at most
///   `framesPerPacket + 1` frames (room for one more than a packet, so a call that would give more
///   shows as `framesPerPacket + 1`: the reader takes that as damage). The converter keeps its own
///   decoder delay: MP3's first packet after a reset gives 623 of 1152 frames (529 held back),
///   HE-AAC's 1086 of 2048 (962), AAC-LC's all 1024; the end-of-stream call (`drain`) gives the
///   held-back frames. Measured on macOS 27 (`phases/35-engine-everywhere.md`, increment 5).
/// - **Damage never errors** in Apple's decoders (a damaged packet gives 0 frames, or another
///   count, with noErr): the frame counts are the reader's check. A status other than noErr fails
///   the call, and the converter starts afresh.
/// - The output format is the converter's own (`kAudioConverterCurrentOutputStreamDescription`),
///   checked against the one asked for.
final class EngineAudioPacketDecoder {
    /// What the input callback answers when the converter asks for a second packet: an error of
    /// the callback's own makes the converter return what it has decoded (`AudioConverter.h`).
    private static let noMoreInputNow: OSStatus = 0x6D6F_7265

    private struct Input {
        var bytes: UnsafeMutableRawPointer?
        var count: UInt32
        /// The packet is still to be handed over.
        var isWaiting: Bool
        /// The end of the stream: the callback answers 0 packets with noErr.
        var isEnd: Bool
        /// The packets in `bytes` (one, or several of `packetSize` bytes each).
        var packets: UInt32
        var packetSize: UInt32
        var descriptions: UnsafeMutablePointer<AudioStreamPacketDescription>
    }

    let outputFormat: AudioStreamBasicDescription
    /// What Apple's converter says of its output's channels (`kAudioConverterOutputChannelLayout`,
    /// read once, after the cookie): the order it decodes to, which for Apple Lossless and AAC is
    /// the codec's own (5.1 as C L R Ls Rs LFE), whatever the file's `chan` box or chunk says
    /// (measured on macOS 27). `renew()` makes a converter from the same formats and cookie.
    /// ADTS with channel configuration 0 (the channels in a program config element, `ffmpeg`'s for
    /// layouts AAC has no number for): Apple's parser reads the element and the converter says it,
    /// quad as `Quadraphonic` and hexagonal as `AAC_6_0` (measured); for `ffmpeg`'s 2.1 it says
    /// 3.0 (C L R) and `AVAudioFile` refuses the file, a label this reader would carry as it is
    /// (not measured through the reader). Without an answer the layout is unknown: no layout.
    let outputLayout: EngineChannelLayout
    let framesPerPacket: Int
    let bytesPerFrame: Int
    /// The most packets one call takes (1 but for `decode(_:packets:)`).
    let packetsPerCall: Int

    private var converter: AudioConverterRef
    /// What the converter was made from, to make another (`renew()`).
    private let sourceFormat: AudioStreamBasicDescription
    private let cookie: [UInt8]
    /// The decoder's own copy of the packet (grown when a packet is larger).
    private var packet: UnsafeMutableRawBufferPointer
    private let packetDescriptions: UnsafeMutablePointer<AudioStreamPacketDescription>
    private let input: UnsafeMutablePointer<Input>
    private let pcm: UnsafeMutableRawBufferPointer
    private var packetCapacity: Int

    /// Nil when Apple's converter refuses the format, its cookie, or would give other PCM. `bits`:
    /// 16, or 32 (Apple Lossless of more than 16 bits: the sample in the high bits).
    /// `packetsPerCall` above 1 only for a format whose packets have a size (`mBytesPerPacket`),
    /// and at most 8,192 packets' frames a call.
    init?(format: AudioStreamBasicDescription, cookie: [UInt8], bits: Int = 16, packetsPerCall: Int = 1) {
        var source = format
        let channels = Int(format.mChannelsPerFrame)
        let framesPerPacket = Int(format.mFramesPerPacket)
        guard (1...8).contains(channels), framesPerPacket > 0, framesPerPacket <= 8_192, format.mSampleRate > 0 else { return nil }
        guard bits == 16 || bits == 32 else { return nil }
        guard packetsPerCall == 1 || (packetsPerCall > 1 && format.mBytesPerPacket > 0 && framesPerPacket * packetsPerCall <= 8_192) else { return nil }
        let bytesPerFrame = bits / 8 * channels
        var destination = AudioStreamBasicDescription(
            mSampleRate: format.mSampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(bytesPerFrame), mFramesPerPacket: 1, mBytesPerFrame: UInt32(bytesPerFrame),
            mChannelsPerFrame: UInt32(channels), mBitsPerChannel: UInt32(bits), mReserved: 0
        )
        guard let made = Self.makeConverter(source: &source, destination: &destination, cookie: cookie) else { return nil }
        var actual = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioConverterGetProperty(made, kAudioConverterCurrentOutputStreamDescription, &size, &actual) == noErr,
              actual.mFormatID == destination.mFormatID, actual.mFormatFlags == destination.mFormatFlags,
              actual.mSampleRate == destination.mSampleRate, actual.mChannelsPerFrame == destination.mChannelsPerFrame,
              actual.mBitsPerChannel == destination.mBitsPerChannel, actual.mBytesPerFrame == destination.mBytesPerFrame,
              actual.mFramesPerPacket == 1
        else {
            AudioConverterDispose(made)
            return nil
        }
        converter = made
        sourceFormat = format
        self.cookie = cookie
        outputFormat = actual
        outputLayout = .converterOutput(made)
        self.framesPerPacket = framesPerPacket
        self.bytesPerFrame = bytesPerFrame
        self.packetsPerCall = packetsPerCall
        packetCapacity = 4_096
        packet = UnsafeMutableRawBufferPointer.allocate(byteCount: packetCapacity, alignment: 16)
        pcm = UnsafeMutableRawBufferPointer.allocate(byteCount: (framesPerPacket * packetsPerCall + 1) * bytesPerFrame, alignment: 16)
        packetDescriptions = UnsafeMutablePointer<AudioStreamPacketDescription>.allocate(capacity: packetsPerCall)
        packetDescriptions.initialize(repeating: AudioStreamPacketDescription(), count: packetsPerCall)
        input = UnsafeMutablePointer<Input>.allocate(capacity: 1)
        input.initialize(to: Input(bytes: nil, count: 0, isWaiting: false, isEnd: false, packets: 0, packetSize: 0, descriptions: packetDescriptions))
    }

    deinit {
        AudioConverterDispose(converter)
        input.deinitialize(count: 1)
        input.deallocate()
        packetDescriptions.deinitialize(count: packetsPerCall)
        packetDescriptions.deallocate()
        packet.deallocate()
        pcm.deallocate()
    }

    private static func makeConverter(
        source: inout AudioStreamBasicDescription, destination: inout AudioStreamBasicDescription, cookie: [UInt8]
    ) -> AudioConverterRef? {
        var made: AudioConverterRef?
        guard AudioConverterNew(&source, &destination, &made) == noErr, let made else { return nil }
        if !cookie.isEmpty, AudioConverterSetProperty(made, kAudioConverterDecompressionMagicCookie, UInt32(cookie.count), cookie) != noErr {
            AudioConverterDispose(made)
            return nil
        }
        return made
    }

    /// Forgets the stream so far: after a seek, or after the end-of-stream call.
    func reset() {
        input.pointee.isWaiting = false
        input.pointee.isEnd = false
        AudioConverterReset(converter)
    }

    /// A new converter in place of this one's, from the same formats and cookie: for a start at a
    /// stream's first packet. `AudioConverterReset` doesn't make Apple's AAC decoder a new one
    /// (measured, Phase 35 increment 6, macOS 27.2): the noise it puts where `ffmpeg`'s encoder
    /// left noise to it goes on from where it was, so a song started again from its first packet
    /// had other samples than at its first play (15 of 32,768 on a tone with noise bursts, up to
    /// 996 on pink noise), and at a stream's start there are no packets before the target whose
    /// decoding would bring the two together. If Apple refuses the new one (it made the first),
    /// the old one stays, reset.
    func renew() {
        input.pointee.isWaiting = false
        input.pointee.isEnd = false
        var source = sourceFormat
        var destination = outputFormat
        guard let made = Self.makeConverter(source: &source, destination: &destination, cookie: cookie) else {
            AudioConverterReset(converter)
            return
        }
        AudioConverterDispose(converter)
        converter = made
    }

    /// One packet's PCM (`frames` frames of interleaved samples in `outputFormat`: 16 bits, or 32),
    /// and whether the converter
    /// took the packet. Nil when the converter failed (it starts afresh).
    func decode(_ bytes: Data) -> (pcm: Data, frames: Int, consumed: Bool)? {
        decode(bytes, packets: 1, size: bytes.count)
    }

    /// `packets` packets of the format's own size, one after the other in `bytes` (from 1 to
    /// `packetsPerCall`): their PCM, as `decode(_:)` gives one packet's. Nil when the bytes aren't
    /// that many packets, or the converter failed (it starts afresh).
    func decode(_ bytes: Data, packets: Int) -> (pcm: Data, frames: Int, consumed: Bool)? {
        let size = Int(sourceFormat.mBytesPerPacket)
        guard size > 0, (1...packetsPerCall).contains(packets), bytes.count == packets * size else { return nil }
        return decode(bytes, packets: packets, size: size)
    }

    private func decode(_ bytes: Data, packets: Int, size: Int) -> (pcm: Data, frames: Int, consumed: Bool)? {
        guard !bytes.isEmpty else { return nil }
        if bytes.count > packetCapacity {
            packet.deallocate()
            packetCapacity = max(bytes.count, packetCapacity * 2)
            packet = UnsafeMutableRawBufferPointer.allocate(byteCount: packetCapacity, alignment: 16)
        }
        bytes.withUnsafeBytes { packet.copyMemory(from: $0) }
        input.pointee = Input(
            bytes: packet.baseAddress, count: UInt32(bytes.count), isWaiting: true, isEnd: false,
            packets: UInt32(packets), packetSize: UInt32(size), descriptions: packetDescriptions
        )
        return fill(frames: framesPerPacket * packets)
    }

    /// The end of the stream: what the converter still holds (MP3's and HE-AAC's held-back frames).
    /// Nil when the converter failed. `reset()` before the converter is used again.
    func drain() -> (pcm: Data, frames: Int)? {
        input.pointee = Input(bytes: nil, count: 0, isWaiting: false, isEnd: true, packets: 0, packetSize: 0, descriptions: packetDescriptions)
        return fill(frames: framesPerPacket).map { ($0.pcm, $0.frames) }
    }

    /// One call for `expected` frames, with room for one more (a call that would give more shows
    /// as `expected + 1`).
    private func fill(frames expected: Int) -> (pcm: Data, frames: Int, consumed: Bool)? {
        var frames = UInt32(expected + 1)
        var list = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(mNumberChannels: outputFormat.mChannelsPerFrame, mDataByteSize: UInt32(pcm.count), mData: pcm.baseAddress)
        )
        let status = AudioConverterFillComplexBuffer(converter, { _, packetCount, buffers, descriptions, context in
            guard let next = context?.assumingMemoryBound(to: Input.self) else {
                packetCount.pointee = 0
                return EngineAudioPacketDecoder.noMoreInputNow
            }
            guard next.pointee.isWaiting else {
                packetCount.pointee = 0
                // 0 packets with noErr is the end of the stream to the converter.
                return next.pointee.isEnd ? noErr : EngineAudioPacketDecoder.noMoreInputNow
            }
            next.pointee.isWaiting = false
            let count = Int(next.pointee.packets)
            // Descriptions only when the converter asks for them: MP3's and AAC's (one packet a
            // call) do; for the fixed-size codecs of several packets a call it never asked
            // (measured on macOS 27.2, µ-law, IMA4, DVI and Microsoft ADPCM, GSM;
            // `kAudioFormatProperty_FormatIsExternallyFramed`: only variable-size packets need
            // them), so filling one per packet there is only defensive.
            if let descriptions {
                let size = next.pointee.packetSize
                for index in 0..<count {
                    next.pointee.descriptions[index] = AudioStreamPacketDescription(
                        mStartOffset: Int64(index) * Int64(size), mVariableFramesInPacket: 0, mDataByteSize: size
                    )
                }
                descriptions.pointee = next.pointee.descriptions
            }
            buffers.pointee.mNumberBuffers = 1
            buffers.pointee.mBuffers.mData = next.pointee.bytes
            buffers.pointee.mBuffers.mDataByteSize = next.pointee.count
            packetCount.pointee = UInt32(count)
            return noErr
        }, input, &frames, &list, nil)
        let consumed = !input.pointee.isWaiting
        input.pointee.isWaiting = false
        guard status == noErr || status == Self.noMoreInputNow else {
            AudioConverterReset(converter)
            return nil
        }
        let count = Int(frames)
        return (Data(bytes: pcm.baseAddress!, count: count * bytesPerFrame), count, consumed)
    }
}
