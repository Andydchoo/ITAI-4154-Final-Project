import Foundation
@testable import JellyfinMusicCore
import Testing

/// The proof screen's pure decisions: the slider, the clock, the landing frame, the gate, the
/// scrub bar, the measurements and their number-only log lines. No network, no sound.
@Suite("Engine proof")
struct EngineProofTests {
    /// A STREAMINFO block with the given block sizes and total, 44.1 kHz, 16 bit, 2 channels.
    static func info(minBlock: Int, maxBlock: Int, total: Int64) -> FLACStreamInfo {
        var b = [UInt8](repeating: 0, count: 34)
        b[0] = UInt8(minBlock >> 8); b[1] = UInt8(minBlock & 0xFF)
        b[2] = UInt8(maxBlock >> 8); b[3] = UInt8(maxBlock & 0xFF)
        let rate = 44_100, channels = 2, bits = 16
        b[10] = UInt8(rate >> 12); b[11] = UInt8((rate >> 4) & 0xFF)
        b[12] = UInt8((rate & 0xF) << 4) | UInt8((channels - 1) << 1) | UInt8(((bits - 1) >> 4) & 1)
        b[13] = UInt8(((bits - 1) & 0xF) << 4) | UInt8((total >> 32) & 0xF)
        b[14] = UInt8((total >> 24) & 0xFF); b[15] = UInt8((total >> 16) & 0xFF)
        b[16] = UInt8((total >> 8) & 0xFF); b[17] = UInt8(total & 0xFF)
        return FLACStreamInfo(block: Data(b))!
    }

    static func start(
        reason: EngineOutput.Start.Reason = .seek, asked: Int64 = 10_000, resumed: Int64? = 10_000,
        askedTick: Int64? = 12_800_000, bufferTick: Int64? = 12_800_000, end: Int64? = 12_288,
        landing: Int64? = 8_192, dropped: Int64? = 1_808, bytes: Range<Int64>? = 40_000..<56_400
    ) -> EngineOutput.Start {
        EngineOutput.Start(
            reason: reason, song: 1, askedSample: asked, resumedAtSample: resumed, seconds: 0.2, bytesReceived: 5_000,
            requests: 2, askedTick: askedTick, firstBufferTick: bufferTick, firstBufferEndSample: end,
            landingFirstSample: landing, samplesDropped: dropped, landingFrameBytes: bytes
        )
    }

    static func snapshot(
        state: EngineState = .playing, song: Int? = 1, sample: Int64? = 500, ahead: Double = 1
    ) -> EngineOutput.Snapshot {
        EngineOutput.Snapshot(
            state: state, song: song, sample: sample, sampleRate: 44_100, enqueuedSong: song, enqueuedSample: 90_000,
            secondsAhead: ahead, nextSong: nil
        )
    }

    // MARK: - Slider

    @Test func aSliderPositionIsASampleInsideTheSong() {
        #expect(EngineProofMath.sample(atFraction: 0, totalSamples: 1_000) == 0)
        #expect(EngineProofMath.sample(atFraction: 0.5, totalSamples: 1_000) == 500)
        #expect(EngineProofMath.sample(atFraction: 1, totalSamples: 1_000) == 999)
        #expect(EngineProofMath.sample(atFraction: 7, totalSamples: 1_000) == 999)
        #expect(EngineProofMath.sample(atFraction: -3, totalSamples: 1_000) == 0)
        #expect(EngineProofMath.sample(atFraction: .nan, totalSamples: 1_000) == 0)
        #expect(EngineProofMath.sample(atFraction: .infinity, totalSamples: 1_000) == 0)
        #expect(EngineProofMath.sample(atFraction: 0.5, totalSamples: 0) == 0)
        #expect(EngineProofMath.sample(atFraction: 1, totalSamples: Int64.max) >= 0)
    }

    @Test func aSampleIsASliderPositionInsideTheBar() {
        #expect(EngineProofMath.fraction(ofSample: 250, totalSamples: 1_000) == 0.25)
        #expect(EngineProofMath.fraction(ofSample: 5_000, totalSamples: 1_000) == 1)
        #expect(EngineProofMath.fraction(ofSample: -5, totalSamples: 1_000) == 0)
        #expect(EngineProofMath.fraction(ofSample: 5, totalSamples: 0) == 0)
        #expect(EngineProofMath.seconds(ofSamples: 44_100, sampleRate: 44_100) == 1)
        #expect(EngineProofMath.seconds(ofSamples: 44_100, sampleRate: 0) == 0)
    }

