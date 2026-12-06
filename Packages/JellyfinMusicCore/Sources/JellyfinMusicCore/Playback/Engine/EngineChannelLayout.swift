import AudioToolbox
import Foundation

/// Which speaker each channel of a song's decoded PCM is for, in the PCM's order: what the
/// renderer's format description carries (Phase 36, decision 1, "Carry the layout").
///
/// Each reader says what it found (`EngineTrackReader.channelLayout`), and `resolved(channels:)`
/// makes it the layout the renderer gets:
/// - **Mono and stereo** are always `kAudioChannelLayoutTag_Mono` and `_Stereo`, as before this
///   increment, whatever a file says.
/// - **3 to 8 channels:** the reader's layout when Apple's own check takes it
///   (`kAudioFormatProperty_ValidateChannelLayout`) and it names exactly that many channels
///   (`kAudioFormatProperty_NumberOfChannelsForLayout`); otherwise `unknown`.
/// - **`unknown`** reaches the renderer as no layout at all (size 0), as every song of more than
///   two channels did before: on the Mac the renderer plays such a format, and Apple's own file
///   reading gives the same files no layout (WAV without a channel mask, AIFF and CAF without a
///   `CHAN`/`chan` chunk). Never `kAudioChannelLayoutTag_Unknown`: with it the Mac's renderer
///   said it was rendering but its clock never moved (`phases/36-engine-only.md`, the gotchas).
///
/// Where each reader's comes from (measured on macOS 27 with generated tones, a tone per channel):
/// - **FLAC** (`flac(channels:)`): the format's fixed order by channel count, as Apple's FLAC
///   converter reports it; the converter gives the channels in the file's order.
/// - **WAV** (`wave(mask:channels:)`): `WAVE_FORMAT_EXTENSIBLE`'s channel mask, its speakers as
///   Apple's WAV reading names them; no mask, no layout.
/// - **AIFF, CAF with PCM** (`chunk(_:)`): the `CHAN` or `chan` chunk (an `AudioChannelLayout`,
///   big endian); none, no layout (AIFF's own default orders are not applied: Apple doesn't).
/// - **AAC, Apple Lossless** (in MP4, CAF or ADTS) (`converterOutput(_:)`): what Apple's converter
///   says of its output (`kAudioConverterOutputChannelLayout`), not the file's `chan` box or
///   chunk: Apple Lossless decodes in its own order (C L R Ls Rs LFE for 5.1), and a CAF written
///   by `afconvert` names the order before the encoding in its `chan` chunk.
enum EngineChannelLayout: Equatable, Sendable {
    /// A standard layout by its Core Audio tag (`kAudioChannelLayoutTag_MPEG_5_1_A`, …).
    case tag(AudioChannelLayoutTag)
    /// Core Audio's channel bitmap (`kAudioChannelLayoutTag_UseChannelBitmap`): the channels in
    /// the order of its bits, lowest first.
    case bitmap(UInt32)
    /// One Core Audio label per channel, in order (`kAudioChannelLayoutTag_UseChannelDescriptions`).
    case labels([AudioChannelLabel])
    /// Not known: no layout reaches the renderer.
    case unknown

    static let mono = EngineChannelLayout.tag(kAudioChannelLayoutTag_Mono)
    static let stereo = EngineChannelLayout.tag(kAudioChannelLayoutTag_Stereo)
    /// The most channels any reader gives (FLAC's, the PCM reader's and the decoders' bound).
    static let largestChannelCount = 8

    /// The layout the renderer gets for `channels` decoded channels (see the type's comment).
    func resolved(channels: Int) -> EngineChannelLayout {
        switch channels {
        case 1: .mono
        case 2: .stereo
        case 3...Self.largestChannelCount: !isUnknownTag && channelCount == channels ? self : .unknown
        default: .unknown
        }
    }

    /// `kAudioChannelLayoutTag_Unknown` with a count: never given to the renderer (see above).
    private var isUnknownTag: Bool {
        if case .tag(let tag) = self { return tag & 0xFFFF_0000 == kAudioChannelLayoutTag_Unknown }
        return false
    }

