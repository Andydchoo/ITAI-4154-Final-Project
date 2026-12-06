import Darwin
import Foundation

/// Deterministic synthetic library for the store benchmark (Phase 03). Same seed, same data,
/// on every device and candidate.
struct BenchmarkLibrary: Sendable {
    struct Artist: Sendable { let id: String; let name: String }
    struct Album: Sendable { let id: String; let title: String; let artistID: String; let artistName: String; let year: Int; let dateAdded: Date }
    struct Track: Sendable {
        let id: String
        let title: String
        let artistName: String
        let albumID: String
        let albumTitle: String
        let trackNumber: Int
        let seconds: Double
    }

    /// One server page worth of items, as sync would hand it to the store.
    struct Batch: Sendable {
        var artists: [Artist] = []
        var albums: [Album] = []
        var tracks: [Track] = []
    }

    let artists: [Artist]
    let albums: [Album]
    let tracks: [Track]

    static let batchSize = 500

    init(artistCount: Int = 2_000, albumCount: Int = 5_000, trackCount: Int = 50_000, vocabularyCount: Int = 3_000) {
        var rng = SplitMix64(seed: 0x00F1_4D05_1C)
        let words = Self.vocabulary(&rng, count: vocabularyCount)
        func phrase(_ range: ClosedRange<Int>) -> String {
            (0..<Int.random(in: range, using: &rng)).map { _ in words[Int.random(in: 0..<words.count, using: &rng)] }
                .joined(separator: " ").capitalized
        }
        let artists = (0..<artistCount).map { Artist(id: Self.id("ar", $0), name: phrase(1...3)) }
        let albums = (0..<albumCount).map { index -> Album in
            let artist = artists[Int.random(in: 0..<artists.count, using: &rng)]
            return Album(
                id: Self.id("al", index), title: phrase(1...4), artistID: artist.id, artistName: artist.name,
                year: Int.random(in: 1960...2026, using: &rng),
                dateAdded: Date(timeIntervalSince1970: 1_600_000_000 + Double(index) * 3_600)
            )
        }
        let tracks = (0..<trackCount).map { index -> Track in
            let album = albums[index % albums.count]
            return Track(
                id: Self.id("tr", index), title: phrase(1...5), artistName: album.artistName, albumID: album.id,
                albumTitle: album.title, trackNumber: index / albums.count + 1,
                seconds: Double(Int.random(in: 90...600, using: &rng))
            )
        }
        self.artists = artists
        self.albums = albums
        self.tracks = tracks
    }

    /// Artists and albums first (as sync does), then tracks, in pages of `batchSize`.
    var batches: [Batch] {
        func chunks<T>(_ items: [T]) -> [[T]] {
            stride(from: 0, to: items.count, by: Self.batchSize).map { Array(items[$0..<min($0 + Self.batchSize, items.count)]) }
        }
        return chunks(artists).map { Batch(artists: $0) } + chunks(albums).map { Batch(albums: $0) }
            + chunks(tracks).map { Batch(tracks: $0) }
    }

    /// What a user types, one keystroke at a time: a track title, an artist name, a rare
    /// prefix, a single letter (many matches) and text that matches nothing.
    var typedQueries: [String] {
        func keystrokes(_ text: String) -> [String] {
            (1...min(text.count, 12)).map { String(text.prefix($0)) }
        }
        return keystrokes(tracks[12_345].title) + keystrokes(artists[777].name) + keystrokes("zqxv") + ["s"]
    }

    static func id(_ prefix: String, _ index: Int) -> String {
        // 32 hex characters, like Jellyfin IDs.
        let hex = String(format: "%028x", index)
        return String((prefix.unicodeScalars.map { String(format: "%02x", $0.value) }.joined() + hex).prefix(32))
    }

    private static func vocabulary(_ rng: inout SplitMix64, count: Int) -> [String] {
        let onsets = ["b", "br", "c", "ch", "d", "f", "g", "gl", "h", "j", "k", "l", "m", "n", "p", "r", "s", "st", "t", "v", "w", "z"]
        let vowels = ["a", "e", "i", "o", "u", "ai", "ou", "é", "ü", "ø"]
        let codas = ["", "", "n", "r", "s", "th", "ck", "l", "m"]
        var words = Set<String>()
        while words.count < count {
            let syllables = Int.random(in: 1...3, using: &rng)
            words.insert((0..<syllables).map { _ in
                onsets.randomElement(using: &rng)! + vowels.randomElement(using: &rng)! + codas.randomElement(using: &rng)!
            }.joined())
        }
        return words.sorted()
    }
}

/// Small deterministic PRNG so the dataset is identical everywhere.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

enum Folding {
    /// Case- and diacritic-insensitive form used by the candidates without full-text search.
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

enum Memory {
    /// The process's physical footprint (what Xcode's memory gauge and jetsam use), in MB.
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(task_self_trap(), task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }
}

/// Everything one candidate reports.
struct BenchmarkReport {
    var lines: [String] = []

    mutating func add(_ line: String) { lines.append(line) }

    static func ms(_ duration: Duration) -> String {
        let ms = Double(duration.components.seconds) * 1_000 + Double(duration.components.attoseconds) / 1e15
        return String(format: "%.1f ms", ms)
    }

    static func percentiles(_ samples: [Duration]) -> String {
        let sorted = samples.sorted()
        guard !sorted.isEmpty else { return "n/a" }
        func at(_ p: Double) -> Duration { sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * p))] }
        return "p50 \(ms(at(0.5))), p95 \(ms(at(0.95))), max \(ms(sorted.last!)) (n=\(sorted.count))"
    }
}