    // MARK: - The clock

    @Test func theClockHasMovedOnlyWhenItRunsPastTheStartWithAudioEnqueued() {
        let ok = Self.snapshot()
        #expect(EngineProofMath.clockHasMoved(ok, song: 1, pastSample: 499))
        #expect(!EngineProofMath.clockHasMoved(ok, song: 1, pastSample: 500))
        #expect(!EngineProofMath.clockHasMoved(ok, song: 2, pastSample: 0))
        #expect(!EngineProofMath.clockHasMoved(Self.snapshot(state: .waiting), song: 1, pastSample: 0))
        #expect(!EngineProofMath.clockHasMoved(Self.snapshot(state: .paused), song: 1, pastSample: 0))
        #expect(!EngineProofMath.clockHasMoved(Self.snapshot(ahead: 0), song: 1, pastSample: 0))
        #expect(!EngineProofMath.clockHasMoved(Self.snapshot(sample: nil), song: 1, pastSample: 0))
    }

    // MARK: - Whether the landing had arrived

    @Test func aLandingFrameHadArrivedOnlyWhenAllOfItsBytesHad() {
        let cached: [Range<Int64>] = [0..<1_000, 5_000..<9_000]
        #expect(EngineProofMath.hadArrived(5_000..<9_000, in: cached))
        #expect(EngineProofMath.hadArrived(6_000..<7_000, in: cached))
        #expect(EngineProofMath.hadArrived(0..<1, in: cached))
        // One byte short at either end, across a gap, or nothing cached.
        #expect(!EngineProofMath.hadArrived(4_999..<6_000, in: cached))
        #expect(!EngineProofMath.hadArrived(8_000..<9_001, in: cached))
        #expect(!EngineProofMath.hadArrived(500..<5_500, in: cached))
        #expect(!EngineProofMath.hadArrived(0..<10, in: []))
        #expect(!EngineProofMath.hadArrived(100..<100, in: cached))
    }

    @Test func secondsHaveMillisecondPrecision() {
        #expect(EngineProofMath.text(seconds: 0.1534) == "0.153")
        #expect(EngineProofMath.text(seconds: 2) == "2.000")
        #expect(EngineProofMath.text(seconds: nil) == "none")
        #expect(EngineProofMath.text(seconds: .nan) == "none")
    }

    // MARK: - The gate

    private func gate(
        song: Bool = true, account: Bool = true, container: String? = "flac", delivery: StreamDelivery? = .direct,
        network: EngineProofNetwork = .wifi, metered: Bool = false
    ) -> EngineProofNotice? {
        EngineProofGate.evaluate(
            hasSong: song, hasAccount: account, container: container, delivery: delivery, network: network, isMetered: metered
        )
    }

    @Test func theProofRunsForADirectFLACOnWiFiOrWired() {
        #expect(gate() == nil)
        #expect(gate(container: "FLAC") == nil)
        #expect(gate(container: nil, delivery: nil) == nil)
        #expect(gate(network: .wired) == nil)
        #expect(gate(network: .other) == nil)
    }

    @Test func eachRefusalHasItsOwnNoticeInOrder() {
        #expect(gate(song: false) == .noSong)
        #expect(gate(song: false, account: false) == .noSong)
        #expect(gate(account: false) == .noAccount)
        #expect(gate(network: .cellular) == .metered)
        #expect(gate(network: .cellular, metered: true) == .metered)
        // The app's rule: a Personal Hotspot is Wi-Fi but expensive, Low Data Mode is constrained
        // on any kind; a VPN ("other") on a metered path too.
        #expect(gate(network: .wifi, metered: true) == .metered)
        #expect(gate(network: .wired, metered: true) == .metered)
        #expect(gate(network: .other, metered: true) == .metered)
        #expect(gate(network: .noNetwork) == .offline)
        #expect(gate(container: "mp3") == .notFLAC)
        #expect(gate(delivery: .transcode(startSeconds: 0)) == .notDirect)
        #expect(gate(delivery: .local) == .notDirect)
        // A metered network is said before the file type.
        #expect(gate(container: "mp3", network: .cellular) == .metered)
        #expect(gate(container: "mp3", metered: true) == .metered)
    }

    @Test func theNextSongIsChosenByItsOwnFileType() {
        #expect(EngineProofGate.evaluateNext(container: "flac", delivery: .direct) == nil)
        #expect(EngineProofGate.evaluateNext(container: nil, delivery: nil) == nil)
        #expect(EngineProofGate.evaluateNext(container: "m4a", delivery: nil) == .nextNotFLAC)
        #expect(EngineProofGate.evaluateNext(container: "flac", delivery: .transcode(startSeconds: 0)) == .nextNotDirect)
    }

