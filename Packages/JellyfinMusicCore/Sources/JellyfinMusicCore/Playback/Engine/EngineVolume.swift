import Foundation

/// A song's own volume (Volume Normalization), applied to its decoded PCM before it is enqueued.
///
/// The renderer has one volume for all it plays, and a change applies at once: it can't give each
/// song its own level from the song's first sample, also at a gapless join. So each song's samples
/// are scaled here instead (Phase 34, decision 3). Attenuation only, `0...1`, as
/// `VolumeNormalization` gives it.
///
/// The PCM is the decoder's (`FLACDecoder`): interleaved signed integers in the device's byte
/// order, 16 bit for 16 bit sources, 32 bit with the sample in the high bits for deeper ones.
enum EngineVolume {
    /// `volume` clamped to `0...1`; NaN or infinite is 1 (unchanged), never silence by accident.
    static func sanitized(_ volume: Float) -> Float {
        guard volume.isFinite else { return 1 }
        return min(max(volume, 0), 1)
    }

    /// `pcm` with every value multiplied by `volume` (sanitized), rounded to the nearest (half away
    /// from zero) and clamped to the format's range. A volume of 1 returns `pcm` itself: the
    /// bytes stay exactly the decoder's and nothing is copied. `bitsPerChannel` other than 16 or
    /// 32 (which the decoder doesn't give) leaves the bytes as they are; so do trailing bytes
    /// short of a whole value.
    static func scaled(_ pcm: Data, bitsPerChannel: Int, by volume: Float) -> Data {
        let volume = sanitized(volume)
        guard volume < 1, bitsPerChannel == 16 || bitsPerChannel == 32 else { return pcm }
        let factor = Double(volume)
        var scaled = pcm
        scaled.withUnsafeMutableBytes { raw in
            if bitsPerChannel == 16 {
                for offset in stride(from: 0, to: raw.count - 1, by: 2) {
                    let value = raw.loadUnaligned(fromByteOffset: offset, as: Int16.self)
                    raw.storeBytes(of: scale(value, by: factor), toByteOffset: offset, as: Int16.self)
                }
            } else {
                for offset in stride(from: 0, to: raw.count - 3, by: 4) {
                    let value = raw.loadUnaligned(fromByteOffset: offset, as: Int32.self)
                    raw.storeBytes(of: scale(value, by: factor), toByteOffset: offset, as: Int32.self)
                }
            }
        }
        return scaled
    }

    /// One value. A `Double` holds every `Int32` exactly, so only the rounding is inexact.
    static func scale<Value: FixedWidthInteger & SignedInteger>(_ value: Value, by factor: Double) -> Value {
        let product = (Double(value) * factor).rounded()
        if product >= Double(Value.max) { return .max }
        if product <= Double(Value.min) { return .min }
        return Value(product)
    }
}
