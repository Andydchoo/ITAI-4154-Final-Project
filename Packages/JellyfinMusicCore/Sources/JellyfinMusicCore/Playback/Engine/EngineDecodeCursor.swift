import AudioToolbox
import Foundation

/// The decoded samples of one song as Apple's converter gives them, packet by packet, and the PCM
/// made of them from a target on (Phase 35, increment 5): what the Apple-parser readers
/// (`EngineAudioStreamReader` for MP3 and ADTS, `EngineAudioFileReader` for MP4 and CAF) share.
///
/// - **Positions:** decoded sample `T` (counted from the first packet's, Apple's decoder with its
///   own delay removed) is playable sample `T − priming`. Packet `i`'s call ends at
///   `T = (i + 1) × samplesPerPacket − delay`; the first call after a reset gives
///   `samplesPerPacket − delay`, every later one `samplesPerPacket`, the end-of-stream call the
///   delay. A decoder without a delay may give nothing for the file's first packet (Apple's does
///   for `afconvert`'s AAC): zeros stand in, as Apple's file reading puts them (not for Apple
///   Lossless, where nothing for a packet is damage). Apple Lossless's decoder cuts the last
///   packet itself (`shortLastPacket`): that packet's call begins at `i × samplesPerPacket` and
///   may be shorter. Any other count is damage: Apple's decoders never
///   fail on a damaged packet, they give another number of samples.
/// - **The PCM** begins at `target` (the samples before it in their packet `dropped`), follows on,
///   and stops at the total when it is known (`end`).
///
/// Holds the song's decoder: not `Sendable`, owned by its reader on the output's actor.
final class EngineDecodeCursor {
    let decoder: EngineAudioPacketDecoder
    let samplesPerPacket: Int64
    let delay: Int64
    let priming: Int64
    /// Apple Lossless: the decoder cuts the last packet itself.
    let shortLastPacket: Bool

    /// Playable samples; 0 while unknown.
    var total: Int64
    /// The decoded sample the next PCM begins at.
    private(set) var target: Int64 = 0
    /// The decoded sample the next call's output has to begin at.
    private(set) var expected: Int64 = 0
    private var calls = 0
    private var hasOutput = false
    /// PCM made and not yet given out.
    var pending: [EnginePCM] = []

    init(decoder: EngineAudioPacketDecoder, samplesPerPacket: Int, delay: Int, priming: Int64, total: Int64, shortLastPacket: Bool = false) {
        self.decoder = decoder
        self.samplesPerPacket = Int64(samplesPerPacket)
        self.delay = Int64(delay)
        self.priming = priming
        self.total = total
        self.shortLastPacket = shortLastPacket
    }

    var bytesPerFrame: Int { decoder.bytesPerFrame }
    /// The decoded sample after the last playable one, when the total is known.
    var end: Int64? { total > 0 ? priming + total : nil }

    /// The packet whose call holds playable sample `playable` (before any pre-roll), and the target
    /// set to it.
    func aim(at playable: Int64) -> Int {
        pending = []
        target = playable + priming
        return Int((target + delay) / samplesPerPacket)
    }

    /// The decoder starts afresh at packet `first`. At the stream's first packet it is a new
    /// decoder (`EngineAudioPacketDecoder.renew()`), so that a song started again at 0:00 has its
    /// first play's samples. Any other start is a seek: the reader's pre-roll packets are decoded
    /// first, the positions are exact, and the values are those of a decode from the start for
    /// MP3, Apple's AAC and Apple Lossless, but not for AAC from `ffmpeg`'s own encoder (what the
    /// server's converted song is): there every packet after a start that isn't a new decoder at
    /// packet 0 differs from the continuous decode, a reset decoder and a new one alike, however
    /// many packets are decoded before the target (measured in review, 2026-11-24: nothing at
    /// 256 kbit/s, 500 to 1,100 of 32,768 at 128 kbit/s, 100 to 400 for a few packets at 48). So
    /// "sample-exact after a seek" means the position; the values are within a tolerance that
    /// grows as the bit rate falls.
    func reset(at first: Int) {
        calls = 0
        hasOutput = false
        expected = Int64(first) * samplesPerPacket
        if first == 0 { decoder.renew() } else { decoder.reset() }
    }