    @Test func aFileThatTurnsOutNotToBeFLACGetsTheNoticeToo() {
        #expect(EngineProofGate.notice(for: .reader(.notFLAC)) == .notFLAC)
        #expect(EngineProofGate.notice(for: .reader(.truncated)) == nil)
        #expect(EngineProofGate.notice(for: .playback(.network)) == nil)
    }

    @Test func theNetworkKindFollowsThePath() {
        func kind(_ satisfied: Bool, wifi: Bool = false, wired: Bool = false, cellular: Bool = false) -> EngineProofNetwork {
            EngineProofNetwork.kind(isSatisfied: satisfied, usesWiFi: wifi, usesWired: wired, usesCellular: cellular)
        }
        #expect(kind(false, wifi: true) == .noNetwork)
        #expect(kind(true, wifi: true, cellular: true) == .wifi)
        #expect(kind(true, wired: true) == .wired)
        #expect(kind(true, cellular: true) == .cellular)
        #expect(kind(true) == .other)
        #expect(EngineProofNetwork.noNetwork.rawValue == "none")
    }

    @Test func everyNoticeHasText() {
        let all: [EngineProofNotice] = [
            .noSong, .noAccount, .metered, .offline, .notFLAC, .notDirect, .nextNotFLAC, .nextNotDirect, .nextUnavailable, .outputNotStarted
        ]
        for notice in all {
            #expect(!notice.text.isEmpty)
            #expect(notice.word.allSatisfy { $0.isLetter })
        }
    }

    // MARK: - The scrub bar

    @Test func cachedBytesBecomeMarkedPartsOfTheBar() {
        let parts = EngineProofBar.parts(cached: [0..<100, 400..<600], fileLength: 1_000)
        #expect(parts == [.init(start: 0, end: 0.1), .init(start: 0.4, end: 0.6)])
        #expect(EngineProofBar.covers(parts, fraction: 0.05))
        #expect(EngineProofBar.covers(parts, fraction: 0.5))
        #expect(!EngineProofBar.covers(parts, fraction: 0.2))
        #expect(!EngineProofBar.covers(parts, fraction: .nan))
    }

    @Test func theBarCountsFromWhereTheAudioStartsAndClampsToTheFile() {
        // 200 bytes of header, 800 of audio.
        let parts = EngineProofBar.parts(cached: [0..<300, 900..<2_000], fileLength: 1_000, audioStart: 200)
        #expect(parts == [.init(start: 0, end: 0.125), .init(start: 0.875, end: 1)])
    }

    @Test func touchingAndOverlappingRangesMergeAndEmptyOnesVanish() {
        let parts = EngineProofBar.parts(cached: [500..<600, 0..<250, 250..<300, 280..<320, 700..<700], fileLength: 1_000)
        #expect(parts == [.init(start: 0, end: 0.32), .init(start: 0.5, end: 0.6)])
    }

    @Test func aBarWithoutALengthHasNoParts() {
        #expect(EngineProofBar.parts(cached: [0..<10], fileLength: 0).isEmpty)
        #expect(EngineProofBar.parts(cached: [0..<10], fileLength: 100, audioStart: 100).isEmpty)
        #expect(EngineProofBar.parts(cached: [], fileLength: 100).isEmpty)
    }

    // MARK: - Measurements

    @Test func aSoundCarriesWhatTheEngineSaidAndWhatTheProofSaw() {
        var sound = EngineProofSound(kind: .scrub, start: Self.start())
        #expect(sound.resumedOnAsked == true)
        #expect(sound.bufferOnAskedTick == true)
        #expect(sound.landingFirstSample == 8_192)
        #expect(sound.samplesDropped == 1_808)
        #expect(sound.landingFrameBytes == 40_000..<56_400)
        #expect(sound.landingHoldsAsked == true)
        #expect(sound.withinPassLine == .unknown)
        sound.toSoundSeconds = 0.42
        sound.landingArrivedBefore = false
        #expect(sound.withinPassLine == .met)
        sound.toSoundSeconds = 2.5
        #expect(sound.withinPassLine == .missed)
    }

