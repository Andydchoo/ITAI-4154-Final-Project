import Foundation
@testable import JellyfinMusicCore

/// What the own engine does with one song's original, from the three words a Jellyfin server
/// reports for it (Phase 36: the old player goes, and a downloaded original the engine can't read
/// plays as the server's converted song when online and waits for the network when offline).
enum LibraryFormatVerdict: String, CaseIterable, Sendable {
    /// The app streams this container directly and the engine has a reader that decodes this codec
    /// and channel count.
    case reads
    /// The container has a reader, but the codec or channel count is one the reader refuses at the
    /// open: a streamed song comes back as the server's conversion; a downloaded original plays
    /// converted online and waits offline.
    case refused
    /// The app never plays this container as an original (`DirectPlayPolicy`): the server converts
    /// it. A download of such a song is not the original either: `JellyfinDownloadSource` asks for
    /// `GET Audio/{id}/stream.m4a?audioCodec=aac&audioBitRate=…` (256 kbps unless the user chose
    /// an AAC quality), one progressive MP4 stored as `.m4a`, which the engine always reads.
    case converted
    /// A field is missing, or its word could not be kept (`LibraryFormatWords.sanitize`).
    case unknown
}

/// The table, derived from the code (not from a server):
/// - which containers stream directly: `DirectPlayPolicy` (a comma list that names the MP4 family
///   counts as MP4, `ContainerWord`); the reader of each:
///   `EngineReaderKind.forContainer` (used here, so the table follows them);
/// - which codecs and channel counts each reader takes: `FLACTrackReader` (FLAC, 1 to 8 channels:
///   `FLACStreamInfo` holds 3 bits), `EngineAudioStreamReader` (`.mp3`: MPEG layer 3; `.adts`: AAC,
///   LC, HE and HE v2; 1 to 8 channels), `EngineAudioFileReader` (`.mp4`: AAC and Apple Lossless,
///   `takes(_:)`, 1 to 8 channels; `.caf` too), `PCMTrackReader` (linear PCM: unsigned 8-bit,
///   signed 8 to 32-bit, float 32 and 64, 1 to 8 channels) and `PCMCodecTrackReader` (`PCMCodec`:
///   µ-law and A-law 1 to 8 channels; IMA4, DVI/IMA ADPCM and Microsoft ADPCM 1 or 2; GSM 6.10
///   mono; the WAV tags 6, 7, 2, 0x11, 0x31, the AIFC types `ulaw`, `alaw`, `ima4`, the CAF
///   `desc` IDs `ulaw`, `alaw`, `ima4`, DVI, Microsoft and GSM).
///
/// What the server's words cannot tell (the common case gets the verdict):
/// - the AAC profile (LC, HE, HE v2, or `aac_latm`, which the server also calls `aac`): all `reads`
///   in MP4 and ADTS;
/// - sample rate (the engine plays 8000 to 384000 Hz whose ticks divide evenly), bit depth,
///   `WAVE_FORMAT_EXTENSIBLE` details, the WAV 8-bit rule for the law codecs: not looked at;
/// - a container word that is the ffmpeg list (`mov,mp4,m4a,3gp,3g2,mj2`) is read as MP4 (R36-1:
///   before, the app converted such a song, and this table said `converted`); a list that names no
///   MP4 family word is converted.
/// - a song with no container word is tried as FLAC by the app (`DirectPlayPolicy.canPlayDirectly`);
///   here it is `unknown`.
enum LibraryFormatClassifier {
    static func verdict(container: String?, codec: String?, channels: Int?) -> LibraryFormatVerdict {
        guard let container = LibraryFormatWords.known(container) else { return .unknown }
        // Not played as an original, whatever the codec: the server's conversion.
        guard DirectPlayPolicy.canPlayDirectly(container: container), let kind = EngineReaderKind.forContainer(container) else {
            return .converted
        }
        guard let codec = LibraryFormatWords.known(codec), let channels, channels > 0 else { return .unknown }
        guard let taken = channelsTaken(by: kind, container: container, codec: codec) else { return .refused }
        return taken.contains(channels) ? .reads : .refused
    }

    private static let upToEight = 1...8
    private static let oneOrTwo = 1...2
    private static let mono = 1...1

    /// The codecs of linear PCM that `PCMFormat.isReadable` takes (either byte order: the AIFF and
    /// CAF readers take both, a WAV only has the little-endian ones).
    private static let linearPCM: Set<String> = [
        "pcm_u8", "pcm_s8", "pcm_s16le", "pcm_s16be", "pcm_s24le", "pcm_s24be", "pcm_s32le", "pcm_s32be",
        "pcm_f32le", "pcm_f32be", "pcm_f64le", "pcm_f64be",
    ]

    /// The channels `kind`'s reader takes for `codec` in `container`; nil when it takes the codec in no count.
    private static func channelsTaken(by kind: EngineReaderKind, container: String, codec: String) -> ClosedRange<Int>? {
        switch kind {
        case .flac: codec == "flac" ? upToEight : nil
        case .mp3: codec == "mp3" ? upToEight : nil
        case .adts: codec == "aac" ? upToEight : nil
        case .mp4: codec == "aac" || codec == "alac" ? upToEight : nil
        case .caf: codec == "aac" || codec == "alac" ? upToEight : pcmChannels(codec, home: .caf)
        case .pcm: pcmChannels(codec, home: container == "wav" ? .wav : .aiff)
        }
    }

