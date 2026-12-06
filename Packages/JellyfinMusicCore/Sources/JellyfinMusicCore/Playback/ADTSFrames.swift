import Foundation

/// ADTS AAC frames, the format of Jellyfin's `stream.aac` transcode (the only transcode the app
/// streams). Each frame starts with a 7-byte header (9 with a CRC) that gives its length in
/// bytes and its sample rate; each raw data block in it holds 1024 samples.
enum ADTSFrames {
    static let sampleRates = [96_000, 88_200, 64_000, 48_000, 44_100, 32_000, 24_000, 22_050, 16_000, 12_000, 11_025, 8_000, 7_350]
}