    @Test func aLandingOffTheAskedSampleOrTickIsSeen() {
        let sound = EngineProofSound(kind: .scrub, start: Self.start(resumed: 10_001, bufferTick: 12_801_280))
        #expect(sound.resumedOnAsked == false)
        #expect(sound.bufferOnAskedTick == false)
        // A landing frame and drop that don't add up to the asked sample.
        #expect(EngineProofSound(kind: .scrub, start: Self.start(dropped: 1_807)).landingHoldsAsked == false)
        #expect(EngineProofSound(kind: .scrub, start: Self.start(landing: nil, dropped: nil)).landingHoldsAsked == nil)
    }

    @Test func theClocksRunIsMeasuredFromTheAskedSample() {
        var sound = EngineProofSound(kind: .scrub, start: Self.start())
        #expect(sound.clockRanSeconds == nil)
        sound.clockSampleAtFirstMove = 10_000 + 441
        #expect(sound.clockRanSeconds == nil)
        sound.sampleRate = 44_100
        #expect(sound.clockRanSeconds == 0.01)
    }

    @Test func theArrivedScrubLineIsHalfASecondWhateverTheFillRequested() {
        var sound = EngineProofSound(kind: .scrub, start: Self.start())
        sound.toSoundSeconds = 0.3
        #expect(sound.withinPassLine == .unknown)
        sound.landingArrivedBefore = true
        #expect(sound.withinPassLine == .met)
        sound.requestsSinceRequest = 3
        #expect(sound.withinPassLine == .met)
        sound.toSoundSeconds = 0.5
        #expect(sound.withinPassLine == .met)
        sound.toSoundSeconds = 0.6
        #expect(sound.withinPassLine == .missed)
    }

    @Test func aScrubThatHadNotArrivedHasTwoSeconds() {
        var sound = EngineProofSound(kind: .scrub, start: Self.start())
        sound.landingArrivedBefore = false
        sound.requestsSinceRequest = 2
        sound.toSoundSeconds = 2
        #expect(sound.withinPassLine == .met)
        sound.toSoundSeconds = 2.001
        #expect(sound.withinPassLine == .missed)
    }

    @Test func aPickPassesInTwoSecondsAndARefillHasNoLine() {
        var pick = EngineProofSound(kind: .pick, start: Self.start(reason: .load, asked: 0, resumed: 0, askedTick: 0, bufferTick: 0))
        pick.toSoundSeconds = 2
        #expect(pick.withinPassLine == .met)
        pick.toSoundSeconds = 2.001
        #expect(pick.withinPassLine == .missed)
        var refill = EngineProofSound(kind: .refill, start: Self.start(reason: .refill))
        refill.toSoundSeconds = 0.1
        #expect(refill.withinPassLine == .unknown)
    }

    @Test func theScreenRowsSayNoneWhereNothingIsKnown() {
        var sound = EngineProofSound(kind: .pick, start: Self.start(reason: .load, landing: nil, dropped: nil))
        let rows = Dictionary(uniqueKeysWithValues: sound.rows.map { ($0.label, $0.value) })
        #expect(rows["Pick to first sound"] == "none s")
        #expect(rows["Landing frame starts at"] == "none")
        #expect(rows["Requests since (includes the fill)"] == "none")
        #expect(rows["Source ready"] == "none s")
        sound.toSoundSeconds = 0.5
        sound.bytesAtSound = 4_096
        sound.sourceReadySeconds = 0.12
        let later = Dictionary(uniqueKeysWithValues: sound.rows.map { ($0.label, $0.value) })
        #expect(later["Pick to first sound"] == "0.500 s")
        #expect(later["Bytes fetched by then"] == "4096")
        #expect(later["Source ready"] == "0.120 s")
        #expect(later["Pass line"] == "met")
        let scrub = Dictionary(uniqueKeysWithValues: EngineProofSound(kind: .scrub, start: Self.start()).rows.map { ($0.label, $0.value) })
        #expect(scrub["Landing frame at byte"] == "40000")
        #expect(scrub["Frame + dropped = asked"] == "yes")
        #expect(scrub["Landing bytes had arrived"] == "none")
        #expect(scrub["Source ready"] == nil)
    }

    // MARK: - The log lines