    /// Decodes packet `index` (its bytes `packet` in the file, for reporting); `last` is the index
    /// of the song's last packet when known. False on damage.
    func decode(_ data: Data, index: Int, packet: Range<Int64>, last: Int?) -> Bool {
        guard let out = decoder.decode(data), out.consumed else { return false }
        let frames = Int64(out.frames)
        let isFirst = calls == 0
        calls += 1
        let callStart: Int64
        let callEnd: Int64
        if shortLastPacket, delay == 0, index == last {
            callStart = Int64(index) * samplesPerPacket
            callEnd = callStart + frames
            guard frames > 0, frames <= samplesPerPacket else { return false }
        } else {
            callEnd = Int64(index + 1) * samplesPerPacket - delay
            callStart = callEnd - frames
            // Nothing for the file's first packet only from a decoder that neither holds samples
            // back nor cuts packets itself (AAC-LC; for Apple Lossless it would be damage).
            let countIsRight = isFirst
                ? frames == samplesPerPacket - delay || (frames == 0 && delay == 0 && index == 0 && !shortLastPacket)
                : frames == samplesPerPacket
            guard countIsRight else { return false }
        }
        guard callStart >= expected else { return false }
        if callStart > expected {
            // Only before any output since the reset (the file's first packet giving nothing):
            // zeros stand in, as Apple's own file reading puts them.
            guard !hasOutput, callStart - expected <= samplesPerPacket else { return false }
            emit(expected..<callStart, nil, packet: packet)
        }
        if frames > 0 {
            hasOutput = true
            emit(callStart..<callEnd, out.pcm, packet: packet)
        }
        return true
    }

    /// The end-of-stream call after packet `count − 1`: the decoder's held-back samples, which end
    /// at `count × samplesPerPacket` (for a decoder that cuts its last packet, where that packet's
    /// output ended). False on damage.
    func drain(afterPackets count: Int, packet: Range<Int64>) -> Bool {
        guard let out = decoder.drain() else { return false }
        // A decoder without a delay holds nothing back.
        if out.frames == 0 { return delay == 0 }
        let last = Int64(count) * samplesPerPacket
        guard last - Int64(out.frames) == expected else { return false }
        emit(expected..<last, out.pcm, packet: packet)
        return true
    }

    /// The audio ends with packet `count − 1`: decoded samples up to `reach` (`count ×
    /// samplesPerPacket` unless the decoder cut its last packet). A total from the file's tags that
    /// is more than that (the user's ruling "End where the audio ends") is cut to it, and an
    /// unknown one becomes it.
    func settleTotal(reaching reach: Int64) {
        let playable = max(0, reach - priming)
        if total == 0 || playable < total { total = playable }
    }

    /// Where the decoded output has got to (the next call's start).
    var reached: Int64 { expected }

    /// The decoded samples `range` (`pcm`, or zeros when nil), from the packet at `packet`: what of
    /// them lies at or after `target` (and before the end) becomes PCM.
    private func emit(_ range: Range<Int64>, _ pcm: Data?, packet: Range<Int64>) {
        defer { expected = range.upperBound }
        let low = max(range.lowerBound, target)
        let high = end.map { min(range.upperBound, $0) } ?? range.upperBound
        guard high > low else { return }
        let skipped = Int(low - range.lowerBound)
        let count = Int(high - low)
        let bytes = pcm.map { $0.subdata(in: skipped * bytesPerFrame..<(skipped + count) * bytesPerFrame) } ?? Data(count: count * bytesPerFrame)
        let frame = EnginePacket(
            offset: packet.lowerBound, length: Int(packet.upperBound - packet.lowerBound),
            firstSample: range.lowerBound - priming, blockSize: Int(range.upperBound - range.lowerBound)
        )
        pending.append(EnginePCM(firstSample: low - priming, frameCount: count, bytes: bytes, frame: frame, dropped: skipped))
        target = high
    }
}

