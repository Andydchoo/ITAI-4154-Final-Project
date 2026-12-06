import AVFoundation
import Foundation
import Testing
@testable import JellyfinMusicCore

/// Read-only probe of the single-file outputs Phase 05 downloads could use, run by
/// `LIVE_FILTER=LiveDownloadProbeTests scripts/test-live.sh`. Every request is a `GET` of a
/// stream; files land in a temporary folder and are deleted afterwards. Each file is then
/// opened **from disk** with AVFoundation (no network): duration against `RunTimeTicks` and
/// decoding from the middle (offline seek). Prints only formats,
/// sizes, durations and status codes, never titles, IDs, host names or tokens.
@Suite("Live download probe", .serialized, .enabled(if: LiveEnvironment.isConfigured, "JF_TEST_* not set"))
struct LiveDownloadProbeTests {
    struct Candidate: Sendable {
        let label: String
        let path: @Sendable (String) -> String
        let query: [String: String]
        let ext: String
        let transcode: Bool
    }

    static let candidates: [Candidate] = [
        Candidate(label: "original static", path: { "Audio/\($0)/stream" }, query: ["static": "true"], ext: "", transcode: false),
        Candidate(label: "stream.aac AAC 256k (ADTS)", path: { "Audio/\($0)/stream.aac" },
                  query: ["audioCodec": "aac", "audioBitRate": "256000"], ext: "aac", transcode: true),
        Candidate(label: "stream.aac AAC 128k (ADTS)", path: { "Audio/\($0)/stream.aac" },
                  query: ["audioCodec": "aac", "audioBitRate": "128000"], ext: "aac", transcode: true),
        Candidate(label: "stream.m4a AAC 256k (progressive MP4)", path: { "Audio/\($0)/stream.m4a" },
                  query: ["audioCodec": "aac", "audioBitRate": "256000"], ext: "m4a", transcode: true),
        Candidate(label: "stream.mp4 AAC 256k", path: { "Audio/\($0)/stream.mp4" },
                  query: ["audioCodec": "aac", "audioBitRate": "256000"], ext: "mp4", transcode: true),
        Candidate(label: "universal m4a/http AAC 256k", path: { "Audio/\($0)/universal" },
                  query: ["container": "m4a", "transcodingContainer": "m4a", "transcodingProtocol": "http",
                          "audioCodec": "aac", "maxStreamingBitrate": "256000", "enableRedirection": "false"],
                  ext: "m4a", transcode: true),
    ]