    /// Every line the proof can write, built from a sample whose song has a known title.
    static func sampleLines() -> [String] {
        var sound = EngineProofSound(kind: .scrub, start: start())
        sound.toSoundSeconds = 0.4
        sound.bytesAtSound = 123_456
        sound.requestsSinceRequest = 1
        sound.landingArrivedBefore = false
        sound.clockSampleAtFirstMove = 10_050
        sound.sampleRate = 44_100
        sound.sinceStartedSeconds = 0.02
        var pick = EngineProofSound(kind: .pick, start: start(reason: .load, landing: nil, dropped: nil))
        pick.toSoundSeconds = 1.2
        return [
            EngineProofLog.network(.wifi, isMetered: false), EngineProofLog.network(.noNetwork, isMetered: true),
            EngineProofLog.network(.cellular, isMetered: true), EngineProofLog.refused(.notFLAC), EngineProofLog.refused(.metered),
            EngineProofLog.user(.start), EngineProofLog.user(.pause), EngineProofLog.user(.play), EngineProofLog.user(.stop),
            EngineProofLog.stop(reason: .appPlayer), EngineProofLog.stop(reason: .screen),
            EngineProofLog.scrub(song: 1, sample: 44_100),
            EngineProofLog.opened(song: 1, sampleRate: 44_100, bitsPerSample: 24, channels: 2, totalSamples: 9_000_000, audioStart: 8_442, fileLength: 30_000_000),
            EngineProofLog.pickParts(source: 0.1, session: 0.25, loadSent: 0.26), EngineProofLog.pickParts(source: nil, session: nil, loadSent: nil),
            EngineProofLog.sound(sound), EngineProofLog.sound(pick),
            EngineProofLog.stalled(song: 1, sample: 77), EngineProofLog.resumed(song: 1, sample: 99, stalledSeconds: 1.5),
            EngineProofLog.join(song: 2, clockSample: 12, joinTick: 56_448_000), EngineProofLog.join(song: 2, clockSample: nil, joinTick: nil),
            EngineProofLog.ended(song: 2), EngineProofLog.nextQueued(song: 2), EngineProofLog.nextDropped(song: 2),
            EngineProofLog.flushedAutomatically(song: 1, sample: 5), EngineProofLog.flushedAutomatically(song: nil, sample: nil),
            EngineProofLog.outputConfigurationChanged, EngineProofLog.interruptionBegan(reason: nil),
            EngineProofLog.interruptionEnded(shouldResume: true), EngineProofLog.routeLost, EngineProofLog.sessionActivated
        ] + systemLines()
    }

    /// The lines about the app, the audio session, the renderer and the watchdog: every word
    /// each enum can give.
    static func systemLines() -> [String] {
        let transitions: [EngineProofAppTransition] = [.enteredBackground, .willEnterForeground, .becameActive, .willResignActive]
        let states: [EngineProofAppState] = [.active, .inactive, .background]
        let facts = EngineProofSessionFacts(isOtherAudioPlaying: true, secondaryAudioShouldBeSilencedHint: false)
        var stuckSnapshot = snapshot(ahead: 1.25)
        stuckSnapshot.rendererStatus = .failed
        stuckSnapshot.rendererErrorCode = -11_819
        stuckSnapshot.clockRate = 1
        stuckSnapshot.renderersMade = 2
        var recovery = EngineProofSound(kind: .recovery, start: start(reason: .recovery))
        recovery.toSoundSeconds = 0.3
        var lines = transitions.map(EngineProofLog.app) + (UInt(0)...9).map { EngineProofLog.routeChange(EngineProofRouteReason(code: $0)) }
        lines += (UInt(0)...6).map { EngineProofLog.interruptionBegan(reason: EngineProofInterruptionReason(code: $0)) }
        lines += [
            EngineProofLog.mediaServicesLost, EngineProofLog.mediaServicesReset, EngineProofLog.categorySet,
            EngineProofLog.activation(errorCode: nil), EngineProofLog.activation(errorCode: 561_017_449),
            EngineProofLog.activation(errorCode: -50), EngineProofLog.sessionFacts(facts),
            EngineProofLog.renderer(snapshot()), EngineProofLog.renderer(stuckSnapshot),
            EngineProofLog.renderer(snapshot(state: .failed(.renderer(code: -1)), song: nil, sample: nil)),
            EngineProofLog.recovered(song: 1, sample: 22_050), EngineProofLog.refused(.outputNotStarted),
            EngineProofLog.sound(recovery), EngineProofLog.rendererNeedsRebuild(code: -11_819)
        ]
        let routes: [EngineProofRouteKind?] = [.builtInSpeaker, .headphones, .bluetooth, .airplay, .car, .other, nil]
        for state in states {
            for route in routes {
                lines.append(EngineProofLog.stuck(stuckSnapshot, app: state, route: route, facts: facts, afterRecovery: false))
                lines.append(EngineProofLog.stuck(stuckSnapshot, app: state, route: route, facts: facts, afterRecovery: true))
            }
        }
        return lines
    }

