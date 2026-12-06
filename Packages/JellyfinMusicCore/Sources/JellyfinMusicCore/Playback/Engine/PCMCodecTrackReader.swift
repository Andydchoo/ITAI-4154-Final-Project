import AudioToolbox
import Foundation

/// A codec in a WAV, AIFC or CAF file that Apple's converter decodes (Phase 36, increment 3; the
/// user's decision 2, "Apple's decoder first"): µ-law and A-law, Apple's IMA4, DVI/IMA ADPCM,
/// Microsoft ADPCM and GSM 6.10. Every one has packets of one size, independent of the
/// container, so they are read as the PCM reader reads frames: by arithmetic.
///
/// Each one's rule, as Apple's own reading builds the format and its converter takes it (measured
/// on macOS 27.2, `phases/36-engine-only.md` › "Read for increment 3"; the iPhone must confirm):
/// - **µ-law, A-law:** a byte a sample, a frame a packet, 1 to 8 channels.
/// - **IMA4** (AIFC, CAF): 34 bytes and 64 samples a channel, 1 or 2 channels.
/// - **DVI/IMA ADPCM** (WAV tag 0x11, CAF `0x6D730011`): the block align and its samples per block,
///   `(blockAlign / channels − 4) × 2 + 1`, the block's channel parts whole 4-byte words; 4 bits;
///   1 or 2 channels.
/// - **Microsoft ADPCM** (WAV tag 2, CAF `0x6D730002`): samples per block
///   `(blockAlign / channels − 7) × 2 + 2`; 4 bits; 1 or 2 channels; a WAV's coefficient table
///   (at least one pair, all in `cbSize`) reaches the converter in the magic cookie.
/// - **GSM 6.10** (WAV tag 0x31, CAF `0x6D730031`): 65 bytes and 320 samples, mono.
///
/// The cookie is what Apple's WAV reading gives its converter: a `frma` atom, an atom of the
/// format ID holding the `fmt ` chunk's body as it is, and an 8-byte terminator. A CAF's is its
/// `kuki` chunk. µ-law, A-law, IMA4 and GSM have none.
struct PCMCodec: Equatable, Sendable {
    /// Apple's ID of Microsoft ADPCM: its WAV reading's `'ms'` and the format tag. The SDK's
    /// `CoreAudioBaseTypes.h` names DVI ADPCM (`0x6D730011`) and GSM (`0x6D730031`), not this one.
    static let microsoftADPCM: AudioFormatID = 0x6D73_0002
    /// The largest packet taken (Apple's converter refuses DVI blocks over 2048 bytes and
    /// Microsoft blocks over 4104, measured): it bounds every product of a packet count.
    static let largestPacket = 1 << 16
    /// The most samples a packet gives (as `EngineAudioPacketDecoder`).
    static let largestPacketFrames = 8_192

    let word: EngineCodec
    let formatID: AudioFormatID
    /// Bytes of one packet, all channels.
    let bytesPerPacket: Int
    /// Samples per channel one packet gives.
    let framesPerPacket: Int
    let cookie: [UInt8]
    /// Packets decoded and dropped before a seek's: GSM 6.10 2 (the user's answer at increment 3's
    /// review, "2 packets"). Measured on hand-built files of seeded random GSM frames (no GSM
    /// encoder on the Mac, so not on speech), the target packet's RMS difference from the
    /// continuous decode, averaged over 187 and 47 targets: about 14,400 and 15,300 with no
    /// pre-roll, 2,250 and 2,540 with 1 packet, 410 and 90 with 2, 110 and 40 with 3; never 0
    /// with 0 or 1. 0 for the others: µ-law, A-law and both ADPCMs from any packet equal the
    /// continuous decode, and IMA4's samples after a reset differ from it by up to 127 LSB
    /// whatever the pre-roll, as Apple's own seek does: a reset decode from the target's packet
    /// equals `AVAudioFile`'s seek exactly.
    var preroll: Int { word == .gsm610 ? 2 : 0 }

