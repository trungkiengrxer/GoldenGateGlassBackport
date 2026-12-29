// Window-free unit tests for synced lyrics (island/Sources/Lyrics.swift & NowPlayingInfo.album).
// Exercises TTML/YRC/LRC parsers, Apple LyricsX sync/interlude/emphasis rules, track normalization,
// bounded disk/memory cache, and the full offline mocked provider waterfall with zero real network calls.
import AppKit
import CoreGraphics
import Foundation
import SwiftUI

private var failures = 0

private func check(_ cond: Bool, _ name: String) {
    print("\(cond ? "OK  " : "FAIL") lyrics.\(name)")
    if !cond { failures += 1 }
}

private func near(_ a: Double, _ b: Double, _ tol: Double = 1e-4) -> Bool {
    abs(a - b) <= tol
}

private final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ value: T) { self.value = value }
    func withLock<R>(_ body: (inout T) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

private func jsonData(_ obj: Any) -> Data {
    try! JSONSerialization.data(withJSONObject: obj)
}

@main
struct LyricsTests {
    static func main() async {
        testNowPlayingAlbum()
        testPrefHelper()
        testNormalizationAndTrackKey()
        testEmphasisRule()
        testTTMLParser()
        testYRCParser()
        testLRCParser()
        testSyncAndInterludeEngine()
        await testWaterfallWordTTMLShortCircuit()
        await testWaterfallLineTTMLFallsThroughToYRC()
        await testWaterfallLineTTMLWinsOverNetEaseLRCAndPlain()
        await testWaterfallBoidu401AndNetEaseRejectionAndLRCLIBRanking()
        await testWaterfallNegativeCacheTTLAndNetworkErrorNotCached()
        await testDiskCacheRoundTripWithGGHome()
        await testStaleTrackCancellation()
        await testRound2MultiVersionMatchingAndValidation()
        testLyricsAnimationMetrics()
        testLyricsHitTargetsAndStockPreservation()
        testCompactAsymmetricGeometry()
        testRound3CoreAnimationEngineMetrics()
        testRound4GlyphWaveAndBackdropMetrics()
        await MainActor.run {
            testLyricsViewsAndModelState()
            testRound4BackdropAndGlyphWaveRendering()
        }

        if failures > 0 {
            print("FAILED \(failures) lyrics tests")
            exit(1)
        }
        print("ALL lyrics tests passed")
    }

    // MARK: - 1. NowPlayingInfo.album

    static func testNowPlayingAlbum() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let info = NowPlayingInfo(mediaRemote: [
            "kMRMediaRemoteNowPlayingInfoTitle": "Blinding Lights",
            "kMRMediaRemoteNowPlayingInfoArtist": "The Weeknd",
            "kMRMediaRemoteNowPlayingInfoAlbum": "After Hours",
            "kMRMediaRemoteNowPlayingInfoDuration": 200.0,
        ], now: t0)
        check(info?.album == "After Hours", "nowPlayingParsesAlbum")

        let legacy = NowPlayingInfo(title: "Song", artist: "Artist", duration: 180, elapsed: 0, rate: 1, timestamp: t0, artwork: nil)
        check(legacy.album == nil, "nowPlayingDefaultAlbumNil")

        let prev = NowPlayingSource.State(info: info, isPlaying: true, bundleID: "com.apple.Music")
        let partial = NowPlayingInfo(mediaRemote: [
            "kMRMediaRemoteNowPlayingInfoTitle": "Blinding Lights",
            "kMRMediaRemoteNowPlayingInfoArtist": "The Weeknd",
            "kMRMediaRemoteNowPlayingInfoDuration": 200.0,
        ], now: t0)
        let resolved = NowPlayingSource.resolveState(info: partial, isPlaying: true, bundleID: "com.apple.Music", previous: prev)
        check(resolved.info?.album == "After Hours", "nowPlayingResolvePreservesAlbumOnSameItem")
    }

    // MARK: - 2. Pref Helper

    private final class IsolatedDefaults: UserDefaults {
        private var store: [String: Any] = [:]
        override func object(forKey defaultName: String) -> Any? { store[defaultName] }
        override func set(_ value: Any?, forKey defaultName: String) { store[defaultName] = value }
        override func bool(forKey defaultName: String) -> Bool { (store[defaultName] as? Bool) ?? false }
    }

    static func testPrefHelper() {
        let defaults = IsolatedDefaults()
        check(syncedLyricsPrefKey == "GGIsland.syncedLyrics", "prefKeyName")
        check(!showsSyncedLyrics(defaults), "prefDefaultsFalse")
        defaults.set(true, forKey: syncedLyricsPrefKey)
        check(showsSyncedLyrics(defaults), "prefReadsTrue")
    }

    // MARK: - 3. Normalization & Track Key

    static func testNormalizationAndTrackKey() {
        check(LyricsTrackKey.normalizeTitle("Bohemian Rhapsody (Remastered 2011)") == "Bohemian Rhapsody", "normTitleRemasteredParens")
        check(LyricsTrackKey.normalizeTitle("Blinding Lights [Radio Edit]") == "Blinding Lights [Radio Edit]", "normTitlePreservesRadioEdit")
        check(LyricsTrackKey.normalizeTitle("Repeat It (2015 Version)") == "Repeat It (2015 Version)", "normTitlePreserves2015Version")
        check(LyricsTrackKey.normalizeTitle("Repeat It (Acoustic Version)") == "Repeat It (Acoustic Version)", "normTitlePreservesAcousticVersion")
        check(LyricsTrackKey.normalizeTitle("Forever Young (feat. Ava Max)") == "Forever Young", "normTitleFeat")
        check(LyricsTrackKey.normalizeTitle("Song Name - 2020 Remaster") == "Song Name", "normTitleDashSuffix")
        check(LyricsTrackKey.normalizeTitle("Chúng Ta Của Hiện Tại") == "Chúng Ta Của Hiện Tại", "normTitleVietnamesePreserved")
        check(LyricsTrackKey.normalizeTitle("(Good boy)") == "(Good boy)", "normTitleMeaningfulParensKept")

        check(LyricsTrackKey.normalizeArtist("Alan Walker, Ava Max") == "Alan Walker", "normArtistComma")
        check(LyricsTrackKey.normalizeArtist("Artist A • Artist B") == "Artist A", "normArtistBullet")
        check(LyricsTrackKey.normalizeArtist("Artist A & Artist B") == "Artist A", "normArtistAmpersand")
        check(LyricsTrackKey.normalizeArtist("Artist A feat. Artist B") == "Artist A", "normArtistFeat")
        check(LyricsTrackKey.normalizeArtist("Artist A x Artist B") == "Artist A", "normArtistCross")
        check(LyricsTrackKey.normalizeArtist("Sơn Tùng M-TP") == "Sơn Tùng M-TP", "normArtistVietnamese")
        check(LyricsTrackKey.normalizeArtist("Lil Nas X") == "Lil Nas X", "normArtistTrailingXKept")
        check(LyricsTrackKey.normalizeArtist("The xx") == "The xx", "normArtistDoubleXKept")

        let k1 = LyricsTrackKey(title: "Blinding Lights (Remastered)", artist: "The Weeknd", album: "After Hours", duration: 200.4)
        let k2 = LyricsTrackKey(title: "blinding lights", artist: "the weeknd", album: nil, duration: 200.0)
        check(k1 != nil && k2 != nil, "trackKeyInitValid")
        check(k1?.normalizedKey == "v2::blinding lights::the weeknd::201", "trackKeyNormalizedKey (\(k1?.normalizedKey ?? "nil"))")
        check(k1?.cacheFilename == k2?.cacheFilename, "trackKeySameHashAcrossRemasterAndRounding")
        check(k1?.cacheFilename.count == 64, "trackKeySha256Length64")
        check(LyricsTrackKey(title: "   ", artist: "Artist") == nil, "trackKeyRejectsEmptyTitle")
    }

    // MARK: - 4. Apple Emphasis Rule

    static func testEmphasisRule() {
        let shortDur = LyricWord(text: "oh", start: 1.0, end: 2.0) // exactly 1.0 s
        check(!shortDur.isEmphasisEligible && near(shortDur.emphasisFactor, 0.0), "emphasisThresholdExclusiveAt1s")

        let eligibleMid = LyricWord(text: "shine", start: 1.0, end: 2.5) // 1.5 s, 5 chars
        check(eligibleMid.isEmphasisEligible && near(eligibleMid.emphasisFactor, 0.5), "emphasisMidFactor0_5")

        let eligibleSeven = LyricWord(text: "1234567", start: 0.0, end: 2.0) // 2.0 s, 7 chars
        check(eligibleSeven.isEmphasisEligible && near(eligibleSeven.emphasisFactor, 1.0), "emphasisMax7CharsAt2s")

        let clampedLong = LyricWord(text: "yeah", start: 0.0, end: 4.5) // 4.5 s -> clamped 1.0
        check(clampedLong.isEmphasisEligible && near(clampedLong.emphasisFactor, 1.0), "emphasisFactorClamped1_0")

        let tooLongWord = LyricWord(text: "12345678", start: 0.0, end: 3.0) // 8 chars -> ineligible
        check(!tooLongWord.isEmphasisEligible && near(tooLongWord.emphasisFactor, 0.0), "emphasisRejects8Chars")
    }

    // MARK: - 5. TTML Parser

    static func testTTMLParser() {
        check(near(parseTTMLTime("27.395") ?? -1, 27.395), "ttmlTimeSeconds")
        check(near(parseTTMLTime("01:27.395") ?? -1, 87.395), "ttmlTimeMMSS")
        check(near(parseTTMLTime("00:00:06.101") ?? -1, 6.101), "ttmlTimeHHMMSS")
        check(near(parseTTMLTime("1:02:03.5") ?? -1, 3723.5), "ttmlTimeHours")
        check(near(parseTTMLTime("12.5s") ?? -1, 12.5), "ttmlTimeTrailingS")
        check(parseTTMLTime("invalid") == nil, "ttmlTimeInvalidNil")

        // Word-synced English + split syllable + background vocals + duet v2 + ignored translation.
        let wordXML = """
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata" xmlns:itunes="http://music.apple.com/lyric-ttml-internal" itunes:timing="Word">
          <body>
            <div>
              <p begin="27.395" end="28.960" ttm:agent="v1">
                <span begin="27.395" end="27.549">I</span> <span begin="27.549" end="27.740">been</span> <span begin="27.740" end="28.100">lo</span><span begin="28.100" end="28.960">ve</span>
              </p>
              <p begin="30.000" end="34.000" ttm:agent="v2">
                <span begin="30.000" end="31.000">Ooh</span> <span begin="31.000" end="32.000">yeah</span>
                <span ttm:role="x-bg"><span begin="31.500" end="32.200">(ooh</span> <span begin="32.200" end="33.500">yeah)</span></span>
                <span ttm:role="x-translation">Ignored translation</span>
              </p>
            </div>
          </body>
        </tt>
        """
        let wordDoc = parseTTML(wordXML)
        check(wordDoc?.kind == .word && wordDoc?.lines.count == 2, "ttmlWordBasicCount")
        if let l0 = wordDoc?.lines.first {
            check(l0.text == "I been love", "ttmlWordJoinsSpacesAndSplitSyllables")
            check(l0.words.count == 4, "ttmlWordFourTokens")
            check(l0.words[0].trailingSpace == true && l0.words[1].trailingSpace == true
                  && l0.words[2].trailingSpace == false && l0.words[3].trailingSpace == false, "ttmlWordTrailingSpaceFlags")
            check(!l0.isOppositeAgent, "ttmlPrimaryAgentV1")
        }
        if let l1 = wordDoc?.lines.last {
            check(l1.text == "Ooh yeah", "ttmlBgAndTranslationDoNotCorruptMainText")
            check(l1.backgroundText == "(ooh yeah)", "ttmlBgTextExtracted")
            check(l1.backgroundWords.count == 2 && l1.backgroundWords[0].trailingSpace && !l1.backgroundWords[1].trailingSpace, "ttmlBgWordsExtracted")
            check(l1.isOppositeAgent, "ttmlOppositeAgentV2")
        }

        // Vietnamese TTML WITHOUT `itunes:timing="Word"` (verified #11 finding).
        let viXML = """
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata">
          <body>
            <div>
              <p begin="25.865" end="29.660" ttm:agent="v1">
                <span begin="25.865" end="26.547">Mùa</span> <span begin="26.547" end="26.881">thu</span> <span begin="26.881" end="27.282">mang</span>
              </p>
            </div>
          </body>
        </tt>
        """
        let viDoc = parseTTML(viXML)
        check(viDoc?.kind == .word, "ttmlVietnameseWordDetectedWithoutItunesAttr")
        check(viDoc?.lines.first?.text == "Mùa thu mang", "ttmlVietnameseDiacriticsPreserved")

        // Line-synced TTML with HH:MM:SS.mmm and untimed x-bg.
        let lineXML = """
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata">
          <body>
            <div>
              <p begin="00:00:06.101" end="00:00:07.874">Eyes closed</p>
              <p begin="00:00:08.000" end="00:00:10.500">Main line <span ttm:role="x-bg">(echo)</span></p>
            </div>
          </body>
        </tt>
        """
        let lineDoc = parseTTML(lineXML)
        check(lineDoc?.kind == .line && lineDoc?.lines.count == 2, "ttmlLineKindAndCount")
        check(near(lineDoc?.lines[0].start ?? -1, 6.101) && near(lineDoc?.lines[0].end ?? -1, 7.874), "ttmlLineHHMMSSTimestamps")
        check(lineDoc?.lines[1].text == "Main line" && lineDoc?.lines[1].backgroundText == "(echo)", "ttmlLineUntimedBg")
    }

    // MARK: - 6. NetEase YRC Parser

    static func testYRCParser() {
        let rawYRC = """
        {"t":0,"c":[{"tx":"作词: "},{"tx":"Abel Tesfaye"}]}
        [0,1000](0,500,0)作词 : (500,500,0)Test
        [1000,900](1000,450,0)作曲：(1450,450,0)Test
        [1500,500](1500,500,0)编曲 : Test
        [2000,500](2000,500,0)制作人 : Test
        [27360,1290](27360,240,0)I've (27600,90,0)been (27690,360,0)tryna (28050,600,0)call
        [30000,1500](30000,500,0)你(30500,500,0)好(31000,500,0)(oh)
        [35000,500](35000,500,0)   
        """
        let doc = parseYRC(rawYRC)
        check(doc?.kind == .word && doc?.provider == "netease", "yrcKindAndProvider")
        check(doc?.lines.count == 2, "yrcStripsJsonCreditsAndEmptyLines (\(doc?.lines.count ?? -1))")
        if let l0 = doc?.lines.first {
            check(near(l0.start, 27.36) && near(l0.end ?? -1, 28.65), "yrcLineTimingSeconds")
            check(l0.text == "I've been tryna call", "yrcEnglishJoin")
            check(l0.words.count == 4 && l0.words[0].trailingSpace && !l0.words[3].trailingSpace, "yrcTrailingSpaces")
            check(near(l0.words[0].start, 27.36) && near(l0.words[0].end, 27.60), "yrcWordMsToSeconds")
        }
        if let l1 = doc?.lines.last {
            check(l1.text == "你好(oh)", "yrcCJKNoSpacesAndParensPreserved")
            check(l1.words.count == 3 && !l1.words[0].trailingSpace && !l1.words[1].trailingSpace, "yrcCJKNoTrailingSpaces")
        }
    }

    // MARK: - 7. LRC & Enhanced LRC Parser

    static func testLRCParser() {
        let rawLRC = """
        {"t":0,"c":[{"tx":"meta"}]}
        [ti:Test Song]
        [ar:Test Artist]
        [al:Test Album]
        [by:Tester]
        [offset:500]
        [00:00.50]作词 : ShouldBeStripped
        [00:12.34][01:02.34]Chorus line
        [00:20.5]Half second frac
        [00:30:125]Colon frac
        [00:35.00]
        [00:45.00]After interlude
        """
        let doc = parseLRC(rawLRC)
        check(doc?.kind == .line, "lrcLineKind")
        check(doc?.lines.count == 5, "lrcMultiTimestampSortedCount (\(doc?.lines.count ?? -1))")
        if let lines = doc?.lines, lines.count == 5 {
            // Offset +500 ms shifts timestamps 0.5 s earlier.
            check(near(lines[0].start, 11.84) && lines[0].text == "Chorus line", "lrcOffsetAndFirstTimestamp")
            check(near(lines[0].end ?? -1, 20.0), "lrcImplicitEndNextStart")
            check(near(lines[1].start, 20.0) && lines[1].text == "Half second frac", "lrcSingleDigitFracPadded")
            check(near(lines[2].start, 29.625) && lines[2].text == "Colon frac", "lrcColonThreeDigitFrac")
            // Empty marker `[00:35.00]` (34.5 s after offset) becomes `end` of line 2!
            check(near(lines[2].end ?? -1, 34.5), "lrcEmptyMarkerSetsPhraseEnd")
            check(near(lines[3].start, 44.5) && lines[3].text == "After interlude", "lrcAfterEmptyMarker")
            check(near(lines[4].start, 61.84) && lines[4].text == "Chorus line" && lines[4].end == nil, "lrcSecondMultiTimestampLastEndNil")
        }

        // Negative offset shifts timestamps later.
        let negOffset = parseLRC("[offset:-250]\n[00:10.00]Line")
        check(near(negOffset?.lines.first?.start ?? -1, 10.25), "lrcNegativeOffsetShiftsLater")

        // Enhanced LRC with inline `<mm:ss.xx>` word timestamps.
        let elrc = """
        [00:10.00]<00:10.00>Hel<00:10.30>lo <00:10.60>world<00:11.50>
        [00:12.00]<00:12.00>Second <00:12.50>line
        """
        let elrcDoc = parseLRC(elrc)
        check(elrcDoc?.kind == .word && elrcDoc?.lines.count == 2, "elrcWordKindAndCount")
        if let l0 = elrcDoc?.lines.first {
            check(l0.text == "Hello world", "elrcJoinedText")
            check(l0.words.count == 3, "elrcThreeWords")
            check(!l0.words[0].trailingSpace && l0.words[1].trailingSpace && !l0.words[2].trailingSpace, "elrcSplitSyllableAndSpace")
            check(near(l0.words[2].end, 11.50) && near(l0.end ?? -1, 11.50), "elrcTrailingEndTag")
        }
    }

    // MARK: - 8. Time-Sync & Interlude Engine

    static func testSyncAndInterludeEngine() {
        let lines = [
            LyricLine(id: 0, start: 10.0, end: 13.0, text: "First"),
            LyricLine(id: 1, start: 14.0, end: 17.0, text: "Second"),    // 1 s short gap (< 5 s)
            LyricLine(id: 2, start: 25.0, end: 29.0, text: "Third"),     // 8 s interlude gap (17..25)
            LyricLine(id: 3, start: 27.0, end: 31.0, text: "Overlap"),   // overlaps line 2 (27..29)
            LyricLine(id: 4, start: 28.0, end: 32.0, text: "Overlap3"),  // 3rd overlap capped to max 2
        ]
        let doc = LyricsDocument(kind: .line, provider: "test", lines: lines)

        // Pre-start interlude (0..10 s is >= 5 s).
        let pre = LyricsEngine.activeState(in: doc, at: 5.0)
        check(pre.activeIndex == nil && pre.activeLine == nil && pre.activeIndices.isEmpty, "syncPreStartNoActiveLine")
        check(pre.interlude != nil && near(pre.interlude!.start, 0.0) && near(pre.interlude!.end, 10.0) && near(pre.interlude!.progress, 0.5),
              "syncPreStartInterlude")

        // Headstart 0.1 s: 9.85 -> still pre-start; 9.95 -> line 0 active!
        check(LyricsEngine.activeState(in: doc, at: 9.85).activeIndex == nil, "syncBeforeHeadstart")
        let atHeadstart = LyricsEngine.activeState(in: doc, at: 9.95)
        check(atHeadstart.activeIndex == 0 && atHeadstart.activeIndices == 0..<1 && atHeadstart.interlude == nil, "syncHeadstart0_1s")

        // Short gap (< 5 s) between line 0 (end 13) and line 1 (start 14) does NOT trigger interlude.
        let shortGap = LyricsEngine.activeState(in: doc, at: 13.5)
        check(shortGap.activeIndex == 0 && shortGap.interlude == nil, "syncShortGapNoInterlude")

        // Instrumental interlude (>= 5 s) between line 1 (end 17) and line 2 (start 25).
        let inter = LyricsEngine.activeState(in: doc, at: 21.0)
        check(inter.activeIndex == nil && inter.activeLine == nil && inter.activeIndices.isEmpty, "syncMidSongInterludeNoActive")
        check(inter.interlude != nil && near(inter.interlude!.start, 17.0) && near(inter.interlude!.end, 25.0) && near(inter.interlude!.progress, 0.5),
              "syncMidSongInterludeProgress")

        // Overlapping lines: at t = 27.5 (headstart 27.6), lines 2 (end 29) and 3 (start 27) overlap.
        let ov2 = LyricsEngine.activeState(in: doc, at: 27.5)
        check(ov2.activeIndex == 3 && ov2.activeIndices == 2..<4, "syncOverlappingTwoLines")

        // 3 overlapping lines capped at maxSelectedLines = 2.
        let ov3 = LyricsEngine.activeState(in: doc, at: 28.5)
        check(ov3.activeIndex == 4 && ov3.activeIndices == 3..<5 && ov3.activeIndices.count == 2, "syncOverlapCappedAtMax2")

        // Word & line progress clamping.
        let w = LyricWord(text: "hi", start: 10.0, end: 12.0)
        check(near(LyricsEngine.wordProgress(w, at: 9.0), 0.0), "wordProgressBefore0")
        check(near(LyricsEngine.wordProgress(w, at: 11.0), 0.5), "wordProgressMid0_5")
        check(near(LyricsEngine.wordProgress(w, at: 15.0), 1.0), "wordProgressAfter1")
        check(near(LyricsEngine.lineProgress(lines[0], nextStart: 14.0, at: 11.5), 0.5), "lineProgressExplicitEnd")
        let noEndLine = LyricLine(id: 0, start: 10.0, end: nil, text: "x")
        check(near(LyricsEngine.lineProgress(noEndLine, nextStart: 14.0, at: 12.0), 0.5), "lineProgressNextStartFallback")

        // Plain lyrics returns empty state.
        let plain = LyricsDocument(kind: .plain, provider: "lrclib", lines: [LyricLine(id: 0, start: 0, text: "Plain")])
        check(LyricsEngine.activeState(in: plain, at: 5.0) == .empty, "syncPlainReturnsEmpty")
    }

    // MARK: - 9. Waterfall Tests (Offline Mocked Transport)

    static func makeTempCacheDir() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gg-lyrics-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func testWaterfallWordTTMLShortCircuit() async {
        let dir = makeTempCacheDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let hosts = LockedBox<[String]>([])
        let wordTTML = #"<tt><body><div><p begin="1.0" end="2.0"><span begin="1.0" end="1.5">Hi</span> <span begin="1.5" end="2.0">there</span></p><p begin="170.0" end="175.0"><span begin="170.0" end="175.0">End</span></p></div></body></tt>"#

        let service = LyricsService(cacheDirectory: dir, fetchData: { req in
            let host = req.url?.host ?? ""
            hosts.withLock { $0.append(host) }
            if host == "lyrics-api.boidu.dev" {
                return (jsonData(["ttml": wordTTML]), 200)
            }
            return (Data(), 404)
        })
        let key = LyricsTrackKey(title: "Blinding Lights", artist: "The Weeknd", duration: 200)!
        let status = await service.fetch(for: key)
        let called = hosts.withLock { $0 }
        if case .loaded(let doc) = status {
            check(doc.kind == .word && doc.provider == "boidu" && called == ["lyrics-api.boidu.dev"],
                  "waterfallWordTTMLShortCircuits (\(called))")
        } else {
            check(false, "waterfallWordTTMLShortCircuits (got \(status))")
        }
    }

    static func testWaterfallLineTTMLFallsThroughToYRC() async {
        let dir = makeTempCacheDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let hosts = LockedBox<[String]>([])
        let lineTTML = #"<tt><body><div><p begin="00:00:05.000" end="00:00:08.000">Line only</p><p begin="00:02:40.000" end="00:02:45.000">Outro</p></div></body></tt>"#
        let yrc = "[5000,2000](5000,1000,0)Word (6000,1000,0)sync\n[160000,2000](160000,2000,0)End"

        let service = LyricsService(cacheDirectory: dir, fetchData: { req in
            let url = req.url!.absoluteString
            hosts.withLock { $0.append(req.url?.host ?? "") }
            if url.contains("boidu.dev") {
                return (jsonData(["ttml": lineTTML]), 200)
            }
            if url.contains("music.163.com/api/search/get") {
                return (jsonData(["code": 200, "result": ["songs": [["id": 42, "name": "Test Song", "duration": 200_000, "artists": [["name": "Test Artist"]]]]]]), 200)
            }
            if url.contains("music.163.com/api/song/lyric") {
                return (jsonData(["yrc": ["lyric": yrc], "lrc": ["lyric": "[00:05.00]Fallback"]]), 200)
            }
            return (Data(), 404)
        })
        let key = LyricsTrackKey(title: "Test Song", artist: "Test Artist", duration: 200)!
        let status = await service.fetch(for: key)
        let called = hosts.withLock { $0 }
        if case .loaded(let doc) = status {
            check(doc.kind == .word && doc.provider == "netease" && !called.contains("lrclib.net"),
                  "waterfallLineTTMLFallsThroughToYRC")
        } else {
            check(false, "waterfallLineTTMLFallsThroughToYRC (got \(status))")
        }
    }

    static func testWaterfallLineTTMLWinsOverNetEaseLRCAndPlain() async {
        let dir = makeTempCacheDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let lineTTML = #"<tt><body><div><p begin="00:00:05.000" end="00:00:08.000">Exact TTML line</p><p begin="00:02:30.000" end="00:02:35.000">End</p></div></body></tt>"#

        let service = LyricsService(cacheDirectory: dir, fetchData: { req in
            let url = req.url!.absoluteString
            if url.contains("boidu.dev") {
                return (jsonData(["ttml": lineTTML]), 200)
            }
            if url.contains("music.163.com/api/search/get") {
                return (jsonData(["code": 200, "result": ["songs": [["id": 99, "name": "Forever Young", "duration": 178_000, "artists": [["name": "Alan Walker"]]]]]]), 200)
            }
            if url.contains("music.163.com/api/song/lyric") {
                return (jsonData(["yrc": ["lyric": ""], "lrc": ["lyric": "[00:05.00]NetEase LRC"]]), 200)
            }
            if url.contains("lrclib.net") {
                return (jsonData(["plainLyrics": "Plain only"]), 200)
            }
            return (Data(), 404)
        })
        let key = LyricsTrackKey(title: "Forever Young", artist: "Alan Walker", duration: 178)!
        let status = await service.fetch(for: key)
        if case .loaded(let doc) = status {
            check(doc.kind == .line && doc.provider == "boidu" && doc.lines.first?.text == "Exact TTML line",
                  "waterfallLineTTMLWinsOverNetEaseLRCAndPlain")
        } else {
            check(false, "waterfallLineTTMLWinsOverNetEaseLRCAndPlain (got \(status))")
        }
    }

    static func testWaterfallBoidu401AndNetEaseRejectionAndLRCLIBRanking() async {
        let dir = makeTempCacheDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let urls = LockedBox<[String]>([])

        let service = LyricsService(cacheDirectory: dir, fetchData: { req in
            let url = req.url!.absoluteString
            urls.withLock { $0.append(url) }
            if url.contains("boidu.dev") {
                return (jsonData(["error": "API key required"]), 401)
            }
            if url.contains("music.163.com/api/search/get") {
                // Song 1: wrong title "Alone" (matching dur); Song 2: right title but duration off by 15 s (> 6 s).
                return (jsonData([
                    "code": 200,
                    "result": [
                        "songs": [
                            ["id": 1, "name": "Alone", "duration": 233_000, "artists": [["name": "Sơn Tùng M-TP"]]],
                            ["id": 2, "name": "Lạc Trôi", "duration": 248_000, "artists": [["name": "Sơn Tùng M-TP"]]],
                        ],
                    ],
                ]), 200)
            }
            if url.contains("lrclib.net/api/get") {
                // Both with-album and without-album return 404 to test fallback to /api/search.
                return (Data(), 404)
            }
            if url.contains("lrclib.net/api/search") {
                return (jsonData([
                    ["trackName": "Lạc Trôi", "artistName": "Sơn Tùng M-TP", "duration": 250.0, "syncedLyrics": "[00:10.00]Far duration\n[03:30.00]End"],
                    ["trackName": "Lạc Trôi", "artistName": "Sơn Tùng M-TP", "duration": 233.2, "syncedLyrics": "[00:10.00]Closest duration\n[03:30.00]End"],
                    ["trackName": "Lạc Trôi", "artistName": "Sơn Tùng M-TP", "duration": 233.0, "plainLyrics": "Plain no synced"],
                ]), 200)
            }
            return (Data(), 404)
        })

        let key = LyricsTrackKey(title: "Lạc Trôi", artist: "Sơn Tùng M-TP", album: "Single", duration: 233)!
        let status = await service.fetch(for: key)
        let called = urls.withLock { $0 }
        let neteaseLyricCalled = called.contains { $0.contains("music.163.com/api/song/lyric") }
        let lrclibWithAlbum = called.contains { $0.contains("lrclib.net/api/get") && $0.contains("album_name=") }
        let lrclibWithoutAlbum = called.contains { $0.contains("lrclib.net/api/get") && !$0.contains("album_name=") }
        check(!neteaseLyricCalled, "waterfallNetEaseRejectsMismatchTitleAndDuration")
        check(lrclibWithAlbum && lrclibWithoutAlbum, "waterfallLRCLIBRetriesWithoutAlbum")
        if case .loaded(let doc) = status {
            check(doc.provider == "lrclib" && doc.lines.first?.text == "Closest duration",
                  "waterfallBoidu401FallsThroughToRankedLRCLIB")
        } else {
            check(false, "waterfallBoidu401FallsThroughToRankedLRCLIB (got \(status))")
        }
    }

    static func testWaterfallNegativeCacheTTLAndNetworkErrorNotCached() async {
        let dir = makeTempCacheDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let clock = LockedBox<Date>(Date(timeIntervalSince1970: 1_700_000_000))
        let callCount = LockedBox<Int>(0)
        let mode = LockedBox<String>("networkError")

        let service = LyricsService(cacheDirectory: dir, now: { clock.withLock { $0 } }, fetchData: { req in
            callCount.withLock { $0 += 1 }
            let m = mode.withLock { $0 }
            if m == "networkError" {
                throw URLError(.notConnectedToInternet)
            }
            if m == "cleanMiss" {
                return (Data(), 404)
            }
            if req.url?.host == "lrclib.net" && req.url?.path == "/api/get" {
                return (jsonData([
                    "trackName": "Unknown Track",
                    "artistName": "Unknown Artist",
                    "duration": 180.0,
                    "syncedLyrics": "[00:01.00]Recovered\n[02:30.00]End",
                ]), 200)
            }
            return (Data(), 404)
        })

        let key = LyricsTrackKey(title: "Unknown Track", artist: "Unknown Artist", duration: 180)!

        // 1. Network error -> .unavailable, NOT cached as negative miss.
        let s1 = await service.fetch(for: key)
        check(s1 == .unavailable, "networkErrorReturnsUnavailable")
        let callsAfterErr = callCount.withLock { $0 }

        // 2. Clean 404 miss -> retries network (proving error wasn't negative-cached) and now caches negative miss.
        mode.withLock { $0 = "cleanMiss" }
        let s2 = await service.fetch(for: key)
        let callsAfterMiss = callCount.withLock { $0 }
        check(s2 == .unavailable && callsAfterMiss > callsAfterErr, "networkErrorNotNegativeCached")

        // 3. Within 24 h TTL -> served from negative cache with zero network calls.
        clock.withLock { $0 = $0.addingTimeInterval(23 * 3600) }
        mode.withLock { $0 = "hit" }
        let s3 = await service.fetch(for: key)
        let callsWithinTTL = callCount.withLock { $0 }
        check(s3 == .unavailable && callsWithinTTL == callsAfterMiss, "negativeCacheHitsWithin24hTTL")

        // 4. After 24 h TTL expires -> retries network and succeeds!
        clock.withLock { $0 = $0.addingTimeInterval(2 * 3600) }
        let s4 = await service.fetch(for: key)
        if case .loaded(let doc) = s4 {
            check(doc.lines.first?.text == "Recovered", "negativeCacheExpiresAfter24h")
        } else {
            check(false, "negativeCacheExpiresAfter24h (got \(s4))")
        }
    }

    static func testDiskCacheRoundTripWithGGHome() async {
        let tempHome = FileManager.default.temporaryDirectory.appendingPathComponent("gg-home-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempHome, withIntermediateDirectories: true)
        let prevHome = getenv("GG_HOME").map { String(cString: $0) }
        setenv("GG_HOME", tempHome.path, 1)
        defer {
            if let prevHome { setenv("GG_HOME", prevHome, 1) } else { unsetenv("GG_HOME") }
            try? FileManager.default.removeItem(at: tempHome)
        }

        let wordTTML = #"<tt><body><div><p begin="2.0" end="4.0"><span begin="2.0" end="3.0">Disk</span> <span begin="3.0" end="4.0">cached</span></p><p begin="150.0" end="155.0"><span begin="150.0" end="155.0">End</span></p></div></body></tt>"#
        let writer = LyricsService(fetchData: { req in
            if req.url?.host == "lyrics-api.boidu.dev" { return (jsonData(["ttml": wordTTML]), 200) }
            return (Data(), 404)
        })
        let key = LyricsTrackKey(title: "Disk Song", artist: "Disk Artist", duration: 180)!
        let first = await writer.fetch(for: key)
        check({ if case .loaded = first { return true }; return false }(), "diskCacheWritesEntry")

        let expectedPath = tempHome.appendingPathComponent("Library/Caches/GoldenGate/lyrics/\(key.cacheFilename).json")
        check(FileManager.default.fileExists(atPath: expectedPath.path), "diskCacheUsesGGHomePath")

        // Second fresh service with empty memory cache must load from disk with zero network calls.
        let netCalls = LockedBox<Int>(0)
        let reader = LyricsService(fetchData: { _ in
            netCalls.withLock { $0 += 1 }
            return (Data(), 404)
        })
        let loaded = await reader.fetch(for: key)
        if case .loaded(let doc) = loaded {
            check(doc.kind == .word && doc.lines.first?.text == "Disk cached" && netCalls.withLock { $0 } == 0,
                  "diskCacheRoundTripZeroNetwork")
        } else {
            check(false, "diskCacheRoundTripZeroNetwork (got \(loaded))")
        }
    }

    static func testStaleTrackCancellation() async {
        let dir = makeTempCacheDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = LyricsService(cacheDirectory: dir, fetchData: { req in
            let url = req.url!.absoluteString
            if url.contains("Slow") {
                try? await Task.sleep(nanoseconds: 200_000_000)
                if url.contains("boidu.dev") {
                    let ttml = #"<tt><body><div><p begin="1.0" end="2.0"><span begin="1.0" end="2.0">STALE</span></p><p begin="150.0" end="155.0"><span begin="150.0" end="155.0">End</span></p></div></body></tt>"#
                    return (jsonData(["ttml": ttml]), 200)
                }
            }
            if url.contains("Fast") && url.contains("boidu.dev") {
                try? await Task.sleep(nanoseconds: 20_000_000)
                let ttml = #"<tt><body><div><p begin="1.0" end="2.0"><span begin="1.0" end="2.0">FRESH</span></p><p begin="150.0" end="155.0"><span begin="150.0" end="155.0">End</span></p></div></body></tt>"#
                return (jsonData(["ttml": ttml]), 200)
            }
            return (Data(), 404)
        })

        let observed = LockedBox<[LyricsStatus]>([])
        let slowKey = LyricsTrackKey(title: "Slow Track", artist: "Artist", duration: 180)!
        let fastKey = LyricsTrackKey(title: "Fast Track", artist: "Artist", duration: 180)!

        await MainActor.run {
            service.request(for: slowKey) { status in observed.withLock { $0.append(status) } }
            service.request(for: fastKey) { status in observed.withLock { $0.append(status) } }
        }

        // Wait longer than Slow Track's delay to ensure stale response would have landed if unguarded.
        try? await Task.sleep(nanoseconds: 320_000_000)

        let statuses = observed.withLock { $0 }
        let loadedTexts = statuses.compactMap { status -> String? in
            if case .loaded(let doc) = status { return doc.lines.first?.text }
            return nil
        }
        check(loadedTexts == ["FRESH"], "staleTrackCancellationOnlyDeliversFresh (\(loadedTexts))")
    }

    // MARK: - 9b. Round 2 Multi-Version Matching, Cache Keys & Validation

    static func testRound2MultiVersionMatchingAndValidation() async {
        // 1. "Repeat It" (191 s) vs "Repeat It (2015 Version)" (209 s) vs "Repeat It (Acoustic Version)" (190 s)
        let repOrig = LyricsTrackKey(title: "Repeat It", artist: "Martin Garrix & Ed Sheeran", duration: 191.0)!
        let repOrigRound = LyricsTrackKey(title: "Repeat It", artist: "Martin Garrix & Ed Sheeran", duration: 191.7)!
        let rep2015 = LyricsTrackKey(title: "Repeat It (2015 Version)", artist: "Martin Garrix & Ed Sheeran", duration: 209.0)!
        let repAcoustic = LyricsTrackKey(title: "Repeat It (Acoustic Version)", artist: "Martin Garrix & Ed Sheeran", duration: 190.0)!

        check(repOrig.normalizedKey == repOrigRound.normalizedKey, "repeatItDurationBucketAbsorbsSubSecondRounding")
        check(repOrig.normalizedKey != rep2015.normalizedKey && repOrig.cacheFilename != rep2015.cacheFilename, "repeatItOrigVs2015DistinctKeys")
        check(repOrig.normalizedKey != repAcoustic.normalizedKey && repOrig.cacheFilename != repAcoustic.cacheFilename, "repeatItOrigVsAcousticDistinctKeys")
        check(rep2015.normalizedKey != repAcoustic.normalizedKey && rep2015.cacheFilename != repAcoustic.cacheFilename, "repeatIt2015VsAcousticDistinctKeys")
        check(rep2015.versionTokens.contains("version:2015"), "repeatIt2015ExtractsVersionToken")
        check(repAcoustic.versionTokens.contains("acoustic"), "repeatItAcousticExtractsAcousticToken")

        // 2. "All Too Well" (329 s) vs "All Too Well (10 Minute Version) (Taylor's Version)" (613 s)
        let atwOrig = LyricsTrackKey(title: "All Too Well", artist: "Taylor Swift", duration: 329)!
        let atw10m = LyricsTrackKey(title: "All Too Well (10 Minute Version) (Taylor's Version)", artist: "Taylor Swift", duration: 613)!
        check(atwOrig.normalizedKey != atw10m.normalizedKey && atwOrig.cacheFilename != atw10m.cacheFilename, "allTooWellDistinctKeys")
        check(atw10m.versionTokens.contains("10 minute") && atw10m.versionTokens.contains("taylors version"), "allTooWellExtractsVersionTokens")
        check(!LyricsService.titlesMatch(atwOrig.rawTitle, atw10m.rawTitle), "allTooWellRejectsCrossVersionMatch")

        // 3. "Creep" (239 s) vs "Creep (Acoustic)" (259 s) and dash-vs-paren equivalence
        let creepOrig = LyricsTrackKey(title: "Creep", artist: "Radiohead", duration: 239)!
        let creepAcoustic = LyricsTrackKey(title: "Creep (Acoustic)", artist: "Radiohead", duration: 259)!
        check(creepOrig.normalizedKey != creepAcoustic.normalizedKey, "creepOrigVsAcousticDistinctKeys")
        check(LyricsService.titlesMatch("Creep (Acoustic)", "Creep - Acoustic"), "creepParenMatchesDashAcoustic")
        check(!LyricsService.titlesMatch("Creep", "Creep - Acoustic"), "creepOrigRejectsAcoustic")

        // 4. Strict title matching: "Repeat It" must NEVER match "Rewind Repeat It" or other versions
        check(!LyricsService.titlesMatch("Repeat It", "Rewind Repeat It"), "repeatItRejectsRewindRepeatIt")
        check(!LyricsService.titlesMatch("Repeat It (2015 Version)", "Rewind Repeat It"), "repeatIt2015RejectsRewindRepeatIt")
        check(!LyricsService.titlesMatch("Repeat It", "Repeat It (2015 Version)"), "repeatItRejects2015Version")
        check(!LyricsService.titlesMatch("Repeat It", "Repeat It (Acoustic Version)"), "repeatItRejectsAcousticVersion")
        check(!LyricsService.titlesMatch("Summertime Sadness", "Summertime Sadness (Cedric Gervais Remix)"), "summertimeSadnessRejectsRemix")
        check(LyricsService.titlesMatch("Repeat It (2015 Version)", "Repeat It - 2015 Version"), "repeatIt2015MatchesDashVariant")

        // 5. Post-parse timeline sanity check (210 s lyrics on 191 s track + truncated junk)
        let tooLongDoc = LyricsDocument(kind: .line, provider: "boidu", lines: [
            LyricLine(id: 0, start: 9.0, end: 13.0, text: "Start"),
            LyricLine(id: 1, start: 207.0, end: 210.0, text: "Way past 191 s"),
        ])
        check(!LyricsService.passesTimelineSanity(tooLongDoc, trackDuration: 191.0), "sanityRejectsLyricsPastTrackEnd")
        check(LyricsService.passesTimelineSanity(tooLongDoc, trackDuration: 209.0), "sanityAcceptsMatchingTrackEnd")

        let truncatedJunk = LyricsDocument(kind: .line, provider: "lrclib", lines: [
            LyricLine(id: 0, start: 1.0, end: 3.0, text: "Junk"),
            LyricLine(id: 1, start: 5.0, end: 8.0, text: "Only 8 seconds"),
        ])
        check(!LyricsService.passesTimelineSanity(truncatedJunk, trackDuration: 191.0), "sanityRejectsTruncatedJunk")

        // 6. LRCLIB /api/get & /api/search reject mismatched duration (>4s), version qualifier, and wrong artist
        let dir1 = makeTempCacheDir()
        defer { try? FileManager.default.removeItem(at: dir1) }
        let service1 = LyricsService(cacheDirectory: dir1, fetchData: { req in
            let url = req.url!.absoluteString
            if url.contains("lrclib.net/api/get") {
                // Mistagged /api/get returning Acoustic Version for original Repeat It
                return (jsonData([
                    "trackName": "Repeat It (Acoustic Version)",
                    "artistName": "Martin Garrix & Ed Sheeran",
                    "duration": 190.0,
                    "syncedLyrics": "[00:04.88]Wrong acoustic\n[03:03.88]End",
                ]), 200)
            }
            if url.contains("lrclib.net/api/search") {
                return (jsonData([
                    // Rejected: 3 s junk duration
                    ["trackName": "Repeat It", "artistName": "Martin Garrix", "duration": 3.0, "syncedLyrics": "[00:01.00]Junk"],
                    // Rejected: 2015 Version (version token mismatch + 19 s duration delta)
                    ["trackName": "Repeat It (2015 Version)", "artistName": "Martin Garrix, Ed Sheeran", "duration": 210.0, "syncedLyrics": "[00:09.34]2015\n[03:27.05]End"],
                    // Rejected: Acoustic Version (version token mismatch despite 1 s duration delta)
                    ["trackName": "Repeat It (Acoustic Version)", "artistName": "Martin Garrix & Ed Sheeran", "duration": 190.0, "syncedLyrics": "[00:04.88]Acoustic\n[03:03.88]End"],
                    // Rejected: Wrong artist
                    ["trackName": "Repeat It", "artistName": "Totally Different Band", "duration": 191.0, "syncedLyrics": "[00:08.00]Wrong artist\n[03:04.00]End"],
                    // Accepted: exact match!
                    ["trackName": "Repeat It", "artistName": "Martin Garrix & Ed Sheeran", "duration": 191.5, "syncedLyrics": "[00:08.83]Exact 2026 original\n[03:04.98]End"],
                ]), 200)
            }
            return (Data(), 404)
        })
        let resOrig = await service1.fetch(for: repOrig)
        if case .loaded(let doc) = resOrig {
            check(doc.lines.first?.text == "Exact 2026 original", "lrclibRejectsWrongVersionDurationAndArtist")
        } else {
            check(false, "lrclibRejectsWrongVersionDurationAndArtist (got \(resOrig))")
        }

        // 7. Two-pass exact-first query strategy: rawTitle + rawArtist queried BEFORE strippedTitle + primaryArtist,
        //    and Pass 2 preserves arrangement qualifiers like "(2015 Version)".
        let dir2 = makeTempCacheDir()
        defer { try? FileManager.default.removeItem(at: dir2) }
        let lrclibQueries = LockedBox<[(track: String, artist: String)]>([])
        let service2 = LyricsService(cacheDirectory: dir2, fetchData: { req in
            guard let url = req.url, let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
                return (Data(), 404)
            }
            if url.host == "lrclib.net" && url.path == "/api/get" {
                let t = comps.queryItems?.first(where: { $0.name == "track_name" })?.value ?? ""
                let a = comps.queryItems?.first(where: { $0.name == "artist_name" })?.value ?? ""
                lrclibQueries.withLock { $0.append((t, a)) }
                // Fail Pass 1 (with feat + collab), succeed on Pass 2 (primary artist + preserved 2015 Version).
                if t == "Repeat It (2015 Version)" && a == "Martin Garrix" {
                    return (jsonData([
                        "trackName": "Repeat It (2015 Version)",
                        "artistName": "Martin Garrix, Ed Sheeran",
                        "duration": 210.0,
                        "syncedLyrics": "[00:09.34]Stay for the night\n[03:27.05]So rewind, repeat it",
                    ]), 200)
                }
            }
            return (Data(), 404)
        })
        let collab2015 = LyricsTrackKey(title: "Repeat It (2015 Version) (feat. Ed Sheeran)", artist: "Martin Garrix & Ed Sheeran", duration: 209.0)!
        let res2015 = await service2.fetch(for: collab2015)
        let queries = lrclibQueries.withLock { $0 }
        check(queries.count == 2
              && queries[0].track == "Repeat It (2015 Version) (feat. Ed Sheeran)"
              && queries[0].artist == "Martin Garrix & Ed Sheeran"
              && queries[1].track == "Repeat It (2015 Version)"
              && queries[1].artist == "Martin Garrix",
              "twoPassExactFirstThenRelaxedPreservingVersion (\(queries))")
        if case .loaded(let doc) = res2015 {
            check(doc.lines.first?.text == "Stay for the night", "twoPassLoadsCorrect2015Lyrics")
        } else {
            check(false, "twoPassLoadsCorrect2015Lyrics (got \(res2015))")
        }
    }

    // MARK: - 10. Apple LyricsX Animation & Visual Metrics

    static func testLyricsAnimationMetrics() {
        typealias A = LyricsAnimationMetrics

        // Dynamic line-change scroll spring bounds (0.2 s -> 0.75 s).
        let fast = A.lineChangeSpring(availableDuration: 0.1)
        check(near(fast.response, 0.48) && near(fast.dampingRatio, 0.90), "springDynamicFastClamp")
        let atLo = A.lineChangeSpring(availableDuration: 0.2)
        check(near(atLo.response, 0.48) && near(atLo.dampingRatio, 0.90), "springDynamicAt0_2s")
        let mid = A.lineChangeSpring(availableDuration: 0.475)
        check(near(mid.response, 0.615) && near(mid.dampingRatio, 0.84), "springDynamicMid")
        let slow = A.lineChangeSpring(availableDuration: 1.5)
        check(near(slow.response, 0.75) && near(slow.dampingRatio, 0.78), "springDynamicSlowClamp")
        let fallback = A.lineChangeSpring(availableDuration: nil)
        check(near(fallback.mass, 1.0) && near(fallback.stiffness, 100.0) && near(fallback.damping, 18.0), "springFallbackValues")

        // Tap-to-jump, syllable lift, and background vocal springs.
        check(near(A.tapToJumpSpring.mass, 2.0) && near(A.tapToJumpSpring.stiffness, 260.0) && near(A.tapToJumpSpring.damping, 50.0),
              "springTapToJump")
        check(near(A.syllableLiftSpring.mass, 1.0) && near(A.syllableLiftSpring.stiffness, 14.0) && near(A.syllableLiftSpring.damping, 7.0),
              "springSyllableLift")
        check(near(A.bgVocalShowSpring.mass, 1.0) && near(A.bgVocalShowSpring.stiffness, 30.0) && near(A.bgVocalShowSpring.damping, 9.0),
              "springBgVocalShow")
        check(near(A.bgVocalHideSpring.dampingRatio, 1.0) && near(A.bgVocalHideSpring.response, 0.2), "springBgVocalHide")

        // Cascading stagger delay (0.02 s cadence).
        check(near(A.cascadeDelay(rank: 0), 0.0) && near(A.cascadeDelay(rank: 1), 0.0)
              && near(A.cascadeDelay(rank: 2), 0.02) && near(A.cascadeDelay(rank: 4), 0.06), "cascadeDelayCadence")

        // Progressive Gaussian blur curve tuned for 18 pt compact lyrics (0 / 1.2 past / 0.6, 1.1, 1.6 future).
        let active = 3..<4
        check(near(Double(A.blurRadius(lineIndex: 3, activeIndices: active)), 0.0), "blurActive0")
        check(near(Double(A.blurRadius(lineIndex: 2, activeIndices: active)), 1.2), "blurPast1_2")
        check(near(Double(A.blurRadius(lineIndex: 0, activeIndices: active)), 1.2), "blurFarPastFlat1_2")
        check(near(Double(A.blurRadius(lineIndex: 4, activeIndices: active)), 0.6), "blurFutureD1_0_6")
        check(near(Double(A.blurRadius(lineIndex: 5, activeIndices: active)), 1.1), "blurFutureD2_1_1")
        check(near(Double(A.blurRadius(lineIndex: 6, activeIndices: active)), 1.6), "blurFutureD3_1_6")
        check(near(Double(A.blurRadius(lineIndex: 9, activeIndices: active)), 1.6), "blurFutureD6Clamped1_6")
        check(near(Double(A.blurRadius(lineIndex: 6, activeIndices: active, isScrolling: true)), 0.0), "blurDisabledWhileScrolling")
        check(near(Double(A.blurRadius(lineIndex: 6, activeIndices: active, reduceMotion: true)), 0.0), "blurDisabledReduceMotion")

        // Opacity hierarchy tuned for adjacent-line preview legibility.
        check(near(A.lineOpacity(lineIndex: 3, activeIndices: active, isScrolling: false), 1.0), "opacityActive1_0")
        check(near(A.lineOpacity(lineIndex: 4, activeIndices: active, isScrolling: false), 0.48), "opacityNextD1_0_48")
        check(near(A.lineOpacity(lineIndex: 5, activeIndices: active, isScrolling: false), 0.38), "opacityFutureD2_0_38")
        check(near(A.lineOpacity(lineIndex: 6, activeIndices: active, isScrolling: false), 0.30), "opacityFutureD3_0_30")
        check(near(A.lineOpacity(lineIndex: 2, activeIndices: active, isScrolling: false), 0.38), "opacityPast0_38")
        check(near(A.lineOpacity(lineIndex: 4, activeIndices: active, isScrolling: true), 0.55), "opacityManualScroll0_55")

        // 3-dot instrumental interlude choreography (breath 0.90...1.20x, sequential fill, 1.8 s exit).
        let inter = InstrumentalInterlude(start: 10.0, end: 20.0, progress: 0.5)
        let startFrame = A.interludeFrame(interlude: inter, at: 10.2)
        check(startFrame.dotOpacities.count == 3 && near(startFrame.dotOpacities[0], 0.1)
              && near(startFrame.dotOpacities[2], 0.1) && near(startFrame.containerOpacity, 1.0), "interludeInitialPendingDots")
        check(startFrame.containerScale >= 0.90 - 1e-4 && startFrame.containerScale <= 1.20 + 1e-4, "interludeBreathWithinBounds")

        let midFrame = A.interludeFrame(interlude: inter, at: 14.6)
        check(midFrame.dotOpacities[0] > midFrame.dotOpacities[1] && midFrame.dotOpacities[1] >= midFrame.dotOpacities[2],
              "interludeSequentialDotFill")

        let preExit = A.interludeFrame(interlude: inter, at: 18.2)
        check(near(preExit.dotOpacities[2], 1.0, 0.02) && near(preExit.containerOpacity, 1.0), "interludeAllDotsFilledBeforeExit")

        let swellPeak = A.interludeFrame(interlude: inter, at: 19.19)
        check(swellPeak.containerScale > 1.15 && near(swellPeak.containerOpacity, 1.0), "interludeExitSwell1_20x")

        let shrinkEnd = A.interludeFrame(interlude: inter, at: 19.75)
        check(near(Double(shrinkEnd.containerScale), 0.20, 0.02) && near(shrinkEnd.containerOpacity, 0.0, 0.02),
              "interludeExitShrink0_20AndFade0")
    }

    // MARK: - 11. Hit Targets & Stock Now Playing Preservation

    static func testLyricsHitTargetsAndStockPreservation() {
        typealias NP = NowPlayingMetrics
        typealias L = LyricsExpandedMetrics

        // Stock constants & centers must remain 100% untouched.
        check(NP.expandedWidth == 286 && NP.expandedHeight == 153, "stockExpandedSizePreserved")
        check(NP.controlCenters() == [68, 143, 218], "stockControlCentersPreserved")
        // Player lyrics toggle icon is always outline non-filled "quote.bubble" (Apple Music 0x10013186c).
        check(NowPlayingExpanded.lyricsToggleSymbol == "quote.bubble", "playerLyricsToggleAlwaysOutlineQuoteBubble")

        let toggle = L.lyricsToggleButtonFrame
        check(near(Double(toggle.midX), Double(NP.expandedWidth - 28)) && toggle.width == 28 && toggle.height == 28, "lyricsToggleAtTrailingEdge")
        check(L.shuffleFrame.contains(CGPoint(x: 28, y: toggle.midY)) && NP.control(at: CGPoint(x: L.shuffleFrame.maxX, y: toggle.midY)) == nil, "shuffleAtLeadingEdge")
        check(L.isLyricsToggleHit(CGPoint(x: toggle.midX, y: toggle.midY)), "lyricsToggleCenterHits")
        check(NP.control(at: CGPoint(x: toggle.minX, y: toggle.midY)) == nil
              && NP.control(at: CGPoint(x: toggle.midX, y: toggle.midY)) == nil
              && NP.control(at: CGPoint(x: toggle.maxX, y: toggle.midY)) == nil,
              "lyricsToggleNoOverlapWithTransportControls")
        check(!NP.timelineHit(CGPoint(x: toggle.midX, y: toggle.minY), duration: 200), "lyricsToggleNoOverlapWithTimeline")
        check(!NP.artworkFrame.intersects(toggle), "lyricsToggleNoOverlapWithArtwork")

        // Expanded Lyrics card fits inside maximumExpandedWidth (408) and has non-overlapping header/pin/viewport targets.
        check(L.width == 356 && L.height == 228 && L.width <= IslandGeometry.maximumExpandedWidth, "expandedLyricsFitsWithin408")
        // The lyric engine geometry (142 pt viewport, 0.38 anchor, 13 pt gaps) must not change with the chrome.
        check(L.viewportHeight == 142 && L.activeAnchorFraction == 0.38 && L.lineSpacing == 13
              && LyricsAnimationMetrics.lyricFontSize == 18, "lyricsEngineGeometryUnchanged")
        // The player's header keeps its place; lyrics start below it and the buttons clear the 59 x 34 hole and the waveform.
        check(L.artworkFrame == NP.artworkFrame && L.viewportTop >= NP.artworkFrame.maxY && L.viewportFrame.maxY <= L.height, "lyricsViewportBelowHeader")
        let hole = CGRect(x: L.width / 2 - 29.5, y: 0, width: 59, height: 34)
        let waveform = CGRect(x: L.width - NP.margin - NP.waveformFrame.width, y: NP.margin, width: NP.waveformFrame.width, height: NP.waveformFrame.height)
        for button in [L.backButtonFrame, L.pinButtonFrame] {
            check(!button.intersects(hole) && !button.intersects(waveform) && !button.intersects(L.viewportFrame), "lyricsButtonClearsHoleWaveformAndLyrics")
        }
        let modes = NowPlayingInfo(mediaRemote: ["kMRMediaRemoteNowPlayingInfoTitle": "Test", "kMRMediaRemoteNowPlayingInfoShuffleMode": 3, "kMRMediaRemoteNowPlayingInfoRepeatMode": 2])
        check(modes?.shuffleMode == 3 && modes?.repeatMode == 2, "lyricsPlaybackModes")
        check(L.headerButton(at: CGPoint(x: L.backButtonFrame.midX, y: L.backButtonFrame.midY)) == .back,
              "lyricsHeaderBackHit")
        check(L.headerButton(at: CGPoint(x: L.pinButtonFrame.midX, y: L.pinButtonFrame.midY)) == .pin,
              "lyricsPinButtonHit")
        check(L.pinButtonFrame.midY == L.backButtonFrame.midY && !L.pinButtonFrame.intersects(L.backButtonFrame), "lyricsHeaderButtonsNoOverlap")
        check(L.isArtworkHit(CGPoint(x: L.artworkFrame.midX, y: L.artworkFrame.midY)), "lyricsArtworkHit")

        // Pin button takes priority over a lyric line frame underneath it.
        let lineFrames = [
            0: CGRect(x: 16, y: 80, width: 324, height: 28),
            1: CGRect(x: 16, y: 170, width: 324, height: 32),
        ]
        check(L.lineIndex(at: CGPoint(x: 100, y: 92), lineFrames: lineFrames) == 0, "lyricsLineHitResolvesIndex")
        check(L.lineIndex(at: CGPoint(x: L.pinButtonFrame.midX, y: L.pinButtonFrame.midY), lineFrames: lineFrames) == nil,
              "lyricsPinTakesPriorityOverLineHit")

        // Interlude geometry guarantees zero overlap with both multi-line upcoming lyrics (intro) and past lyrics (mid-song).
        let multiEntries = [
            LyricsLineLayoutEntry(index: 0, top: 0, height: 52, maxTextWidth: 324),
            LyricsLineLayoutEntry(index: 1, top: 65, height: 52, maxTextWidth: 324),
        ]
        let introGeom = L.syncedInterludeGeometry(entries: multiEntries, focusIndex: 0, hasInterlude: true)
        let introNextTop = multiEntries[0].top + introGeom.autoOffset
        check(introNextTop >= introGeom.interludeY + L.interludeDotSide + L.interludeClearanceBelow - 0.01,
              "interludeIntroClearsMultiLineUpcoming (\(introNextTop) vs \(introGeom.interludeY + L.interludeDotSide))")

        let midGeom = L.syncedInterludeGeometry(entries: multiEntries, focusIndex: 1, hasInterlude: true)
        let midNextTop = multiEntries[1].top + midGeom.autoOffset
        let midPrevBottom = multiEntries[0].top + multiEntries[0].height + midGeom.autoOffset - midGeom.pastLineShift
        check(midNextTop >= midGeom.interludeY + L.interludeDotSide + L.interludeClearanceBelow - 0.01,
              "interludeMidSongClearsUpcoming (\(midNextTop))")
        check(midPrevBottom <= midGeom.interludeY - L.interludeClearanceAbove + 0.01,
              "interludeMidSongClearsPastLine (\(midPrevBottom) vs \(midGeom.interludeY))")

        // Localized EN / VI strings with proper Vietnamese diacritics.
        check(L.localizedLoadingText(language: "en") == "Loading Lyrics...", "localizedLoadingEN")
        check(L.localizedLoadingText(language: "vi") == "Đang tải lời bài hát...", "localizedLoadingVI")
        check(L.localizedUnavailableText(language: "en") == "Lyrics Not Available", "localizedUnavailableEN")
        check(L.localizedUnavailableText(language: "vi") == "Chưa có lời bài hát", "localizedUnavailableVI")
    }

    // MARK: - 12. Asymmetric Compact Geometry Safety (520 pt IslandPanel + 190 pt Notch)

    static func testCompactAsymmetricGeometry() {
        let panelHalf: CGFloat = 260
        let hoverScale: CGFloat = hoverMetrics(.compact).scale // 1.05
        let hoverLeanX: CGFloat = hoverMetrics(.compact).lean.x // 2.0
        let keyline: CGFloat = KeyLine.thickness // 2.0

        func fitsInPanel(_ shape: IslandShape, sensorMidX: CGFloat) -> Bool {
            let hoverHalfGrowth = (hoverScale - 1.0) * shape.frame.width / 2.0
            let leftEdge = (sensorMidX - shape.frame.minX) + hoverHalfGrowth + hoverLeanX + keyline
            let rightEdge = (shape.frame.maxX - sensorMidX) + hoverHalfGrowth + hoverLeanX + keyline
            return leftEdge <= panelHalf && rightEdge <= panelHalf
        }

        // Emulated / non-notch display (hasHardwareAperture == false): centered unified pill at sensor.midX with no 59 pt dead gap.
        let emu = IslandGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), scale: 2, hasHardwareAperture: false)
        let emuRes = emu.compactAsymmetric(leading: 28, trailing: LyricsCompactMetrics.preferredTrailingWidth)
        check(near(Double(emuRes.shape.frame.midX), Double(emu.sensor.midX), 0.5),
              "compactAsymEmulatedCenteredAtScreenMidX (\(emuRes.shape.frame.midX) vs \(emu.sensor.midX))")
        check(emuRes.shape.frame.contains(emu.sensor), "compactAsymEmulatedCoversSensor")
        check(near(Double(emuRes.shape.frame.width), 248.0), "compactAsymEmulatedUnifiedWidth248 (\(emuRes.shape.frame.width))")
        check(emuRes.shape.frame.width <= 460 && fitsInPanel(emuRes.shape, sensorMidX: emu.sensor.midX),
              "compactAsymEmulatedFits520PanelWithHover")

        // Emulated non-notch RTL stays centered and fits inside 520 pt panel.
        let emuRTL = emu.compactAsymmetric(leading: 28, trailing: LyricsCompactMetrics.preferredTrailingWidth, isRTL: true)
        check(near(Double(emuRTL.shape.frame.midX), Double(emu.sensor.midX), 0.5)
              && fitsInPanel(emuRTL.shape, sensorMidX: emu.sensor.midX), "compactAsymEmulatedRTLCentered")

        // Emulated non-notch WITH active privacy indicator: dot sits cleanly in right edge slot, never over text/waveform.
        var emuPriv = emu
        emuPriv.privacyIndicatorDiameter = 6
        let emuPrivRes = emuPriv.compactAsymmetric(leading: 28, trailing: LyricsCompactMetrics.preferredTrailingWidth)
        if let trailX = emuPrivRes.trailingX,
           let dotCenter = emuPriv.privacyIndicatorCenter(for: emuPrivRes.shape, isUnifiedCompactAsymmetric: true, isRTL: false) {
            let trailEnd = trailX + LyricsCompactMetrics.preferredTrailingWidth
            check(dotCenter.x - 3 >= trailEnd + PrivacyIndicatorMetrics.padding - 0.5
                  && dotCenter.x + 3 < emuPrivRes.shape.frame.maxX
                  && fitsInPanel(emuPrivRes.shape, sensorMidX: emuPriv.sensor.midX),
                  "compactAsymEmulatedPrivacyDotClearsTrailing (\(dotCenter.x) vs trailEnd=\(trailEnd))")
        } else {
            check(false, "compactAsymEmulatedPrivacyDotClearsTrailing (nil)")
        }

        // Emulated non-notch RTL WITH active privacy indicator: mirrors cleanly to left edge slot.
        let emuPrivRTL = emuPriv.compactAsymmetric(leading: 28, trailing: LyricsCompactMetrics.preferredTrailingWidth, isRTL: true)
        if let trailX = emuPrivRTL.trailingX,
           let dotCenter = emuPriv.privacyIndicatorCenter(for: emuPrivRTL.shape, isUnifiedCompactAsymmetric: true, isRTL: true) {
            check(dotCenter.x + 3 <= trailX - PrivacyIndicatorMetrics.padding + 0.5
                  && dotCenter.x - 3 > emuPrivRTL.shape.frame.minX,
                  "compactAsymEmulatedRTLPrivacyDotClearsTrailing (\(dotCenter.x) vs trailX=\(trailX))")
        } else {
            check(false, "compactAsymEmulatedRTLPrivacyDotClearsTrailing (nil)")
        }

        // Hardware 190 pt MacBook notch (hasHardwareAperture == true) on 1512 x 982 display with wide trailing request.
        let notchSensor = CGRect(x: (1512 - 190) / 2, y: 982 - 34, width: 190, height: 34)
        let notch = IslandGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), scale: 2,
                                   sensorFrame: notchSensor, hasHardwareAperture: true)
        let notchRes = notch.compactAsymmetric(leading: 28, trailing: 240)
        check(near(Double(notch.sensor.minX - notchRes.shape.frame.minX), 36.0), "compactAsym190NotchTightLeading")
        check(notchRes.shape.frame.width <= 460 && fitsInPanel(notchRes.shape, sensorMidX: notch.sensor.midX),
              "compactAsym190NotchFits520PanelWithHover (\(notchRes.shape.frame.width))")

        // Hardware 190 pt MacBook notch WITH active privacy indicator dot.
        var notchPriv = notch
        notchPriv.privacyIndicatorDiameter = 7
        let notchPrivRes = notchPriv.compactAsymmetric(leading: 28, trailing: 240)
        check(notchPrivRes.shape.frame.width <= 460 && fitsInPanel(notchPrivRes.shape, sensorMidX: notchPriv.sensor.midX),
              "compactAsym190NotchWithPrivacyFits520Panel")
        check(notchPriv.privacyIndicatorCenter(for: notchPrivRes.shape, isUnifiedCompactAsymmetric: true) == notchPriv.privacyIndicatorCenter,
              "compactAsym190NotchKeepsSensorPrivacyCenter")

        // Narrow screen (800 x 600) obeys 48% width cap.
        let narrow = IslandGeometry(screen: CGRect(x: 0, y: 0, width: 800, height: 600), scale: 2)
        let narrowRes = narrow.compactAsymmetric(leading: 28, trailing: 300)
        check(narrowRes.shape.frame.width <= 800 * 0.48 + 0.5 && fitsInPanel(narrowRes.shape, sensorMidX: narrow.sensor.midX),
              "compactAsymNarrowScreenClamped")

        // RTL mirroring fits inside 520 pt panel too.
        let rtlRes = notch.compactAsymmetric(leading: 28, trailing: 240, isRTL: true)
        check(rtlRes.shape.frame.width <= 460 && fitsInPanel(rtlRes.shape, sensorMidX: notch.sensor.midX),
              "compactAsymRTLFits520Panel")
    }

    // MARK: - 12b. Round 3 CoreAnimation Engine, Boundary Scheduler & Compact Leading-Edge Mask

    static func testRound3CoreAnimationEngineMetrics() {
        // 1. LyricsBoundarySchedule.nextBoundary exact transition points.
        let doc = LyricsDocument(kind: .word, provider: "boidu", lines: [
            LyricLine(id: 0, start: 10.0, end: 13.0, text: "First line", words: [
                LyricWord(text: "First", start: 10.0, end: 11.5, trailingSpace: true),
                LyricWord(text: "line", start: 11.5, end: 13.0, trailingSpace: false),
            ]),
            LyricLine(id: 1, start: 20.0, end: 24.0, text: "After interlude", words: [
                LyricWord(text: "After", start: 20.0, end: 21.8, trailingSpace: true),
                LyricWord(text: "interlude", start: 21.8, end: 24.0, trailingSpace: false),
            ]),
        ])
        // Headstart = 0.1 s -> boundaries at 9.9, 12.9, 19.9, 23.9.
        check(near(LyricsBoundarySchedule.nextBoundary(in: doc, at: 0.0) ?? -1, 9.9), "boundaryFirstLineStart")
        check(near(LyricsBoundarySchedule.nextBoundary(in: doc, at: 9.9) ?? -1, 12.9), "boundaryFirstLineEnd")
        check(near(LyricsBoundarySchedule.nextBoundary(in: doc, at: 13.0) ?? -1, 19.9), "boundaryAfterInterludeStart")
        check(near(LyricsBoundarySchedule.nextBoundary(in: doc, at: 20.0) ?? -1, 23.9), "boundaryLastLineEnd")
        check(LyricsBoundarySchedule.nextBoundary(in: doc, at: 24.0) == nil, "boundaryAfterEndIsNil")

        // 2. CoreAnimation AppleLyricsLineLayout height matches LyricsComputedLayout mainHeight (0.0 pt activation jump).
        let multiWordDoc = LyricsDocument(kind: .word, provider: "boidu", lines: [
            LyricLine(id: 0, start: 1.0, end: 4.0, text: "I been on my own for long enough maybe you can show me", words: [
                LyricWord(text: "I", start: 1.0, end: 1.2),
                LyricWord(text: "been", start: 1.2, end: 1.5),
                LyricWord(text: "on", start: 1.5, end: 1.7),
                LyricWord(text: "my", start: 1.7, end: 2.0),
                LyricWord(text: "own", start: 2.0, end: 2.4),
                LyricWord(text: "for", start: 2.4, end: 2.6),
                LyricWord(text: "long", start: 2.6, end: 3.0),
                LyricWord(text: "en", start: 3.0, end: 3.2, trailingSpace: false),
                LyricWord(text: "ough", start: 3.2, end: 3.5),
                LyricWord(text: "maybe", start: 3.5, end: 3.7),
                LyricWord(text: "you", start: 3.7, end: 3.8),
                LyricWord(text: "can", start: 3.8, end: 3.9),
                LyricWord(text: "show", start: 3.9, end: 3.95),
                LyricWord(text: "me", start: 3.95, end: 4.0, trailingSpace: false),
            ]),
        ])
        let computed = LyricsComputedLayout.compute(for: multiWordDoc)
        let font = NSFont.boldSystemFont(ofSize: LyricsAnimationMetrics.lyricFontSize)
        let caLayout = AppleLyricsLineLayout.compute(
            words: multiWordDoc.lines[0].words,
            maxWidth: computed.entries[0].maxTextWidth,
            font: font,
            alignment: .leading
        )
        check(near(Double(caLayout.totalHeight), Double(computed.entries[0].mainHeight)),
              "coreAnimationLayoutHeightMatchesComputed (\(caLayout.totalHeight) vs \(computed.entries[0].mainHeight))")
        // Verify split syllable ("en" + "ough") stays on the same visual row with zero gap.
        let enPlacement = caLayout.placements[7]
        let oughPlacement = caLayout.placements[8]
        check(enPlacement.rowIndex == oughPlacement.rowIndex
              && near(Double(enPlacement.rect.maxX), Double(oughPlacement.rect.minX), 0.1),
              "splitSyllablesStayJoinedOnSameRow")

        // 3. Compact leading-edge mask behavior (#74: zero leading dimming at rest, smooth ramp when scrolling).
        let fitting = LyricsCompactMetrics.edgeMaskFeathers(contentWidth: 120, viewportWidth: 166, scrollOffset: 0)
        check(fitting.leading == 0 && fitting.trailing == 0, "compactMaskNoneWhenFitting")

        let atRest = LyricsCompactMetrics.edgeMaskFeathers(contentWidth: 220, viewportWidth: 166, scrollOffset: 0)
        check(atRest.leading == 0 && near(Double(atRest.trailing), 6.0), "compactMaskZeroLeadingAtRest")

        let midRamp = LyricsCompactMetrics.edgeMaskFeathers(contentWidth: 220, viewportWidth: 166, scrollOffset: -3)
        check(near(Double(midRamp.leading), 3.0) && near(Double(midRamp.trailing), 6.0), "compactMaskLeadingRampsWhenScrolling")

        let scrolling = LyricsCompactMetrics.edgeMaskFeathers(contentWidth: 220, viewportWidth: 166, scrollOffset: -24)
        check(near(Double(scrolling.leading), 6.0) && near(Double(scrolling.trailing), 6.0), "compactMaskLeadingClampedAt6pt")

        // 4. Lock button SF Symbol pairing matches macOS 26.6 CoreGlyphs fill variants (#73 Section 4 [V]).
        check(LyricsExpandedMetrics.lockUnlockedSymbol == "lock.open.fill"
              && LyricsExpandedMetrics.lockLockedSymbol == "lock.fill", "lockButtonMatchedFillPair")
    }

    // MARK: - 13. NowPlayingModel Lyrics State & SwiftUI View Smoke Checks

    @MainActor
    static func testLyricsViewsAndModelState() {
        let model = NowPlayingModel()
        let t0 = Date()
        model.update(.init(
            info: NowPlayingInfo(title: "Blinding Lights", artist: "The Weeknd", duration: 200, elapsed: 27.6, rate: 1, timestamp: t0, artwork: nil),
            isPlaying: true,
            bundleID: "com.apple.Music"
        ))

        // Disabled by default -> stock size 286 x 153.
        check(!model.lyricsEnabled && !model.showingLyrics && !model.lyricsPinned, "modelLyricsDefaultsOff")
        let stockFit = NSHostingController(rootView: NowPlayingExpanded(model: model))
            .sizeThatFits(in: CGSize(width: 500, height: 500))
        check(stockFit == CGSize(width: 286, height: 153), "expandedStockSizeUnchangedWhenLyricsOff")

        // Enabled -> expanded player stays exact 286 x 153 with quote-bubble toggle.
        model.setLyricsEnabled(true)
        let enabledFit = NSHostingController(rootView: NowPlayingExpanded(model: model))
            .sizeThatFits(in: CGSize(width: 500, height: 500))
        check(enabledFit == CGSize(width: 286, height: 153), "expandedSizeUnchangedWhenLyricsOn")

        let doc = LyricsDocument(kind: .word, provider: "boidu", lines: [
            LyricLine(id: 0, start: 27.0, end: 29.5, text: "I been tryna call", words: [
                LyricWord(text: "I", start: 27.0, end: 27.4, trailingSpace: true),
                LyricWord(text: "been", start: 27.4, end: 27.8, trailingSpace: true),
                LyricWord(text: "tryna", start: 27.8, end: 28.3, trailingSpace: true),
                LyricWord(text: "call", start: 28.3, end: 29.5, trailingSpace: false),
            ], backgroundText: "(ooh yeah)"),
            LyricLine(id: 1, start: 30.0, end: 33.0, text: "I been on my own for long enough", isOppositeAgent: true),
        ])
        model.setLyricsStatus(.loaded(doc))
        model.setShowingLyrics(true)
        model.toggleLyricsPinned()
        check(model.hasSyncedLyrics && model.showingLyrics && model.lyricsPinned, "modelLyricsActiveAndPinned")
        check(model.lyricsLayout.entries.count == 2 && model.lyricsLayout.totalHeight > 0, "modelComputesLineLayout")

        func hostingRendersPixels<V: View>(_ view: V, size: CGSize) -> Bool {
            let hv = NSHostingView(rootView: view.background(Color.black))
            hv.frame = CGRect(origin: .zero, size: size)
            hv.layoutSubtreeIfNeeded()
            guard let rep = hv.bitmapImageRepForCachingDisplay(in: hv.bounds) else { return false }
            hv.cacheDisplay(in: hv.bounds, to: rep)
            var lit = 0
            for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
                for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
                    if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                       max(c.redComponent, max(c.greenComponent, c.blueComponent)) > 0.2 {
                        lit += 1
                    }
                }
            }
            return lit > 20
        }

        let lyricsFit = NSHostingController(rootView: NowPlayingLyricsExpanded(model: model))
            .sizeThatFits(in: CGSize(width: 500, height: 500))
        check(lyricsFit == LyricsExpandedMetrics.size, "expandedLyricsViewSize356x228")
        check(!model.lyricsHovered, "lyricsButtonsHiddenAtRest")
        model.lyricsHovered = true
        let hoverFit = NSHostingController(rootView: NowPlayingLyricsExpanded(model: model))
            .sizeThatFits(in: CGSize(width: 500, height: 500))
        check(hoverFit == LyricsExpandedMetrics.size, "lyricsHoverPreservesSize")
        check(hostingRendersPixels(NowPlayingLyricsExpanded(model: model), size: hoverFit), "lyricsHoverRenders")
        model.lyricsHovered = false
        check(hostingRendersPixels(NowPlayingLyricsExpanded(model: model), size: LyricsExpandedMetrics.size),
              "expandedLyricsRendersWordSyncedPinned")
        model.toggleLyricsPinned()
        check(!model.lyricsPinned && hostingRendersPixels(NowPlayingLyricsExpanded(model: model), size: LyricsExpandedMetrics.size),
              "expandedLyricsRendersWordSyncedUnpinned")
        model.toggleLyricsPinned()

        model.setLyricsStatus(.loading)
        check(hostingRendersPixels(NowPlayingLyricsExpanded(model: model), size: LyricsExpandedMetrics.size),
              "expandedLyricsRendersLoading")
        model.setLyricsStatus(.unavailable)
        check(hostingRendersPixels(NowPlayingLyricsExpanded(model: model), size: LyricsExpandedMetrics.size),
              "expandedLyricsRendersUnavailable")
        model.setLyricsStatus(.loaded(LyricsDocument(kind: .plain, provider: "lrclib", lines: [LyricLine(id: 0, start: 0, text: "Plain line")])))
        check(hostingRendersPixels(NowPlayingLyricsExpanded(model: model), size: LyricsExpandedMetrics.size),
              "expandedLyricsRendersPlain")

        model.setLyricsStatus(.loaded(doc))
        let compactLyricsView = NowPlayingCompactTrailingContainer(model: model, sensorHeight: 34, showsLyrics: true,
                                                                   trailingWidth: LyricsCompactMetrics.preferredTrailingWidth)
        check(hostingRendersPixels(compactLyricsView, size: CGSize(width: LyricsCompactMetrics.preferredTrailingWidth, height: 34)),
              "compactLyricsRendersCleanly")

        // Bug B hygiene: Back-to-Player suppresses compact lyrics for current track and clears showingLyrics + pin.
        model.setShowingLyrics(true)
        model.toggleLyricsPinned()
        model.suppressCompactLyricsForCurrentTrack()
        check(!model.showingLyrics && !model.lyricsPinned && model.compactLyricsSuppressedForTrack,
              "backToPlayerSuppressesCompactLyricsForTrack")

        // Re-opening lyrics explicitly clears per-track suppression.
        model.setShowingLyrics(true)
        check(model.showingLyrics && !model.compactLyricsSuppressedForTrack, "reopeningLyricsClearsSuppression")

        // Switching to a new track clears per-track suppression.
        model.suppressCompactLyricsForCurrentTrack()
        model.update(.init(
            info: NowPlayingInfo(title: "Repeat It (2015 Version)", artist: "Martin Garrix & Ed Sheeran", duration: 209, elapsed: 10, rate: 1, timestamp: t0, artwork: nil),
            isPlaying: true,
            bundleID: "com.apple.Music"
        ))
        check(!model.compactLyricsSuppressedForTrack, "trackChangeClearsCompactSuppression")

        // Playback stop (info == nil) clears showingLyrics and pin so lyrics never get stuck.
        model.setShowingLyrics(true)
        model.toggleLyricsPinned()
        model.update(.init(info: nil, isPlaying: false, bundleID: nil))
        check(!model.showingLyrics && !model.lyricsPinned && !model.compactLyricsSuppressedForTrack,
              "playbackStopClearsShowingLyricsAndPin")

        // Turning lyricsEnabled OFF resets showingLyrics, pin, and status.
        model.setLyricsEnabled(false)
        check(!model.showingLyrics && !model.lyricsPinned && model.lyricsStatus == .idle, "disablingLyricsResetsState")
    }

    // MARK: - 14. Round 4: Multi-Syllable LyricWordGroup, Apple GlyphLayer Wave & Colorful Backdrop Metrics

    static func testRound4GlyphWaveAndBackdropMetrics() {
        typealias A = LyricsAnimationMetrics

        // 1. GGIsland.lyricsBackdrop defaults off, GGIsland.lyricsBackdropNotchMask defaults on; both toggle cleanly.
        let defaults = IsolatedDefaults()
        check(lyricsBackdropPrefKey == "GGIsland.lyricsBackdrop", "lyricsBackdropPrefKeyExact")
        check(!showsLyricsBackdrop(defaults), "lyricsBackdropDefaultOff")
        defaults.set(true, forKey: lyricsBackdropPrefKey)
        check(showsLyricsBackdrop(defaults), "lyricsBackdropReadsTrue")
        defaults.set(false, forKey: lyricsBackdropPrefKey)
        check(!showsLyricsBackdrop(defaults), "lyricsBackdropReadsFalse")
        check(lyricsBackdropNotchMaskPrefKey == "GGIsland.lyricsBackdropNotchMask", "lyricsBackdropNotchMaskPrefKeyExact")
        check(showsLyricsBackdropNotchMask(defaults), "lyricsBackdropNotchMaskDefaultOn")
        defaults.set(true, forKey: lyricsBackdropNotchMaskPrefKey)
        check(showsLyricsBackdropNotchMask(defaults), "lyricsBackdropNotchMaskReadsTrue")
        defaults.set(false, forKey: lyricsBackdropNotchMaskPrefKey)
        check(!showsLyricsBackdropNotchMask(defaults), "lyricsBackdropNotchMaskReadsFalse")

        // 2. LyricWordGroup.group(_:) Apple LyricsX multi-syllable grouping & CJK boundary split.
        let foreverSyllables = [
            LyricWord(text: "for", start: 10.0, end: 10.4, trailingSpace: false),
            LyricWord(text: "ev", start: 10.4, end: 10.9, trailingSpace: false),
            LyricWord(text: "er", start: 10.9, end: 11.5, trailingSpace: true),
            LyricWord(text: "to", start: 11.5, end: 11.9, trailingSpace: false),
            LyricWord(text: "ge", start: 11.9, end: 12.4, trailingSpace: false),
            LyricWord(text: "th", start: 12.4, end: 12.9, trailingSpace: false),
            LyricWord(text: "er", start: 12.9, end: 13.3, trailingSpace: true),
        ]
        let groups = LyricWordGroup.group(foreverSyllables)
        check(groups.count == 2, "wordGroupCount2 (\(groups.count))")
        if groups.count == 2 {
            let g0 = groups[0]
            check(g0.text == "forever" && g0.startIndex == 0 && near(g0.duration, 1.5), "wordGroupForeverJoined")
            check(g0.isEmphasisEligible && near(g0.emphasisFactor, 0.5), "wordGroupForeverEligibleFactor0_5")

            let g1 = groups[1] // "together": 8 UTF-16 chars, 1.8 s -> ineligible (> 7 chars)
            check(g1.text == "together" && g1.startIndex == 3 && !g1.isEmphasisEligible && g1.emphasisFactor == 0,
                  "wordGroup8CharsIneligible")
        }

        // CJK characters must NOT glue into one whole-sentence group.
        let cjkWords = [
            LyricWord(text: "今", start: 1.0, end: 1.4, trailingSpace: false),
            LyricWord(text: "日", start: 1.4, end: 1.8, trailingSpace: false),
            LyricWord(text: "は", start: 1.8, end: 2.3, trailingSpace: false),
        ]
        let cjkGroups = LyricWordGroup.group(cjkWords)
        check(cjkGroups.count == 3 && cjkGroups.map(\.text) == ["今", "日", "は"], "wordGroupCJKNotGlued")

        // 3. Verified Apple Music WordLayer / GlyphLayer held-word wave formulas (`0x10018bb2c..0x10018e618` [V]).
        check(near(Double(A.emphasisGlowRadius), 5.0), "emphasisGlowRadius5pt")
        let step7 = A.glyphEmphasisStep(duration: 1.4, glyphCount: 7)
        check(near(step7, 0.08), "glyphEmphasisStep1_4s7Glyphs (\(step7))")
        let stepClamped = A.glyphEmphasisStep(duration: 5.0, glyphCount: 1)
        check(near(stepClamped, 0.4), "glyphEmphasisStepClampedAt0_4 (\(stepClamped))")

        // 1-based scale-up delays: (i + 1) * step.
        check(near(A.glyphScaleUpDelay(index: 0, duration: 1.4, glyphCount: 7), 0.08), "glyphScaleUpDelayIndex0")
        check(near(A.glyphScaleUpDelay(index: 6, duration: 1.4, glyphCount: 7), 0.56), "glyphScaleUpDelayIndex6")

        // Phase 2 settle delays: (2 * D / N) + (i + 1) * step.
        check(near(A.glyphSettleDelay(index: 0, duration: 1.4, glyphCount: 7), 0.48), "glyphSettleDelayIndex0")
        check(near(A.glyphSettleDelay(index: 6, duration: 1.4, glyphCount: 7), 0.96), "glyphSettleDelayIndex6")

        // Symmetric outward horizontal spread + upward emphasis pop beyond -lift.
        let wordW: CGFloat = 70
        let wordH: CGFloat = 22
        let scale: CGFloat = 1.14
        let leftOff = A.glyphEmphasisOriginOffset(glyphX: 10, glyphY: 0, wordW: wordW, wordH: wordH, scale: scale)
        let centerOff = A.glyphEmphasisOriginOffset(glyphX: 35, glyphY: 0, wordW: wordW, wordH: wordH, scale: scale)
        let rightOff = A.glyphEmphasisOriginOffset(glyphX: 60, glyphY: 0, wordW: wordW, wordH: wordH, scale: scale)
        let expectedY = -0.25 * wordH * (scale - 1.0) - A.syllableLift
        check(leftOff.x < 0 && near(Double(centerOff.x), 0.0) && rightOff.x > 0 && near(Double(leftOff.x), Double(-rightOff.x)),
              "glyphOriginOffsetSymmetricSpread (\(leftOff.x), \(centerOff.x), \(rightOff.x))")
        check(near(Double(centerOff.y), Double(expectedY)) && centerOff.y < -A.syllableLift,
              "glyphOriginOffsetUpwardPop (\(centerOff.y) vs \(expectedY))")

        // 4. Physical camera notch camouflage veil stops (34 pt emulated + 38 pt MacBook Pro notch).
        let stops34 = LyricsBackdropMetrics.notchMaskStops(sensorHeight: 34, cardHeight: 216)
        check(near(Double(stops34.solidEnd), 38.0) && near(Double(stops34.featherEnd), 84.0)
              && stops34.normalizedStops.count == 3
              && near(Double(stops34.normalizedStops[1]), 38.0 / 216.0)
              && near(Double(stops34.normalizedStops[2]), 84.0 / 216.0),
              "backdropNotchMask34ptCoversSensorPlus4")

        let stops38 = LyricsBackdropMetrics.notchMaskStops(sensorHeight: 38, cardHeight: 216)
        check(near(Double(stops38.solidEnd), 42.0) && near(Double(stops38.featherEnd), 88.0)
              && stops38.normalizedStops.count == 3
              && near(Double(stops38.normalizedStops[1]), 42.0 / 216.0)
              && near(Double(stops38.normalizedStops[2]), 88.0 / 216.0),
              "backdropNotchMask38ptCoversSensorPlus4")
    }

    @MainActor
    static func testRound4BackdropAndGlyphWaveRendering() {
        if let cube = LyricsBackdropRenderer.cube {
            cube.withUnsafeBytes { bytes in
                let values = bytes.bindMemory(to: Float.self)
                let red = values[31 * 4], blue = values[31 * 1024 * 4 + 2]
                check(abs(red - 0.694) < 0.02 && abs(blue - 0.710) < 0.02, "backdropLUTAxisOrder red=\(red) blue=\(blue)")
            }
        } else { check(false, "backdropLoadsSystemLUT") }
        // Complementary bands must remain distinct, not average into a gray card.
        let bands = NSImage(size: NSSize(width: 128, height: 128), flipped: true) { rect in
            NSColor.white.setFill()
            rect.fill()
            NSColor.red.setFill()
            NSRect(x: 4, y: 30, width: 120, height: 32).fill()
            NSColor(srgbRed: 0, green: 0.75, blue: 0.72, alpha: 1).setFill()
            NSRect(x: 4, y: 62, width: 120, height: 62).fill()
            return true
        }
        func snapshot(_ cover: NSImage, name: String) {
            // Keep the sampled area reproducible across runs. All five meshes are exercised below.
            let backdrop = AppleLyricsBackdropView(frame: NSRect(x: 0, y: 0, width: 356, height: 228), preset: 0)
            backdrop.configure(artwork: cover, isPlaying: false, sensorHeight: 34, reduceMotion: false)
            backdrop.layoutSubtreeIfNeeded()
            let ctx = CGContext(data: nil, width: 356, height: 228, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.translateBy(x: 0, y: 228)
            ctx.scaleBy(x: 1, y: -1)
            backdrop.layer?.render(in: ctx)
            let bitmap = NSBitmapImageRep(cgImage: ctx.makeImage()!)
            if let dir = ProcessInfo.processInfo.environment["LYRICS_RENDER_DIR"] {
                try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/" + name + ".png"))
            }
            var red = 0, teal = 0
            for y in stride(from: 8, to: 228, by: 8) {
                for x in stride(from: 8, to: 356, by: 8) {
                    let c = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                    if c.redComponent - max(c.greenComponent, c.blueComponent) > 0.35 { red += 1 }
                    if min(c.greenComponent, c.blueComponent) - c.redComponent > 0.30 { teal += 1 }
                }
            }
            check(red > 100 && teal > 100, "backdropKeepsComplementaryBands \(name) red=\(red) teal=\(teal)")
        }
        snapshot(bands, name: "bands")
        for fps in [15.0, 30.0, 60.0] {
            check(abs(LyricsBackdropMetrics.frameStep(elapsed: 1 / fps, reduceMotion: false) * fps - 1) < 1e-6 &&
                  abs(LyricsBackdropMetrics.frameStep(elapsed: 1 / fps, reduceMotion: true) * fps - 0.1) < 1e-6,
                  "pinchWallClockSpeed fps=\(fps)")
        }
        // Hold the texture still: only the mesh may move these pixels.
        if let pinch = LyricsBackdropRenderer.pinch, let cg = bands.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let still = CIImage(cgImage: cg).transformed(by: CGAffineTransform(scaleX: 89 / CGFloat(cg.width), y: 57 / CGFloat(cg.height)))
            let context = CIContext(options: [.workingColorSpace: NSNull()])
            // Encode texture coordinates as colors. Folded triangles produce discontinuous UVs
            // even with a perfectly smooth input, especially near maximum warp.
            var uv = [UInt8]()
            for y in 0..<57 {
                for x in 0..<89 { uv.append(contentsOf: [UInt8(50 + x), UInt8(50 + 2 * y), 100, 255]) }
            }
            let probe = CIImage(bitmapData: Data(uv), bytesPerRow: 89 * 4, size: CGSize(width: 89, height: 57), format: .RGBA8, colorSpace: nil)
            let env = ProcessInfo.processInfo.environment
            let cover = env["LYRICS_WARP_COVER"].flatMap { CIImage(contentsOf: URL(fileURLWithPath: $0)) }
            for preset in 0..<5 {
                var worst = 0
                for phase in [0.0, 0.25, 0.5, 0.75, 1.5] {
                    let time = phase * Double.pi * 3.5
                    guard let image = pinch.draw(probe, context: context, time: time, preset: preset),
                          let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else {
                        check(false, "pinchContinuityFrameMissing")
                        continue
                    }
                    defer { withExtendedLifetime(data) {} }
                    for y in 1..<image.height {
                        for x in 1..<image.width {
                            let i = y * image.bytesPerRow + x * 4
                            for c in i..<(i + 3) {
                                let value = Int(bytes[c])
                                worst = max(worst, abs(value - Int(bytes[c - 4])), abs(value - Int(bytes[c - image.bytesPerRow])))
                            }
                        }
                    }
                    if let dir = env["LYRICS_RENDER_DIR"], let cover,
                       let frame = LyricsBackdropRenderer.render(cover, previous: nil, blend: 1, time: time, cube: LyricsBackdropRenderer.cube, pinch: pinch, preset: preset) {
                        try? NSBitmapImageRep(cgImage: frame).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/warp-\(preset)-\(phase).png"))
                    }
                }
                check(worst <= 5, "pinchContinuousUV preset=\(preset) maxStep=\(worst)")
            }
            var flat = Set<Data>(), warped = Set<Data>()
            for preset in 0..<5 {
                for phase in [0.5, 1.5] {
                    guard let frame = pinch.draw(still, context: context, time: phase * .pi * 3.5, preset: preset),
                          let data = frame.dataProvider?.data else {
                        check(false, "pinchMissingFrame preset=\(preset) phase=\(phase)")
                        continue
                    }
                    if phase == 0.5 { warped.insert(data as Data) } else { flat.insert(data as Data) }
                    if let dir = ProcessInfo.processInfo.environment["LYRICS_RENDER_DIR"] {
                        try? NSBitmapImageRep(cgImage: frame).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/mesh-\(preset)-\(phase).png"))
                    }
                }
            }
            check(flat.count == 1 && warped.count == 5 && flat.isDisjoint(with: warped),
                  "pinchFiveDistinctMovingPairs flat=\(flat.count) warped=\(warped.count)")
        } else { check(false, "pinchLoadsWideMesh") }
        let area = CGRect(x: 0, y: 0, width: 128, height: 128)
        let from = CIImage(color: .red).cropped(to: area)
        let to = CIImage(color: .cyan).cropped(to: area)
        func frame(_ blend: Double) -> NSColor? {
            guard let image = LyricsBackdropRenderer.render(to, previous: from, blend: blend, time: 15, cube: LyricsBackdropRenderer.cube, pinch: LyricsBackdropRenderer.pinch, preset: 0) else { return nil }
            check(image.width == 356 && image.height == 228, "pinchRasterizesAtCardSizeNotBlurSize")
            return NSBitmapImageRep(cgImage: image).colorAt(x: image.width / 2, y: image.height / 2)?.usingColorSpace(.sRGB)
        }
        if let start = frame(0), let middle = frame(0.5), let end = frame(1) {
            check(start.redComponent > start.greenComponent && end.greenComponent > end.redComponent &&
                  abs(middle.redComponent - middle.greenComponent) < 0.02, "backdropBlendsArtworkBeforeColorTreatment")
        } else { check(false, "backdropCrossfadeRendersAllFrames") }
        if let path = ProcessInfo.processInfo.environment["LYRICS_BAND_COVER"], let cover = NSImage(contentsOfFile: path) {
            snapshot(cover, name: "cover-render")
        }

        // Generate vivid 4-quadrant test artwork PNG data.
        let artSide = 64
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: artSide, pixelsHigh: artSide,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(srgbRed: 0.95, green: 0.12, blue: 0.35, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 32, height: 32).fill()
        NSColor(srgbRed: 0.10, green: 0.45, blue: 0.98, alpha: 1).setFill()
        NSRect(x: 32, y: 0, width: 32, height: 32).fill()
        NSColor(srgbRed: 0.98, green: 0.62, blue: 0.08, alpha: 1).setFill()
        NSRect(x: 0, y: 32, width: 32, height: 32).fill()
        NSColor(srgbRed: 0.55, green: 0.15, blue: 0.95, alpha: 1).setFill()
        NSRect(x: 32, y: 32, width: 32, height: 32).fill()
        NSGraphicsContext.restoreGraphicsState()
        let artworkPNG = rep.representation(using: .png, properties: [:])!

        let t0 = Date()
        let model = NowPlayingModel()
        model.update(.init(
            info: NowPlayingInfo(
                title: "Blinding Lights",
                artist: "The Weeknd",
                duration: 200,
                elapsed: 10.55,
                rate: 1,
                timestamp: t0,
                artwork: artworkPNG
            ),
            isPlaying: true,
            bundleID: "com.apple.Music"
        ))
        model.setLyricsEnabled(true)
        model.setLyricsSensorHeight(34)

        let multiSyllableWords = [
            LyricWord(text: "for", start: 10.0, end: 10.4, trailingSpace: false),
            LyricWord(text: "ev", start: 10.4, end: 10.9, trailingSpace: false),
            LyricWord(text: "er", start: 10.9, end: 11.5, trailingSpace: true),
            LyricWord(text: "now", start: 11.5, end: 11.9, trailingSpace: false),
        ]
        let doc = LyricsDocument(kind: .word, provider: "boidu", lines: [
            LyricLine(id: 0, start: 10.0, end: 12.0, text: "forever now", words: multiSyllableWords),
            LyricLine(id: 1, start: 12.5, end: 15.0, text: "Next line below"),
        ])
        model.setLyricsStatus(.loaded(doc))
        model.setShowingLyrics(true)

        // 1. Direct AppleLyricsLineView verification: "for"+"ev"+"er" (1.5 s, 7 chars) builds 1 WordWaveSlot with 7 GlyphLayers.
        let lineView = AppleLyricsLineView(frame: CGRect(x: 0, y: 0, width: 324, height: 32))
        lineView.configure(
            model: model,
            lineID: 0,
            words: multiSyllableWords,
            maxWidth: 324,
            fontSize: LyricsAnimationMetrics.lyricFontSize,
            fontWeight: .bold,
            alignment: .leading,
            unsungOpacity: LyricsAnimationMetrics.activeUnsungOpacity,
            inactiveOpacity: LyricsAnimationMetrics.inactiveOpacity,
            featherWidth: LyricsAnimationMetrics.sweepFeatherWidth,
            allowLiftAndEmphasis: true,
            isActive: true,
            isPlaying: true,
            reduceMotion: false
        )
        lineView.layoutSubtreeIfNeeded()
        check(lineView.waveSlotCount == 1 && lineView.waveGlyphCounts == [7],
              "appleLyricsLineViewBuilds7GlyphWaveForForever (\(lineView.waveSlotCount), \(lineView.waveGlyphCounts))")
        if let lineRep = lineView.bitmapImageRepForCachingDisplay(in: lineView.bounds) {
            lineView.cacheDisplay(in: lineView.bounds, to: lineRep)
            var lit = 0
            for y in stride(from: 0, to: lineRep.pixelsHigh, by: 2) {
                for x in stride(from: 0, to: lineRep.pixelsWide, by: 2) {
                    if let c = lineRep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                       max(c.redComponent, max(c.greenComponent, c.blueComponent)) > 0.25 {
                        lit += 1
                    }
                }
            }
            check(lit > 20, "appleLyricsLineViewWaveRendersPixels (\(lit))")
        } else {
            check(false, "appleLyricsLineViewWaveRendersPixels (nil bitmap)")
        }

        // 2. Expanded Lyrics with colorful backdrop ON + top notch mask ON: top band is pure #000000, bottom area has vibrant color.
        model.setLyricsBackdropEnabled(true)
        model.setLyricsBackdropNotchMask(true)
        check(model.showsLyricsBackdrop, "modelShowsLyricsBackdropTrueWhenBothEnabled")
        let cardSize = LyricsExpandedMetrics.size
        let hvOn = NSHostingView(rootView: NowPlayingLyricsExpanded(model: model).background(Color.black))
        hvOn.frame = CGRect(origin: .zero, size: cardSize)
        hvOn.layoutSubtreeIfNeeded()
        if let cardRep = hvOn.bitmapImageRepForCachingDisplay(in: hvOn.bounds) {
            hvOn.cacheDisplay(in: hvOn.bounds, to: cardRep)
            let scaleX = CGFloat(cardRep.pixelsWide) / cardSize.width
            let scaleY = CGFloat(cardRep.pixelsHigh) / cardSize.height

            // Probe notch center band at y = 4 pt (above header controls/artwork) across x = 100...256 pt.
            var maxNotchRGB: CGFloat = 0
            let pyNotch = min(cardRep.pixelsHigh - 1, max(0, Int(round(4.0 * scaleY))))
            for ptX in stride(from: 100, through: 256, by: 8) {
                let px = min(cardRep.pixelsWide - 1, max(0, Int(round(CGFloat(ptX) * scaleX))))
                if let c = cardRep.colorAt(x: px, y: pyNotch)?.usingColorSpace(.sRGB) {
                    maxNotchRGB = max(maxNotchRGB, max(c.redComponent, max(c.greenComponent, c.blueComponent)))
                }
            }
            check(maxNotchRGB <= 2.0 / 255.0, "expandedBackdropTopNotchBandPureBlack (maxRGB=\(maxNotchRGB))")

            // Probe between the veil and the artwork (y = 100...168 pt, x = 24...270 pt) for vibrant backdrop pixels.
            var colorfulPixels = 0
            for ptY in stride(from: 100, through: 168, by: 6) {
                let py = min(cardRep.pixelsHigh - 1, max(0, Int(round(CGFloat(ptY) * scaleY))))
                for ptX in stride(from: 24, through: 270, by: 8) {
                    let px = min(cardRep.pixelsWide - 1, max(0, Int(round(CGFloat(ptX) * scaleX))))
                    if let c = cardRep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) {
                        let hi = max(c.redComponent, max(c.greenComponent, c.blueComponent))
                        let lo = min(c.redComponent, min(c.greenComponent, c.blueComponent))
                        if hi > 0.12 && (hi - lo) > 0.06 {
                            colorfulPixels += 1
                        }
                    }
                }
            }
            check(colorfulPixels > 30, "expandedBackdropLowerRegionVibrantColor (count=\(colorfulPixels))")
        } else {
            check(false, "expandedBackdropRendersBitmap")
        }

        // 2a. Everything around the 59 x 34 hole stays black, the active line is lit.
        let longLines = (0..<7).map { i in
            LyricLine(id: i, start: Double(i) * 3, end: Double(i) * 3 + 3, text: "Line \(i) runs under the camera hole")
        }
        model.setLyricsStatus(.loaded(LyricsDocument(kind: .line, provider: "lrclib", lines: longLines)))
        for hovered in [false, true] {
            model.lyricsHovered = hovered
            let hv = NSHostingView(rootView: NowPlayingLyricsExpanded(model: model).background(Color.black))
            hv.frame = CGRect(origin: .zero, size: cardSize)
            hv.layoutSubtreeIfNeeded()
            guard let holeRep = hv.bitmapImageRepForCachingDisplay(in: hv.bounds) else {
                check(false, "holeRendersBitmap"); continue
            }
            hv.cacheDisplay(in: hv.bounds, to: holeRep)
            let scale = CGFloat(holeRep.pixelsWide) / cardSize.width
            func maxRGB(_ r: CGRect) -> CGFloat {
                var top: CGFloat = 0
                for y in Int(r.minY * scale)..<Int(r.maxY * scale) {
                    for x in Int(r.minX * scale)..<Int(r.maxX * scale) {
                        if let c = holeRep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                            top = max(top, c.redComponent, c.greenComponent, c.blueComponent)
                        }
                    }
                }
                return top
            }
            let hole = maxRGB(CGRect(x: 140, y: 0, width: 76, height: 34))
            check(hole < 0.06, "lyricsHoleSurroundingsStayBlack.hover=\(hovered) (\(hole))")
            check(maxRGB(CGRect(x: 16, y: 114, width: 150, height: 24)) > 0.8, "lyricsActiveLineLit.hover=\(hovered)")
            if let dir = ProcessInfo.processInfo.environment["LYRICS_RENDER_DIR"] {
                try? holeRep.representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: dir).appendingPathComponent("lyrics-hover-\(hovered).png"))
            }
        }
        model.lyricsHovered = false
        model.setLyricsStatus(.loaded(doc))

        // 2b. Top notch mask OFF: NO top black mask, colorful backdrop fills edge-to-edge.
        model.setLyricsBackdropNotchMask(false)
        let hvNoNotch = NSHostingView(rootView: NowPlayingLyricsExpanded(model: model).background(Color.black))
        hvNoNotch.frame = CGRect(origin: .zero, size: cardSize)
        hvNoNotch.layoutSubtreeIfNeeded()
        if let noNotchRep = hvNoNotch.bitmapImageRepForCachingDisplay(in: hvNoNotch.bounds) {
            hvNoNotch.cacheDisplay(in: hvNoNotch.bounds, to: noNotchRep)
            let scaleX = CGFloat(noNotchRep.pixelsWide) / cardSize.width
            let scaleY = CGFloat(noNotchRep.pixelsHigh) / cardSize.height
            var maxTopChroma: CGFloat = 0
            for ptY in stride(from: 2, through: 30, by: 7) {
                let py = min(noNotchRep.pixelsHigh - 1, max(0, Int(round(CGFloat(ptY) * scaleY))))
                for ptX in stride(from: 100, through: 256, by: 12) {
                    let px = min(noNotchRep.pixelsWide - 1, max(0, Int(round(CGFloat(ptX) * scaleX))))
                    if let c = noNotchRep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) {
                        let hi = max(c.redComponent, max(c.greenComponent, c.blueComponent))
                        let lo = min(c.redComponent, min(c.greenComponent, c.blueComponent))
                        maxTopChroma = max(maxTopChroma, hi - lo)
                    }
                }
            }
            check(maxTopChroma > 15.0 / 255.0, "expandedBackdropNonNotchTopBandColorful (maxChroma=\(maxTopChroma))")
        } else {
            check(false, "expandedBackdropNonNotchRendersBitmap")
        }

        // 3. Expanded Lyrics with backdrop OFF -> pure #000000 background (zero chromatic bleed).
        model.setLyricsBackdropEnabled(false)
        check(!model.showsLyricsBackdrop, "modelShowsLyricsBackdropFalseWhenToggleOff")
        let hvOff = NSHostingView(rootView: NowPlayingLyricsExpanded(model: model).background(Color.black))
        hvOff.frame = CGRect(origin: .zero, size: cardSize)
        hvOff.layoutSubtreeIfNeeded()
        if let offRep = hvOff.bitmapImageRepForCachingDisplay(in: hvOff.bounds) {
            hvOff.cacheDisplay(in: hvOff.bounds, to: offRep)
            let scaleX = CGFloat(offRep.pixelsWide) / cardSize.width
            let scaleY = CGFloat(offRep.pixelsHigh) / cardSize.height
            var maxChromaticOff: CGFloat = 0
            for ptY in stride(from: 100, through: 168, by: 6) { // above the (colorful) artwork
                let py = min(offRep.pixelsHigh - 1, max(0, Int(round(CGFloat(ptY) * scaleY))))
                for ptX in stride(from: 24, through: 240, by: 12) {
                    let px = min(offRep.pixelsWide - 1, max(0, Int(round(CGFloat(ptX) * scaleX))))
                    if let c = offRep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) {
                        let hi = max(c.redComponent, max(c.greenComponent, c.blueComponent))
                        let lo = min(c.redComponent, min(c.greenComponent, c.blueComponent))
                        maxChromaticOff = max(maxChromaticOff, hi - lo)
                    }
                }
            }
            check(maxChromaticOff <= 2.0 / 255.0, "expandedBackdropOffRemainsPureBlack (maxChroma=\(maxChromaticOff))")
        } else {
            check(false, "expandedBackdropOffRendersBitmap")
        }

        // 4. Compact lyrics with multi-syllable held word mid-flight renders cleanly with zero clipping.
        let compactView = NowPlayingCompactTrailingContainer(
            model: model,
            sensorHeight: 34,
            showsLyrics: true,
            trailingWidth: LyricsCompactMetrics.preferredTrailingWidth
        )
        let compactHV = NSHostingView(rootView: compactView.background(Color.black))
        compactHV.frame = CGRect(x: 0, y: 0, width: LyricsCompactMetrics.preferredTrailingWidth, height: 34)
        compactHV.layoutSubtreeIfNeeded()
        if let cRep = compactHV.bitmapImageRepForCachingDisplay(in: compactHV.bounds) {
            compactHV.cacheDisplay(in: compactHV.bounds, to: cRep)
            var lit = 0
            for y in stride(from: 0, to: cRep.pixelsHigh, by: 2) {
                for x in stride(from: 0, to: cRep.pixelsWide, by: 2) {
                    if let c = cRep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                       max(c.redComponent, max(c.greenComponent, c.blueComponent)) > 0.2 {
                        lit += 1
                    }
                }
            }
            check(lit > 20, "compactLyricsHeldWordRendersCleanly (\(lit))")
        } else {
            check(false, "compactLyricsHeldWordRendersCleanly (nil bitmap)")
        }
    }
}
