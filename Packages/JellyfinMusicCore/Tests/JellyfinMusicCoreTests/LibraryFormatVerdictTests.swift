import Testing
@testable import JellyfinMusicCore

/// The offline part of the library format probe: what a server's words for a song mean to the
/// own engine (`LibraryFormatClassifier`), and how the probe's words and counts are kept.
@Suite("Library format verdict")
struct LibraryFormatVerdictTests {
    private func verdict(_ container: String?, _ codec: String?, _ channels: Int?) -> LibraryFormatVerdict {
        LibraryFormatClassifier.verdict(container: container, codec: codec, channels: channels)
    }

    @Test func flacReadsFromOneToEightChannelsAndRefusesMore() {
        #expect(verdict("flac", "flac", 2) == .reads)
        #expect(verdict("flac", "flac", 6) == .reads)
        #expect(verdict("flac", "flac", 8) == .reads)
        #expect(verdict("flac", "flac", 9) == .refused)
    }

    @Test func aStreamedMP3AndADTSReadAndTheirOtherCodecsAreRefused() {
        #expect(verdict("mp3", "mp3", 2) == .reads)
        #expect(verdict("aac", "aac", 2) == .reads)
        #expect(verdict("mp3", "aac", 2) == .refused)
        #expect(verdict("aac", "mp3", 2) == .refused)
    }

    @Test func theMP4FamilyReadsAACAndAppleLosslessOnly() {
        #expect(verdict("m4a", "aac", 2) == .reads)
        #expect(verdict("m4a", "alac", 6) == .reads)
        #expect(verdict("mov", "aac", 2) == .reads)
        #expect(verdict("mp4", "aac", 8) == .reads)
        #expect(verdict("m4a", "mp3", 2) == .refused)
        #expect(verdict("mp4", "mp3", 2) == .refused)
        #expect(verdict("m4a", "ac3", 6) == .refused)
        #expect(verdict("mov", "pcm_s16le", 2) == .refused)
        #expect(verdict("m4a", "aac", 9) == .refused)
    }

    @Test func containersTheAppNeverPlaysAsOriginalsAreConverted() {
        #expect(verdict("ogg", "opus", 2) == .converted)
        #expect(verdict("ogg", "vorbis", 2) == .converted)
        #expect(verdict("wma", "wmav2", 2) == .converted)
        #expect(verdict("opus", "opus", 2) == .converted)
        // A list that names no MP4 family word is no direct-play container (R36-1).
        #expect(verdict("matroska,webm", "opus", 2) == .converted)
        // Whatever else is missing, the container decides.
        #expect(verdict("ogg", nil, nil) == .converted)
    }

    @Test func theFFmpegFamilyWordIsReadAsMP4() {
        // R36-1: the word `mov,mp4,m4a,3gp,3g2,mj2` names the MP4 family, so it reads AAC and Apple
        // Lossless and refuses the rest, as `mp4` does. It was `converted` before.
        #expect(verdict("mov,mp4,m4a,3gp,3g2,mj2", "aac", 2) == .reads)
        #expect(verdict("mov,mp4,m4a,3gp,3g2,mj2", "alac", 2) == .reads)
        #expect(verdict("mov,mp4,m4a,3gp,3g2,mj2", "mp3", 2) == .refused)
    }

    @Test func wavAndAIFFReadPCMAndTheCodecsOfTheirHeaders() {
        #expect(verdict("wav", "pcm_s16le", 2) == .reads)
        #expect(verdict("wav", "pcm_s24le", 6) == .reads)
        #expect(verdict("wav", "pcm_f32le", 2) == .reads)
        #expect(verdict("wav", "pcm_mulaw", 1) == .reads)
        #expect(verdict("wav", "pcm_alaw", 2) == .reads)
        #expect(verdict("wav", "adpcm_ms", 2) == .reads)
        #expect(verdict("wav", "adpcm_ima_wav", 1) == .reads)
        #expect(verdict("wav", "gsm_ms", 1) == .reads)
        #expect(verdict("aiff", "pcm_s16be", 2) == .reads)
        #expect(verdict("aif", "adpcm_ima_qt", 2) == .reads)
        #expect(verdict("aiff", "pcm_mulaw", 2) == .reads)
    }

    @Test func wavAndAIFFRefuseWhatTheirReadersDoNotTake() {
        #expect(verdict("wav", "adpcm_ms", 3) == .refused)
        #expect(verdict("wav", "adpcm_ima_wav", 3) == .refused)
        #expect(verdict("wav", "gsm_ms", 2) == .refused)
        #expect(verdict("wav", "pcm_s16le", 9) == .refused)
        #expect(verdict("wav", "mp3", 2) == .refused)
        #expect(verdict("wav", "pcm_u16le", 2) == .refused)
        #expect(verdict("wav", "adpcm_ima_qt", 2) == .refused)
        #expect(verdict("aiff", "adpcm_ms", 2) == .refused)
        #expect(verdict("aiff", "gsm_ms", 1) == .refused)
    }