    static let failures: [EngineFailure] = [
        .playback(.network), .playback(.sessionExpired), .reader(.notFLAC), .reader(.badFrame(offset: 4_096)),
        .decoder(.decodeFailed(-50)), .decoder(.unusableFrame), .decoder(.wrongLength(expected: 4_096, decoded: 4_097)),
        .frameOutOfOrder(expected: 10, found: 12), .unsupportedSampleRate(5), .unknownLength, .output(-12_345),
        .renderer(code: -11_800), .cancelled, .fetcherInUse, .inconsistent(.bufferOutOfPlace), .inconsistent(.songNotPlaced),
        .unreadable(.pcm, .unsupportedEncoding), .unreadable(.pcm, .truncated),
    ]

    private func isNumber(_ token: Substring) -> Bool {
        token.range(of: #"^-?[0-9]+(\.[0-9]+)?$"#, options: .regularExpression) != nil
    }

    @Test func everyLineHasThePrefixAndOnlyNumbersAndFixedWords() {
        for line in Self.sampleLines() {
            #expect(line.hasPrefix(EngineProofLog.prefix + " "), "\(line)")
            for token in line.dropFirst(EngineProofLog.prefix.count + 1).split(separator: " ") {
                #expect(isNumber(token) || EngineProofLog.vocabulary.contains(String(token)), "\(token) in \(line)")
            }
        }
    }

    @Test func aFailureLineHasNamesAndNumbersOnly() {
        for failure in Self.failures {
            for line in [EngineProofLog.failed(failure), EngineProofLog.nextFailed(song: 2, failure: failure)] {
                for token in line.dropFirst(EngineProofLog.prefix.count + 1).split(separator: " ") {
                    let letters = token.allSatisfy(\.isLetter)
                    #expect(isNumber(token) || letters, "\(token) in \(line)")
                }
            }
            #expect(!EngineProofLog.failureText(failure).isEmpty)
        }
        #expect(EngineProofLog.failed(.reader(.badFrame(offset: 4_096))) == "ENGINE-PROOF failed reader badFrame offset 4096")
        #expect(EngineProofLog.failed(.decoder(.decodeFailed(-50))) == "ENGINE-PROOF failed decoder decodeFailed status -50")
        #expect(EngineProofLog.failed(.playback(.network)) == "ENGINE-PROOF failed playback network")
        #expect(EngineProofLog.failed(.unreadable(.pcm, .noAudio)) == "ENGINE-PROOF failed unreadable pcm noAudio")
    }

    @Test func noLineCarriesASongTitle() {
        // The lines are built from numbers: the title below never reaches them, and a title's
        // letters can't pass the fixed word list either.
        let title = "Zebra Moonlight Sonata"
        let words = title.lowercased().split(separator: " ").map(String.init)
        var lines = Self.sampleLines() + Self.failures.flatMap { [EngineProofLog.failed($0), EngineProofLog.nextFailed(song: 2, failure: $0)] }
        lines += EngineProofSound(kind: .pick, start: Self.start()).rows.map { $0.label + " " + $0.value }
        for line in lines {
            for word in words {
                #expect(!line.lowercased().contains(word), "\(word) in \(line)")
            }
            #expect(line.allSatisfy { $0.isASCII }, "\(line)")
            #expect(!line.contains("/") && !line.contains(":"), "\(line)")
        }
        for word in words { #expect(!EngineProofLog.vocabulary.contains(word)) }
    }

    @Test func aSoundLineCarriesTheMeasurementInOrder() {
        var sound = EngineProofSound(kind: .scrub, start: Self.start())
        sound.toSoundSeconds = 0.4
        sound.bytesAtSound = 99
        sound.requestsSinceRequest = 0
        sound.landingArrivedBefore = true
        sound.clockSampleAtFirstMove = 10_441
        sound.sampleRate = 44_100
        sound.sinceStartedSeconds = 0.012
        #expect(EngineProofLog.sound(sound) == "ENGINE-PROOF sound scrub song 1 asked 10000 resumed 10000 landing 8192 dropped 1808 landingByte 40000 askedTick 12800000 bufferTick 12800000 bufferEnd 12288 engine 0.200 toSound 0.400 bytes 99 requests 0 arrived yes clockSample 10441 clockRan 0.010 sinceStarted 0.012")
        #expect(EngineProofLog.network(.wifi, isMetered: true) == "ENGINE-PROOF network wifi metered yes")
        #expect(EngineProofLog.pickParts(source: 0.1, session: nil, loadSent: 0.2) == "ENGINE-PROOF parts source 0.100 session none loadSent 0.200")
    }

    @Test func theSystemLinesSayTheirFactsInOrder() {
        var snapshot = Self.snapshot(ahead: 1.25)
        snapshot.rendererStatus = .rendering
        snapshot.clockRate = 0
        snapshot.renderersMade = 1
        let facts = EngineProofSessionFacts(isOtherAudioPlaying: false, secondaryAudioShouldBeSilencedHint: true)
        #expect(EngineProofLog.stuck(snapshot, app: .background, route: .bluetooth, facts: facts, afterRecovery: false) == "ENGINE-PROOF stuck status rendering code none rate 0.000 made 1 ahead 1.250 state playing song 1 sample 500 app background route bluetooth otherAudio no silenceHint yes")
        #expect(EngineProofLog.stuck(snapshot, app: .active, route: nil, facts: facts, afterRecovery: false).contains(" app active route none otherAudio "))
        snapshot.rendererStatus = .failed
        snapshot.rendererErrorCode = -11_819
        snapshot.renderersMade = 2
        #expect(EngineProofLog.renderer(snapshot) == "ENGINE-PROOF renderer status failed code -11819 rate 0.000 made 2 ahead 1.250 state playing song 1 sample 500")
        #expect(EngineProofLog.stuck(snapshot, app: .active, route: .builtInSpeaker, facts: facts, afterRecovery: true).hasPrefix("ENGINE-PROOF stuckAfterRecovery status failed"))
        snapshot.clockRate = 1
        #expect(EngineProofLog.renderer(snapshot).contains(" rate 1.000 made 2 "))
        #expect(EngineProofLog.rendererNeedsRebuild(code: -11_819) == "ENGINE-PROOF renderer needsRebuild code -11819")
        #expect(EngineProofLog.routeChange(EngineProofRouteReason(code: 2)) == "ENGINE-PROOF route reason oldDeviceUnavailable")
        #expect(EngineProofLog.interruptionBegan(reason: EngineProofInterruptionReason(code: 0)) == "ENGINE-PROOF interruption began reason default")
        #expect(EngineProofLog.interruptionBegan(reason: nil) == "ENGINE-PROOF interruption began reason none")
        #expect(EngineProofLog.activation(errorCode: -50) == "ENGINE-PROOF session activationFailed code -50")
        #expect(EngineProofLog.activation(errorCode: nil) == "ENGINE-PROOF session activated")
        #expect(EngineProofLog.sessionFacts(facts) == "ENGINE-PROOF session otherAudio no silenceHint yes")
        #expect(EngineProofLog.app(.enteredBackground) == "ENGINE-PROOF app enteredBackground")
        #expect(EngineProofLog.recovered(song: 1, sample: 22_050) == "ENGINE-PROOF recovered song 1 sample 22050")
    }

    @Test func theSessionsNumbersBecomeTheSDKsWords() {
        #expect(EngineProofRouteReason(code: 0) == .unknown)
        #expect(EngineProofRouteReason(code: 1) == .newDeviceAvailable)
        #expect(EngineProofRouteReason(code: 2) == .oldDeviceUnavailable)
        #expect(EngineProofRouteReason(code: 3) == .categoryChange)
        #expect(EngineProofRouteReason(code: 4) == .override)
        #expect(EngineProofRouteReason(code: 5) == .unknown)
        #expect(EngineProofRouteReason(code: 6) == .wakeFromSleep)
        #expect(EngineProofRouteReason(code: 7) == .noSuitableRouteForCategory)
        #expect(EngineProofRouteReason(code: 8) == .routeConfigurationChange)
        #expect(EngineProofRouteReason(code: 99) == .unknown)
        #expect(EngineProofInterruptionReason(code: 0) == .otherSession)
        #expect(EngineProofInterruptionReason(code: 2) == .builtInMicMuted)
        #expect(EngineProofInterruptionReason(code: 4) == .routeDisconnected)
        #expect(EngineProofInterruptionReason(code: 6) == .unknown)
    }

    // MARK: - The watchdog

    static let t0 = ContinuousClock.now

    static func at(_ milliseconds: Int) -> ContinuousClock.Instant { t0 + .milliseconds(milliseconds) }

    @Test func aClockThatStandsWhileItShouldRunIsStuckAfterOneSecondOnce() {
        var watchdog = EngineProofWatchdog()
        let standing = Self.snapshot(sample: 500)
        let idle = watchdog.look(standing, wantsToPlay: true, at: Self.at(0))
        #expect(idle == .idle)
        watchdog.arm(byUser: true)
        let first = watchdog.look(standing, wantsToPlay: true, at: Self.at(0))
        #expect(first == .watching)
        let early = watchdog.look(standing, wantsToPlay: true, at: Self.at(999))
        #expect(early == .watching)
        let stuck = watchdog.look(standing, wantsToPlay: true, at: Self.at(1_000))
        #expect(stuck == .stuck)
        #expect(!watchdog.isArmed)
        let after = watchdog.look(standing, wantsToPlay: true, at: Self.at(1_500))
        #expect(after == .idle)

        // The recovery's start arms it again: stuck again is the end of trying.
        watchdog.arm(byUser: false)
        _ = watchdog.look(standing, wantsToPlay: true, at: Self.at(2_000))
        let again = watchdog.look(standing, wantsToPlay: true, at: Self.at(3_000))
        #expect(again == .stuckAfterRecovery)
        #expect(watchdog.hasGivenUp)
        watchdog.arm(byUser: false)
        #expect(!watchdog.isArmed)
        // A user's Play tries once more.
        watchdog.arm(byUser: true)
        #expect(watchdog.isArmed)
        #expect(!watchdog.hasRecovered)
    }

    @Test func aClockThatMovesDisarmsAndARecoveryThatWorkedCountsAsDone() {
        var watchdog = EngineProofWatchdog()
        watchdog.arm(byUser: true)
        _ = watchdog.look(Self.snapshot(sample: 500), wantsToPlay: true, at: Self.at(0))
        let moved = watchdog.look(Self.snapshot(sample: 1_382), wantsToPlay: true, at: Self.at(20))
        #expect(moved == .moving)
        #expect(!watchdog.isArmed)

        // Stuck, recovered, and the new clock moves: a later stuck may recover again.
        watchdog.arm(byUser: true)
        _ = watchdog.look(Self.snapshot(sample: 500), wantsToPlay: true, at: Self.at(0))
        let stuck = watchdog.look(Self.snapshot(sample: 500), wantsToPlay: true, at: Self.at(1_000))
        #expect(stuck == .stuck)
        watchdog.arm(byUser: false)
        _ = watchdog.look(Self.snapshot(sample: 500), wantsToPlay: true, at: Self.at(1_100))
        let works = watchdog.look(Self.snapshot(sample: 1_382), wantsToPlay: true, at: Self.at(1_120))
        #expect(works == .moving)
        #expect(!watchdog.hasRecovered)
        watchdog.arm(byUser: false)
        _ = watchdog.look(Self.snapshot(sample: 9_000), wantsToPlay: true, at: Self.at(5_000))
        let later = watchdog.look(Self.snapshot(sample: 9_000), wantsToPlay: true, at: Self.at(6_000))
        #expect(later == .stuck)
    }

    @Test func aStallAPauseOrAStartThatWaitsIsNotStuck() {
        var watchdog = EngineProofWatchdog()
        watchdog.arm(byUser: true)
        let standing = Self.snapshot(sample: 500)
        _ = watchdog.look(standing, wantsToPlay: true, at: Self.at(0))
        // The engine stalled (it stopped the clock itself): waiting, and the count starts again.
        let stalled = watchdog.look(Self.snapshot(state: .waiting, sample: 500), wantsToPlay: true, at: Self.at(900))
        #expect(stalled == .watching)
        let resumed = watchdog.look(standing, wantsToPlay: true, at: Self.at(1_200))
        #expect(resumed == .watching)
        let notYet = watchdog.look(standing, wantsToPlay: true, at: Self.at(2_100))
        #expect(notYet == .watching)
        // Nothing enqueued, paused by the proof, paused by the engine: not stuck either.
        let empty = watchdog.look(Self.snapshot(sample: 500, ahead: 0), wantsToPlay: true, at: Self.at(5_000))
        #expect(empty == .watching)
        _ = watchdog.look(standing, wantsToPlay: false, at: Self.at(6_000))
        let paused = watchdog.look(standing, wantsToPlay: false, at: Self.at(9_000))
        #expect(paused == .watching)
        let enginePaused = watchdog.look(Self.snapshot(state: .paused, sample: 500), wantsToPlay: true, at: Self.at(12_000))
        #expect(enginePaused == .watching)
        #expect(watchdog.isArmed)
    }
}
