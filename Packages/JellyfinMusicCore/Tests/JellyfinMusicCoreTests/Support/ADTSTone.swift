import AudioToolbox
import AVFoundation
import Foundation

/// A tone as progressive ADTS AAC at 128 kbit/s (what Jellyfin's `stream.aac` transcode
/// sends), written with Core Audio.
enum ADTSTone {
    static func write(seconds: Double, to url: URL, sampleRate: Double = 44_100) throws -> Data {
        var client = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0
        )
        var aac = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 0, mBytesPerPacket: 0,
            mFramesPerPacket: 1024, mBytesPerFrame: 0, mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0
        )
        var file: ExtAudioFileRef?
        var status = ExtAudioFileCreateWithURL(url as CFURL, kAudioFileAAC_ADTSType, &aac, nil, AudioFileFlags.eraseFile.rawValue, &file)
        guard status == noErr, let file else { throw NSError(domain: "ADTSTone", code: Int(status)) }
        var disposed = false
        defer { if !disposed { ExtAudioFileDispose(file) } }
        status = ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout.size(ofValue: client)), &client)
        guard status == noErr else { throw NSError(domain: "ADTSTone", code: Int(status)) }
        var converter: AudioConverterRef?
        var size = UInt32(MemoryLayout<AudioConverterRef?>.size)
        if ExtAudioFileGetProperty(file, kExtAudioFileProperty_AudioConverter, &size, &converter) == noErr, let converter {
            var bitRate: UInt32 = 128_000
            _ = AudioConverterSetProperty(converter, kAudioConverterEncodeBitRate, UInt32(MemoryLayout<UInt32>.size), &bitRate)
            // Applies the converter change (Core Audio asks for the config to be set again).
            var none: CFPropertyList?
            _ = withUnsafeMutablePointer(to: &none) {
                ExtAudioFileSetProperty(file, kExtAudioFileProperty_ConverterConfig, UInt32(MemoryLayout<CFPropertyList?>.size), $0)
            }
        }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)
        else { throw NSError(domain: "ADTSTone", code: -1) }
        let frames = AVAudioFrameCount(seconds * sampleRate)
        var written: AVAudioFrameCount = 0
        while written < frames {
            let count = min(4096, frames - written)
            buffer.frameLength = count
            for channel in 0..<2 {
                let samples = buffer.floatChannelData![channel]
                for frame in 0..<Int(count) {
                    let t = Double(Int(written) + frame) / sampleRate
                    samples[frame] = Float(0.25 * sin(2 * .pi * 441 * t) + 0.1 * sin(2 * .pi * 3 * t) * sin(2 * .pi * 1234 * t))
                }
            }
            status = ExtAudioFileWrite(file, count, buffer.audioBufferList)
            guard status == noErr else { throw NSError(domain: "ADTSTone", code: Int(status)) }
            written += count
        }
        // Disposing flushes the file; read it only after that.
        ExtAudioFileDispose(file)
        disposed = true
        return try Data(contentsOf: url)
    }
}