    /// The ASBD Apple's converter is made with.
    func decoderFormat(sampleRate: Int, channels: Int) -> AudioStreamBasicDescription {
        let isLaw = word == .uLaw || word == .aLaw
        return AudioStreamBasicDescription(
            mSampleRate: Double(sampleRate), mFormatID: formatID, mFormatFlags: 0, mBytesPerPacket: UInt32(bytesPerPacket),
            mFramesPerPacket: UInt32(framesPerPacket), mBytesPerFrame: isLaw ? UInt32(channels) : 0, mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: isLaw ? 8 : 0, mReserved: 0
        )
    }

    /// The channels Apple's converter takes for a codec (measured): µ-law and A-law 1 to 8 (as the
    /// other readers), IMA4 and both ADPCMs 1 or 2, GSM 6.10 mono; none for any other word.
    static func channels(of word: EngineCodec) -> ClosedRange<Int>? {
        switch word {
        case .uLaw, .aLaw: 1...8
        case .appleIMA4, .imaADPCM, .msADPCM: 1...2
        case .gsm610: 1...1
        default: nil
        }
    }

    /// Whether the packets fit the codec's rule for `channels` channels.
    func fits(channels: Int) -> Bool {
        guard Self.channels(of: word)?.contains(channels) == true, bytesPerPacket > 0, bytesPerPacket <= Self.largestPacket,
              framesPerPacket > 0, framesPerPacket <= Self.largestPacketFrames, bytesPerPacket % channels == 0
        else { return false }
        let perChannel = bytesPerPacket / channels
        switch word {
        case .uLaw, .aLaw: return perChannel == 1 && framesPerPacket == 1
        case .appleIMA4: return perChannel == 34 && framesPerPacket == 64
        case .imaADPCM: return perChannel > 4 && (perChannel - 4) % 4 == 0 && framesPerPacket == (perChannel - 4) * 2 + 1
        case .msADPCM: return perChannel > 7 && framesPerPacket == (perChannel - 7) * 2 + 2
        case .gsm610: return bytesPerPacket == 65 && framesPerPacket == 320
        default: return false
        }
    }

    /// The failure of a codec whose packets don't fit: `unsupportedEncoding` for more channels
    /// than the converter takes, `damagedHeader` for numbers that don't fit the rule.
    func misfit(channels: Int, kind: EngineReaderKind) -> EngineFailure {
        let taken = Self.channels(of: word)?.contains(channels) == true
        return .unreadable(kind, taken ? .damagedHeader : .unsupportedEncoding)
    }

    func with(cookie: [UInt8]) -> PCMCodec {
        PCMCodec(word: word, formatID: formatID, bytesPerPacket: bytesPerPacket, framesPerPacket: framesPerPacket, cookie: cookie)
    }

    // MARK: - From the headers

    /// The WAV format tags taken: A-law, µ-law, Microsoft ADPCM, DVI ADPCM, GSM 6.10.
    static func isWAVCodec(_ tag: UInt16) -> Bool { [6, 7, 2, 0x11, 0x31].contains(tag) }

