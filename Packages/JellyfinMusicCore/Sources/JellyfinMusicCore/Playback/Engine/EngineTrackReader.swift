import AudioToolbox
import Foundation

/// Which reader turns a song's bytes into PCM (Phase 35, the track-reader seam): FLAC
/// (`FLACTrackReader`, Phase 33's reader behind the seam), PCM for WAV, AIFF and CAF
/// (`PCMTrackReader`, increment 4; their codecs through Apple's converter, `PCMCodecTrackReader`,
/// Phase 36 increment 3), and MP3 and ADTS AAC through Apple's parser and converter
/// (`EngineAudioStreamReader`, increment 5), the MP4 family and CAF with AAC or Apple Lossless
/// (`EngineAudioFileReader`, increment 5b). A converted song is ADTS AAC too (`.adts`, increment
/// 6: opened without its length, which its reader learns late). Each one is a case here, an
/// `open` below and an `EngineTrackReader`.
public enum EngineReaderKind: String, Equatable, Sendable {
    case flac
    case pcm
    case mp3
    /// ADTS AAC (a streamed `aac` original, an `.aac` download, a converted song).
    case adts
    /// The MP4 family: M4A, M4B, MP4, MOV (a streamed original, an `.m4a` download).
    case mp4
    /// CAF: PCM and the codecs of `PCMCodec` through the PCM walk, Apple Lossless or AAC through
    /// Apple's parser, told apart by its `desc` chunk at the open.
    case caf
}

extension EngineReaderKind {
    /// The reader of a streamed original by the library's container word: `flac`, `pcm` for
    /// `wav`, `aif` and `aiff` (the PCM reader tells them apart by their magic bytes, not by the
    /// word), `caf` (its `desc` chunk tells PCM from Apple Lossless or AAC at the open), `mp3`,
    /// `adts` for `aac`, and `mp4` for `m4a`, `m4b`, `mp4` and `mov`, or a comma list that names one
    /// of them (`ContainerWord`: `mov,mp4,m4a,3gp,3g2,mj2`). Nil for any other: no reader of the
    /// engine takes it.
    static func forContainer(_ container: String) -> EngineReaderKind? {
        switch ContainerWord.canonical(container) {
        case "flac": .flac
        case "wav", "aif", "aiff": .pcm
        case "caf": .caf
        case "mp3": .mp3
        case "aac": .adts
        case "m4a", "m4b", "mp4", "mov": .mp4
        default: nil
        }
    }

    /// The reader of a file on the device by its extension, which the app chose from the sniffed
    /// signature when it stored the file (`AudioFileExtension`, never server text; C4): `flac`,
    /// `pcm` for `wav` and `aiff`, `caf`, `mp3`, `adts` for `aac`, and `mp4` for `m4a` (which may
    /// hold a MOV: the signature is the same). Nil for any other (none).
    static func forLocalFile(_ url: URL) -> EngineReaderKind? {
        let ext = url.pathExtension.lowercased()
        guard AudioFileExtension.allowed.contains(ext) else { return nil }
        return switch ext {
        case "flac": .flac
        case "wav", "aiff": .pcm
        case "caf": .caf
        case "mp3": .mp3
        case "aac": .adts
        case "m4a": .mp4
        default: nil
        }
    }
}

extension EngineReaderKind {
    /// Reads the song's header from `source`, `Sendable` all through (the output's open runs it
    /// in a task). `filling` says whether the source's fill is on (the song the output loads):
    /// then the request that reads the header goes on into the audio by itself, and the reader
    /// asks only for the bytes it needs. Held (a next song opened ahead), it asks for more at
    /// once, so that one request serves its whole header.
    func open(_ source: any EngineByteSource, filling: Bool) async throws -> any EngineTrackHeader {
        switch self {
        case .flac:
            try await FLACTrackReader.readLayout(from: source, readAhead: filling ? 0 : FLACHeaderWalk.defaultReadAhead)
        case .pcm:
            try await PCMTrackReader.readLayout(from: source, readAhead: filling ? 0 : FLACHeaderWalk.defaultReadAhead)
        case .mp3, .adts:
            try await EngineAudioStreamReader.readLayout(from: source, kind: self, readAhead: filling ? 0 : FLACHeaderWalk.defaultReadAhead)
        case .mp4:
            try await EngineAudioFileReader.readMP4Layout(from: source, readAhead: filling ? 0 : FLACHeaderWalk.defaultReadAhead)
        case .caf:
            try await EngineAudioFileReader.readCAFLayout(from: source, readAhead: filling ? 0 : FLACHeaderWalk.defaultReadAhead)
        }
    }
}