/// What the readers need to know of Apple's decoders, by format, as measured on macOS 27
/// (`phases/35-engine-everywhere.md`, increment 5; the device must confirm).
enum EngineAudioCodec {
    /// The decoder's own delay in decoded samples: MP3 529, HE-AAC (v1 and v2) 962, AAC-LC and
    /// Apple Lossless 0. The first packet after a reset gives the packet's samples minus it; the
    /// end-of-stream call gives it back.
    static func decoderDelay(_ format: AudioFormatID) -> Int {
        switch format {
        case kAudioFormatMPEGLayer3: 529
        case kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: 962
        default: 0
        }
    }

    /// The bits of an Apple Lossless source's samples (16, 20, 24 or 32): the format's flags (1 to
    /// 4); where they don't say (0: `ffmpeg`'s CAF), the magic cookie's: the sixth byte of its
    /// `ALACSpecificConfig` of 24 bytes, which is the cookie itself or follows a `frma` atom (12
    /// bytes) and an `alac` atom's head (12 bytes), as in `ffmpeg`'s. Nil when neither says.
    static func appleLosslessSourceBits(flags: AudioFormatFlags, cookie: [UInt8]) -> Int? {
        switch flags {
        case kAppleLosslessFormatFlag_16BitSourceData: return 16
        case kAppleLosslessFormatFlag_20BitSourceData: return 20
        case kAppleLosslessFormatFlag_24BitSourceData: return 24
        case kAppleLosslessFormatFlag_32BitSourceData: return 32
        default:
            var at = 0
            if cookie.count >= 12, Array(cookie[4..<8]) == Array("frma".utf8) { at = 12 }
            if cookie.count >= at + 12, Array(cookie[at + 4..<at + 8]) == Array("alac".utf8) { at += 12 }
            guard cookie.count >= at + 24, [16, 20, 24, 32].contains(cookie[at + 5]) else { return nil }
            return Int(cookie[at + 5])
        }
    }

    /// The bits of the PCM asked of Apple Lossless's decoder: 16 for a source of 16 bits, 32 (the
    /// sample in the high bits) for more, and when the source's size isn't known.
    static func appleLosslessOutputBits(sourceBits: Int?) -> Int { sourceBits == 16 ? 16 : 32 }

    /// The priming Apple's file reading assumes for AAC in an MP4 file that says nothing of it
    /// (neither `iTunSMPB` nor an edit list), in the base layer's samples (`afinfo`, macOS 27.2:
    /// 2112 for AAC-LC, HE-AAC and HE-AAC v2, the valid frames every sample after them).
    static let assumedAACPriming: Int64 = 2_112

    /// Packets decoded and dropped before the one that holds a seek's target, for the decoder to
    /// give exact samples there: MP3 10 (its bit reservoir reaches back up to 511 bytes; 3 to 5
    /// were needed in the experiments), AAC-LC 2 (1 needed), HE-AAC and HE-AAC v2 80, Apple
    /// Lossless 0 (every packet stands alone). HE-AAC's high band (SBR) is decoded only after a
    /// packet that carries its header, which Apple's encoder writes about once a second (every
    /// 21.5 packets at 44.1 kHz): with 4 packets of pre-roll, 22 of about 125 seek targets of a
    /// tone with noise bursts were off by more than 6,000 LSB, with 16 still 6, with 20 to 80 none
    /// (measured in review; the research's "2 to 3" came from tonal signals, which have little in
    /// that band). HE-AAC v2's parametric stereo likewise needs its header: up to 44 packets over
    /// 13 seek points of `afconvert`'s file. 80 × 2048 samples are about 3.7 s of audio at 44.1 kHz.
    static func preroll(_ format: AudioFormatID) -> Int {
        switch format {
        case kAudioFormatMPEGLayer3: 10
        case kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: 80
        case kAudioFormatAppleLossless: 0
        default: 2
        }
    }
}
