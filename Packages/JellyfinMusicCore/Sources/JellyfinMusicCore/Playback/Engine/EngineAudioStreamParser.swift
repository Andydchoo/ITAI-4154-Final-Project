import AudioToolbox
import Foundation

/// One `AudioFileStream` (Apple's parser of streamed audio files) and the packets it gave
/// (Phase 35, increment 5).
///
/// - **One owner.** It holds an `AudioFileStreamID`, so it is not `Sendable`: the open makes,
///   feeds and drops one inside its own async function, a reader keeps its own on the output's
///   actor. The parser's callbacks are C functions called synchronously inside
///   `AudioFileStreamParseBytes` (`AudioFileStream.h`: "In the course of parsing, the client's
///   property and/or packets callbacks may be called"), on the caller's thread; they reach this
///   object through the client pointer and capture nothing.
/// - **Packets are copied** in the callback: the parser's pointer is valid only there. A packet
///   that lies whole in the bytes of the call that gives it comes as a pointer into those bytes
///   (measured, macOS 27: MP3, ADTS, MP4, CAF), so its place in them is known (`takePlacedPackets`);
///   one that began in an earlier call comes as the parser's own copy.
/// - **After a failing call it is closed** and asked nothing more: on macOS 27 a property read
///   after `'optm'` crashed inside the parser. Every later call answers with that failure.
/// - The bytes must come "sequentially from the beginning of the file, without gaps"; a reader
///   that starts elsewhere starts at a frame and says so (`discontinuity`).
final class EngineAudioStreamParser {
    private var stream: AudioFileStreamID?
    /// The status of the call that failed; `noErr` while none has.
    private(set) var failure: OSStatus = noErr
    /// Whether the parser has reached the audio (`kAudioFileStreamProperty_ReadyToProducePackets`).
    private(set) var isReady = false
    /// The packets given since the last `takePackets()`, in order, and where each one began in the
    /// bytes of the `parse` call that gave it (nil for the parser's own copy).
    private var packets: [Data] = []
    private var places: [Int?] = []
    /// The bytes of the `parse` call that is running.
    private var parsing: UnsafeRawBufferPointer?

    /// Nil when Apple's parser can't be made.
    init?(hint: AudioFileTypeID) {
        let status = AudioFileStreamOpen(Unmanaged.passUnretained(self).toOpaque(), { client, _, property, _ in
            let parser = Unmanaged<EngineAudioStreamParser>.fromOpaque(client).takeUnretainedValue()
            if property == kAudioFileStreamProperty_ReadyToProducePackets { parser.isReady = true }
        }, { client, byteCount, packetCount, data, descriptions in
            let parser = Unmanaged<EngineAudioStreamParser>.fromOpaque(client).takeUnretainedValue()
            guard let descriptions else {
                // A format of constant packets (PCM): one run of bytes, which this reader doesn't take.
                parser.append(data, count: Int(byteCount))
                return
            }
            for index in 0..<Int(packetCount) {
                let description = descriptions[index]
                parser.append(data.advanced(by: Int(description.mStartOffset)), count: Int(description.mDataByteSize))
            }
        }, hint, &stream)
        guard status == noErr, stream != nil else { return nil }
    }

    deinit {
        if let stream { AudioFileStreamClose(stream) }
    }

    /// Keeps a copy of the packet at `start` (the packets callback's), with its place in the bytes
    /// being parsed when it lies whole in them.
    private func append(_ start: UnsafeRawPointer, count: Int) {
        packets.append(Data(bytes: start, count: count))
        if let parsing, let base = parsing.baseAddress, start >= base, start + count <= base + parsing.count {
            places.append(base.distance(to: start))
        } else {
            places.append(nil)
        }
    }

    /// Parses `bytes` (the file's next bytes, or with `discontinuity` the bytes from a frame's start
    /// after a jump). False once a call has failed.
    @discardableResult
    func parse(_ bytes: Data, discontinuity: Bool = false) -> Bool {
        guard let stream else { return false }
        let status = bytes.withUnsafeBytes { raw in
            parsing = raw
            defer { parsing = nil }
            return AudioFileStreamParseBytes(stream, UInt32(raw.count), raw.baseAddress, discontinuity ? .discontinuity : [])
        }
        return settle(status)
    }

    /// The end of the stream: the parser gives what it still holds (`AudioFileStream.h`: called
    /// "once with null data pointer and zero data byte size to flush any remaining packets").
    @discardableResult
    func flush() -> Bool {
        guard let stream else { return false }
        return settle(AudioFileStreamParseBytes(stream, 0, nil, []))
    }

