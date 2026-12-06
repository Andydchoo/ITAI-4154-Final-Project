import AudioToolbox
import Foundation
import Testing
@testable import JellyfinMusicCore

/// Phase 13: the MP3 tag reader used by the gapless measurements, checked against LAME
/// files (`Fixtures/tone-*.mp3`, a 441 Hz tone cut into 2 s parts: CBR 128, VBR V5, and
/// CBR 128 without the LAME tag) and against Core Audio's own reading of them.
@Suite("MP3 gapless tags")
struct MP3GaplessInfoTests {
    static func fixture(_ name: String) throws -> URL {
        try #require(Bundle.module.url(forResource: name, withExtension: "mp3", subdirectory: "Fixtures"))
    }

    static func packetTable(_ url: URL) -> AudioFilePacketTableInfo? {
        var file: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &file) == noErr, let file else { return nil }
        defer { AudioFileClose(file) }
        var info = AudioFilePacketTableInfo()
        var size = UInt32(MemoryLayout<AudioFilePacketTableInfo>.size)
        return AudioFileGetProperty(file, kAudioFilePropertyPacketTableInfo, &size, &info) == noErr ? info : nil
    }

    @Test(arguments: [("tone-cbr-0", MP3GaplessInfo.Tag.info), ("tone-vbr-0", .xing)])
    func lameFilesGiveTheirDelayPaddingAndExactLength(name: String, tag: MP3GaplessInfo.Tag) throws {
        let url = try Self.fixture(name)
        let info = try #require(MP3GaplessInfo.read(try Data(contentsOf: url)))
        #expect(info.tag == tag)
        #expect(info.sampleRate == 44_100 && info.samplesPerFrame == 1_152)
        #expect(info.encoder?.hasPrefix("LAME") == true)
        #expect(info.delay == 576)
        #expect(info.exactSamples == 88_200)
        // macOS reads the same numbers from the file.
        let table = try #require(Self.packetTable(url))
        #expect(Int(table.mPrimingFrames) == info.delay)
        #expect(Int(table.mRemainderFrames) == info.padding)
        #expect(Int(table.mNumberValidFrames) == info.exactSamples)
    }

    @Test func aFileWithoutTheLAMETagHasNoExactLength() throws {
        let info = try #require(MP3GaplessInfo.read(try Data(contentsOf: try Self.fixture("tone-notag-0"))))
        #expect(info.tag == nil && info.delay == nil && info.exactSamples == nil)
        #expect(Self.packetTable(try Self.fixture("tone-notag-0")) == nil)
    }

    @Test func anITunesCommentGivesPrimingPaddingAndLength() throws {
        // ID3v2.3 with a COMM frame "iTunSMPB" (Latin-1), then the CBR file's first frame.
        // Encoding 0 (Latin-1), language, description, text.
        let text = Array("\u{0}engiTunSMPB\u{0} 00000000 00000210 00000A38 0000000000015888".utf8)
        let frame = Array("COMM".utf8) + [0, 0, 0, UInt8(text.count), 0, 0] + text
        let size = frame.count
        let header: [UInt8] = Array("ID3".utf8) + [3, 0, 0, 0, 0, UInt8(size >> 7), UInt8(size & 0x7F)]
        let audio = try Data(contentsOf: try Self.fixture("tone-cbr-0"))
        let info = try #require(MP3GaplessInfo.read(Data(header + frame) + audio))
        #expect(info.iTunes?.priming == 0x210 && info.iTunes?.padding == 0xA38 && info.iTunes?.samples == 0x15888)
        #expect(info.exactSamples == 0x15888)
        #expect(info.delay == 576)
    }

    @Test func notMPEGAudioIsNotRead() {
        #expect(MP3GaplessInfo.read(Data("fLaC".utf8) + Data(repeating: 0, count: 100)) == nil)
    }
}
