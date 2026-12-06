import AVFoundation
import Foundation
import ImageIO
import Testing
@testable import JellyfinMusicCore

/// Read-only probes of the library's media against the real server, run by
/// `scripts/test-live.sh`: the per-song fields and the format mix, what each MP3 says about its
/// encoder delay, the silence at an album's song edges, and the player's artwork path. They print
/// only field names, formats, counts, numbers and status codes, never titles, IDs, host names or
/// tokens. Each signs in and out its own session. (Kept from the playback probe of Phase 04 when
/// its probes of Apple's player went at Phase 36's increment 6.)
@Suite("Live media probe", .serialized, .enabled(if: LiveEnvironment.isConfigured, "JF_TEST_* not set"))
struct LiveMediaProbeTests {
    @Test func mediaFields() async throws {
        let alias = try LiveEnvironment.alias(try #require(LiveEnvironment.url))
        let api = LiveEnvironment.api(deviceID: "finmusic-live-playback-probe")
        let grant = try await api.authenticate(
            at: alias, username: try #require(LiveEnvironment.user), password: try #require(LiveEnvironment.password)
        )
        let probe = Probe(api: api, alias: alias, token: grant.token, userID: grant.user.id)
        do {
            try await mediaFieldCoverage(probe)
        } catch {
            try? await api.logout(at: alias, token: grant.token)
            throw error
        }
        try await api.logout(at: alias, token: grant.token)
    }

    /// Phase 13: what every MP3 in the library says about its encoder delay and padding.
    /// Read-only: per song, a ranged GET for the ID3v2 header (10 bytes), then one for the
    /// first 16 KB after the ID3 tag. Prints only numbers and encoder names. Opt-in:
    /// `FINMUSIC_GAPLESS=1`.
    @Test(.enabled(if: LiveEnvironment.env["FINMUSIC_GAPLESS"] == "1"))
    func mp3GaplessTags() async throws {
        let alias = try LiveEnvironment.alias(try #require(LiveEnvironment.url))
        let api = LiveEnvironment.api(deviceID: "finmusic-live-mp3-probe")
        let grant = try await api.authenticate(
            at: alias, username: try #require(LiveEnvironment.user), password: try #require(LiveEnvironment.password)
        )
        let probe = Probe(api: api, alias: alias, token: grant.token, userID: grant.user.id)
        do {
            let page = try await probe.get("Items", [
                "IncludeItemTypes": "Audio", "Recursive": "true", "SortBy": "Album,ParentIndexNumber,IndexNumber",
                "SortOrder": "Ascending", "EnableUserData": "false", "EnableImages": "false",
            ])
            let songs = page.items.filter { ($0["Container"] as? String)?.lowercased() == "mp3" }
            var kinds: [String: Int] = [:]
            for (index, item) in songs.enumerated() {
                guard let id = item["Id"] as? String else { continue }
                let path = "Audio/\(id)/stream"
                let head = try await probe.fetch(path, ["static": "true"], range: "bytes=0-9", maxBytes: 10).prefix
                let bytes = [UInt8](head)
                var tagSize = 0
                if bytes.count == 10, bytes[0] == 0x49, bytes[1] == 0x44, bytes[2] == 0x33 {
                    tagSize = 10 + ((Int(bytes[6]) << 21) | (Int(bytes[7]) << 14) | (Int(bytes[8]) << 7) | Int(bytes[9]))
                        + (bytes[5] & 0x10 != 0 ? 10 : 0)
                }
                let audio = try await probe.fetch(
                    path, ["static": "true"], range: "bytes=\(tagSize)-\(tagSize + 16_383)", maxBytes: 16_384
                ).prefix
                let info = MP3GaplessInfo.read(audio)
                let seconds = (item["RunTimeTicks"] as? Int64).map { Double($0) / 10_000_000 }
                let kind = info.map { "\($0.tag?.rawValue ?? "no frame tag") / \($0.encoder ?? "no encoder tag")" } ?? "no MPEG frame"
                kinds[kind, default: 0] += 1
                var line = "LIVE: MP3 \(index + 1)/\(songs.count): ID3 \(tagSize) B; \(info?.summary ?? "no MPEG frame found")"
                if let exact = info?.exactSeconds, let seconds {
                    line += String(format: "; server %.3f s (exact − server %+.1f ms)", seconds, (exact - seconds) * 1000)
                } else if let seconds {
                    line += String(format: "; server %.3f s", seconds)
                }
                // For telling the user which album to listen to (P13-1); never in committed docs.
                if LiveEnvironment.env["FINMUSIC_SHOW_UNTAGGED_ALBUMS"] == "1", info?.encoder == nil {
                    line += "; album: \(item["Album"] as? String ?? "?")"
                }
                print(line)
            }
            print("LIVE: MP3 tag kinds: \(kinds.sorted { $0.key < $1.key }.map { "\($0.key) ×\($0.value)" }.joined(separator: ", "))")
        } catch {
            try? await api.logout(at: alias, token: grant.token)
            throw error
        }
        try await api.logout(at: alias, token: grant.token)
    }

    /// Phase 13 (P13-1, a pause of up to 1 s between songs): how much silence each song of
    /// one album has at its start and end, in the file itself. Read-only: GETs of the
    /// original files into a temporary folder, deleted afterwards. Prints only track numbers,
    /// lengths, encoder tags and silence. Opt-in: `FINMUSIC_SILENCE_ALBUM=<part of the
    /// album's title>`.
    @Test(.enabled(if: LiveEnvironment.env["FINMUSIC_SILENCE_ALBUM"] != nil))
    func albumEdgeSilence() async throws {
        let query = try #require(LiveEnvironment.env["FINMUSIC_SILENCE_ALBUM"]).lowercased()
        let alias = try LiveEnvironment.alias(try #require(LiveEnvironment.url))
        let api = LiveEnvironment.api(deviceID: "finmusic-live-silence-probe")
        let grant = try await api.authenticate(
            at: alias, username: try #require(LiveEnvironment.user), password: try #require(LiveEnvironment.password)
        )
        let probe = Probe(api: api, alias: alias, token: grant.token, userID: grant.user.id)
        let directory = FileManager.default.temporaryDirectory.appending(path: "FinMusicSilence-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let page = try await probe.get("Items", [
                "IncludeItemTypes": "Audio", "Recursive": "true", "SortBy": "Album,ParentIndexNumber,IndexNumber",
                "SortOrder": "Ascending", "EnableUserData": "false", "EnableImages": "false",
            ])
            let songs = page.items.filter { (($0["Album"] as? String) ?? "").lowercased().contains(query) }
            print("LIVE: silence probe: \(songs.count) songs match")
            var previousEnd: Double?
            for item in songs {
                guard let id = item["Id"] as? String else { continue }
                var request = try api.authorizedRequest(alias, path: "Audio/\(id)/stream", token: grant.token)
                request.url?.append(queryItems: [URLQueryItem(name: "static", value: "true")])
                request.timeoutInterval = 60
                let (downloaded, response) = try await URLSession.shared.download(for: request)
                let file = directory.appending(path: "\(UUID().uuidString).\((item["Container"] as? String) ?? "audio")")
                try FileManager.default.moveItem(at: downloaded, to: file)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                let tags = (item["Container"] as? String)?.lowercased() == "mp3"
                    ? (MP3GaplessInfo.read(try Data(contentsOf: file))?.summary ?? "no MPEG frame") : "–"
                let edges = try Self.edgeSilence(file)
                let number = String(format: "disc %d track %d", item["ParentIndexNumber"] as? Int ?? 1, item["IndexNumber"] as? Int ?? 0)
                var line = String(format: "LIVE: %@ (%@, HTTP %d): %.3f s; silence at the start %.0f ms (−40 dB: %.0f ms), at the end %.0f ms (−40 dB: %.0f ms)",
                                  number, (item["Container"] as? String) ?? "?", status, edges.seconds,
                                  edges.start60 * 1000, edges.start40 * 1000, edges.end60 * 1000, edges.end40 * 1000)
                if let previousEnd {
                    line += String(format: "; with the previous song's end: %.0f ms (−40 dB: %.0f ms)",
                                   (previousEnd + edges.start60) * 1000, (previousEnd + edges.start40) * 1000)
                }
                print(line + "; \(tags)")
                previousEnd = edges.end60
                try? FileManager.default.removeItem(at: file)
            }
        } catch {
            try? await api.logout(at: alias, token: grant.token)
            throw error
        }
        try await api.logout(at: alias, token: grant.token)
    }

    /// Seconds of the decoded audio before the first and after the last sample above −60 dBFS
    /// and above −40 dBFS (any channel), and the decoded length.
    static func edgeSilence(_ url: URL) throws -> (seconds: Double, start60: Double, end60: Double, start40: Double, end40: Double) {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let rate = format.sampleRate
        let thresholds: [Float] = [0.001, 0.01]
        var first: [Int64?] = [nil, nil]
        var last: [Int64?] = [nil, nil]
        let capacity: AVAudioFrameCount = 65_536
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity))
        var position: Int64 = 0
        while file.framePosition < file.length {
            try file.read(into: buffer, frameCount: capacity)
            let frames = Int(buffer.frameLength)
            guard frames > 0, let data = buffer.floatChannelData else { break }
            for frame in 0..<frames {
                var peak: Float = 0
                for channel in 0..<Int(format.channelCount) { peak = max(peak, abs(data[channel][frame])) }
                for (index, threshold) in thresholds.enumerated() where peak > threshold {
                    if first[index] == nil { first[index] = position + Int64(frame) }
                    last[index] = position + Int64(frame)
                }
            }
            position += Int64(frames)
        }
        let total = Double(position)
        func start(_ index: Int) -> Double { Double(first[index] ?? position) / rate }
        func end(_ index: Int) -> Double { (total - Double((last[index] ?? -1) + 1)) / rate }
        return (total / rate, start(0), end(0), start(1), end(1))
    }

    /// The player's artwork path against the real server: sync into a temporary store, read
    /// songs back as the app does, then ask the account's stream client for their artwork.
    /// Prints status codes, content types, sizes and whether the bytes decode as an image.
    @Test @MainActor func artworkThroughTheStreamClient() async throws {
        let directory = try TemporaryDirectory()
        let accounts = try ServerAccounts(transport: URLSessionTransport(), secrets: InMemorySecretStore(),
                                          profiles: InMemoryProfileStore(), device: "FinMusic live artwork test", appVersion: "0.0")
        let server = try await accounts.discover(address: try #require(LiveEnvironment.url), allowsInsecureHTTP: true)
        let profile = try await accounts.signIn(
            to: server, username: try #require(LiveEnvironment.user), password: try #require(LiveEnvironment.password)
        )
        do {
            let connection = try await accounts.connect(serverID: profile.id)
            let scope = LibraryScope(serverID: connection.serverID, userID: connection.user.id)
            let store = try LibraryStore.open(scope, in: directory.location)
            _ = await LibrarySync(store: store).sync(.incremental, client: try await accounts.libraryClient(for: connection))
            let songs = try await store.reader.songs(offset: 0, limit: 2_000)
            var seenAlbums = Set<String>()
            let sample = songs.filter { $0.imageTag != nil && seenAlbums.insert($0.albumID ?? $0.id).inserted }.prefix(8)
            try #require(!sample.isEmpty)

            let client = try #require(try await accounts.streamClient(for: connection) as? JellyfinStreamClient)
            var decoded = 0
            for track in sample {
                let data = try await client.artwork(for: track, size: .header)
                // The same request, to see the status the client hides behind nil.
                let artwork = try #require(ArtworkRequest(serverID: client.serverIdentifier, itemID: track.albumID ?? track.id,
                                                          tag: track.imageTag, size: .header))
                var request = try client.api.authorizedRequest(client.alias, path: "x", token: client.token)
                request.url = artwork.url(on: client.alias.url)
                request.setValue("image/*", forHTTPHeaderField: "Accept")
                let (raw, response) = try await client.api.transport.send(request)
                let image = data.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
                if image != nil { decoded += 1 }
                print("LIVE: artwork \(track.albumID == nil ? "song" : "album") item: client \(data.map { "\($0.count) B" } ?? "nil"), decodes \(image.map { "\($0.width)x\($0.height)" } ?? "no"); raw status \(response.statusCode), \(response.value(forHTTPHeaderField: "Content-Type") ?? "-"), \(raw.count) B")
            }
            print("LIVE: artwork decoded for \(decoded)/\(sample.count) albums")
            #expect(decoded == sample.count)

            // The app's path above the client: the account model as the coordinator's source.
            let model = AccountsModel(accounts: accounts)
            await model.start()
            let coordinator = PlaybackCoordinator(engine: FakePlayerEngine(), sources: model, store: nil)
            await coordinator.activate(scope: model.libraryScope)
            let viaCoordinatorBeforePlay = await coordinator.artwork(for: sample[sample.startIndex], size: .header)
            coordinator.play(Array(sample))
            let viaCoordinator = await coordinator.artwork(for: sample[sample.startIndex], size: .header)
            print("LIVE: artwork via the coordinator: scope \(model.libraryScope == scope ? "matches" : "differs"), before play \(viaCoordinatorBeforePlay.map { "\($0.count) B" } ?? "nil"), while playing \(viaCoordinator.map { "\($0.count) B" } ?? "nil")")
            #expect(viaCoordinatorBeforePlay != nil && viaCoordinator != nil)
        } catch {
            try? await accounts.signOut(serverID: profile.id, evenIfUnreachable: true)
            throw error
        }
        try await accounts.signOut(serverID: profile.id)
    }

    // MARK: - Media fields

    /// Which per-song fields exist, what they cost per item, and the format mix of the library.
    private func mediaFieldCoverage(_ probe: Probe) async throws {
        let base: [String: String] = [
            "IncludeItemTypes": "Audio", "Recursive": "true", "Limit": "50",
            "SortBy": "DateCreated,SortName", "SortOrder": "Ascending",
            "EnableUserData": "false", "ImageTypeLimit": "1", "EnableImageTypes": "Primary",
        ]
        for fields in ["DateCreated,SortName", "DateCreated,SortName,MediaStreams", "DateCreated,SortName,MediaSources"] {
            var query = base
            query["Fields"] = fields
            let page = try await probe.get("Items", query)
            print("LIVE: Audio Fields=\(fields) bytesPerItem=\(page.bytes / max(page.items.count, 1)) keys=\(page.keys)")
            if fields.hasSuffix("MediaSources"), let source = (page.items.first?["MediaSources"] as? [[String: Any]])?.first {
                print("LIVE: MediaSources[0] keys=\(source.keys.sorted())")
                if let stream = (source["MediaStreams"] as? [[String: Any]])?.first(where: { $0["Type"] as? String == "Audio" }) {
                    print("LIVE: MediaSources[0].MediaStreams[Audio] keys=\(stream.keys.sorted())")
                }
            }
        }

        var containers: [String: Int] = [:]
        var codecs: [String: Int] = [:]
        var sampleRates: [Int: Int] = [:]
        var bitDepths: [Int: Int] = [:]
        var sourceCounts: [Int: Int] = [:]
        var topLevelContainerMatches = 0
        var normalization = 0
        var albumNormalization = 0
        var either = 0
        var gains: [Double] = []
        var positiveGains = 0
        var total = 0
        var index = 0
        repeat {
            var query = base
            query["Fields"] = "MediaSources"
            query["StartIndex"] = String(index)
            query["Limit"] = "200"
            let page = try await probe.get("Items", query)
            for item in page.items {
                total += 1
                let sources = item["MediaSources"] as? [[String: Any]] ?? []
                sourceCounts[sources.count, default: 0] += 1
                let source = sources.first ?? [:]
                let container = (source["Container"] as? String ?? "nil").lowercased()
                let stream = (source["MediaStreams"] as? [[String: Any]])?.first { $0["Type"] as? String == "Audio" } ?? [:]
                let codec = (stream["Codec"] as? String ?? "nil").lowercased()
                containers[container, default: 0] += 1
                codecs["\(container)/\(codec)", default: 0] += 1
                sampleRates[stream["SampleRate"] as? Int ?? 0, default: 0] += 1
                bitDepths[stream["BitDepth"] as? Int ?? 0, default: 0] += 1
                if (item["Container"] as? String)?.lowercased() == container { topLevelContainerMatches += 1 }
                let gain = item["NormalizationGain"] as? Double
                let albumGain = item["AlbumNormalizationGain"] as? Double
                if let gain {
                    normalization += 1
                    gains.append(gain)
                    if gain > 0 { positiveGains += 1 }
                }
                if albumGain != nil { albumNormalization += 1 }
                if gain != nil || albumGain != nil { either += 1 }
            }
            index += page.items.count
            if page.items.isEmpty { break }
            if index >= page.total { break }
        } while true

        gains.sort()
        let median = gains.isEmpty ? 0 : gains[gains.count / 2]
        print("LIVE: songs=\(total) MediaSources per song=\(sourceCounts.sorted { $0.key < $1.key })")
        print("LIVE: containers=\(containers.sorted { $0.value > $1.value })")
        print("LIVE: container/codec=\(codecs.sorted { $0.value > $1.value })")
        print("LIVE: sampleRates=\(sampleRates.sorted { $0.key < $1.key }) bitDepths=\(bitDepths.sorted { $0.key < $1.key })")
        print("LIVE: top-level Container equals MediaSources[0].Container for \(topLevelContainerMatches)/\(total)")
        print("LIVE: NormalizationGain \(normalization)/\(total), AlbumNormalizationGain \(albumNormalization)/\(total), either \(either)/\(total), positive track gains \(positiveGains)")
        if let low = gains.first, let high = gains.last {
            print("LIVE: NormalizationGain dB min=\(low) median=\(median) max=\(high)")
        }
    }

    // MARK: - Plumbing

    private struct Probe {
        let api: JellyfinAPI
        let alias: ServerAlias
        let token: String
        let userID: String

        struct Page {
            let items: [[String: Any]]
            let total: Int
            let bytes: Int
            var keys: [String] { Set(items.flatMap(\.keys)).sorted() }
        }

        struct Fetch {
            let status: Int
            let headers: [String: String]
            let prefix: Data
            let location: String?

            var summary: String {
                let type = headers["content-type"] ?? "nil"
                let length = headers["content-length"] ?? "nil"
                var text = "status=\(status) type=\(type) length=\(length != "nil") accept-ranges=\(headers["accept-ranges"] ?? "nil") magic=\(Self.magic(prefix)) bytes=\(prefix.count)"
                if let location { text += " location=\(location)" }
                return text
            }

            static func magic(_ data: Data) -> String {
                let bytes = [UInt8](data.prefix(12))
                if bytes.count >= 8, Array(bytes[4..<8]) == Array("ftyp".utf8) { return "mp4-ftyp" }
                if bytes.count >= 4, Array(bytes[0..<4]) == Array("fLaC".utf8) { return "flac" }
                if bytes.count >= 3, Array(bytes[0..<3]) == Array("ID3".utf8) { return "id3" }
                if bytes.count >= 4, Array(bytes[0..<4]) == Array("RIFF".utf8) { return "riff" }
                if bytes.count >= 4, Array(bytes[0..<4]) == Array("FORM".utf8) { return "aiff" }
                if bytes.count >= 4, Array(bytes[0..<4]) == Array("OggS".utf8) { return "ogg" }
                if bytes.count >= 7, Array(bytes[0..<7]) == Array("#EXTM3U".utf8) { return "m3u8" }
                if bytes.count >= 2, bytes[0] == 0xFF, bytes[1] & 0xF0 == 0xF0 { return "adts" }
                if bytes.count >= 2, bytes[0] == 0xFF, bytes[1] & 0xE0 == 0xE0 { return "mpeg-audio" }
                if bytes.count >= 1, bytes[0] == 0x47 { return "mpeg-ts" }
                if bytes.count >= 4, Array(bytes[0..<4]) == Array("caff".utf8) { return "caf" }
                return bytes.isEmpty ? "none" : "other"
            }
        }

        func get(_ path: String, _ query: [String: String]) async throws -> Page {
            var items = query.map { URLQueryItem(name: $0.key, value: $0.value) }
            items.append(URLQueryItem(name: "userId", value: userID))
            var request = try api.authorizedRequest(alias, path: path, token: token)
            request.url?.append(queryItems: items)
            let (data, response) = try await api.transport.send(request)
            try #require(response.statusCode == 200)
            let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            return Page(items: object["Items"] as? [[String: Any]] ?? [], total: object["TotalRecordCount"] as? Int ?? -1, bytes: data.count)
        }

        /// Reads at most `maxBytes` of the response, never follows redirects.
        func fetch(
            _ path: String, _ query: [String: String], authorize: Bool = true, range: String?, maxBytes: Int = 4096
        ) async throws -> Fetch {
            var request = try api.authorizedRequest(alias, path: path, token: authorize ? token : nil)
            if !authorize { request.setValue(nil, forHTTPHeaderField: "Authorization") }
            request.url?.append(queryItems: query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) })
            request.setValue("*/*", forHTTPHeaderField: "Accept")
            if let range { request.setValue(range, forHTTPHeaderField: "Range") }
            request.timeoutInterval = 30
            let session = URLSession(configuration: URLSessionTransport.makeConfiguration())
            defer { session.invalidateAndCancel() }
            let (bytes, response) = try await session.bytes(for: request, delegate: NoRedirects())
            let http = try #require(response as? HTTPURLResponse)
            var prefix = Data()
            if (200..<300).contains(http.statusCode) {
                for try await byte in bytes {
                    prefix.append(byte)
                    if prefix.count >= maxBytes { break }
                }
            }
            bytes.task.cancel()
            var headers: [String: String] = [:]
            for (key, value) in http.allHeaderFields {
                if let key = key as? String, let value = value as? String { headers[key.lowercased()] = value }
            }
            return Fetch(status: http.statusCode, headers: headers, prefix: prefix, location: headers["location"].map(Self.shape))
        }

        /// A redirect target with IDs and values removed: path segments that look like IDs
        /// become `{id}`, and only query names are kept.
        static func shape(_ location: String) -> String {
            guard let components = URLComponents(string: location) else { return "<unparsable>" }
            let path = components.path.split(separator: "/").map { segment in
                segment.count >= 24 && segment.allSatisfy(\.isHexDigit) ? "{id}" : String(segment)
            }.joined(separator: "/")
            let names = (components.queryItems ?? []).map(\.name).sorted().joined(separator: ",")
            return "\(components.host == nil ? "relative" : "absolute") /\(path) query=[\(names)]"
        }
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest
        ) async -> URLRequest? { nil }
    }
}