    /// The channels Apple counts in the layout once its check takes it; nil when it doesn't (or
    /// `unknown`).
    var channelCount: Int? {
        withAudioChannelLayout { layout, size -> Int? in
            guard AudioFormatGetProperty(kAudioFormatProperty_ValidateChannelLayout, UInt32(size), layout, nil, nil) == noErr else { return nil }
            var count: UInt32 = 0
            var countSize = UInt32(MemoryLayout<UInt32>.size)
            guard AudioFormatGetProperty(kAudioFormatProperty_NumberOfChannelsForLayout, UInt32(size), layout, &countSize, &count) == noErr
            else { return nil }
            return Int(count)
        } ?? nil
    }

    /// The layout as Core Audio's variable-length struct, and its size, for the time of `body`;
    /// nil for `unknown`. A tag or a bitmap takes the struct's own size (as the mono and stereo
    /// tags did before), a list of labels one description per channel.
    func withAudioChannelLayout<Result>(_ body: (UnsafePointer<AudioChannelLayout>, Int) -> Result) -> Result? {
        let head = Self.descriptionsOffset
        let stride = MemoryLayout<AudioChannelDescription>.stride
        let tag: AudioChannelLayoutTag
        var bitmap: UInt32 = 0
        var labels: [AudioChannelLabel] = []
        switch self {
        case .tag(let value): tag = value
        case .bitmap(let value):
            tag = kAudioChannelLayoutTag_UseChannelBitmap
            bitmap = value
        case .labels(let value):
            tag = kAudioChannelLayoutTag_UseChannelDescriptions
            labels = value
        case .unknown: return nil
        }
        let size = labels.isEmpty ? MemoryLayout<AudioChannelLayout>.size : head + labels.count * stride
        let memory = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<AudioChannelLayout>.alignment)
        defer { memory.deallocate() }
        memory.initializeMemory(as: UInt8.self, repeating: 0, count: size)
        memory.storeBytes(of: tag, toByteOffset: MemoryLayout<AudioChannelLayout>.offset(of: \.mChannelLayoutTag) ?? 0, as: AudioChannelLayoutTag.self)
        memory.storeBytes(of: bitmap, toByteOffset: MemoryLayout<AudioChannelLayout>.offset(of: \.mChannelBitmap) ?? 4, as: UInt32.self)
        memory.storeBytes(of: UInt32(labels.count), toByteOffset: MemoryLayout<AudioChannelLayout>.offset(of: \.mNumberChannelDescriptions) ?? 8, as: UInt32.self)
        for (index, label) in labels.enumerated() {
            memory.storeBytes(of: label, toByteOffset: head + index * stride, as: AudioChannelLabel.self)
        }
        // Written as bytes, then bound to the struct for the call (its descriptions run on past it).
        return body(memory.bindMemory(to: AudioChannelLayout.self, capacity: 1), size)
    }

    /// Where the channel descriptions begin in Core Audio's struct (12 bytes).
    private static let descriptionsOffset = MemoryLayout<AudioChannelLayout>.offset(of: \.mChannelDescriptions) ?? 12

    /// One label per channel, as Apple expands the layout (a tag or a bitmap through
    /// `kAudioFormatProperty_ChannelLayoutForTag` / `_ForBitmap`); nil for `unknown` or a layout
    /// Apple doesn't expand. For the log's word and the tests.
    var channelLabels: [AudioChannelLabel]? {
        switch self {
        case .labels(let labels): return labels
        case .unknown: return nil
        case .tag(let tag):
            var specifier = tag
            return Self.expanded(kAudioFormatProperty_ChannelLayoutForTag, &specifier)
        case .bitmap(let bitmap):
            var specifier = bitmap
            return Self.expanded(kAudioFormatProperty_ChannelLayoutForBitmap, &specifier)
        }
    }

    private static func expanded(_ property: AudioFormatPropertyID, _ specifier: inout UInt32) -> [AudioChannelLabel]? {
        var size: UInt32 = 0
        let specifierSize = UInt32(MemoryLayout<UInt32>.size)
        guard AudioFormatGetPropertyInfo(property, specifierSize, &specifier, &size) == noErr,
              Int(size) >= descriptionsOffset, Int(size) <= descriptionsOffset + 64 * MemoryLayout<AudioChannelDescription>.stride
        else { return nil }
        let memory = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioChannelLayout>.alignment)
        defer { memory.deallocate() }
        guard AudioFormatGetProperty(property, specifierSize, &specifier, &size, memory) == noErr else { return nil }
        // The answer keeps the tag it was asked for and lists its channels' descriptions.
        let raw = UnsafeRawBufferPointer(start: memory, count: Int(size))
        let count = Int(raw.loadUnaligned(fromByteOffset: 8, as: UInt32.self))
        let stride = MemoryLayout<AudioChannelDescription>.stride
        guard (1...largestChannelCount).contains(count), raw.count >= descriptionsOffset + count * stride else { return nil }
        return (0..<count).map { raw.loadUnaligned(fromByteOffset: descriptionsOffset + $0 * stride, as: AudioChannelLabel.self) }
    }

    /// A short word for the log (numbers and words only): `mono`, `stereo`, the main channels and
    /// the LFE ones (`5.1`, `7.1`, `3.0`), or `none` for `unknown`; `listed` when Apple doesn't
    /// expand it.
    var word: String {
        if self == .mono { return "mono" }
        if self == .stereo { return "stereo" }
        if self == .unknown { return "none" }
        guard let labels = channelLabels, !labels.isEmpty else { return "listed" }
        let lfe = labels.filter { $0 == kAudioChannelLabel_LFEScreen || $0 == kAudioChannelLabel_LFE2 }.count
        return "\(labels.count - lfe).\(lfe)"
    }

    // MARK: - From what a file or a decoder says

    /// FLAC's fixed order by channel count (RFC 9639's channel assignment, from memory of the
    /// spec: 3 L R C; 4 L R and the back pair; 5 L R C and the back/surround pair; 6 with LFE as
    /// the fourth; 7 L R C LFE, back centre, the side pair; 8 L R C LFE, the back pair, the side
    /// pair), with the tags Apple's FLAC converter gives for each count (measured on macOS 27);
    /// `unknown` for any other count.
    static func flac(channels: Int) -> EngineChannelLayout {
        switch channels {
        case 1: .mono
        case 2: .stereo
        case 3: .tag(kAudioChannelLayoutTag_MPEG_3_0_A)
        case 4: .tag(kAudioChannelLayoutTag_WAVE_4_0_B)
        case 5: .tag(kAudioChannelLayoutTag_MPEG_5_0_A)
        case 6: .tag(kAudioChannelLayoutTag_MPEG_5_1_A)
        case 7: .tag(kAudioChannelLayoutTag_WAVE_6_1)
        case 8: .tag(kAudioChannelLayoutTag_WAVE_7_1)
        default: .unknown
        }
    }

    /// The labels of `WAVE_FORMAT_EXTENSIBLE`'s speaker bits 0 to 17 (`SPEAKER_FRONT_LEFT` to
    /// `SPEAKER_TOP_BACK_RIGHT`, from memory of Microsoft's `ksmedia.h`), as Apple's WAV reading
    /// names them: the back pair (bits 4 and 5) as the rear surround pair, the side pair (9 and 10)
    /// as the surround pair (measured: `afinfo` and `AVAudioFile` on masks 0x3F, 0x60F, 0x63F).
    static let waveSpeakers: [AudioChannelLabel] = [
        kAudioChannelLabel_Left, kAudioChannelLabel_Right, kAudioChannelLabel_Center, kAudioChannelLabel_LFEScreen,
        kAudioChannelLabel_RearSurroundLeft, kAudioChannelLabel_RearSurroundRight, kAudioChannelLabel_LeftCenter, kAudioChannelLabel_RightCenter,
        kAudioChannelLabel_CenterSurround, kAudioChannelLabel_LeftSurround, kAudioChannelLabel_RightSurround, kAudioChannelLabel_TopCenterSurround,
        kAudioChannelLabel_VerticalHeightLeft, kAudioChannelLabel_VerticalHeightCenter, kAudioChannelLabel_VerticalHeightRight,
        kAudioChannelLabel_TopBackLeft, kAudioChannelLabel_TopBackCenter, kAudioChannelLabel_TopBackRight,
    ]

    /// A WAV's channel mask: the channels are its speakers in the order of their bits, lowest
    /// first. More speakers than channels: the first ones (the format's rule, and Apple's reading);
    /// fewer, or none (a mask of 0): `unknown`. Bits above 17 (reserved, `SPEAKER_ALL`) are no
    /// speakers.
    static func wave(mask: UInt32, channels: Int) -> EngineChannelLayout {
        guard (1...largestChannelCount).contains(channels) else { return .unknown }
        let speakers = waveSpeakers.indices.filter { mask & (1 << UInt32($0)) != 0 }.map { waveSpeakers[$0] }
        guard speakers.count >= channels else { return .unknown }
        return .labels(Array(speakers.prefix(channels)))
    }

    /// The layout in a CAF `chan` chunk or an AIFF `CHAN` chunk: Core Audio's `AudioChannelLayout`
    /// in big endian (`CAFFile.h`: "struct AudioChannelLayout as defined in CoreAudioTypes.h";
    /// Apple's AIFF writer puts the same in `CHAN`, measured). `unknown` when it is shorter than
    /// its own count says or lists more channels than a reader gives. Whether Apple takes it, and
    /// for how many channels, is `resolved(channels:)`'s check.
    static func chunk(_ b: [UInt8]) -> EngineChannelLayout {
        guard b.count >= 12 else { return .unknown }
        func big32(_ at: Int) -> UInt32 { b[at..<at + 4].reduce(0) { $0 << 8 | UInt32($1) } }
        let tag = big32(0)
        switch tag {
        case kAudioChannelLayoutTag_UseChannelBitmap: return .bitmap(big32(4))
        case kAudioChannelLayoutTag_UseChannelDescriptions:
            let count = Int(big32(8))
            let stride = 20
            guard (1...largestChannelCount).contains(count), b.count >= 12 + count * stride else { return .unknown }
            let labels = (0..<count).map { big32(12 + $0 * stride) }
            return Self.listed(labels)
        default: return .tag(tag)
        }
    }

    /// The layout Apple's converter says its output has (`kAudioConverterOutputChannelLayout`),
    /// `unknown` when it says none or more than a few descriptions.
    static func converterOutput(_ converter: AudioConverterRef) -> EngineChannelLayout {
        var size: UInt32 = 0
        guard AudioConverterGetPropertyInfo(converter, kAudioConverterOutputChannelLayout, &size, nil) == noErr,
              Int(size) >= descriptionsOffset, Int(size) <= descriptionsOffset + 64 * MemoryLayout<AudioChannelDescription>.stride
        else { return .unknown }
        let memory = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioChannelLayout>.alignment)
        defer { memory.deallocate() }
        guard AudioConverterGetProperty(converter, kAudioConverterOutputChannelLayout, &size, memory) == noErr else { return .unknown }
        return reading(UnsafeRawBufferPointer(start: memory, count: Int(size)))
    }

    /// Core Audio's struct in memory (the device's byte order) as a value; `unknown` when it is
    /// shorter than its count says, or lists more channels than a reader gives.
    static func reading(_ raw: UnsafeRawBufferPointer) -> EngineChannelLayout {
        guard raw.count >= descriptionsOffset else { return .unknown }
        let tag = raw.loadUnaligned(fromByteOffset: 0, as: UInt32.self)
        switch tag {
        case kAudioChannelLayoutTag_UseChannelBitmap: return .bitmap(raw.loadUnaligned(fromByteOffset: 4, as: UInt32.self))
        case kAudioChannelLayoutTag_UseChannelDescriptions:
            let count = Int(raw.loadUnaligned(fromByteOffset: 8, as: UInt32.self))
            let stride = MemoryLayout<AudioChannelDescription>.stride
            guard (1...largestChannelCount).contains(count), raw.count >= descriptionsOffset + count * stride else { return .unknown }
            return listed((0..<count).map { raw.loadUnaligned(fromByteOffset: descriptionsOffset + $0 * stride, as: UInt32.self) })
        default: return .tag(tag)
        }
    }

    /// Labels as a layout; `unknown` when one is placed by its coordinates, which this value
    /// doesn't keep.
    private static func listed(_ labels: [AudioChannelLabel]) -> EngineChannelLayout {
        labels.contains(kAudioChannelLabel_UseCoordinates) ? .unknown : .labels(labels)
    }
}