    private enum PCMHome { case wav, aiff, caf }

    private static func pcmChannels(_ codec: String, home: PCMHome) -> ClosedRange<Int>? {
        if linearPCM.contains(codec) || codec == "pcm_mulaw" || codec == "pcm_alaw" { return upToEight }
        switch codec {
        // WAV tags 0x11 and 2 and the CAF IDs; AIFC has neither.
        case "adpcm_ima_wav", "adpcm_ms": return home == .aiff ? nil : oneOrTwo
        // Apple's IMA4: AIFC and CAF only.
        case "adpcm_ima_qt": return home == .wav ? nil : oneOrTwo
        // GSM 6.10: WAV tag 0x31 and the CAF ID; AIFC has none.
        case "gsm_ms": return home == .aiff ? nil : mono
        default: return nil
        }
    }
}

/// The words the probe groups and prints: each server word is kept only when it is plain.
enum LibraryFormatWords {
    static let missing = "?"

    /// The word lowercased when it is at most 40 characters of `a-z 0-9 , _ -`; `?` for anything
    /// else (another character, too long, empty, nil). Nothing of a rejected word is kept.
    static func sanitize(_ word: String?) -> String {
        guard let word else { return missing }
        let lowered = word.lowercased()
        guard !lowered.isEmpty, lowered.count <= 40 else { return missing }
        for scalar in lowered.unicodeScalars {
            let letter = scalar.value >= 0x61 && scalar.value <= 0x7A
            let digit = scalar.value >= 0x30 && scalar.value <= 0x39
            if !(letter || digit || scalar == "," || scalar == "_" || scalar == "-") { return missing }
        }
        return lowered
    }

    /// The sanitized word, nil when it is `?`.
    static func known(_ word: String?) -> String? {
        let clean = sanitize(word)
        return clean == missing ? nil : clean
    }

    /// `1`, `2`, `3-8`, `9+` or `?`.
    static func channelBucket(_ channels: Int?) -> String {
        guard let channels, channels > 0 else { return missing }
        switch channels {
        case 1: return "1"
        case 2: return "2"
        case 3...8: return "3-8"
        default: return "9+"
        }
    }

    /// Whether the container word names MOV or QuickTime (one of its comma-separated parts is
    /// `mov` or `qt`): a MOV can be refused for reasons these fields don't show.
    static func isMOVFamily(_ container: String) -> Bool {
        container.split(separator: ",").contains { $0 == "mov" || $0 == "qt" }
    }
}

/// The counts of a probe run, and the lines it prints (every word through `LibraryFormatWords`).
struct LibraryFormatTally: Sendable {
    struct Group: Hashable, Sendable {
        let verdict: LibraryFormatVerdict
        let container: String
        let codec: String
        let bucket: String
    }

    private(set) var songs = 0
    private(set) var movFamily = 0
    private(set) var groups: [Group: Int] = [:]

    mutating func add(container: String?, codec: String?, channels: Int?) {
        let containerWord = LibraryFormatWords.sanitize(container)
        let codecWord = LibraryFormatWords.sanitize(codec)
        let verdict = LibraryFormatClassifier.verdict(container: containerWord, codec: codecWord, channels: channels)
        songs += 1
        if LibraryFormatWords.isMOVFamily(containerWord) { movFamily += 1 }
        let group = Group(verdict: verdict, container: containerWord, codec: codecWord, bucket: LibraryFormatWords.channelBucket(channels))
        groups[group, default: 0] += 1
    }

    func total(_ verdict: LibraryFormatVerdict) -> Int {
        groups.reduce(0) { $0 + ($1.key.verdict == verdict ? $1.value : 0) }
    }

    /// One line per group by count (then by words, so a run reads the same twice), the verdict
    /// totals, the MOV-family count and the fixed note.
    func lines() -> [String] {
        let ordered = groups.sorted { left, right in
            if left.value != right.value { return left.value > right.value }
            let (a, b) = (left.key, right.key)
            return [a.verdict.rawValue, a.container, a.codec, a.bucket].joined(separator: " ")
                < [b.verdict.rawValue, b.container, b.codec, b.bucket].joined(separator: " ")
        }
        var lines = ordered.map { entry in
            let key = entry.key
            return "LIVE: formats: \(key.verdict.rawValue) \(key.container) \(key.codec) \(key.bucket)ch: \(entry.value)"
        }
        lines.append(
            "LIVE: formats: total reads \(total(.reads)), refused \(total(.refused)), converted \(total(.converted)), unknown \(total(.unknown))"
        )
        lines.append("LIVE: formats: mov-family containers \(movFamily)")
        lines.append("LIVE: formats: not visible from these fields: fragmented MP4, a MOV version 2 sound description, a header over 32 MiB, RF64/BW64, a cut file")
        return lines
    }
}