    /// The codec of a WAV `fmt ` (`fmt`: its bytes as read, at least 16) of format tag `tag`; a
    /// failure when its numbers don't fit (`damagedHeader`) or Apple's converter doesn't decode it
    /// (`unsupportedEncoding`: more channels than it takes, other bits).
    static func wav(tag: UInt16, fmt: [UInt8], channels: Int, blockAlign: Int, bits: Int) -> Result<PCMCodec, EngineFailure> {
        func little16(_ at: Int) -> Int { Int(fmt[at]) | Int(fmt[at + 1]) << 8 }
        let damaged = EngineFailure.unreadable(.pcm, .damagedHeader)
        let unsupported = EngineFailure.unreadable(.pcm, .unsupportedEncoding)
        let codec: PCMCodec
        switch tag {
        case 6, 7:
            guard bits == 8 else { return .failure(unsupported) }
            codec = PCMCodec(word: tag == 7 ? .uLaw : .aLaw, formatID: tag == 7 ? kAudioFormatULaw : kAudioFormatALaw,
                             bytesPerPacket: blockAlign, framesPerPacket: 1, cookie: [])
        case 0x11, 2:
            guard Self.channels(of: tag == 2 ? .msADPCM : .imaADPCM)?.contains(channels) == true, bits == 4 else { return .failure(unsupported) }
            // `cbSize` and the samples per block; Microsoft's coefficient count and table after them.
            guard fmt.count >= 20 else { return .failure(damaged) }
            let extensionSize = little16(16)
            let framesPerPacket = little16(18)
            guard extensionSize >= (tag == 2 ? 4 : 2) else { return .failure(damaged) }
            let body = Array(fmt.prefix(min(fmt.count, 18 + extensionSize)))
            if tag == 2 {
                guard body.count >= 22 else { return .failure(damaged) }
                let coefficients = little16(20)
                guard coefficients >= 1, 4 + 4 * coefficients <= extensionSize, body.count >= 22 + 4 * coefficients else { return .failure(damaged) }
            }
            let formatID: AudioFormatID = tag == 2 ? microsoftADPCM : kAudioFormatDVIIntelIMA
            codec = PCMCodec(word: tag == 2 ? .msADPCM : .imaADPCM, formatID: formatID, bytesPerPacket: blockAlign,
                             framesPerPacket: framesPerPacket, cookie: waveCookie(formatID, body))
        case 0x31:
            guard Self.channels(of: .gsm610)?.contains(channels) == true else { return .failure(unsupported) }
            // Windows writes `cbSize` 2 and 320 samples per block; without the extension, 320.
            let framesPerPacket = fmt.count >= 20 && little16(16) >= 2 ? little16(18) : 320
            codec = PCMCodec(word: .gsm610, formatID: kAudioFormatMicrosoftGSM, bytesPerPacket: blockAlign, framesPerPacket: framesPerPacket, cookie: [])
        default:
            return .failure(unsupported)
        }
        return codec.fits(channels: channels) ? .success(codec) : .failure(codec.misfit(channels: channels, kind: .pcm))
    }

    /// The codec of an AIFC `COMM` compression type: `ulaw`, `alaw`, `ima4`; nil for any other
    /// (linear PCM's types, or one that isn't taken).
    static func aifc(_ type: UInt32, channels: Int) -> PCMCodec? {
        switch type {
        case kAudioFormatULaw: PCMCodec(word: .uLaw, formatID: kAudioFormatULaw, bytesPerPacket: channels, framesPerPacket: 1, cookie: [])
        case kAudioFormatALaw: PCMCodec(word: .aLaw, formatID: kAudioFormatALaw, bytesPerPacket: channels, framesPerPacket: 1, cookie: [])
        case kAudioFormatAppleIMA4: PCMCodec(word: .appleIMA4, formatID: kAudioFormatAppleIMA4, bytesPerPacket: 34 * channels, framesPerPacket: 64, cookie: [])
        default: nil
        }
    }

    /// The CAF `desc` format IDs taken.
    static func isCAFCodec(_ formatID: UInt32) -> Bool {
        [kAudioFormatULaw, kAudioFormatALaw, kAudioFormatAppleIMA4, kAudioFormatDVIIntelIMA, microsoftADPCM, kAudioFormatMicrosoftGSM].contains(formatID)
    }

    /// The codec of a CAF `desc` (its numbers as the file gives them), or a failure when they don't
    /// fit the codec's rule. The cookie is the `kuki` chunk's, added when the walk has read it.
    static func caf(_ formatID: UInt32, channels: Int, bytesPerPacket: Int, framesPerPacket: Int) -> Result<PCMCodec, EngineFailure> {
        let codec = PCMCodec(word: EngineCodec(formatID: formatID), formatID: formatID, bytesPerPacket: bytesPerPacket,
                             framesPerPacket: framesPerPacket, cookie: [])
        return codec.fits(channels: channels) ? .success(codec) : .failure(codec.misfit(channels: channels, kind: .pcm))
    }

    /// Apple's WAV cookie: `frma` (12 bytes), an atom of the format ID with the `fmt ` body, and
    /// the terminator atom (8 bytes: size 8, type 0).
    static func waveCookie(_ formatID: AudioFormatID, _ body: [UInt8]) -> [UInt8] {
        func big32(_ value: UInt32) -> [UInt8] { [UInt8(value >> 24), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)] }
        return big32(12) + Array("frma".utf8) + big32(formatID) + big32(UInt32(8 + body.count)) + big32(formatID) + body + big32(8) + big32(0)
    }
}