/// What a song's audio is coded in, as the open line of the log says it (`codec <word>`, Phase 36
/// increment 3): an export shows which songs Apple's converter decoded. Enum words only.
public enum EngineCodec: String, Equatable, Sendable {
    case flac
    /// Linear PCM read directly (`PCMTrackReader`).
    case pcm
    case mp3
    case aac
    case heAAC
    case heAACv2
    case appleLossless
    /// The codecs of WAV, AIFC and CAF decoded by Apple's converter (`PCMCodecTrackReader`).
    case uLaw
    case aLaw
    case appleIMA4
    case imaADPCM
    case msADPCM
    case gsm610
    /// An Apple format ID with no word here.
    case other

    /// The word of an Apple format ID.
    init(formatID: AudioFormatID) {
        self = switch formatID {
        case kAudioFormatFLAC: .flac
        case kAudioFormatLinearPCM: .pcm
        case kAudioFormatMPEGLayer3: .mp3
        case kAudioFormatMPEG4AAC: .aac
        case kAudioFormatMPEG4AAC_HE: .heAAC
        case kAudioFormatMPEG4AAC_HE_V2: .heAACv2
        case kAudioFormatAppleLossless: .appleLossless
        case kAudioFormatULaw: .uLaw
        case kAudioFormatALaw: .aLaw
        case kAudioFormatAppleIMA4: .appleIMA4
        case kAudioFormatDVIIntelIMA: .imaADPCM
        case PCMCodec.microsoftADPCM: .msADPCM
        case kAudioFormatMicrosoftGSM: .gsm610
        default: .other
        }
    }
}

/// What a song's open found (FLAC: its `FLACLayout`; PCM: its `PCMLayout`): a plain value, from
/// which the output makes the song's reader on its own actor (a reader holds a decoder and isn't
/// `Sendable`).
protocol EngineTrackHeader: Sendable {
    func makeReader() throws(EngineFailure) -> any EngineTrackReader
    /// A line for the output's log about what the open found, nil for none (numbers and words only:
    /// the MP3 reader's cross-check of Apple's packet table, decision C).
    var openNote: String? { get }
}

extension EngineTrackHeader {
    var openNote: String? { nil }
}

/// One song's format as its reader knows it.
struct EngineTrackFormat: Equatable, Sendable {
    let sampleRate: Int
    let channels: Int
    /// The source's bits per sample as its header gives them (FLAC's STREAMINFO); 0 for a lossy
    /// format, which has none. Reported only; the PCM's own are the reader's `outputFormat`.
    let bitsPerSample: Int
    /// The song's playable samples per channel, the encoder's delay and padding left out; 0 while
    /// unknown (a FLAC without a total, a converted song until its end). Read again at every use:
    /// a reader may learn it late.
    let totalSamples: Int64
    /// The most samples per channel one `next()` gives (FLAC: STREAMINFO's largest block): the
    /// most one buffer adds to the enqueued audio.
    let largestPacketSamples: Int
    /// Where the audio starts in the source's bytes.
    let audioStart: Int64
    /// The file's length; nil while unknown (`EngineByteSnapshot.totalLength`).
    let fileLength: Int64?
}

/// One step of a reader.
enum EngineTrackStep {
    /// The next decoded PCM, in order.
    case pcm(EnginePCM)
    /// Bytes from at or before this range's start through its end (fewer at a known end).
    case needs(Range<Int64>)
    /// The song's last sample was given out.
    case end
    case failed(EngineFailure)
}

