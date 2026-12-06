import Foundation

/// The library's container word for a song, read in one place. A server may name a file's
/// container by a list: ffmpeg calls its MP4 reader `mov,mp4,m4a,3gp,3g2,mj2`, and Jellyfin
/// passes that on for some AAC songs. `DirectPlayPolicy`, `EngineReaderKind.forContainer`, the
/// engine's log label and (through the policy) the download source all read the word through
/// here, so a stream and a download of one song agree. Only the codec check decides what the MP4
/// reader takes; a file's extension is never built from a container word (it comes from the
/// bytes received, `AudioFileExtension`).
public enum ContainerWord {
    /// The MP4 family: the words that have the MP4 reader and are played as originals.
    static let mp4Family: Set<String> = ["m4a", "m4b", "mp4", "mov"]
    /// What a list naming the MP4 family stands for.
    static let mp4 = "mp4"

    /// The word to look up: nil when there is none (nil or empty). Lowercased otherwise. A word
    /// with a comma is a list: each part is lowercased and trimmed, and when any part is a word
    /// of the MP4 family the whole list is `mp4`; a list without one stays as it is (a word that
    /// is no direct-play container). A word without a comma is not trimmed or changed.
    public static func canonical(_ word: String?) -> String? {
        guard let word, !word.isEmpty else { return nil }
        let lowered = word.lowercased()
        guard lowered.contains(",") else { return lowered }
        let names = lowered.split(separator: ",").contains { mp4Family.contains($0.trimmingCharacters(in: .whitespaces)) }
        return names ? mp4 : lowered
    }
}
