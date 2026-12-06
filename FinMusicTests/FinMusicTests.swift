import Foundation
import JellyfinMusicCore
import MediaPlayer
import SwiftUI
import Testing
@testable import FinMusic

/// The app target uses default MainActor isolation, so its types are main-actor isolated.
@Suite("App wiring")
@MainActor
struct FinMusicTests {
    @Test func defaultsToTheAccountLibrary() {
        #expect(MockLaunchOption.behavior(from: ["FinMusic"]) == nil)
    }

    @Test(arguments: [
        ("sample", MockLibraryClient.Behavior.sampleLibrary),
        ("empty", .empty),
        ("failure", .failure(.unavailable)),
        ("bogus", .sampleLibrary),
    ])
    func parsesMockLaunchArgument(value: String, expected: MockLibraryClient.Behavior) {
        let arguments = ["FinMusic", MockLaunchOption.argument, value]
        #expect(MockLaunchOption.behavior(from: arguments) == expected)
    }

    @Test func argumentWithoutValueMeansSampleLibrary() {
        #expect(MockLaunchOption.behavior(from: ["FinMusic", MockLaunchOption.argument]) == .sampleLibrary)
    }

    @Test func placeholderColorIsStableAndInRange() {
        let id = "243160483b88514c907906f227aedf50"
        let index = ArtworkPlaceholder.paletteIndex(for: id)
        #expect(index == ArtworkPlaceholder.paletteIndex(for: id))
        #expect(ArtworkPlaceholder.palette.indices.contains(index))
        #expect(ArtworkPlaceholder.palette.indices.contains(ArtworkPlaceholder.paletteIndex(for: "")))
    }

    @Test func fixturePlaybackStartsEmptyWithNormalizationFromSettings() async {
        let accounts = AccountsFactory.make(arguments: [AccountsFactory.inMemoryArgument])
        let system = PlaybackFactory.make(
            arguments: ["FinMusic", MockLaunchOption.argument, "sample", PlaybackFactory.resetArgument], accounts: accounts
        )
        await system.coordinator.activate(scope: .sample)
        #expect(system.coordinator.queue.isEmpty)
        #expect(system.coordinator.status == .idle)
        #expect(system.coordinator.normalizationEnabled == UserDefaults.standard.bool(forKey: PlaybackFactory.normalizationKey))
    }

    /// iOS asks for Lock Screen artwork on a background queue; a main-actor handler trapped
    /// there (`_dispatch_assert_queue_fail`, iPhone, 2026-10-22).
    @Test func lockScreenArtworkCanBeDrawnOffTheMainThread() async {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { _ in }
        let artwork = PlaybackSystem.lockScreenArtwork(image)
        let drawn = await Task.detached { artwork.image(at: CGSize(width: 4, height: 4)) != nil }.value
        #expect(drawn)
    }

    /// At volume 0 the bar showed a small filled stub (Phase 10, iPhone, 2026-10-27): UIKit
    /// fills a slider's track from its edge to the knob's center. The visible part starts
    /// and ends at the knob's centers at 0 and at full volume, so nothing filled shows at 0,
    /// the fill ends under the finger in between, and nothing unfilled shows at full volume.
    @MainActor
    @Test(arguments: [Float(0), 0.25, 0.5, 1])
    func theVolumeBarShowsOnlyTheTrackBetweenTheKnobsEnds(volume: Float) {
        let knob = SystemVolumeSlider.knobSize
        let slider = UISlider(frame: CGRect(x: 0, y: 0, width: 328, height: 34))
        slider.setThumbImage(UIGraphicsImageRenderer(size: CGSize(width: knob, height: knob)).image { _ in }, for: .normal)
        let track = slider.trackRect(forBounds: slider.bounds)
        let visible = MaskedVolumeView.visibleTrack(in: slider.bounds, trackMidY: track.midY)
        let fillEnd = slider.thumbRect(forBounds: slider.bounds, trackRect: track, value: volume).midX
        let expected = visible.minX + visible.width * CGFloat(volume)
        #expect(abs(fillEnd - expected) <= 0.5, "fill ends at \(fillEnd), expected \(expected)")
        #expect(visible.height == SystemVolumeSlider.trackHeight)
        #expect(abs(visible.midY - track.midY) <= 0.5)
    }

    /// The mask is laid out on the real view (the Simulator has no slider in it, so the
    /// middle is used).
    @MainActor
    @Test func theVolumeViewMasksItsEnds() {
        let view = MaskedVolumeView(frame: CGRect(x: 0, y: 0, width: 328, height: 34))
        view.layoutIfNeeded()
        let mask = view.layer.mask as? CAShapeLayer
        #expect(mask?.path?.boundingBox == CGRect(x: 14, y: 13.5, width: 300, height: 7))
    }