    /// The packets given so far, in order, and forgets them.
    func takePackets() -> [Data] {
        takePlacedPackets().map(\.data)
    }

    /// The packets given so far, in order, each with where it began in the bytes of the `parse`
    /// call that gave it (nil for one that began in an earlier call), and forgets them.
    func takePlacedPackets() -> [(data: Data, place: Int?)] {
        defer {
            packets.removeAll(keepingCapacity: true)
            places.removeAll(keepingCapacity: true)
        }
        return Array(zip(packets, places))
    }

    private func settle(_ status: OSStatus) -> Bool {
        guard status == noErr else {
            failure = status
            close()
            return false
        }
        return true
    }

    private func close() {
        if let stream { AudioFileStreamClose(stream) }
        stream = nil
        isReady = false
    }

    // MARK: - Properties (once ready)

    private func value<T: BitwiseCopyable>(_ property: AudioFileStreamPropertyID, _ initial: T) -> T? {
        guard let stream else { return nil }
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutableBytes(of: &value) { AudioFileStreamGetProperty(stream, property, &size, $0.baseAddress!) }
        return status == noErr ? value : nil
    }

    var dataFormat: AudioStreamBasicDescription? { value(kAudioFileStreamProperty_DataFormat, AudioStreamBasicDescription()) }
    /// The audio's first byte, from the first byte the parser was given.
    var dataOffset: Int64? { value(kAudioFileStreamProperty_DataOffset, Int64(0)) }
    var packetTable: AudioFilePacketTableInfo? { value(kAudioFileStreamProperty_PacketTableInfo, AudioFilePacketTableInfo()) }

    /// The formats the data decodes to, best first (`kAudioFileStreamProperty_FormatList`: for
    /// HE-AAC the full rate's `aach` before the base layer's `aac `).
    var formatList: [AudioStreamBasicDescription] {
        guard let stream else { return [] }
        var size: UInt32 = 0
        guard AudioFileStreamGetPropertyInfo(stream, kAudioFileStreamProperty_FormatList, &size, nil) == noErr,
              size >= UInt32(MemoryLayout<AudioFormatListItem>.size)
        else { return [] }
        var items = [AudioFormatListItem](repeating: AudioFormatListItem(), count: Int(size) / MemoryLayout<AudioFormatListItem>.size)
        guard AudioFileStreamGetProperty(stream, kAudioFileStreamProperty_FormatList, &size, &items) == noErr else { return [] }
        return items.prefix(Int(size) / MemoryLayout<AudioFormatListItem>.size).map(\.mASBD)
    }

    /// Packets of audio in the file (from its sample table or packet table), nil when unknown.
    var packetCount: Int64? { value(kAudioFileStreamProperty_AudioDataPacketCount, UInt64(0)).map { Int64(clamping: $0) } }
    /// Bytes of audio in the file, nil when unknown.
    var audioByteCount: Int64? { value(kAudioFileStreamProperty_AudioDataByteCount, UInt64(0)).map { Int64(clamping: $0) } }
    /// The largest packet's bytes as the file's tables say, nil when unknown.
    var maximumPacketSize: Int? { value(kAudioFileStreamProperty_MaximumPacketSize, UInt32(0)).map { Int($0) } }

    /// The byte (from `dataOffset`) where packet `packet` starts, and whether it is only an
    /// estimate (`AudioFileStream.h`: "For file formats which do not contain packet tables the byte
    /// offset may be an estimate"). The bytes given next are taken to start there.
    func seek(toPacket packet: Int64) -> (offset: Int64, isEstimate: Bool)? {
        guard let stream else { return nil }
        var offset: Int64 = 0
        var flags = AudioFileStreamSeekFlags()
        let status = AudioFileStreamSeek(stream, packet, &offset, &flags)
        guard settle(status) else { return nil }
        return (offset, flags.contains(.offsetIsEstimated))
    }

    var magicCookie: [UInt8] {
        guard let stream else { return [] }
        var size: UInt32 = 0
        guard AudioFileStreamGetPropertyInfo(stream, kAudioFileStreamProperty_MagicCookieData, &size, nil) == noErr, size > 0 else { return [] }
        var cookie = [UInt8](repeating: 0, count: Int(size))
        guard AudioFileStreamGetProperty(stream, kAudioFileStreamProperty_MagicCookieData, &size, &cookie) == noErr else { return [] }
        return Array(cookie.prefix(Int(size)))
    }
}