    @Test func cafReadsAACAppleLosslessPCMAndTheCodecs() {
        #expect(verdict("caf", "alac", 2) == .reads)
        #expect(verdict("caf", "aac", 6) == .reads)
        #expect(verdict("caf", "pcm_s16be", 2) == .reads)
        #expect(verdict("caf", "adpcm_ima_qt", 2) == .reads)
        #expect(verdict("caf", "adpcm_ms", 2) == .reads)
        #expect(verdict("caf", "gsm_ms", 1) == .reads)
        #expect(verdict("caf", "opus", 2) == .refused)
        #expect(verdict("caf", "adpcm_ima_qt", 3) == .refused)
    }

    @Test func aMissingWordOrChannelCountOfAReadableContainerIsUnknown() {
        #expect(verdict("flac", nil, 2) == .unknown)
        #expect(verdict("flac", "flac", nil) == .unknown)
        #expect(verdict("flac", "flac", 0) == .unknown)
        #expect(verdict("flac", "?", 2) == .unknown)
        #expect(verdict(nil, "flac", 2) == .unknown)
        #expect(verdict("?", "flac", 2) == .unknown)
        #expect(verdict("", "flac", 2) == .unknown)
    }

    @Test func wordsAreLowercasedAndAnythingOtherThanPlainCharactersIsDropped() {
        #expect(LibraryFormatWords.sanitize("FLAC") == "flac")
        #expect(LibraryFormatWords.sanitize("mov,mp4,m4a,3gp,3g2,mj2") == "mov,mp4,m4a,3gp,3g2,mj2")
        #expect(LibraryFormatWords.sanitize("pcm_s16le") == "pcm_s16le")
        #expect(LibraryFormatWords.sanitize("a b") == "?")
        #expect(LibraryFormatWords.sanitize("a/b") == "?")
        #expect(LibraryFormatWords.sanitize("https://x") == "?")
        #expect(LibraryFormatWords.sanitize("caf\u{E9}") == "?")
        #expect(LibraryFormatWords.sanitize("") == "?")
        #expect(LibraryFormatWords.sanitize(nil) == "?")
        #expect(LibraryFormatWords.sanitize(String(repeating: "a", count: 40)) == String(repeating: "a", count: 40))
        #expect(LibraryFormatWords.sanitize(String(repeating: "a", count: 41)) == "?")
    }

    @Test func channelsFallInFiveBuckets() {
        #expect(LibraryFormatWords.channelBucket(1) == "1")
        #expect(LibraryFormatWords.channelBucket(2) == "2")
        #expect(LibraryFormatWords.channelBucket(3) == "3-8")
        #expect(LibraryFormatWords.channelBucket(8) == "3-8")
        #expect(LibraryFormatWords.channelBucket(9) == "9+")
        #expect(LibraryFormatWords.channelBucket(0) == "?")
        #expect(LibraryFormatWords.channelBucket(nil) == "?")
    }

    @Test func theTallyCountsPerGroupAndPrintsOnlyKeptWords() {
        var tally = LibraryFormatTally()
        for _ in 0..<3 { tally.add(container: "FLAC", codec: "flac", channels: 2) }
        tally.add(container: "ogg", codec: "opus", channels: 2)
        tally.add(container: "m4a", codec: "mp3", channels: 2)
        tally.add(container: "mov", codec: "aac", channels: 2)
        tally.add(container: "mov,mp4,m4a,3gp,3g2,mj2", codec: "aac", channels: 2)
        tally.add(container: "flac", codec: nil, channels: nil)
        tally.add(container: "Some Title/with spaces", codec: "x", channels: 1)
        #expect(tally.songs == 9)
        #expect(tally.movFamily == 2)
        #expect(tally.total(.reads) == 5)
        #expect(tally.total(.refused) == 1)
        #expect(tally.total(.converted) == 1)
        #expect(tally.total(.unknown) == 2)
        let lines = tally.lines()
        #expect(lines.first == "LIVE: formats: reads flac flac 2ch: 3")
        #expect(lines.contains("LIVE: formats: refused m4a mp3 2ch: 1"))
        #expect(lines.contains("LIVE: formats: unknown flac ? ?ch: 1"))
        #expect(lines.contains("LIVE: formats: unknown ? x 1ch: 1"))
        #expect(lines.contains("LIVE: formats: total reads 5, refused 1, converted 1, unknown 2"))
        #expect(lines.contains("LIVE: formats: mov-family containers 2"))
        #expect(lines.last?.hasPrefix("LIVE: formats: not visible from these fields:") == true)
        #expect(lines.contains { $0.contains("Some") || $0.contains("spaces") } == false)
    }
}
