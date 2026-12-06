import AudioToolbox
import AVFoundation
import CoreMedia
import Foundation
@testable import JellyfinMusicCore
import Testing

/// The channel layout every reader carries to the renderer (Phase 36, increment 2, decision 1
/// "Carry the layout"): mono and stereo as before, 3 to 8 channels with the layout the file or
/// the decoder says, `unknown` (no layout) otherwise. Generated audio only: files `AVAudioFile`
/// writes in the test (a tone per channel and a seeded wobble, `PCMTestFiles.value`) and hand-built
/// headers.
@Suite("Engine channel layouts")
struct EngineChannelLayoutTests {
    // MARK: - Files

    /// The processing layout the 5.1 files are written from: L R C LFE Ls Rs.
    static let writtenLayout = kAudioChannelLayoutTag_MPEG_5_1_A

    static func layoutData(_ tag: AudioChannelLayoutTag) -> Data {
        var layout = AudioChannelLayout(mChannelLayoutTag: tag, mChannelBitmap: [], mNumberChannelDescriptions: 0, mChannelDescriptions: AudioChannelDescription())
        return Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size)
    }

    /// `frames` of `PCMTestFiles`' signal on six channels (written from `writtenLayout`), with
    /// `settings` and `fileLayout` as the file's layout (`AVChannelLayoutKey`).
    static func writeSurround(_ url: URL, settings: [String: Any], fileLayout: AudioChannelLayoutTag, frames: Int, rate: Double = 48_000) throws {
        guard let layout = AVAudioChannelLayout(layoutTag: writtenLayout),
              let buffer = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(standardFormatWithSampleRate: rate, channelLayout: layout), frameCapacity: AVAudioFrameCount(frames)),
              let data = buffer.floatChannelData
        else { throw CocoaError(.featureUnsupported) }
        buffer.frameLength = AVAudioFrameCount(frames)
        for channel in 0..<6 {
            for n in 0..<frames { data[channel][n] = PCMTestFiles.value(n, channel: channel, rate: rate) }
        }
        var all = settings
        all[AVSampleRateKey] = rate
        all[AVNumberOfChannelsKey] = 6
        all[AVChannelLayoutKey] = layoutData(fileLayout)
        do {
            let file = try AVAudioFile(forWriting: url, settings: all, commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: buffer)
        }
    }

    static var pcm16: [String: Any] { [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false] }
    static var pcm16Big: [String: Any] { [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: true] }
    static var aac: [String: Any] { [AVFormatIDKey: kAudioFormatMPEG4AAC, AVEncoderBitRateKey: 320_000] }
    static var lossless: [String: Any] { [AVFormatIDKey: kAudioFormatAppleLossless, AVEncoderBitDepthHintKey: 16] }
    static var flac: [String: Any] { [AVFormatIDKey: kAudioFormatFLAC, AVEncoderBitDepthHintKey: 16] }

    /// The layout the renderer gets for a track, read back from its format description.
    static func carried(_ track: EngineTrack) -> EngineChannelLayout {
        EngineSampleBuffers.channelLayout(of: track.format)
    }

    /// Whether Apple calls two layouts the same channels in the same order
    /// (`kAudioFormatProperty_AreChannelLayoutsEquivalent`).
    static func equivalent(_ a: EngineChannelLayout, _ b: AVAudioChannelLayout?) -> Bool {
        guard let b else { return false }
        return a.withAudioChannelLayout { pointer, size -> Bool in
            var pair: [UnsafePointer<AudioChannelLayout>] = [pointer, b.layout]
            var answer: UInt32 = 0
            var answerSize = UInt32(MemoryLayout<UInt32>.size)
            let status = AudioFormatGetProperty(
                kAudioFormatProperty_AreChannelLayoutsEquivalent, UInt32(MemoryLayout<UnsafePointer<AudioChannelLayout>>.size * 2), &pair,
                &answerSize, &answer
            )
            return status == noErr && answer == 1
        } ?? false
    }

    /// Apple's reading of the file's layout (`AVAudioFile`'s file format).
    static func appleLayout(_ url: URL) throws -> AVAudioChannelLayout? {
        try AVAudioFile(forReading: url).fileFormat.channelLayout
    }

    // MARK: - The format description

    static func pcm(channels: Int) -> AudioStreamBasicDescription {
        AudioStreamBasicDescription(
            mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(2 * channels), mFramesPerPacket: 1, mBytesPerFrame: UInt32(2 * channels), mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 16, mReserved: 0
        )
    }

    /// The tag and the size of a format's layout as `CMAudioFormatDescriptionGetChannelLayout` gives
    /// them; nil when it has none.
    static func rawLayout(_ format: CMAudioFormatDescription) -> (tag: AudioChannelLayoutTag, size: Int)? {
        var size = 0
        guard let layout = CMAudioFormatDescriptionGetChannelLayout(format, sizeOut: &size) else { return nil }
        return (layout.pointee.mChannelLayoutTag, size)
    }

    /// Mono and stereo are as before the increment (their tags, the struct's own size) whatever a
    /// reader says; 3 to 8 channels carry a layout that names that many, and nothing for one that
    /// doesn't, for `unknown`, for Core Audio's "unknown" tag (on which the Mac's renderer never
    /// moved its clock) or for more than 8 channels.
    @Test func monoAndStereoAreAsBeforeAndMoreChannelsCarryOnlyALayoutThatFits() throws {
        let size = MemoryLayout<AudioChannelLayout>.size
        for found in [EngineChannelLayout.unknown, .tag(kAudioChannelLayoutTag_MPEG_5_1_A), .labels([kAudioChannelLabel_Center])] {
            let mono = try #require(Self.rawLayout(try EngineSampleBuffers.format(Self.pcm(channels: 1), layout: found)))
            #expect(mono.tag == kAudioChannelLayoutTag_Mono && mono.size == size, "\(found)")
            let stereo = try #require(Self.rawLayout(try EngineSampleBuffers.format(Self.pcm(channels: 2), layout: found)))
            #expect(stereo.tag == kAudioChannelLayoutTag_Stereo && stereo.size == size, "\(found)")
        }
        let six = Self.pcm(channels: 6)
        let fits: [EngineChannelLayout] = [
            .tag(kAudioChannelLayoutTag_MPEG_5_1_A), .tag(kAudioChannelLayoutTag_AAC_5_1), .bitmap(0x3F),
            .labels([kAudioChannelLabel_Left, kAudioChannelLabel_Right, kAudioChannelLabel_Center, kAudioChannelLabel_LFEScreen,
                     kAudioChannelLabel_RearSurroundLeft, kAudioChannelLabel_RearSurroundRight]),
            .tag(kAudioChannelLayoutTag_DiscreteInOrder | 6),
        ]
        for layout in fits {
            let format = try EngineSampleBuffers.format(six, layout: layout)
            #expect(EngineSampleBuffers.channelLayout(of: format) == layout, "\(layout)")
            #expect(CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee.mChannelsPerFrame == 6)
        }
        let misfits: [EngineChannelLayout] = [
            .unknown, .tag(kAudioChannelLayoutTag_Stereo), .tag(kAudioChannelLayoutTag_WAVE_7_1), .tag(kAudioChannelLayoutTag_Unknown | 6),
            .bitmap(0x7), .labels([kAudioChannelLabel_Left, kAudioChannelLabel_Right]), .tag(0xDEAD_0006), .labels(Array(repeating: 0xFFFF_FFF0, count: 6)),
        ]
        for layout in misfits {
            let format = try EngineSampleBuffers.format(six, layout: layout)
            #expect(Self.rawLayout(format) == nil, "\(layout)")
            #expect(EngineSampleBuffers.channelLayout(of: format) == .unknown, "\(layout)")
        }
        // More channels than any reader gives: no layout, still a format.
        let nine = try EngineSampleBuffers.format(Self.pcm(channels: 9), layout: .labels(Array(repeating: kAudioChannelLabel_Center, count: 9)))
        #expect(Self.rawLayout(nine) == nil)
    }

    /// The log's word for each layout.
    @Test func theLogWordNamesTheMainAndLFEChannels() {
        #expect(EngineChannelLayout.mono.word == "mono")
        #expect(EngineChannelLayout.stereo.word == "stereo")
        #expect(EngineChannelLayout.unknown.word == "none")
        #expect(EngineChannelLayout.tag(kAudioChannelLayoutTag_MPEG_5_1_A).word == "5.1")
        #expect(EngineChannelLayout.tag(kAudioChannelLayoutTag_WAVE_7_1).word == "7.1")
        #expect(EngineChannelLayout.tag(kAudioChannelLayoutTag_MPEG_3_0_A).word == "3.0")
        #expect(EngineChannelLayout.bitmap(0x3F).word == "5.1")
        #expect(EngineChannelLayout.wave(mask: 0x60F, channels: 6).word == "5.1")
        for channels in 3...8 {
            let word = EngineChannelLayout.flac(channels: channels).resolved(channels: channels).word
            #expect(word != "none" && word != "listed", "\(channels): \(word)")
        }
    }

    // MARK: - FLAC

    /// FLAC's fixed order is what Apple's FLAC converter says it gives, for 3 to 8 channels.
    @Test func flacsFixedOrderIsWhatApplesConverterSays() throws {
        for channels in 3...8 {
            let block = FLACTestFiles.streamInfoBlock(
                minBlockSize: 4096, maxBlockSize: 4096, minFrameSize: 0, maxFrameSize: 0, sampleRate: 48_000, channels: channels, bitsPerSample: 16,
                totalSamples: 48_000
            )
            let info = try #require(FLACStreamInfo(block: block))
            let decoder = try FLACDecoder(info: info)
            #expect(decoder.outputLayout == EngineChannelLayout.flac(channels: channels), "\(channels) channels: \(decoder.outputLayout)")
            #expect(EngineChannelLayout.flac(channels: channels).resolved(channels: channels) == EngineChannelLayout.flac(channels: channels))
        }
    }

    /// A 5.1 FLAC (Apple's encoder, which writes the channel-mask comment 0x60F for the buffer's
    /// L R C LFE Ls Rs): the reader carries the comment's speakers, every sample is Apple's own
    /// read of the file, channel by channel; a seek lands on the asked sample.
    @Test func aSurroundFLACCarriesFLACsOrderAndDecodesAsAppleReadsIt() async throws {
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "six.flac")
            try Self.writeSurround(url, settings: Self.flac, fileLayout: Self.writtenLayout, frames: 24_000)
            let decoded = try await AudioFileTestFiles.decode(url, kind: .flac)
            #expect(decoded.track.trackFormat.channels == 6)
            #expect(Self.carried(decoded.track) == EngineChannelLayout.wave(mask: 0x60F, channels: 6))
            #expect(Self.equivalent(Self.carried(decoded.track), AVAudioChannelLayout(layoutTag: Self.writtenLayout)))
            #expect(Self.equivalent(decoded.track.channelLayout, try Self.appleLayout(url)))
            // Apple's FLAC encoder writes the float source at 24 bits (its hint of 16 aside): 32-bit PCM.
            let apple = try AudioFileTestFiles.appleRead(url, bits: decoded.track.bitsPerChannel)
            #expect(EngineValues.difference(decoded.values, apple.values) == nil, "\(EngineValues.difference(decoded.values, apple.values) ?? "")")
            let seek = try await AudioFileTestFiles.decode(url, kind: .flac, from: 12_345, count: 1_000)
            #expect(seek.first == 12_345)
            #expect(EngineValues.difference(seek.values, AudioStreamTestFiles.slice(decoded.values, 12_345..<13_345, channels: 6)) == nil)
        }
    }

    /// A FLAC of `channels` at 48 kHz, 16 bit, verbatim frames of 4096 samples (the last 1000)
    /// of `PCMTestFiles.integers`, as `ffmpeg` lays out its header: STREAMINFO, then a
    /// VORBIS_COMMENT block with its vendor, `encoder=…` and, when `mask` is given, `<mask>` as
    /// the whole comment (`WAVEFORMATEXTENSIBLE_CHANNEL_MASK=0x3f`, or a damaged one); no comment
    /// block at all when `comment` is false. `commentPadding` makes the block that much longer
    /// (a long tag). And the samples the reader gives for it.
    static func flacFile(channels: Int, mask: String?, comment: Bool = true, commentPadding: Int = 0) -> (data: Data, expected: [Int32]) {
        let frames = 2 * 4096 + 1000
        let pcm = PCMTestFiles.integers(frames: frames, channels: channels, bits: 16, bytes: 2, bigEndian: true)
        var file = [UInt8]("fLaC".utf8)
        let info = FLACTestFiles.streamInfoBlock(
            minBlockSize: 4096, maxBlockSize: 4096, minFrameSize: 0, maxFrameSize: 0, sampleRate: 48_000, channels: channels, bitsPerSample: 16,
            totalSamples: Int64(frames)
        )
        file += [comment ? 0x00 : 0x80, 0, 0, 34] + [UInt8](info)
        if comment {
            func little(_ value: Int) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }
            let vendor = [UInt8]("Lavf63.1.102".utf8)
            var comments = [[UInt8]("encoder=Lavf63.1.102".utf8)]
            if let mask { comments.append([UInt8](mask.utf8)) }
            if commentPadding > 0 { comments.append([UInt8]("COMMENT=".utf8) + [UInt8](repeating: 0x61, count: commentPadding)) }
            var body = little(vendor.count) + vendor + little(comments.count)
            for item in comments { body += little(item.count) + item }
            file += [0x84, UInt8(body.count >> 16), UInt8(body.count >> 8 & 0xFF), UInt8(body.count & 0xFF)] + body
        }
        let bytes = [UInt8](pcm.data)
        var first = 0
        var index: UInt64 = 0
        while first < frames {
            let size = min(4096, frames - first)
            // Fixed blocking; 4096 (code 12) or a 16-bit size after the number (7); 48 kHz (10);
            // the channels independent, 16 bit (code 4).
            var frame: [UInt8] = [0xFF, 0xF8, UInt8((size == 4096 ? 12 : 7) << 4 | 10), UInt8((channels - 1) << 4 | 4 << 1)]
            frame += FLACTestFiles.codedNumber(index)
            if size != 4096 { frame += [UInt8((size - 1) >> 8), UInt8((size - 1) & 0xFF)] }
            frame.append(FLACTestFiles.crc8(frame))
            for channel in 0..<channels {
                // A verbatim subframe: its header, then each sample's 16 bits (byte aligned).
                frame.append(0x02)
                for n in first..<first + size {
                    let at = (n * channels + channel) * 2
                    frame += bytes[at..<at + 2]
                }
            }
            let crc = FLACTestFiles.crc16(frame)
            frame += [UInt8(crc >> 8), UInt8(crc & 0xFF)]
            file += frame
            first += size
            index += 1
        }
        return (Data(file), pcm.expected)
    }

    /// FLAC with `ffmpeg`'s channel-mask comment (it writes one whenever the layout isn't FLAC's
    /// default, and Apple's encoder writes one too; Apple's reading honours it) and without one:
    /// the carried labels are the ones Apple's reading names for the same file, every sample is
    /// the file's in its channel. A comment whose value isn't a mask, a name that only begins
    /// like it, and a block that lies about its lengths are ignored (FLAC's order, no trap).
    @Test func aFLACsChannelMaskCommentNamesTheSpeakersAsApplesReadingDoes() async throws {
        let named: [(channels: Int, mask: String?, comment: Bool)] = [
            (3, "WAVEFORMATEXTENSIBLE_CHANNEL_MASK=0xb", true), (4, "WAVEFORMATEXTENSIBLE_CHANNEL_MASK=0x107", true),
            (6, "WAVEFORMATEXTENSIBLE_CHANNEL_MASK=0x3f", true), (6, "waveformatextensible_channel_mask=60F", true),
            (5, "WAVEFORMATEXTENSIBLE_CHANNEL_MASK=0x37", true),
            (3, nil, true), (4, nil, true), (8, nil, true), (3, nil, false), (5, nil, false), (6, nil, false), (7, nil, false),
        ]
        try await TemporaryFolder.with { folder in
            for (index, item) in named.enumerated() {
                let file = Self.flacFile(channels: item.channels, mask: item.mask, comment: item.comment)
                let url = folder.appending(path: "named-\(index).flac")
                try file.data.write(to: url)
                let decoded = try await AudioFileTestFiles.decode(url, kind: .flac)
                let carried = Self.carried(decoded.track)
                let apple = try Self.appleLayout(url)
                #expect(carried != .unknown, "\(item)")
                #expect(Self.equivalent(carried, apple), "\(item): \(carried), Apple \(apple.map { String($0.layoutTag, radix: 16) } ?? "none")")
                #expect(EngineValues.difference(decoded.values, file.expected) == nil, "\(item)")
            }
            // Damaged or foreign comments: FLAC's own order for the count.
            let ignored: [String] = [
                "WAVEFORMATEXTENSIBLE_CHANNEL_MASK=", "WAVEFORMATEXTENSIBLE_CHANNEL_MASK=0x", "WAVEFORMATEXTENSIBLE_CHANNEL_MASK=zz",
                "WAVEFORMATEXTENSIBLE_CHANNEL_MASK=0x1FFFFFFFF", "WAVEFORMATEXTENSIBLE_CHANNEL_MASK=-3f", "WAVEFORMATEXTENSIBLE_CHANNEL_MASK=+3f",
                "WAVEFORMATEXTENSIBLE_CHANNEL_MASKS=0x3", "WAVEFORMATEXTENSIBLE_CHANNEL", "WAVEFORMATEXTENSIBLE_CHANNEL_MASK0x3",
            ]
            for (index, mask) in ignored.enumerated() {
                let file = Self.flacFile(channels: 6, mask: mask)
                let url = folder.appending(path: "ignored-\(index).flac")
                try file.data.write(to: url)
                let decoded = try await AudioFileTestFiles.decode(url, kind: .flac)
                #expect(Self.carried(decoded.track) == .tag(kAudioChannelLayoutTag_MPEG_5_1_A), "\(mask)")
            }
            // A mask of fewer speakers than channels: no layout, as for a WAV.
            let few = Self.flacFile(channels: 6, mask: "WAVEFORMATEXTENSIBLE_CHANNEL_MASK=0x7")
            let fewURL = folder.appending(path: "few.flac")
            try few.data.write(to: fewURL)
            let fewDecoded = try await AudioFileTestFiles.decode(fewURL, kind: .flac)
            #expect(Self.carried(fewDecoded.track) == .unknown)
            #expect(EngineValues.difference(fewDecoded.values, few.expected) == nil)
            // A comment block over the walk's limit isn't read: its mask can't be known, no layout;
            // stereo keeps its own.
            let long = Self.flacFile(channels: 6, mask: "WAVEFORMATEXTENSIBLE_CHANNEL_MASK=0x3f", commentPadding: Int(FLACHeaderWalk.commentLimit))
            let longURL = folder.appending(path: "long.flac")
            try long.data.write(to: longURL)
            let longDecoded = try await AudioFileTestFiles.decode(longURL, kind: .flac)
            #expect(Self.carried(longDecoded.track) == .unknown)
            #expect(EngineValues.difference(longDecoded.values, long.expected) == nil)
            let longStereo = Self.flacFile(channels: 2, mask: nil, commentPadding: Int(FLACHeaderWalk.commentLimit))
            let longStereoURL = folder.appending(path: "long-stereo.flac")
            try longStereo.data.write(to: longStereoURL)
            let longStereoDecoded = try await AudioFileTestFiles.decode(longStereoURL, kind: .flac)
            #expect(Self.carried(longStereoDecoded.track) == .stereo)
        }
    }

    /// The comment's parser on bodies whose lengths lie (each checked before it is used).
    @Test func aCommentBodyWhoseLengthsLieGivesNoMask() {
        func little(_ value: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }
        let entry = [UInt8]("WAVEFORMATEXTENSIBLE_CHANNEL_MASK=0x3f".utf8)
        let good = little(0) + little(1) + little(UInt32(entry.count)) + entry
        #expect(FLACHeaderWalk.channelMask(inComment: good) == 0x3F)
        let lies: [[UInt8]] = [
            [], [1, 2, 3], little(0xFFFF_FFFF) + entry, little(0) + little(0xFFFF_FFFF),
            little(0) + little(1) + little(0xFFFF_FFFF) + entry, little(0) + little(1) + little(UInt32(entry.count + 1)) + entry,
            little(0) + little(2) + little(4) + [UInt8]("ab=c".utf8) + little(UInt32(entry.count + 1)) + entry,
        ]
        for body in lies {
            #expect(FLACHeaderWalk.channelMask(inComment: body) == nil, "\(body.count) bytes")
        }
    }

    // MARK: - PCM: WAV's mask, AIFF's CHAN, CAF's chan

    /// 5.1 written by `AVAudioFile` as WAV (`WAVE_FORMAT_EXTENSIBLE`, mask 0x60F), AIFF (with
    /// `CHAN`) and CAF (with `chan`): the layout Apple reads, every sample Apple's.
    @Test func surroundPCMCarriesTheLayoutAppleReadsAndDecodesAsAppleReadsIt() async throws {
        try await TemporaryFolder.with { folder in
            for (name, settings) in [("six.wav", Self.pcm16), ("six.aiff", Self.pcm16Big), ("six.caf", Self.pcm16)] {
                let url = folder.appending(path: name)
                try Self.writeSurround(url, settings: settings, fileLayout: Self.writtenLayout, frames: 10_000)
                let decoded = try await PCMTestFiles.decode(url)
                #expect(decoded.track.trackFormat.channels == 6, "\(name)")
                let carried = Self.carried(decoded.track)
                #expect(carried != .unknown, "\(name)")
                #expect(carried.word == "5.1", "\(name): \(carried)")
                #expect(Self.equivalent(carried, try Self.appleLayout(url)), "\(name): \(carried)")
                let apple = try PCMTestFiles.appleRead(url, bits: 16)
                #expect(EngineValues.difference(decoded.values, apple.values) == nil, "\(name)")
            }
        }
    }

    /// A WAV's mask names the speakers as Apple's reading does: the back pair, the side pair, 7.1,
    /// quad, a mask with more speakers than channels (the first ones) and `SPEAKER_ALL`'s bit.
    /// A mask of fewer speakers than channels, 0, or none at all (format tag 1): no layout.
    @Test func aWAVMaskNamesTheSpeakersAsApplesReadingDoes() async throws {
        let named: [(mask: UInt32, channels: Int)] = [
            (0x3F, 6), (0x60F, 6), (0x63F, 8), (0x33, 4), (0x603, 4), (0x107, 4), (0x13F, 6), (0x8000_003F, 6), (0x7, 3), (0x3F, 3),
        ]
        try await TemporaryFolder.with { folder in
            for (index, wave) in named.enumerated() {
                let url = folder.appending(path: "mask-\(index).wav")
                try Self.wav(channels: wave.channels, mask: wave.mask).write(to: url)
                let decoded = try await PCMTestFiles.decode(url, count: 100)
                let carried = Self.carried(decoded.track)
                #expect(carried != .unknown, "mask \(wave.mask)")
                #expect(Self.equivalent(carried, try Self.appleLayout(url)), "mask \(wave.mask): \(carried)")
            }
            for (index, mask) in [UInt32(0x7), 0, 0xFFFF_0000].enumerated() {
                let url = folder.appending(path: "few-\(index).wav")
                try Self.wav(channels: 6, mask: mask).write(to: url)
                let decoded = try await PCMTestFiles.decode(url, count: 100)
                #expect(Self.carried(decoded.track) == .unknown, "mask \(mask)")
            }
            let plain = folder.appending(path: "plain.wav")
            try Self.wav(channels: 6, mask: nil).write(to: plain)
            let decoded = try await PCMTestFiles.decode(plain)
            #expect(Self.carried(decoded.track) == .unknown)
            // Apple's file reading has none either (`afinfo`: "no channel layout"); `AVAudioFile`,
            // whose formats of more than two channels need one, calls the channels discrete.
            let applePlain = try Self.appleLayout(plain)
            #expect(applePlain?.layoutTag == kAudioChannelLayoutTag_DiscreteInOrder | 6, "\(applePlain.map { String($0.layoutTag, radix: 16) } ?? "none")")
            let values = PCMTestFiles.integers(frames: 200, channels: 6, bits: 16, bytes: 2, bigEndian: false).expected
            #expect(EngineValues.difference(decoded.values, values) == nil)
        }
    }

    /// A 16-bit WAV of 200 frames of `PCMTestFiles.integers` on `channels`, with
    /// `WAVE_FORMAT_EXTENSIBLE` and `mask`, or format tag 1 when `mask` is nil.
    static func wav(channels: Int, mask: UInt32?) -> Data {
        let audio = PCMTestFiles.integers(frames: 200, channels: channels, bits: 16, bytes: 2, bigEndian: false).data
        let blockAlign = channels * 2
        var body = PCMTestFiles.little(mask == nil ? 1 : 0xFFFE, 2) + PCMTestFiles.little(UInt64(channels), 2) + PCMTestFiles.little(48_000, 4)
            + PCMTestFiles.little(UInt64(48_000 * blockAlign), 4) + PCMTestFiles.little(UInt64(blockAlign), 2) + PCMTestFiles.little(16, 2)
        if let mask {
            body += PCMTestFiles.little(22, 2) + PCMTestFiles.little(16, 2) + PCMTestFiles.little(UInt64(mask), 4) + PCMTestFiles.little(1, 2)
                + Data([0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71])
        }
        return PCMTestFiles.wav([.init("fmt ", body), .init("data", audio)])
    }

    /// A layout chunk of Core Audio's struct in big endian: `tag`, `bitmap`, `count` descriptions
    /// of `labels` (`count` may claim more than are written).
    static func layoutChunk(tag: UInt32, bitmap: UInt32 = 0, labels: [UInt32] = [], count: UInt32? = nil) -> Data {
        var body = PCMTestFiles.big(UInt64(tag), 4) + PCMTestFiles.big(UInt64(bitmap), 4) + PCMTestFiles.big(UInt64(count ?? UInt32(labels.count)), 4)
        for label in labels { body += PCMTestFiles.big(UInt64(label), 4) + Data(count: 16) }
        return body
    }

    /// CAF, AIFF and AIFF-C of six channels with hand-built layout chunks: a tag, a bitmap and labels are
    /// carried; a chunk that is short, claims more descriptions than it has or than any reader
    /// gives, places a channel by coordinates, names another count or Core Audio's "unknown" tag,
    /// or isn't one at all, gives no layout, and the file still plays every sample. A chunk after
    /// the data isn't read. Never a trap.
    @Test func layoutChunksAreCarriedWhenTheyFitAndIgnoredWhenTheyDont() async throws {
        let frames = 300
        let audio = PCMTestFiles.integers(frames: frames, channels: 6, bits: 16, bytes: 2, bigEndian: true)
        let five1Labels: [UInt32] = [1, 2, 3, 4, 5, 6]
        let cases: [(name: String, chunk: Data, carried: EngineChannelLayout)] = [
            ("tag", Self.layoutChunk(tag: kAudioChannelLayoutTag_AAC_5_1), .tag(kAudioChannelLayoutTag_AAC_5_1)),
            ("bitmap", Self.layoutChunk(tag: kAudioChannelLayoutTag_UseChannelBitmap, bitmap: 0x60F), .bitmap(0x60F)),
            ("labels", Self.layoutChunk(tag: kAudioChannelLayoutTag_UseChannelDescriptions, labels: five1Labels), .labels(five1Labels)),
            ("short", Data(Self.layoutChunk(tag: kAudioChannelLayoutTag_AAC_5_1).prefix(11)), .unknown),
            ("claims more", Self.layoutChunk(tag: kAudioChannelLayoutTag_UseChannelDescriptions, labels: [1, 2], count: 6), .unknown),
            ("claims a lot", Self.layoutChunk(tag: kAudioChannelLayoutTag_UseChannelDescriptions, labels: five1Labels, count: 0xFFFF_FFFF), .unknown),
            ("coordinates", Self.layoutChunk(tag: kAudioChannelLayoutTag_UseChannelDescriptions, labels: [1, 2, 3, 4, 5, 100]), .unknown),
            ("stereo tag", Self.layoutChunk(tag: kAudioChannelLayoutTag_Stereo), .unknown),
            ("unknown tag", Self.layoutChunk(tag: kAudioChannelLayoutTag_Unknown | 6), .unknown),
            ("no tag", Self.layoutChunk(tag: 0x7777_0006), .unknown),
            ("bitmap of 3", Self.layoutChunk(tag: kAudioChannelLayoutTag_UseChannelBitmap, bitmap: 0x7), .unknown),
        ]
        try await TemporaryFolder.with { folder in
            for (index, item) in cases.enumerated() {
                let caf = PCMTestFiles.caf([
                    PCMTestFiles.desc(rate: 48_000, littleEndian: false, channels: 6, bits: 16, bytes: 2), .init("chan", item.chunk),
                    PCMTestFiles.cafData(audio.data),
                ])
                let aiff = PCMTestFiles.aiff([
                    PCMTestFiles.comm(channels: 6, frames: frames, bits: 16, rate: 48_000), .init("CHAN", item.chunk), PCMTestFiles.ssnd(audio.data),
                ], aifc: false)
                let aifc = PCMTestFiles.aiff([
                    PCMTestFiles.comm(channels: 6, frames: frames, bits: 16, rate: 48_000, compression: "NONE"), .init("CHAN", item.chunk),
                    PCMTestFiles.ssnd(audio.data),
                ], aifc: true)
                for (ext, file) in [("caf", caf), ("aiff", aiff), ("aifc", aifc)] {
                    let url = folder.appending(path: "\(index)-\(ext).\(ext == "aifc" ? "aiff" : ext)")
                    try file.write(to: url)
                    let decoded = try await PCMTestFiles.decode(url)
                    #expect(Self.carried(decoded.track) == item.carried, "\(item.name) \(ext)")
                    #expect(EngineValues.difference(decoded.values, audio.expected) == nil, "\(item.name) \(ext)")
                }
            }
            // A chunk whose size claims far more than the file: the walk takes its head and ends
            // without the data (no audio), never a trap or a read through it.
            let huge = PCMTestFiles.caf([
                PCMTestFiles.desc(rate: 48_000, littleEndian: false, channels: 6, bits: 16, bytes: 2),
                .init("chan", Self.layoutChunk(tag: kAudioChannelLayoutTag_AAC_5_1), claimedSize: Int64.max),
                PCMTestFiles.cafData(audio.data),
            ])
            let failure = try await PCMTestFiles.openFailure(huge, in: folder.appending(path: "huge"))
            #expect(failure == .unreadable(.pcm, .noAudio), "\(String(describing: failure))")
            // After the audio (AIFF's `SSND` first): not read, no layout; the samples play.
            let late = PCMTestFiles.aiff([
                PCMTestFiles.comm(channels: 6, frames: frames, bits: 16, rate: 48_000), PCMTestFiles.ssnd(audio.data),
                .init("CHAN", Self.layoutChunk(tag: kAudioChannelLayoutTag_AAC_5_1)),
            ], aifc: false)
            let url = folder.appending(path: "late.aiff")
            try late.write(to: url)
            let decoded = try await PCMTestFiles.decode(url)
            #expect(Self.carried(decoded.track) == .unknown)
            #expect(EngineValues.difference(decoded.values, audio.expected) == nil)
        }
    }

    /// Core Audio's struct in memory with counts that don't fit its bytes: `unknown`, no trap.
    @Test func aLayoutInMemoryThatDoesntFitItsBytesIsUnknown() {
        var bytes = [UInt8](repeating: 0, count: 12 + 20)
        func put(_ value: UInt32, at offset: Int) { withUnsafeBytes(of: value) { bytes.replaceSubrange(offset..<offset + 4, with: $0) } }
        put(kAudioChannelLayoutTag_UseChannelDescriptions, at: 0)
        for count in [UInt32(0), 2, 9, 0xFFFF_FFFF] {
            put(count, at: 8)
            let read = bytes.withUnsafeBytes { EngineChannelLayout.reading($0) }
            #expect(read == .unknown, "\(count)")
        }
        put(1, at: 8)
        put(kAudioChannelLabel_Center, at: 12)
        let one = bytes.withUnsafeBytes { EngineChannelLayout.reading($0) }
        #expect(one == .labels([kAudioChannelLabel_Center]))
        let short = bytes.withUnsafeBytes { EngineChannelLayout.reading(UnsafeRawBufferPointer(rebasing: $0.prefix(11))) }
        #expect(short == .unknown)
        #expect(EngineChannelLayout.chunk([1, 2, 3]) == .unknown)
        #expect(EngineChannelLayout.wave(mask: 0xFFFF_FFFF, channels: 0) == .unknown)
        #expect(EngineChannelLayout.wave(mask: 0xFFFF_FFFF, channels: 9) == .unknown)
    }

    // MARK: - AAC and Apple Lossless (MP4, CAF, ADTS)

    /// 5.1 AAC in M4A, CAF and ADTS, and 5.1 Apple Lossless in M4A and CAF (`AVAudioFile`'s
    /// encoders): each opens (the MP4/CAF reader no longer refuses more than two channels), its
    /// layout is the decoder's (the codec's order, C L R Ls Rs LFE), every sample is Apple's own
    /// read of the file, and a download goes to the own engine. Apple's reading of the Apple
    /// Lossless CAF names the `chan` chunk's order instead (the writer's, L R C LFE Ls Rs), which
    /// isn't the decoder's: the reader follows the decoder.
    @Test func surroundAACAndAppleLosslessOpenWithTheDecodersLayout() async throws {
        let cases: [(name: String, kind: EngineReaderKind, settings: [String: Any], fileLayout: AudioChannelLayoutTag, appleAgrees: Bool)] = [
            ("aac.m4a", .mp4, Self.aac, kAudioChannelLayoutTag_AAC_5_1, true),
            ("aac.caf", .caf, Self.aac, kAudioChannelLayoutTag_AAC_5_1, true),
            ("aac.aac", .adts, Self.aac, kAudioChannelLayoutTag_AAC_5_1, true),
            ("alac.m4a", .mp4, Self.lossless, Self.writtenLayout, true),
            ("alac.caf", .caf, Self.lossless, Self.writtenLayout, false),
        ]
        try await TemporaryFolder.with { folder in
            for file in cases {
                let url = folder.appending(path: file.name)
                try Self.writeSurround(url, settings: file.settings, fileLayout: file.fileLayout, frames: 24_000)
                let decoded = try await AudioFileTestFiles.decode(url, kind: file.kind)
                #expect(decoded.track.trackFormat.channels == 6, "\(file.name)")
                #expect(decoded.track.channelLayout == .tag(kAudioChannelLayoutTag_AAC_5_1), "\(file.name): \(decoded.track.channelLayout)")
                #expect(Self.carried(decoded.track) == .tag(kAudioChannelLayoutTag_AAC_5_1), "\(file.name)")
                let apple = try AudioFileTestFiles.appleRead(url, bits: 16)
                #expect(EngineValues.difference(decoded.values, apple.values) == nil, "\(file.name)")
                #expect(Self.equivalent(decoded.track.channelLayout, try Self.appleLayout(url)) == file.appleAgrees, "\(file.name)")
            }
        }
    }

    /// `ffmpeg`'s 5.1 AAC M4A (its `moov` after `mdat`): it opens
    /// with the decoder's layout and decodes as Apple reads it.
    @Test func ffmpegsSurroundM4AOpens() async throws {
        let fixture = try AudioFileFixture.load(AudioFileFixture.surround)
        #expect(fixture.listing.channels == 6)
        try await TemporaryFolder.with { folder in
            let url = try fixture.write(in: folder)
            let decoded = try await AudioFileTestFiles.decode(url, kind: .mp4)
            #expect(decoded.track.trackFormat.channels == 6)
            #expect(Self.carried(decoded.track) == .tag(kAudioChannelLayoutTag_AAC_5_1))
            #expect(decoded.track.totalSamples == fixture.totalSamples)
            let apple = try AudioFileTestFiles.appleRead(url, bits: 16)
            #expect(EngineValues.difference(decoded.values, apple.values) == nil)
        }
    }

    /// An Apple Lossless CAF whose `desc` and cookie both claim 9 channels (`caf-af-alac`, stereo,
    /// patched): Apple's parser is ready with a 9-channel format, so what refuses it is the
    /// reader's own bound of 1 to 8 (`EngineAudioFileReader.inspect`), as
    /// `.unreadable(.caf, .unsupportedEncoding)`, which the coordinator brings back converted. Claims of
    /// 2^32 - 1 and 0 in `desc` alone are refused too, never a trap.
    @Test func aCAFClaimingMoreChannelsThanAReaderGivesIsRefused() async throws {
        let fixture = try AudioFileFixture.load(AudioFileFixture.cafALAC)
        // `caff` head (8), `desc`'s head (12), channels at 24 in its body; the raw 24-byte
        // `kuki` body starts at 64 and holds the channels at its byte 9.
        #expect(fixture.data[44..<48] == PCMTestFiles.big(2, 4) && fixture.data[73] == 2, "the fixture's layout")
        var nine = fixture.data
        nine.replaceSubrange(44..<48, with: PCMTestFiles.big(9, 4))
        nine[73] = 9
        let parser = try #require(EngineAudioStreamParser(hint: kAudioFileCAFType))
        let parsed = parser.parse(Data(nine.prefix(4_200)))
        #expect(parsed && parser.isReady)
        let format = parser.formatList.first ?? parser.dataFormat
        #expect(format?.mChannelsPerFrame == 9, "Apple's parser takes 9 channels")
        var patched = [nine]
        for channels in [UInt32(0xFFFF_FFFF), 0] {
            var data = fixture.data
            data.replaceSubrange(44..<48, with: PCMTestFiles.big(UInt64(channels), 4))
            patched.append(data)
        }
        try await TemporaryFolder.with { folder in
            for (index, data) in patched.enumerated() {
                let url = folder.appending(path: "claim-\(index).caf")
                try data.write(to: url)
                let source = try LocalFileSource(url: url)
                var failure: EngineFailure?
                do {
                    _ = try await EngineReaderKind.caf.open(source, filling: true)
                } catch {
                    failure = EngineFailure(error)
                }
                await source.close()
                if index == 0 {
                    #expect(failure == .unreadable(.caf, .unsupportedEncoding))
                } else {
                    #expect(failure != nil, "claim \(index)")
                }
            }
        }
    }

    // MARK: - Joins on the fake renderer

    /// A streamed stereo FLAC, then a downloaded 5.1 WAV, and a 5.1 WAV then the stereo FLAC: the
    /// second song's first buffer on the tick after the first's last sample, no flush, each
    /// buffer with its own song's channels and layout, every sample of both.
    @Test(arguments: [false, true])
    func aJoinBetweenStereoAndSurroundIsContiguous(surroundFirst: Bool) async throws {
        let flac = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            try await TemporaryFolder.with { folder in
                let frames = 20_000
                let url = folder.appending(path: "six.wav")
                try Self.writeSurround(url, settings: Self.pcm16, fileLayout: Self.writtenLayout, frames: frames, rate: 44_100)
                let apple = try PCMTestFiles.appleRead(url, bits: 16)
                let local = try LocalFileSource(url: url)
                let (streamed, _) = try await rig.song(flac.data, tag: surroundFirst ? 2 : 1)
                let surround = EngineSong(tag: surroundFirst ? 1 : 2, source: local, reader: .pcm)
                let probe = EngineRendererProbe()
                let log = EngineLogLines()
                let output = EnginePCMOutputTests.output(probe, log: log)
                let events = EngineEventLog.collecting(output)
                if surroundFirst { await output.load(surround, next: streamed) } else { await output.load(streamed, next: surround) }
                _ = try #require(await EngineOutputTests.start(events, .load), "\(log.text)")
                let tick = EngineOutputTests.cdTick
                let surroundTicks = Int64(frames) * tick
                let flacTicks = flac.totalSamples * tick
                let join = surroundFirst ? surroundTicks : flacTicks
                let end = surroundTicks + flacTicks
                let reachedEnd = await EngineOutputTests.waitUntil(events, log: log) { probe.buffers.last?.endTicks == end }
                #expect(reachedEnd, "\(log.text)")
                #expect(EngineOutputTests.noFlushAfterTheFirstBuffer(probe))
                let buffers = probe.buffers
                #expect(EngineOutputTests.areContiguous(buffers))
                let six = buffers.filter { $0.channels == 6 }
                let two = buffers.filter { $0.channels == 2 }
                #expect(six.count + two.count == buffers.count)
                let sixLayouts = Set(six.map { $0.channelLayout.word })
                let twoLayouts = Set(two.map { $0.channelLayout.word })
                #expect(sixLayouts == ["5.1"], "\(sixLayouts)")
                #expect(twoLayouts == ["stereo"], "\(twoLayouts)")
                let first = surroundFirst ? six : two
                let second = surroundFirst ? two : six
                #expect(first.last?.endTicks == join)
                #expect(second.first?.ticks == join)
                #expect(EngineValues.difference(EngineOutputTests.values(six), apple.values) == nil)
                #expect(EngineValues.difference(EngineOutputTests.values(two), EngineValues.reference(flac, 0..<flac.totalSamples)) == nil)
                let opened = events.all.compactMap { event -> String? in
                    if case .opened(_, _, _, let channels, _, _, _, let layout, _) = event { "\(channels) \(layout)" } else { nil }
                }
                #expect(Set(opened) == ["6 5.1", "2 stereo"], "\(opened)")
                await output.stop()
            }
        }
    }
}
