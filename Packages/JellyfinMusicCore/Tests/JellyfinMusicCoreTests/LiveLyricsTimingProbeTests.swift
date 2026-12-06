import Foundation
import Testing
@testable import JellyfinMusicCore

/// Phase 19: do the server's lyrics carry word timings, and how long are their lines? Reads
/// every song the server flags `HasLyrics`, through the same `GET /Audio/{id}/Lyrics` the app
/// uses (SDK 3.3.0 `LyricDto { Lyrics: [LyricLine { Text, Start, Cues: [LyricLineCue] }],
/// Metadata }`). **Only `GET` requests** (plus the sign-in and sign-out every live probe
/// does). It prints counts and durations, never titles, lyrics, IDs, tokens or host names.
///
/// Opt-in: `FINMUSIC_LYRICS_TIMING_PROBE=1 LIVE_FILTER=LiveLyricsTimingProbeTests scripts/test-live.sh`.
@Suite("Live lyrics timing probe", .serialized,
       .enabled(if: LiveEnvironment.env["FINMUSIC_LYRICS_TIMING_PROBE"] == "1" && LiveEnvironment.isConfigured))
struct LiveLyricsTimingProbeTests {
    @Test func wordTimingsAndLineLengths() async throws {
        let alias = try LiveEnvironment.alias(try #require(LiveEnvironment.url))
        let api = LiveEnvironment.api(deviceID: "finmusic-live-lyrics-timing-probe")
        let grant = try await api.authenticate(
            at: alias, username: try #require(LiveEnvironment.user), password: try #require(LiveEnvironment.password)
        )
        do {
            try await probe(api: api, alias: alias, token: grant.token, userID: grant.user.id)
        } catch {
            try? await api.logout(at: alias, token: grant.token)
            throw error
        }
        try await api.logout(at: alias, token: grant.token)
    }

    private func probe(api: JellyfinAPI, alias: ServerAlias, token: String, userID: String) async throws {
        func get(_ path: String, _ query: [String: String]) async throws -> (Data, Int) {
            var request = try api.authorizedRequest(alias, path: path, token: token)
            request.url?.append(queryItems: (query.merging(["userId": userID]) { $1 }).map { URLQueryItem(name: $0.key, value: $0.value) })
            let (data, response) = try await api.transport.send(request)
            return (data, response.statusCode)
        }

        var songs: [[String: Any]] = []
        var total = 0
        repeat {
            let (data, status) = try await get("Items", [
                "IncludeItemTypes": "Audio", "Recursive": "true", "StartIndex": String(songs.count), "Limit": "500",
                "SortBy": "SortName", "EnableImages": "false", "EnableUserData": "false",
            ])
            try #require(status == 200)
            let page = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            let items = page["Items"] as? [[String: Any]] ?? []
            total = page["TotalRecordCount"] as? Int ?? 0
            songs += items
            if items.isEmpty { break }
        } while songs.count < total
        let flagged = songs.compactMap { $0["HasLyrics"] as? Bool == true ? $0["Id"] as? String : nil }
        print("LIVE: songs=\(songs.count) HasLyrics=\(flagged.count)")

        var statuses: [Int: Int] = [:]
        var synced = 0, plain = 0, songsWithCues = 0, linesWithCues = 0, songsWithWordTags = 0, songsTimestampsAsText = 0
        var metadataSynced: [String: Int] = [:]
        var decodedSynced = 0, decodedWordTimed = 0
        var lineSeconds: [Double] = [], charactersPerSecond: [Double] = [], breaks = 0, timedLines = 0
        for id in flagged {
            let (data, status) = try await get("Audio/\(id)/Lyrics", [:])
            statuses[status, default: 0] += 1
            guard status == 200, let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let lines = object["Lyrics"] as? [[String: Any]] ?? []
            let texts = lines.map { $0["Text"] as? String ?? "" }
            if lines.contains(where: { $0["Start"] != nil }) { synced += 1 } else { plain += 1 }
            let cued = lines.count { ($0["Cues"] as? [Any])?.isEmpty == false }
            linesWithCues += cued
            if cued > 0 { songsWithCues += 1 }
            // Enhanced LRC word tags the server left in the text instead of turning into cues.
            if texts.contains(where: { $0.range(of: #"<\d{1,3}:\d{1,2}([.:]\d{1,3})?>"#, options: .regularExpression) != nil }) {
                songsWithWordTags += 1
            }
            if texts.contains(where: { $0.range(of: #"^\[\d+:\d"#, options: .regularExpression) != nil }) { songsTimestampsAsText += 1 }
            let isSynced = (object["Metadata"] as? [String: Any])?["IsSynced"].map { "\($0)" } ?? "absent"
            metadataSynced[isSynced, default: 0] += 1

            // What the app makes of it, and how long its lines last (the time to the next line).
            guard let lyrics = ServerLyrics.decode(data), lyrics.isSynced else { continue }
            decodedSynced += 1
            if lyrics.lines.contains(where: { $0.words != nil }) { decodedWordTimed += 1 }
            for (index, line) in lyrics.lines.enumerated() {
                guard index + 1 < lyrics.lines.count, let start = line.time, let next = lyrics.lines[index + 1].time else { continue }
                if line.text.isEmpty { breaks += 1; continue }
                timedLines += 1
                let seconds = next - start
                lineSeconds.append(seconds)
                if seconds > 0 { charactersPerSecond.append(Double(line.text.count) / seconds) }
            }
        }
        print("LIVE: lyrics statuses=\(statuses.sorted { $0.key < $1.key }) synced=\(synced) plain=\(plain) withCues=\(songsWithCues) (lines \(linesWithCues)) wordTagsInText=\(songsWithWordTags) timestampsAsText=\(songsTimestampsAsText) Metadata.IsSynced=\(metadataSynced.sorted { $0.key < $1.key })")
        print("LIVE: app decode synced=\(decodedSynced) withWordTimings=\(decodedWordTimed)")

        func percentiles(_ values: [Double]) -> String {
            let sorted = values.sorted()
            guard !sorted.isEmpty else { return "none" }
            func at(_ p: Double) -> String { String(format: "%.2f", sorted[min(Int(Double(sorted.count - 1) * p), sorted.count - 1)]) }
            return "p10=\(at(0.1)) median=\(at(0.5)) p90=\(at(0.9)) max=\(at(1))"
        }
        print("LIVE: sung lines=\(timedLines) breaks=\(breaks); seconds to the next line \(percentiles(lineSeconds)); under 1 s=\(lineSeconds.count { $0 < 1 }) over 8 s=\(lineSeconds.count { $0 > 8 }) over 15 s=\(lineSeconds.count { $0 > 15 })")
        print("LIVE: characters per second over the line's whole time \(percentiles(charactersPerSecond))")
        let slower = [1.5, 2, 3, 4].map { pace in "<\(pace)/s=\(charactersPerSecond.count { $0 < pace })" }
        print("LIVE: lines slower than a pace: \(slower.joined(separator: " ")) of \(charactersPerSecond.count)")

        let (data, status) = try await get("Libraries/AvailableOptions", ["libraryContentType": "music", "isNewLibrary": "false"])
        if status == 200, let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let fetchers = (object["LyricFetchers"] as? [[String: Any]] ?? []).compactMap { $0["Name"] as? String }.sorted()
            print("LIVE: lyric fetchers=\(fetchers)")
        } else {
            print("LIVE: /Libraries/AvailableOptions → HTTP \(status)")
        }
    }
}

/// Phase 19 round 1 (user decision 2026-11-03, "Check LRCLIB first"): how many of the server's
/// synced songs have word timings on LRCLIB, and are LRCLIB's line times the server's? Reads the
/// songs and their server lyrics with `GET` only (as above), then sends LRCLIB the app's own
/// query (`LRCLIBClient.request(for:)`: title, artist, album, rounded duration) for up to
/// `sample` synced songs spread over the library, one at a time, 1.5 s apart; on 429/503 it
/// waits `Retry-After` (plus jitter) and asks again, giving up after 3 minutes of waits. LRCLIB `/api/get` fields read: `hasWordSync`, `syncedLyrics`, `lyricsfile`.
/// It prints counts, field names and YAML key names, never titles, lyrics or the contact.
///
/// Opt-in: `FINMUSIC_LRCLIB_WORD_PROBE=1 LIVE_FILTER=LiveLRCLIBWordTimingProbeTests scripts/test-live.sh`.
/// The User-Agent contact is `FINMUSIC_PROVIDER_CONTACT` when the environment has it.
@Suite("Live LRCLIB word timing probe", .serialized,
       .enabled(if: LiveEnvironment.env["FINMUSIC_LRCLIB_WORD_PROBE"] == "1" && LiveEnvironment.isConfigured))
struct LiveLRCLIBWordTimingProbeTests {
    static let sample = 40

    @Test func wordTimingCoverage() async throws {
        let alias = try LiveEnvironment.alias(try #require(LiveEnvironment.url))
        let api = LiveEnvironment.api(deviceID: "finmusic-live-lrclib-word-probe")
        let grant = try await api.authenticate(
            at: alias, username: try #require(LiveEnvironment.user), password: try #require(LiveEnvironment.password)
        )
        var picked: [(query: LyricsQuery, lines: [Lyrics.Line])] = []
        do {
            picked = try await syncedSongs(api: api, alias: alias, token: grant.token, userID: grant.user.id)
        } catch {
            try? await api.logout(at: alias, token: grant.token)
            throw error
        }
        try await api.logout(at: alias, token: grant.token)
        try await askLRCLIB(about: picked)
    }

    /// Up to `sample` songs whose server lyrics are synced, evenly spread over the songs the
    /// server flags `HasLyrics` (sorted by name), mapped to `Track` as the library sync does.
    private func syncedSongs(api: JellyfinAPI, alias: ServerAlias, token: String, userID: String) async throws
        -> [(query: LyricsQuery, lines: [Lyrics.Line])] {
        func get(_ path: String, _ query: [String: String]) async throws -> (Data, Int) {
            var request = try api.authorizedRequest(alias, path: path, token: token)
            request.url?.append(queryItems: (query.merging(["userId": userID]) { $1 }).map { URLQueryItem(name: $0.key, value: $0.value) })
            let (data, response) = try await api.transport.send(request)
            return (data, response.statusCode)
        }

        var tracks: [Track] = []
        var read = 0, total = 0
        repeat {
            let (data, status) = try await get("Items", [
                "IncludeItemTypes": "Audio", "Recursive": "true", "StartIndex": String(read), "Limit": "500",
                "SortBy": "SortName", "Fields": "SortName", "EnableImages": "false", "EnableUserData": "false",
            ])
            try #require(status == 200)
            let page = try JellyfinDecoding.makeDecoder().decode(ItemsResponseDTO.self, from: data)
            let raw = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["Items"] as? [[String: Any]] ?? []
            let flagged = Set(raw.compactMap { $0["HasLyrics"] as? Bool == true ? $0["Id"] as? String : nil })
            tracks += page.items.filter { flagged.contains($0.id) }.map(\.trackRecord).map {
                Track(id: $0.id, title: $0.title, artistName: $0.artistName, albumID: $0.albumID, albumTitle: $0.albumTitle,
                      trackNumber: nil, discNumber: nil, duration: $0.duration.map { .seconds($0) })
            }
            total = page.totalRecordCount ?? 0
            read += raw.count
            if raw.isEmpty { break }
        } while read < total

        let step = max(tracks.count / Self.sample, 1)
        var picked: [(query: LyricsQuery, lines: [Lyrics.Line])] = []
        var checked = 0
        for index in (0..<step).flatMap({ stride(from: $0, to: tracks.count, by: step) }) where picked.count < Self.sample {
            checked += 1
            let (data, status) = try await get("Audio/\(tracks[index].id)/Lyrics", [:])
            guard status == 200, let lyrics = ServerLyrics.decode(data), lyrics.isSynced,
                  let query = LyricsQuery(track: tracks[index]) else { continue }
            picked.append((query, lyrics.lines))
        }
        print("LIVE: HasLyrics songs=\(tracks.count) checked=\(checked) synced picked=\(picked.count)")
        return picked
    }

    private func askLRCLIB(about picked: [(query: LyricsQuery, lines: [Lyrics.Line])]) async throws {
        let contact = LiveEnvironment.env["FINMUSIC_PROVIDER_CONTACT"].flatMap { $0.isEmpty ? nil : $0 }
        let client = LRCLIBClient(transport: URLSessionTransport(), appVersion: "probe", contact: contact ?? "")
        let transport = URLSessionTransport()
        print("LIVE: LRCLIB contact \(contact == nil ? "absent (app name only)" : "set")")

        var statuses: [Int: Int] = [:]
        var fields: Set<String> = [], keys: [String: Int] = [:]
        var found = 0, wordSync = 0, withFile = 0, fileWithWords = 0, wordSyncWithoutWords = 0, synced = 0
        var same = 0, shifted: [Double] = [], otherCount = 0, different = 0
        var waited: [String] = [], waitedTotal = 0.0, stopped = false
        songs: for (n, song) in picked.enumerated() {
            var request = client.request(for: song.query)
            if contact == nil { request.setValue("FinMusic/probe (word-timing probe)", forHTTPHeaderField: "User-Agent") }
            var data = Data(), response: HTTPURLResponse
            repeat {
                try await Task.sleep(for: .milliseconds(n == 0 && waited.isEmpty ? 0 : 1500))
                (data, response) = try await transport.send(request)
                statuses[response.statusCode, default: 0] += 1
                guard [429, 503].contains(response.statusCode) else { break }
                // As LRCLIB asks: wait `Retry-After` plus jitter, then the same song again;
                // give up after 3 minutes of waiting in all.
                let header = response.value(forHTTPHeaderField: "Retry-After")
                let seconds = header.flatMap(Double.init) ?? (response.statusCode == 429 ? 60 : 5)
                waited.append("\(response.statusCode)@\(n + 1):\(header ?? "none")")
                waitedTotal += seconds
                if waitedTotal > 180 { stopped = true; break songs }
                try await Task.sleep(for: .seconds(seconds * Double.random(in: 1...1.3)))
            } while true
            guard response.statusCode == 200, let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            found += 1
            fields.formUnion(record.keys)
            let hasWordSync = record["hasWordSync"] as? Bool == true
            if hasWordSync { wordSync += 1 }
            if let file = record["lyricsfile"] as? String, !file.isEmpty {
                withFile += 1
                let lines = file.split(separator: "\n")
                if lines.contains(where: { $0.range(of: #"^\s*(-\s*)?words:"#, options: .regularExpression) != nil }) {
                    fileWithWords += 1
                } else if hasWordSync {
                    wordSyncWithoutWords += 1
                }
                // YAML key names (lowercase ASCII identifiers only, so no lyric text gets printed).
                let names = Set(lines.compactMap { line -> String? in
                    guard let range = line.range(of: #"^\s*(-\s*)?[a-z][a-zA-Z_]{0,19}:"#, options: .regularExpression) else { return nil }
                    return line[range].trimmingCharacters(in: CharacterSet(charactersIn: " -:"))
                })
                for name in names { keys[name, default: 0] += 1 }
            }

            // LRCLIB's line times against the server's, sung lines in order.
            guard let text = record["syncedLyrics"] as? String, case let theirs = LRCParser.parse(text, source: .lrclib), theirs.isSynced
            else { continue }
            synced += 1
            let ours = song.lines.filter { !$0.text.isEmpty }.compactMap(\.time)
            let other = theirs.lines.filter { !$0.text.isEmpty }.compactMap(\.time)
            guard ours.count == other.count, !ours.isEmpty else { otherCount += 1; continue }
            let offsets = zip(other, ours).map { $0 - $1 }
            if offsets.allSatisfy({ abs($0) <= 0.05 }) {
                same += 1
            } else if let low = offsets.min(), let high = offsets.max(), high - low <= 0.1 {
                shifted.append(offsets.sorted()[offsets.count / 2])
            } else {
                different += 1
            }
        }
        print("LIVE: LRCLIB waits (status@song:Retry-After)=\(waited) \(stopped ? "stopped after 3 min of waits" : "finished") songs asked=\(picked.count)")
        print("LIVE: LRCLIB statuses=\(statuses.sorted { $0.key < $1.key }) found=\(found) syncedLyrics=\(synced) hasWordSync=\(wordSync) lyricsfile=\(withFile) lyricsfileWithWords=\(fileWithWords) hasWordSyncButNoWords=\(wordSyncWithoutWords)")
        print("LIVE: LRCLIB fields=\(fields.sorted())")
        print("LIVE: lyricsfile keys (files)=\(keys.filter { $0.value >= 2 }.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" })")
        print("LIVE: LRCLIB line times vs the server's: same=\(same) shifted=\(shifted.count) \(shifted.map { String(format: "%+.2f", $0) }) otherLineCount=\(otherCount) different=\(different)")
    }
}