/// The reader of a WAV, AIFC or CAF file whose packets hold a codec (`PCMCodec`), behind the PCM
/// walk (`PCMLayout.makeReader()`): the packets are at computed bytes, and Apple's converter
/// (`EngineAudioPacketDecoder`, several packets a call) decodes them.
///
/// - **Positions:** decoded sample `d` is in packet `d / framesPerPacket`; playable sample `s` is
///   decoded sample `s + priming` (a CAF `pakt`'s priming, else 0). Every packet gives exactly its
///   samples, with no decoder delay (measured): any other count, or a call that fails (Microsoft
///   ADPCM's predictor index beyond its table), is `damagedAudio`, never garbage or a skip.
/// - **A start** at playable sample `s` decodes from the packet holding it, less the codec's
///   pre-roll (`PCMCodec.preroll`), with the converter started afresh (a new one at packet 0, as
///   the other readers do); the first PCM begins exactly at `s`, the samples before it dropped.
/// - **The end** is `format.totalSamples` (`PCMLayout.frameCount`): the padding after it in the last
///   packet is cut.
/// - **Calls:** as many whole packets as hold about 4,096 samples (`callFrames`), as many as the
///   bytes handed over hold; `.needs` asks for whole packets. A `.needs` that the bytes handed
///   over still don't answer fails as `.unreadable(.pcm, .truncated)` (`.caf` for a CAF, as every
///   failure of a codec CAF).
/// - **`secondsArrived(in:)`:** the bytes arrived in one piece from the next packet's byte over the
///   bytes per second; `.infinity` once every byte to the audio's end is there, or at the end.
///
/// Holds the converter: not `Sendable`, owned by the output's actor.
final class PCMCodecTrackReader: EngineTrackReader {
    /// About how many samples one call decodes (4,096, as the PCM reader's packets).
    static let callFrames = 4_096

    let layout: PCMLayout
    let codecFormat: PCMCodec
    let format: EngineTrackFormat
    let outputFormat: AudioStreamBasicDescription
    /// The header's (`PCMFormat.channelLayout`: a WAV's mask, `CHAN`, `chan`): these decoders give
    /// the channels in the file's order and say no layout of their own beyond mono and stereo
    /// (µ-law and A-law none at all, measured).
    var channelLayout: EngineChannelLayout { layout.format.channelLayout }
    var codec: EngineCodec { codecFormat.word }

    private let decoder: EngineAudioPacketDecoder
    private let packetsPerCall: Int
    private let packetBytes: Int64
    private let packetFrames: Int64
    /// The next packet to decode, and the decoded sample the next PCM begins at.
    private var nextPacket: Int64 = 0
    private var target: Int64 = 0
    private var failure: EngineFailure?
    private var chunk = Data()
    private var chunkOffset: Int64 = 0
    private var asked: Range<Int64>?
    private var suppliedSinceAsked = false
    /// The reader kind its failures name: `.caf` for a CAF (opened by the CAF reader's open), else
    /// `.pcm`.
    private let kind: EngineReaderKind

    init(layout: PCMLayout) throws(EngineFailure) {
        let pcm = layout.format
        let kind: EngineReaderKind = pcm.container == .caf ? .caf : .pcm
        guard EngineTime.ticksPerSample(pcm.sampleRate) != nil else { throw EngineFailure.unsupportedSampleRate(pcm.sampleRate) }
        guard let codec = pcm.codec, pcm.isReadable, layout.packetCount > 0, layout.frameCount > 0 else {
            throw EngineFailure.unreadable(kind, .unsupportedEncoding)
        }
        let perCall = max(1, Self.callFrames / codec.framesPerPacket)
        // Nil when Apple's converter refuses the format or its cookie: refused at the open.
        guard let decoder = EngineAudioPacketDecoder(
            format: codec.decoderFormat(sampleRate: pcm.sampleRate, channels: pcm.channels),
            cookie: codec.cookie, packetsPerCall: perCall
        ) else { throw EngineFailure.unreadable(kind, .unsupportedEncoding) }
        self.kind = kind
        self.layout = layout
        codecFormat = codec
        self.decoder = decoder
        packetsPerCall = perCall
        packetBytes = Int64(codec.bytesPerPacket)
        packetFrames = Int64(codec.framesPerPacket)
        outputFormat = decoder.outputFormat
        format = EngineTrackFormat(
            sampleRate: pcm.sampleRate, channels: pcm.channels, bitsPerSample: pcm.bitsPerSample, totalSamples: layout.frameCount,
            largestPacketSamples: perCall * codec.framesPerPacket, audioStart: layout.audioStart, fileLength: layout.fileLength
        )
    }