    /// A 13:13 song's download mark sat left of the 4:12 songs' (P12-1, iPhone, 2026-10-27):
    /// the duration was only as wide as its text. Now every duration takes the same column.
    @MainActor
    @Test func durationsUnder100MinutesTakeTheSameWidth() {
        func width(_ duration: Duration) -> CGFloat {
            UIHostingController(rootView: DurationLabel(duration: duration))
                .sizeThatFits(in: CGSize(width: 1_000, height: 1_000)).width
        }
        let widths = [5, 252, 793, 5_999].map { width(.seconds($0)) }
        #expect(widths[0] > 0)
        #expect(Set(widths).count == 1, "widths \(widths)")
    }

    /// The mini-player's bar (P12-2, user's choice 2026-10-27): 3 pt, filled in the accent color
    /// from the very left edge, with the faint track reaching the very right edge.
    @MainActor
    @Test(arguments: [0.0, 0.5, 1.0])
    func theMiniPlayerProgressRunsEdgeToEdge(fraction: Double) throws {
        let width = 300
        let renderer = ImageRenderer(content: MiniPlayerProgressBar(fraction: fraction)
            .frame(width: CGFloat(width))
            .tint(Color(red: 1, green: 0, blue: 0)))
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        #expect(image.width == width)
        #expect(image.height == Int(MiniPlayerProgressBar.height))

        let pixels = Self.rgbaPixels(of: image)
        /// Filled: opaque red. Track: drawn, but faint (not opaque) and not red.
        func kind(atX x: Int) -> String {
            let i = (1 * image.width + x) * 4
            let (r, g, a) = (Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 3]))
            if a > 240, r > 200, g < 60 { return "fill" }
            if a > 0, a < 200 { return "track" }
            return "none"
        }
        let filledEnd = Int(MiniPlayerProgressBar.filledWidth(fraction, of: CGFloat(width)))
        #expect(kind(atX: 0) == (filledEnd > 0 ? "fill" : "track"))
        #expect(kind(atX: width - 1) == (filledEnd >= width ? "fill" : "track"))
        if filledEnd > 1, filledEnd < width - 1 {
            #expect(kind(atX: filledEnd - 2) == "fill")
            #expect(kind(atX: filledEnd + 1) == "track")
        }
    }

    /// The mini-player's corners (P12-4, user's choice 2026-10-28): 10 pt, concentric with its
    /// cover's, so the 3 pt bar's ends are cut by the corner over only the last few points.
    @MainActor
    @Test func theMiniPlayerCornersFollowTheCover() throws {
        #expect(CornerRadius.miniPlayer == CornerRadius.artworkSmall + Spacing.xSmall)

        let (width, height) = (300, 52)
        let renderer = ImageRenderer(content: Color.clear
            .frame(width: CGFloat(width), height: CGFloat(height))
            .overlay {
                MiniPlayerProgressBar(fraction: 1)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .clipShape(MiniPlayerView.shape)
            }
            .tint(Color(red: 1, green: 0, blue: 0)))
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        let pixels = Self.rgbaPixels(of: image)
        /// The bar's top row: the first and last opaque columns (measured 2026-10-28: 3 pt in from
        /// each edge at 10 pt, 6 pt at the old 14 pt).
        let row = height - Int(MiniPlayerProgressBar.height)
        let opaque = (0..<width).filter { pixels[(row * width + $0) * 4 + 3] > 128 }
        let (first, last) = (try #require(opaque.first), try #require(opaque.last))
        #expect(first <= 4, "first opaque column \(first)")
        #expect(width - 1 - last <= 4, "last opaque column \(last)")
    }

    /// Phase 27, R27-1 and R27-2: the notes the user shortened take the lines asked for (one
    /// for a Settings note, two at most for Smart Cache's) at the standard text size, in a
    /// footer as wide as an iPhone 15 Pro's. The Smart Cache note states the rule's own numbers.
    @Test func theShortenedNotesFitTheirLines() {
        let font = UIFont.preferredFont(forTextStyle: .footnote,
                                        compatibleWith: UITraitCollection(preferredContentSizeCategory: .large))
        // 393 pt less the list's and the section's margins on both sides (20 pt each, the
        // larger of the values iOS uses).
        let width: CGFloat = 393 - 4 * 20
        func lines(_ text: String) -> Int {
            let height = (text as NSString).boundingRect(
                with: CGSize(width: width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil
            ).height
            return Int((height / font.lineHeight).rounded())
        }
        #expect(lines("A line that is certainly too long to fit into the width of one footer line here.") == 2, "the measure counts lines")
        let notes = [SettingsText.libraryFooter, SettingsText.appearanceFooter, SettingsText.playbackFooter,
                     SettingsText.lyricsProviderFooter]
        for note in notes {
            #expect(lines(note) == 1, "\(note)")
        }
        #expect(SettingsText.lyricsProviderFooter.contains("lrclib.net") && SettingsText.lyricsProviderFooter.contains("song details"),
                "the lookup's note still says what is sent and to whom")

        let policy = SmartCachePolicy()
        var settings = DownloadSettings()
        for limit in DownloadSettings.smartCacheLimits {
            settings.smartCacheLimit = limit
            let note = settings.smartCacheFooter(policy: policy)
            #expect(lines(note) <= 2, "\(note)")
            #expect(note.contains("\(policy.minimumListens) times in 2 weeks"), "\(note)")
            #expect(policy.window == 14 * 86_400, "\"2 weeks\" is the policy's own window")
            #expect(note.contains(limit.fileSizeText), "\(note)")
        }
        settings.smartCacheEnabled = false
        #expect(lines(settings.smartCacheFooter(policy: policy)) <= 2)
        #expect(DownloadSettings.period(7 * 86_400) == "1 week" && DownloadSettings.period(10 * 86_400) == "10 days")
    }

    /// Phase 27, round 3 (R27-15 to R27-18, R27-20, R27-22): the words of the address rows,
    /// the two warnings about a chosen address that doesn't answer, the confirmation before
    /// an address is deleted and the HTTP warning, as the user chose them. Made-up addresses.
    @Test func theAddressTextsSayWhatTheUserChose() throws {
        let local = ServerAlias(url: try #require(URL(string: "http://192.168.1.20:8096")), allowsInsecureHTTP: true)
        let tailnet = ServerAlias(url: try #require(URL(string: "https://music.tailnet-name.ts.net")))
        let web = ServerAlias(url: try #require(URL(string: "https://music.example.com")))

        // The rows: the kind, and "Connected" for the address in use. No word about encryption.
        #expect(local.rowDetail(isInUse: true) == "Local network · Connected")
        #expect(local.rowDetail(isInUse: false) == "Local network")
        #expect(tailnet.rowDetail(isInUse: false) == "Tailscale")
        #expect(AccountsModel.AddressChoice.automaticDetail == "Uses the best address that answers")

        // The banner: one line normally, the user's two lines when another address stands in.
        #expect(AccountsModel.AddressChange(alias: tailnet).bannerText == "Connected via Tailscale")
        let standIn = AccountsModel.AddressChange(alias: local, isFallback: true)
        #expect(standIn.bannerText == "Chosen address not reachable.\nAutomatically connected via local network.")
        #expect(standIn.announcement == "Chosen address not reachable. Automatically connected via local network.")
        #expect(AccountsModel.AddressChange(alias: web, isFallback: true).bannerText.hasSuffix("via the internet."))

        // Settings' main page, under "Connected Via".
        #expect(AccountsModel.AddressChoice.fallbackNote(inUse: local)
                == "Chosen address not reachable. Connected automatically via your local network.")
        #expect(AccountsModel.AddressChoice.fallbackNote(inUse: tailnet).hasSuffix("via Tailscale."))
        // Each warning is two lines on screen: the warning icon before the first, a green dot
        // before the one that says there is a connection.
        #expect(AccountsModel.AddressChoice.notReachable == "Chosen address not reachable.")
        #expect(standIn.standInLine == "Automatically connected via local network.")
        #expect(AccountsModel.AddressChoice.connectedAutomatically(inUse: local) == "Connected automatically via your local network.")

        // The footer of "Addresses".
        let identity = "Before your password or session is sent anywhere, the address must identify itself as this server."
        let one = ServerProfile(id: "s", name: "Sample Server", version: "12.1.0", aliases: [local], user: nil)
        #expect(AccountsModel.AddressChoice.footer(for: one, inUse: local) == identity, "one address: nothing to tap")
        var two = ServerProfile(id: "s", name: "Sample Server", version: "12.1.0", aliases: [local, tailnet], user: nil)
        #expect(AccountsModel.AddressChoice.footer(for: two, inUse: local) == "Tap an address to always connect through it. \(identity)")
        two.preferredAliasID = tailnet.id
        #expect(AccountsModel.AddressChoice.footer(for: two, inUse: tailnet) == "Tap an address to always connect through it. \(identity)")
        #expect(AccountsModel.AddressChoice.footer(for: two, inUse: local).contains("isn't reachable right now"),
                "the footer says so while another address stands in")

        // Deleting an address: which one, from which server, and what happens to a choice.
        let plain = two.deleteAddressMessage(for: local)
        #expect(plain == "FinMusic will no longer connect to Sample Server through http://192.168.1.20:8096. You can add it again later.")
        #expect(two.deleteAddressMessage(for: tailnet) == plain.replacingOccurrences(of: "http://192.168.1.20:8096", with: "https://music.tailnet-name.ts.net")
                + " It is your chosen address, so FinMusic goes back to Automatic.")

        #expect(ServerAddressText.insecureHTTPWarning
                == "Only allow HTTP if this is a network you trust. Your password and session are sent without encryption.")
    }

    /// RGBA bytes, top row first.
    private static func rgbaPixels(of image: CGImage) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                    bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return pixels
    }
}