/// The packet a reader decoded PCM from: its offset and length in the source's bytes, its first
/// sample and its samples per channel. A FLAC frame says its own first sample; a reader of a
/// format whose packets don't (MP3, AAC) counts them itself.
typealias EnginePacket = FLACFrame

/// One song's reader, which the output drives (Phase 35, the track-reader seam): it never
/// fetches; `next()` says which bytes it needs, the output fetches them from the song's
/// `EngineByteSource` and hands them over with `supply`, and `next()` decodes on.
///
/// - **Positions are the song's samples** (per channel), from the first playable one: a format
///   with an encoder delay (MP3's LAME/Xing header, AAC's `iTunSMPB` or edit list, AAC's priming)
///   leaves it out, counting the samples it drops in the first packet's `EnginePCM.dropped`, and
///   cuts the padding off the last PCM, so that `format.totalSamples` samples come out and the
///   output's exact ends and gapless joins need nothing else.
/// - **`start(at:)`** reads from a sample: a seek inside the bytes, or the start. Afterwards the
///   first PCM begins exactly at that sample (`firstSample`), the samples before it in its
///   packet dropped. A sample at or past a known total is the end at once.
/// - **The PCM** is interleaved in `outputFormat` (signed integers; its bits per channel are the
///   output's volume scaling's), its `firstSample` follows on from the PCM before, and none is
///   longer than `format.largestPacketSamples`.
/// - **An unknown total** (`format.totalSamples` 0) plays to the end of the bytes: a read that
///   returns empty at a known length, never a guess. A length the source learns after the open
///   reaches the reader through `learn(fileLength:)`.
/// - **Bytes that aren't there**: a fetch may hand over fewer bytes than asked, or none, at the
///   source's end. A reader that then asks for the same range again fails with its own word
///   (`truncated`); FLAC's is said for it by `EngineTrack.supply(_:)`.
/// - **Failures** are steps, never traps; damage mid-song is a failure the output reports,
///   nothing is skipped.
/// - **`secondsArrived(in:)`**: seconds of audio that have arrived in one piece past the next
///   byte to read, counted in bytes (the renderer holds only about a second); `.infinity` when
///   every byte to the end has arrived; 0 while a seek looks for its place.
protocol EngineTrackReader: AnyObject {
    var format: EngineTrackFormat { get }
    /// The decoded PCM's format.
    var outputFormat: AudioStreamBasicDescription { get }
    /// The decoded PCM's channel layout as the reader found it (`EngineChannelLayout`: FLAC's
    /// order, a WAV's mask, a `CHAN`/`chan` chunk, Apple's converter's); `unknown` when it found
    /// none. The track gives the renderer `resolved(channels:)` of it.
    var channelLayout: EngineChannelLayout { get }
    /// What the song's audio is coded in, for the log (`EngineCodec`: an enum word).
    var codec: EngineCodec { get }
    /// Reads from `sample` on; the bytes handed over last are kept (a seek into them needs no fetch).
    func start(at sample: Int64)
    /// Bytes from offset `offset` on, for the range the last `.needs` named.
    func supply(_ bytes: Data, at offset: Int64)
    func next() -> EngineTrackStep
    func secondsArrived(in snapshot: EngineByteSnapshot) -> Double
    /// The audio's bytes per second as `secondsArrived` counts them (an average for a compressed
    /// song), for the log of the slow-link rule (`EngineMargin.songBytesPerSecond`).
    var bytesPerSecond: Double { get }
    /// A line for the output's log about what the reader found on the way (numbers and words), once;
    /// nil when there is none (the default).
    func takeNote() -> String?
    /// The source's bytes end at `length`: told with every fetch once the source knows its length,
    /// before that fetch's bytes are handed over (`EngineTrack.supply(_:)`). A reader whose open
    /// needed the length knows it already and ignores this (the default); one that opened without
    /// it (ADTS on a converted song) learns here where its audio ends.
    func learn(fileLength: Int64)
}

extension EngineTrackReader {
    func takeNote() -> String? { nil }
    func learn(fileLength: Int64) {}
}