    /// The decoded sample after the last playable one.
    private var end: Int64 { layout.priming + layout.frameCount }

    private func byte(of packet: Int64) -> Int64 { layout.audioStart + packet * packetBytes }

    func start(at sample: Int64) {
        failure = nil
        asked = nil
        let playable = min(max(0, sample), layout.frameCount)
        target = playable + layout.priming
        guard target < end else { return }
        let first = max(0, target / packetFrames - Int64(codecFormat.preroll))
        nextPacket = first
        if first == 0 { decoder.renew() } else { decoder.reset() }
    }

    func supply(_ bytes: Data, at offset: Int64) {
        chunk = bytes
        chunkOffset = offset
        suppliedSinceAsked = true
    }

    func next() -> EngineTrackStep {
        // Each turn decodes at least a packet or returns: the pre-roll is at most a call.
        for _ in 0..<4 {
            if let failure { return .failed(failure) }
            guard target < end else { return .end }
            let remaining = layout.packetCount - nextPacket
            // The total never claims more than the packets hold (`PCMHeaderWalk`).
            guard remaining > 0 else { return fail(.truncated) }
            let start = byte(of: nextPacket)
            var count = min(Int64(packetsPerCall), remaining)
            let chunkEnd = chunkOffset + Int64(chunk.count)
            let whole = start >= chunkOffset && start < chunkEnd ? (chunkEnd - start) / packetBytes : 0
            guard whole > 0 else {
                let range = start..<start + count * packetBytes
                if asked == range, suppliedSinceAsked { return fail(.truncated) }
                asked = range
                suppliedSinceAsked = false
                return .needs(range)
            }
            count = min(count, whole)
            let first = chunk.startIndex + Int(start - chunkOffset)
            let bytes = chunk.subdata(in: first..<first + Int(count * packetBytes))
            guard let out = decoder.decode(bytes, packets: Int(count)), out.consumed, Int64(out.frames) == count * packetFrames else {
                return fail(.damagedAudio)
            }
            let decoded = nextPacket * packetFrames..<(nextPacket + count) * packetFrames
            nextPacket += count
            let low = max(decoded.lowerBound, target)
            let high = min(decoded.upperBound, end)
            // Packets wholly before the target: the pre-roll.
            guard high > low else { continue }
            let skipped = Int(low - decoded.lowerBound)
            let frames = Int(high - low)
            let bytesPerFrame = decoder.bytesPerFrame
            let pcm = out.pcm.subdata(in: skipped * bytesPerFrame..<(skipped + frames) * bytesPerFrame)
            let packet = EnginePacket(
                offset: start, length: Int(count * packetBytes), firstSample: decoded.lowerBound - layout.priming, blockSize: Int(count * packetFrames)
            )
            target = high
            return .pcm(EnginePCM(firstSample: low - layout.priming, frameCount: frames, bytes: pcm, frame: packet, dropped: skipped))
        }
        return fail(.damagedAudio)
    }

    func secondsArrived(in snapshot: EngineByteSnapshot) -> Double {
        guard target < end else { return .infinity }
        let start = byte(of: nextPacket)
        guard failure == nil, let range = snapshot.cachedRanges.first(where: { $0.contains(start) }) else { return 0 }
        if range.upperBound >= layout.audioEnd { return .infinity }
        return Double(range.upperBound - start) / bytesPerSecond
    }

    var bytesPerSecond: Double { Double(packetBytes) * Double(layout.format.sampleRate) / Double(packetFrames) }

    private func fail(_ problem: EngineFailure.ReadProblem) -> EngineTrackStep {
        let failure = EngineFailure.unreadable(kind, problem)
        self.failure = failure
        return .failed(failure)
    }
}