    @Test func singleFileOutputsOpenOffline() async throws {
        let alias = try LiveEnvironment.alias(try #require(LiveEnvironment.url))
        let api = LiveEnvironment.api(deviceID: "finmusic-live-download-probe")
        let grant = try await api.authenticate(
            at: alias, username: try #require(LiveEnvironment.user), password: try #require(LiveEnvironment.password)
        )
        let directory = try TemporaryDirectory()
        do {
            var request = try api.authorizedRequest(alias, path: "Items", token: grant.token)
            request.url?.append(queryItems: [
                URLQueryItem(name: "userId", value: grant.user.id), URLQueryItem(name: "IncludeItemTypes", value: "Audio"),
                URLQueryItem(name: "Recursive", value: "true"), URLQueryItem(name: "EnableUserData", value: "false"),
                URLQueryItem(name: "EnableImages", value: "false"), URLQueryItem(name: "SortBy", value: "SortName"),
            ])
            let (data, response) = try await api.transport.send(request)
            try #require(response.statusCode == 200)
            let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            let items = object["Items"] as? [[String: Any]] ?? []
            // The shortest song (over 60 s) of each container, to keep the probe quick.
            var samples: [String: (id: String, seconds: Double)] = [:]
            for item in items {
                guard let id = item["Id"] as? String, let ticks = item["RunTimeTicks"] as? Int64, ticks > 600_000_000,
                      let container = (item["Container"] as? String)?.lowercased() else { continue }
                let seconds = Double(ticks) / 10_000_000
                if seconds < (samples[container]?.seconds ?? .infinity) { samples[container] = (id, seconds) }
            }
            print("LIVE: download probe samples: \(samples.map { "\($0.key) \(Int($0.value.seconds)) s" }.sorted())")

            for container in ["flac", "mp3", "ogg"] {
                guard let sample = samples[container] else {
                    print("LIVE: download probe: no \(container) song")
                    continue
                }
                for candidate in Self.candidates {
                    if !candidate.transcode, container == "ogg" { continue }
                    if candidate.transcode, container == "mp3", !candidate.label.hasPrefix("stream.aac AAC 256k") { continue }
                    var request = try api.authorizedRequest(alias, path: candidate.path(sample.id), token: grant.token)
                    request.setValue("*/*", forHTTPHeaderField: "Accept")
                    var query = candidate.query.map { URLQueryItem(name: $0.key, value: $0.value) }
                    if candidate.transcode {
                        query.append(URLQueryItem(name: "playSessionId", value: UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")))
                        query.append(URLQueryItem(name: "userId", value: grant.user.id))
                        query.append(URLQueryItem(name: "deviceId", value: "finmusic-live-download-probe"))
                    }
                    request.url?.append(queryItems: query)
                    request.timeoutInterval = 120
                    let ext = candidate.ext.isEmpty ? container : candidate.ext
                    let file = directory.url.appending(path: "\(container)-\(candidate.ext.isEmpty ? "original" : candidate.ext)-\(UUID().uuidString.prefix(6)).\(ext)")
                    let start = ContinuousClock.now
                    let result = try await Self.download(request, to: file)
                    let elapsed = ContinuousClock.now - start
                    let head = (try? FileHandle(forReadingFrom: file).read(upToCount: 64)) ?? Data()
                    var line = "LIVE: \(container) \(Int(sample.seconds)) s via \(candidate.label): status=\(result.status) "
                        + "type=\(result.contentType ?? "nil") content-length=\(result.contentLength.map { _ in "yes" } ?? "no") "
                        + "bytes=\(result.bytes) magic=\(AudioFileSignature.sniff(head).rawValue) "
                        + "time=\(elapsed.formatted(.units(allowed: [.milliseconds])))"
                    if result.status == 200 || result.status == 206 {
                        do {
                            let verified = try await AVFoundationAudioVerifier().verify(file, expectedDuration: sample.seconds)
                            line += " verify=OK duration=\(String(format: "%.2f", verified.duration)) (server \(String(format: "%.2f", sample.seconds)))"
                        } catch {
                            line += " verify=FAILED \(error)"
                        }
                        line += " " + Self.avFacts(file)
                    }
                    print(line)
                }
            }
        } catch {
            try? await api.logout(at: alias, token: grant.token)
            throw error
        }
        try await api.logout(at: alias, token: grant.token)
    }

    struct Result {
        let status: Int
        let contentType: String?
        let contentLength: String?
        let bytes: Int
    }

    static func download(_ request: URLRequest, to file: URL) async throws -> Result {
        let session = URLSession(configuration: URLSessionTransport.makeConfiguration())
        defer { session.finishTasksAndInvalidate() }
        let (temporary, response) = try await session.download(for: request, delegate: NoRedirects())
        let http = try #require(response as? HTTPURLResponse)
        try FileManager.default.moveItem(at: temporary, to: file)
        let bytes = (try? FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))[.size] as? Int) ?? -1
        return Result(status: http.statusCode, contentType: http.value(forHTTPHeaderField: "Content-Type"),
                      contentLength: http.value(forHTTPHeaderField: "Content-Length"), bytes: bytes)
    }

    /// Extra facts beyond the verifier: the frame-exact length from `AVAudioFile`. (Until Phase
    /// 36's increment 6 also where an `AVPlayer` seek landed in the file, for Apple's player.)
    static func avFacts(_ file: URL) -> String {
        var facts: [String] = []
        if let audio = try? AVAudioFile(forReading: file) {
            let seconds = Double(audio.length) / audio.processingFormat.sampleRate
            facts.append("avaudiofile=\(String(format: "%.2f", seconds)) s @ \(Int(audio.processingFormat.sampleRate)) Hz")
        } else {
            facts.append("avaudiofile=cannot open")
        }
        return facts.joined(separator: " ")
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}
