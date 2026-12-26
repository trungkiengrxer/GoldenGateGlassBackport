// Window-free tests for Now Playing (island/Sources/NowPlaying.swift, NowPlayingViews.swift). Expected values are
// computed by hand from docs/RE-27-NOWPLAYING.md (27.3 NowPlayingUI / MediaCoreUI).
import CoreGraphics
import Foundation
import SwiftUI

enum NowPlayingTests {
    static func run() {
        parse()
        interpolation()
        timeLabels()
        presence()
        waveform()
        treatment()
        metrics()
        expandedLayout()
        MainActor.assumeIsolated { placeholder() }
        MainActor.assumeIsolated { rowHeights() }
        scrubber()
        transport()
        marquee()
        clockSmoother()
        mediaRemote()
    }

    /// 27.3 sizes the expanded rows by their content (session VStack and row HStack spacing 0, 0x2a166f740 / 0x2a166c524):
    /// the timeline row is as tall as its caption2 medium labels (CapsuleProgress is 10), the controls row as tall as the
    /// hidden Image of the 30 pt center glyph (TransportControl.Body). Expected values come from SwiftUI's own layout.
    @MainActor static func rowHeights() {
        func height<V: View>(_ v: V) -> CGFloat { NSHostingController(rootView: v).sizeThatFits(in: CGSize(width: 500, height: 500)).height }
        let label = height(Text("0:00").font(.caption2.weight(.medium).monospacedDigit()))
        // 27.3 sub_2a15fa7ac: center control uses "stop.fill" (32 x 28 @ 30 pt), side controls use
        // "30.arrow.trianglehead.clockwise" (28 x 31 @ 24 pt); HStack height is max(28, 31) = 31.
        let glyph = max(height(Image(systemName: NowPlayingMetrics.sizingSymbol("stop.fill")).font(.system(size: 30))),
                        height(Image(systemName: NowPlayingMetrics.sizingSymbol("backward.fill")).font(.system(size: 24))))
        // SwiftUI on macOS 26 makes the caption2 label line 15 tall; the footage fits 13 (drlYGnbWurM 775.9 s: track
        // centre 84, arrows 113...129, bottom 151.8 for margins 16 and artwork 50), so the row is 2 shorter than it.
        ok(NowPlayingMetrics.timelineRow == 13 && label - NowPlayingMetrics.timelineRow == 2,
           "timelineRowFootage (\(NowPlayingMetrics.timelineRow) vs label \(label))")
        ok(NowPlayingMetrics.controlsRow == glyph && glyph == 31, "controlsRowIsGlyphHeight (\(NowPlayingMetrics.controlsRow) vs \(glyph))")
        let sum = 16 + 50 + 12 + 13 + 15 + glyph + 16   // 153
        ok(NowPlayingMetrics.expandedHeight == sum, "expandedHeightFromRows (\(NowPlayingMetrics.expandedHeight) vs \(sum))")
        // Metadata lines are 16 apart in the footage (baseline pitch 15.8 in drlYGnbWurM 775.9 s, 15.4 in Apple's image);
        // SwiftUI on macOS 26 lays a 13 pt line out 18 tall with the glyphs at its top, so a 16 pt top-aligned frame
        // puts the baseline 13 below the line top (footage 13.05).
        ok(NowPlayingMetrics.metadataLine == 16, "metadataLine (\(NowPlayingMetrics.metadataLine))")
    }

    /// Expanded layout against 27.3 footage (docs/RE-27-NOWPLAYING.md 5i): drlYGnbWurM 775.9 / 778.5 s (tripod, 2.846
    /// px/pt), XWXKHTb6o3w 703.47 s and Apple's PROLED image all show margins 16 on every side and a 50 pt artwork.
    static func expandedLayout() {
        typealias M = NowPlayingMetrics
        ok(M.margin == 16, "marginIsContextDefault16 (\(M.margin))")      // NowPlayingActivityContext default 0x2a167ee28
        ok(M.artwork == 50, "artworkFootage50 (\(M.artwork))")
        // Waveform frame 25 ends at the right margin: bars (22) end 1.5 inside it, at 268.5 (footage 268.4).
        ok(near(M.expandedWidth - M.margin - (M.waveformFrame.width - M.waveform) / 2, 268.5), "waveformRightEdge")
        // Elapsed label starts at the margin (footage 16.5 at threshold 90): each label is as wide as its own text.
        let d = 182.0, w = M.labelWidths(duration: d), f = M.trackFrame(duration: d)
        ok(w.elapsed < w.remaining, "elapsedLabelNarrowerThanRemaining (\(w))")
        ok(near(f.minX, M.margin + w.elapsed + M.timelineSpacing)
           && near(f.maxX, M.expandedWidth - M.margin - w.remaining - M.timelineSpacing), "trackBetweenOwnLabelWidths")
        // Apple Music shows no app badge on the artwork in any footage; other apps keep it [?].
        ok(!M.showsAppIcon(bundleID: "com.apple.Music") && M.showsAppIcon(bundleID: "com.spotify.client")
           && !M.showsAppIcon(bundleID: nil), "appBadgeHiddenForMusic")
        // Transport glyph sizes in drlYGnbWurM (threshold 128): play 26.4 x 29.2, pause 20.4 x 27.4, arrows 28.1 x 15.9
        // for package boxes (state scale already in) play 25.8 x 28.8, pause 21.05 x 28.1, arrows 31.93 x 18.33. The
        // pause (playing state) is fitted; play is checked in packages() [?].
        ok(near(Double(M.packageScale(.playPause)) * 28.1, 27.4, 0.3), "playPauseGlyphFootage")
        ok(near(Double(M.packageScale(.nextPrevious)) * 31.93, 28.1, 0.3)
           && near(Double(M.packageScale(.nextPrevious)) * 18.33, 15.9, 0.3), "nextPreviousGlyphFootage")
    }

    /// MetadataMarquee (27.3): NowPlayingUI MarqueeConfiguration 0x2a161c0d4 (spacing 10, rate 30, delay 1.5, feathering
    /// 6 / 6, 30-60 fps); MediaCoreUI Marquee animation 0x2268b058c: CAKeyframeAnimation transform.translation.x
    /// [0, a, D - a, D] with quadratic ease-in / linear / ease-out segments, 0.5 s ramps, inside a group of duration
    /// D / rate + delay that starts delay after the content appears, repeating forever; CoordinatedMarquees take the
    /// longest group. TimelineProgressInterpolatingView: TimelineView(.animation(minimumInterval: nil, paused:)).
    static func marquee() {
        typealias M = NowPlayingMetrics
        ok(M.marqueeSpacing == 10 && M.marqueeRate == 30 && M.marqueeDelay == 1.5 && M.marqueeFeather == 6
           && M.marqueeRamp == 0.5, "marqueeConfiguration")
        // D = 150 pt: travel 5 s, group 6.5 s; cruise v = D / (T - 0.5) = 33.33 pt/s, ramp distance a = 0.5 * 0.5 * v.
        let d = 150.0, p = M.marqueeCycle(distance: d)
        ok(near(p, 6.5), "marqueeCycle")
        ok(M.marqueeOffset(0, distance: d, period: p) == 0 && M.marqueeOffset(1.49, distance: d, period: p) == 0,
           "marqueeWaitsDelay")
        ok(near(M.marqueeOffset(1.5 + 0.25, distance: d, period: p), -(150.0 / 4.5 * 0.25 * 0.25 / 0.5 * 0.5)),
           "marqueeEasesIn")
        let v = 150.0 / 4.5, a = 0.25 * v
        ok(near(M.marqueeOffset(1.5 + 0.5, distance: d, period: p), -a)
           && near(M.marqueeOffset(1.5 + 2.5, distance: d, period: p), -(a + 2 * v)), "marqueeCruises")
        ok(near(M.marqueeOffset(1.5 + 4.75, distance: d, period: p), -(d - a * 0.25)), "marqueeEasesOut")
        // After the travel the copy sits where the original was: rest at 0 for the delay, then go again.
        ok(M.marqueeOffset(1.5 + 5.2, distance: d, period: p) == 0 && M.marqueeOffset(1.5 + 6.4, distance: d, period: p) == 0
           && near(M.marqueeOffset(1.5 + 6.5 + 0.5, distance: d, period: p), -a), "marqueeLoops")
        // A coordinated (longer) group: the short line rests until the long one finishes.
        ok(M.marqueeOffset(1.5 + 7, distance: d, period: 9) == 0
           && near(M.marqueeOffset(1.5 + 9.5, distance: d, period: 9), -a), "marqueeCoordinated")
        // Short travel (T < 1 s): two half-length ramps meet in the middle.
        let s = 15.0, sp = M.marqueeCycle(distance: s)
        ok(near(M.marqueeOffset(1.5 + 0.25, distance: s, period: sp), -7.5), "marqueeShortTravel")

        ok(M.timelinePaused(isPlaying: false, scrubbing: false) && !M.timelinePaused(isPlaying: true, scrubbing: false)
           && !M.timelinePaused(isPlaying: false, scrubbing: true), "timelineFollowsFrames")

        MainActor.assumeIsolated { marqueeRender() }
    }

    /// Apple MediaCoreUI.MaskView.body (0x2268b3464..0x2268b3b04) & MarqueeingContent.body (0x2268acc14..0x2268ace34):
    /// solid black covers [0, W] while 6 pt feathers extend outward via negative horizontal padding so x = 0 stays
    /// 100% opaque at rest (offset == 0) and fades smoothly into the leading feather only while scrolling (offset < 0);
    /// bounds-restricted edges inset by +6 pt so feathers stay strictly inside clipped containers.
    @MainActor static func marqueeRender() {
        func renderRow<V: View>(_ view: V, width: CGFloat, height: CGFloat = 10) -> [Int] {
            let hv = NSHostingView(rootView: view)
            hv.frame = NSRect(x: 0, y: 0, width: width, height: height)
            hv.layoutSubtreeIfNeeded()
            guard let rep = hv.bitmapImageRepForCachingDisplay(in: hv.bounds) else { return [] }
            hv.cacheDisplay(in: hv.bounds, to: rep)
            let midY = Int(height / 2)
            return (0..<Int(width)).map { x in
                let c = rep.colorAt(x: x, y: midY)
                return Int(((c?.greenComponent ?? 0) * 255).rounded())
            }
        }

        // Unrestricted (default [], like NowPlayingExpanded with 10 pt outer horizontal padding -> total 120 pt, slot 10...110).
        func unrestricted(_ contentWidth: CGFloat, offset: CGFloat? = nil) -> [Int] {
            let v = NowPlayingMarquee(period: 0, offsetOverride: offset) {
                Color.white.frame(width: contentWidth, height: 10)
            }
            .frame(width: 100, height: 10, alignment: .leading)
            .padding(.horizontal, 10)
            .background(Color.black)
            return renderRow(v, width: 120)
        }

        let rest = unrestricted(300, offset: 0)
        ok(rest.count == 120 && rest[7] == 0 && rest[10] > 250 && rest[60] > 250
           && rest[112] > 60 && rest[112] < 220 && rest[116] < 30,
           "marqueeUnrestrictedRestFirstPixelOpaque (\(rest[7]), \(rest[10]), \(rest[60]), \(rest[112]), \(rest[116]))")

        let scrolling = unrestricted(300, offset: -20)
        ok(scrolling.count == 120 && scrolling[3] == 0 && scrolling[7] > 60 && scrolling[7] < 220
           && scrolling[10] > 250 && scrolling[112] > 60 && scrolling[112] < 220,
           "marqueeUnrestrictedScrollingFeathersBothEdges (\(scrolling[3]), \(scrolling[7]), \(scrolling[10]), \(scrolling[112]))")

        let short = unrestricted(50)
        ok(short.count == 120 && short[10] > 250 && short[59] > 250 && short[65] == 0,
           "marqueeFitsUnmasked (\(short[10]), \(short[59]), \(short[65]))")

        // Bounds-restricted ([.leading, .trailing], like clipped compact slot 0...100).
        func restricted(_ contentWidth: CGFloat, offset: CGFloat? = nil) -> [Int] {
            let v = NowPlayingMarquee(period: 0, boundsRestrictedEdges: [.leading, .trailing], offsetOverride: offset) {
                Color.white.frame(width: contentWidth, height: 10)
            }
            .frame(width: 100, height: 10, alignment: .leading)
            .clipped()
            .background(Color.black)
            return renderRow(v, width: 100)
        }

        let restR = restricted(300, offset: 0)
        ok(restR.count == 100 && restR[0] == 0 && restR[5] == 0 && restR[6] > 250 && restR[50] > 250
           && restR[96] > 60 && restR[96] < 220 && restR[99] < 60,
           "marqueeRestrictedRestFirstPixelOpaque (\(restR[0]), \(restR[5]), \(restR[6]), \(restR[50]), \(restR[96]), \(restR[99]))")

        let scrollR = restricted(300, offset: -20)
        ok(scrollR.count == 100 && scrollR[3] > 60 && scrollR[3] < 220 && scrollR[6] > 250 && scrollR[96] > 60 && scrollR[96] < 220,
           "marqueeRestrictedScrollingFeathersInside (\(scrollR[3]), \(scrollR[6]), \(scrollR[96]))")
    }

    static func clockSmoother() {
        let t0 = Date(timeIntervalSince1970: 10_000)
        func makeInfo(elapsed: Double, rate: Double = 1.0, duration: Double? = 200) -> NowPlayingInfo {
            NowPlayingInfo(title: "Song", artist: "Artist", duration: duration, elapsed: elapsed, rate: rate, timestamp: t0, artwork: nil)
        }

        var smoother = PlaybackClockSmoother()
        ok(smoother.elapsed(at: 100) == 0, "clockSmootherEmptyIsZero")

        // Initial anchor snaps cleanly.
        smoother.update(info: makeInfo(elapsed: 10.0), isPlaying: true, itemChanged: true, mediaTime: 100.0, now: t0)
        ok(near(smoother.elapsed(at: 100.0), 10.0) && near(smoother.elapsed(at: 102.5), 12.5), "clockSmootherAdvancesMonotonically")

        // Deadband: <= 80 ms jitter is ignored completely (no micro-snap).
        smoother.update(info: makeInfo(elapsed: 12.57), isPlaying: true, itemChanged: false, mediaTime: 102.5, now: t0)
        ok(near(smoother.elapsed(at: 102.5), 12.5, 0.0001), "clockSmootherDeadbandIgnoresPositiveJitter")
        smoother.update(info: makeInfo(elapsed: 12.92), isPlaying: true, itemChanged: false, mediaTime: 103.0, now: t0)
        ok(near(smoother.elapsed(at: 103.0), 13.0, 0.0001), "clockSmootherDeadbandIgnoresNegativeJitter")

        // Moderate drift (0.08 < |drift| <= 1.0): EMA blends by 0.25.
        smoother.update(info: makeInfo(elapsed: 14.20), isPlaying: true, itemChanged: false, mediaTime: 104.0, now: t0)
        ok(near(smoother.elapsed(at: 104.0), 14.05, 0.0001), "clockSmootherEmaBlendsModerateDrift")

        // Large drift (> 1.0 s): snaps immediately.
        smoother.update(info: makeInfo(elapsed: 30.0), isPlaying: true, itemChanged: false, mediaTime: 105.0, now: t0)
        ok(near(smoother.elapsed(at: 105.0), 30.0, 0.0001), "clockSmootherSnapsLargeDrift")

        // User seek: sets anchor and ignores stale pre-seek MediaRemote echo during 1.5 s grace window.
        smoother.recordUserSeek(to: 80.0, mediaTime: 106.0)
        ok(near(smoother.elapsed(at: 106.0), 80.0) && near(smoother.elapsed(at: 106.5), 80.5), "clockSmootherUserSeekAnchors")
        smoother.update(info: makeInfo(elapsed: 31.5), isPlaying: true, itemChanged: false, mediaTime: 106.5, now: t0)
        ok(near(smoother.elapsed(at: 106.5), 80.5, 0.0001), "clockSmootherIgnoresStalePreSeekEchoDuringGrace")
        // After grace window expires (> 107.5), large drift snaps normally.
        smoother.update(info: makeInfo(elapsed: 85.0), isPlaying: true, itemChanged: false, mediaTime: 108.0, now: t0)
        ok(near(smoother.elapsed(at: 108.0), 85.0, 0.0001), "clockSmootherAcceptsUpdatesAfterSeekGrace")

        // Pause/play flip and track change snap immediately.
        smoother.update(info: makeInfo(elapsed: 86.2), isPlaying: false, itemChanged: false, mediaTime: 109.0, now: t0)
        ok(near(smoother.elapsed(at: 109.0), 86.2) && near(smoother.elapsed(at: 115.0), 86.2), "clockSmootherPauseFreezes")
        smoother.update(info: makeInfo(elapsed: 1.0), isPlaying: true, itemChanged: true, mediaTime: 116.0, now: t0)
        ok(near(smoother.elapsed(at: 116.0), 1.0), "clockSmootherTrackChangeSnaps")

        // rate == 0 stays frozen even while isPlaying == true (e.g. static snapshot fixtures).
        smoother.update(info: makeInfo(elapsed: 42.0, rate: 0.0), isPlaying: true, itemChanged: false, mediaTime: 117.0, now: t0)
        ok(near(smoother.elapsed(at: 117.0), 42.0) && near(smoother.elapsed(at: 127.0), 42.0), "clockSmootherZeroRateStaysFrozen")

        // info == nil resets state.
        smoother.update(info: nil, isPlaying: false, itemChanged: true, mediaTime: 128.0, now: t0)
        ok(smoother.elapsed(at: 128.0) == 0 && !smoother.isPlaying && smoother.duration == nil, "clockSmootherNilResets")

        // NowPlayingModel integration: update + optimistic seek + smoothedElapsed.
        let model = NowPlayingModel()
        let now = Date()
        let liveInfo = NowPlayingInfo(title: "T", artist: "A", duration: 180, elapsed: 20, rate: 1.0, timestamp: now, artwork: nil)
        model.update(.init(info: liveInfo, isPlaying: true, bundleID: "com.apple.Music"))
        ok(near(model.smoothedElapsed(at: now), 20.0, 0.2), "modelSmoothedElapsedTracksLiveInfo")
        model.applyOptimisticSeek(to: 95.0, now: now)
        ok(near(model.smoothedElapsed(at: now), 95.0, 0.2), "modelOptimisticSeekUpdatesClockSmoother")
    }

    /// 27.3 timeline: CapsuleProgressStyle 0x2a15f81e8 (height 10, interactionScale 1, rubberBandMode
    /// .nowPlayingActivity = RubberBandConfiguration(0.04, 2.0, 0.2, spring(0.4, 0.8)) 0x2a160bd58), DraggableViewModifier
    /// (relative drag 0x2a160ab2c, rubber band 0x2a160ae98, stretch 0x2a160a180).
    static func scrubber() {
        typealias M = NowPlayingMetrics
        ok(M.capsuleHeight == 10, "capsuleHeight")
        ok(near(M.rubberBand(0.5), 0.5) && near(M.rubberBand(1.5), 1.02) && near(M.rubberBand(-0.5), -0.02), "rubberBand")
        ok(M.rubberBand(50) < 1.04 && M.rubberBand(50) > 1.039, "rubberBandLimit")
        let s = M.stretch(1.02)
        ok(near(Double(s.x), 1.02) && near(Double(s.y), 0.9) && s.anchor == .leading, "stretchRight")
        let l = M.stretch(-0.02)
        ok(near(Double(l.x), 1.02) && l.anchor == .trailing, "stretchLeft")
        ok(M.stretch(0.4).x == 1 && M.stretch(0.4).y == 1, "noStretchInside")

        let t0 = Date(timeIntervalSince1970: 1000)
        let m = NowPlayingModel()
        m.update(.init(info: NowPlayingInfo(title: "a", artist: nil, duration: 200, elapsed: 50, rate: 0, timestamp: t0,
                                            artwork: nil), isPlaying: false, bundleID: nil))
        let track = M.trackFrame(duration: 200)
        ok(track.minX > M.margin && track.maxX < M.expandedWidth - M.margin && track.height == 10, "trackFrame")
        ok(M.timelineHit(CGPoint(x: track.midX, y: track.midY), duration: 200), "timelineHit")
        ok(!M.timelineHit(CGPoint(x: track.midX, y: track.midY + 30), duration: 200), "timelineMissBelow")
        ok(!M.timelineHit(CGPoint(x: track.midX, y: track.midY), duration: nil), "timelineNilDurationDoesNotSwallow")
        ok(!M.timelineHit(CGPoint(x: track.midX, y: track.midY), duration: 0), "timelineZeroDurationDoesNotSwallow")
        ok(!M.timelineHit(CGPoint(x: track.midX, y: track.midY), duration: -5), "timelineNegativeDurationDoesNotSwallow")
        ok(!M.timelineHit(CGPoint(x: track.midX, y: track.midY), duration: .nan), "timelineNaNDurationDoesNotSwallow")
        m.beginScrub(x: 100, now: t0)
        ok(near(m.scrub ?? -1, 0.25), "scrubStartsAtCurrentProgress")
        m.moveScrub(x: 100 + track.width * 0.25)
        ok(near(m.scrub ?? -1, 0.5), "scrubIsRelative")
        m.moveScrub(x: 100 + track.width * 2)
        ok(near(m.scrub ?? -1, M.rubberBand(2.25)) && near(m.scrubValue ?? -1, 1), "scrubOvershootRubberBands")
        m.moveScrub(x: 100 + track.width * 0.25)
        let seek = m.endScrub(now: t0)
        ok(near(seek ?? -1, 100) && m.scrub == nil, "scrubCommitsOnRelease")
        ok(near(m.info?.elapsed(at: t0.addingTimeInterval(5)) ?? -1, 100), "optimisticElapsedAfterSeek")

        m.beginScrub(x: 100, now: t0)
        m.press(.nextTrack)
        m.update(.init(info: m.info, isPlaying: false, bundleID: "test.other.player"))
        ok(m.release() == nil, "sourceChangeCancelsTransportButton")
        ok(m.scrub == nil && m.endScrub(now: t0) == nil, "sameTrackNewSourceCancelsScrub")

        func item(_ id: String?) -> NowPlayingInfo {
            var fields: [String: Any] = ["kMRMediaRemoteNowPlayingInfoTitle": "Episode", "kMRMediaRemoteNowPlayingInfoDuration": 200.0]
            fields["kMRMediaRemoteNowPlayingInfoContentItemIdentifier"] = id
            return NowPlayingInfo(mediaRemote: fields, now: t0)!
        }
        var episode = item("first")
        episode.artwork = Data([1])
        let first = NowPlayingSource.State(info: episode, bundleID: "test.player", skipIntervals: [.skipBackward: 15])
        let second = NowPlayingSource.resolveState(info: item("second"), isPlaying: true, bundleID: first.bundleID, previous: first)
        ok(second.info?.artwork == nil && second.skipIntervals.isEmpty, "sameTitleDifferentIDDoesNotBorrowCoverOrSkip")
        func numeric(_ id: UInt64) -> NowPlayingInfo {
            NowPlayingInfo(mediaRemote: ["kMRMediaRemoteNowPlayingInfoTitle": "Episode",
                                         "kMRMediaRemoteNowPlayingInfoUniqueIdentifier": NSNumber(value: id)], now: t0)!
        }
        let numericState = NowPlayingSource.State(info: numeric(.max), skipIntervals: [.skipForward: 30])
        let changed = NowPlayingSource.resolveState(info: numeric(.max - 1), isPlaying: true, bundleID: nil, previous: numericState)
        ok(changed.skipIntervals.isEmpty, "numericItemIdentityDoesNotRoundLargeIDs")
        let partial = NowPlayingSource.resolveState(info: item(nil), isPlaying: true, bundleID: first.bundleID, previous: first)
        let afterGap = NowPlayingSource.resolveState(info: item("second"), isPlaying: true, bundleID: first.bundleID, previous: partial)
        ok(afterGap.skipIntervals.isEmpty && afterGap.info?.artwork == nil, "missingItemIDCannotEraseLastKnownIdentity")
        m.update(first)
        m.beginScrub(x: 100, now: t0)
        m.press(.nextTrack)
        m.update(.init(info: item("second"), bundleID: first.bundleID, skipIntervals: first.skipIntervals))
        ok(m.release() == nil && m.endScrub(now: t0) == nil, "sameTitleDifferentIDCancelsInput")
        m.update(first)
        m.beginScrub(x: 100, now: t0)
        m.press(.nextTrack)
        m.update(.init(info: item("first"), bundleID: first.bundleID, skipIntervals: first.skipIntervals))
        ok(m.release() == .nextTrack && m.endScrub(now: t0) != nil, "sameItemRefreshKeepsInput")
        m.press(.previousTrack)
        m.update(.init(info: m.info, bundleID: first.bundleID, skipIntervals: [.skipBackward: 15, .skipForward: 30]))
        ok(m.release() == .skipBackward, "oppositeControlRefreshKeepsPress")
        var restarted = first
        restarted.playerPID = 100
        m.update(restarted)
        m.press(.nextTrack)
        m.beginScrub(x: 100, now: t0)
        restarted.playerPID = 101
        m.update(restarted)
        ok(m.release() == nil && m.endScrub(now: t0) == nil, "restartedPlayerCannotInheritPressOrSeek")
        m.update(.init(info: m.info, bundleID: "test.new.player"))
        m.press(.previousTrack)
        _ = m.release(now: t0)
        m.update(.init(info: m.info, bundleID: first.bundleID))
        ok(!m.flipsBackward(at: t0.addingTimeInterval(1)), "previousDirectionCannotLeakAcrossPlayers")

        // Scrubbing while paused, track change mid-scrub, cancelScrub, and unseekable tracks.
        m.beginScrub(x: 100, now: t0)
        m.update(.init(info: NowPlayingInfo(title: "b", artist: nil, duration: 150, elapsed: 0, rate: 1, timestamp: t0, artwork: nil),
                       isPlaying: true, bundleID: nil))
        ok(m.scrub == nil && m.endScrub(now: t0) == nil, "trackChangeCancelsScrub")
        m.beginScrub(x: 100, now: t0)
        m.moveScrub(x: 100 + track.width * 0.2)
        m.cancelScrub()
        ok(m.scrub == nil && near(m.info?.elapsed ?? -1, 0), "cancelScrubDoesNotMutateElapsed")
        m.update(.init(info: NowPlayingInfo(title: "live", artist: nil, duration: nil, elapsed: 42, rate: 1, timestamp: t0, artwork: nil),
                       isPlaying: true, bundleID: nil))
        m.beginScrub(x: 100, now: t0)
        ok(m.scrub == nil && m.endScrub(now: t0) == nil, "nilDurationIgnoresScrub")
        ok(M.labelWidths(duration: -10) == M.labelWidths(duration: 0), "labelWidthsClampsNegativeDuration")
        ok(M.labelWidths(duration: .nan) == M.labelWidths(duration: 0), "labelWidthsSafeOnNaN")
        MainActor.assumeIsolated { unseekableExpandedRendersCleanly() }
    }

    @MainActor static func unseekableExpandedRendersCleanly() {
        for dur in [nil, Optional(0.0), Optional(-5.0), Optional(Double.nan)] {
            let m = NowPlayingModel()
            m.update(.init(info: NowPlayingInfo(title: "Live Radio", artist: "Station", duration: dur, elapsed: 42,
                                                rate: 1, timestamp: Date(), artwork: nil),
                           isPlaying: true, bundleID: "com.apple.Safari"))
            let view = NowPlayingExpanded(model: m)
            let fit = NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: 500, height: 500))
            ok(fit.width == NowPlayingMetrics.expandedWidth && fit.height == NowPlayingMetrics.expandedHeight,
               "unseekableExpandedLayout(\(String(describing: dur)) -> \(fit))")
            let img = ImageRenderer(content: view).cgImage
            ok(img != nil, "unseekableExpandedRenders(\(String(describing: dur)))")
        }
    }

    /// TransportControlDefaultStyle 0x2a163f3f4 / 0x2a163f6f8: press scale 0.8, highlight circle 1.5 / 1.75.
    static func transport() {
        typealias M = NowPlayingMetrics
        ok(M.pressedScale == 0.8 && M.highlightScale(pressed: true) == 1.5 && M.highlightScale(pressed: false) == 1.75,
           "pressMetrics")
        let m = NowPlayingModel()
        m.press(.nextTrack)
        ok(m.pressed == .nextTrack, "pressShowsHighlight")
        ok(m.release() == .nextTrack && m.pressed == nil && m.skipCount[.nextTrack] == 1, "releaseFiresAndBounces")
        ok(m.release() == nil, "releaseWithoutPress")
        var video = NowPlayingSource.State(skipIntervals: [.skipBackward: 15, .skipForward: 30])
        m.update(video)
        m.press(.previousTrack)
        ok(m.release() == .skipBackward && !m.flipsBackward(), "videoRewindsInsteadOfFlippingTrack")
        m.press(.nextTrack)
        ok(m.release() == .skipForward, "videoSkipsInsteadOfChangingTrack")
        m.press(.nextTrack)
        _ = m.release()
        ok(m.skipCount[.skipForward] == 2 && m.skipCount[.skipBackward] == 1, "skipAnimationsAdvanceIndependently")
        m.press(.previousTrack)
        m.cancelPress()
        ok(m.release() == nil && m.skipCount[.skipBackward] == 1, "cancelledSkipDoesNotAnimate")
        m.press(.nextTrack)
        video.skipIntervals = [.skipBackward: 10]
        m.update(video)
        ok(m.release() == nil, "changingTransportDuringPressCancelsAction")
        m.press(.nextTrack)
        ok(m.release() == .nextTrack, "skipControlsAreIndependent")

        // Waveform rapid toggle should ramp smoothly from current amplitude instead of jumping to 1.0.
        let wm = NowPlayingModel()
        wm.update(.init(info: NowPlayingInfo(title: "a", artist: nil, duration: 100, elapsed: 0, rate: 1, timestamp: Date(), artwork: nil),
                        isPlaying: true, bundleID: nil))
        let midRamp = wm.waveformAmplitude(at: wm.playChange.addingTimeInterval(0.05))
        ok(midRamp > 0 && midRamp < 0.5, "waveformRampsUp(\(midRamp))")
        wm.update(.init(info: NowPlayingInfo(title: "a", artist: nil, duration: 100, elapsed: 0, rate: 0, timestamp: Date(), artwork: nil),
                        isPlaying: false, bundleID: nil))
        let atToggle = wm.waveformAmplitude(at: wm.playChange)
        ok(atToggle < 0.5, "waveformRapidToggleNoJump(\(atToggle))")

        // Stale artwork carryover must stay within same bundleID & track.
        let prev = NowPlayingSource.State(
            info: NowPlayingInfo(title: "Song", artist: "Artist", duration: 100, elapsed: 10, rate: 1, timestamp: Date(), artwork: Data([9])),
            isPlaying: true, bundleID: "com.apple.Music", skipIntervals: [.skipForward: 30]
        )
        let nextItem = NowPlayingSource.resolveState(
            info: NowPlayingInfo(title: "Next", artist: "Artist", duration: 100, elapsed: 0, rate: 1, timestamp: Date(), artwork: nil),
            isPlaying: true, bundleID: prev.bundleID, previous: prev
        )
        ok(nextItem.skipIntervals.isEmpty, "newItemDoesNotInheritVideoControls")
        let sameApp = NowPlayingSource.resolveState(
            info: NowPlayingInfo(title: "Song", artist: "Artist", duration: 100, elapsed: 12, rate: 1, timestamp: Date(), artwork: nil),
            isPlaying: true, bundleID: "com.apple.Music", previous: prev
        )
        ok(sameApp.info?.artwork == Data([9]), "artworkCarryOverSameTrackAndApp")
        ok(sameApp.skipIntervals == prev.skipIntervals, "sameItemKeepsVideoControlsDuringRefresh")
        let coverModel = NowPlayingModel()
        var coverState = prev
        let cover = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { r in NSColor.red.setFill(); r.fill(); return true }.tiffRepresentation!
        coverState.info?.artwork = cover
        coverModel.update(coverState)
        let original = coverModel.image
        coverModel.update(nextItem)
        ok(coverModel.image == nil, "missingCoverDoesNotDisplayPreviousTrack")
        coverState = nextItem
        coverState.info?.artwork = cover
        coverModel.update(coverState)
        ok(original != nil && original === coverModel.image, "sameAlbumAfterMetadataGapKeepsSeed")
        coverModel.update(.init())
        coverModel.update(coverState)
        ok(original !== coverModel.image, "stoppedSessionDropsCoverSeed")
        let otherApp = NowPlayingSource.resolveState(
            info: NowPlayingInfo(title: "Song", artist: "Artist", duration: 100, elapsed: 12, rate: 1, timestamp: Date(), artwork: nil),
            isPlaying: true, bundleID: "com.apple.Safari", previous: prev
        )
        ok(otherApp.info?.artwork == nil, "noArtworkCarryOverAcrossApps")

        packages()
        flip()
        MainActor.assumeIsolated { transportBoxesConstantAcrossPlayPause() }
    }

    @MainActor static func transportBoxesConstantAcrossPlayPause() {
        let model = NowPlayingModel()
        func packageBoxes(playing: Bool) -> [CGSize] {
            model.update(.init(info: NowPlayingInfo(title: "T", artist: "A", duration: 180, elapsed: 30, rate: playing ? 1 : 0,
                                                    timestamp: Date(), artwork: nil),
                               isPlaying: playing, bundleID: "com.apple.Music"))
            let hc = NSHostingController(rootView: NowPlayingExpanded(model: model))
            hc.view.frame = NSRect(origin: .zero, size: CGSize(width: NowPlayingMetrics.expandedWidth,
                                                                height: NowPlayingMetrics.expandedHeight))
            hc.view.layoutSubtreeIfNeeded()
            var boxes: [CGSize] = []
            func walk(_ v: NSView) {
                if v is PackageHostView { boxes.append(v.frame.size) }
                v.subviews.forEach(walk)
            }
            walk(hc.view)
            return boxes
        }
        let playingBoxes = packageBoxes(playing: true)
        let pausedBoxes = packageBoxes(playing: false)
        ok(playingBoxes.count == 3 && playingBoxes == pausedBoxes, "packageBoxesUnchangedOnPlayPause(\(playingBoxes) vs \(pausedBoxes))")
        if playingBoxes.count == 3 {
            ok(playingBoxes[0] == CGSize(width: 28, height: 31)
               && playingBoxes[1] == CGSize(width: 32, height: 28)
               && playingBoxes[2] == CGSize(width: 28, height: 31),
               "packageBoxesMatch27_3SizingSymbols(\(playingBoxes))")
        }
    }

    /// FlippingArtworkView (27.3): AnimatableFlipRotation 0x2a160de78 / 0x2a160da34, FlipModel.reactTo / flipEdge
    /// (log strings), reveal and glow 0x2a161315c, ArtworkGlowModifier 0x2a160e54c, ArtworkLegibilityModifier 0x2a160ec84.
    static func flip() {
        typealias M = NowPlayingMetrics
        // Shown angle = flipAngle - round(flipAngle / 180) * 180: the face turns edge-on, jumps to the other edge, lands.
        ok(M.flipDisplayAngle(0) == 0 && M.flipDisplayAngle(-81) == -81 && M.flipDisplayAngle(-100) == 80
           && M.flipDisplayAngle(-180) == 0 && M.flipDisplayAngle(270) == -90, "flipDisplayAngle")
        // The new image swaps in swapLead (0.05 x 180 = 9 degrees) before the midpoint, in the flip's direction.
        ok(M.flipSwapLead == 0.05, "flipSwapLead")
        ok(M.flipSwapFace(angle: -80, target: -180, lastFace: 0) == nil
           && M.flipSwapFace(angle: -81, target: -180, lastFace: 0) == -1, "flipSwapBackwardEdge")
        ok(M.flipSwapFace(angle: 80, target: 180, lastFace: 0) == nil
           && M.flipSwapFace(angle: 81, target: 180, lastFace: 0) == 1, "flipSwapForwardEdge")
        ok(M.flipSwapFace(angle: 0, target: 0, lastFace: 0) == nil, "flipSwapIdle")
        ok(M.flipPerspective == 0.1 && M.revealBlur == 15 && M.glowIntensity == 0.3, "flipConstants")
        // forward = -180, backward (after "previous", FlipDirectionTracker) = +180.
        ok(M.flipStep(backward: false) == -1 && M.flipStep(backward: true) == 1, "flipDirection")

        let a = NSImage(size: NSSize(width: 4, height: 4)), b = NSImage(size: NSSize(width: 4, height: 4))
        let c = NSImage(size: NSSize(width: 4, height: 4))
        var f = FlipModel()
        ok(f.react(to: a, backward: false) == .firstDraw && !f.isFlipping, "flipFirstDrawInPlace")
        ok(f.react(to: a, backward: false) == .unchanged, "flipSameImage")
        ok(f.react(to: b, backward: false) == .flip && f.targetFace == -1 && f.isFlipping, "flipNewImageStartsFlip")
        ok(f.react(to: c, backward: false) == .buffered && f.targetFace == -1, "flipMidFlipCoalesces")
        ok(f.edge(-1) === c && !f.isFlipping, "flipEdgeRevealsLatest")
        ok(f.edge(-1) == nil, "flipEdgeDuplicateIgnored")
        ok(f.react(to: a, backward: true) == .flip && f.targetFace == 0, "flipBackward")
        ok(f.react(to: nil, backward: false) == .placeholder && f.isFlipping && f.react(to: b, backward: false) == .buffered,
           "flipMidFlipNilCoalescesNextArtwork")
        ok(f.edge(0) === b && !f.isFlipping && f.edge(0) == nil && f.react(to: c, backward: false) == .flip,
           "flipMidFlipNilFinishesCleanlyAndRestarts")
        var delayed = FlipModel()
        _ = delayed.react(to: a, backward: false)
        _ = delayed.react(to: nil, backward: false)
        ok(delayed.react(to: b, backward: true) == .flip && delayed.edge(1) === b,
           "lateArtworkAfterStableCoverFlipsBackward")
        var stale = FlipModel()
        _ = stale.react(to: a, backward: false)
        _ = stale.react(to: b, backward: true)
        ok(stale.edge(-1) == nil && stale.edge(1) === b, "flipStaleEdgeCannotConsumeNewArtwork")

        // ArtworkLegibilityModifier color matrix: grey 0.402, alpha 0.198 - Rec.709 luminance.
        let lm = M.legibilityMatrix
        ok(lm.m15 == 0.402 && lm.m25 == 0.402 && lm.m35 == 0.402 && lm.m11 == 0 && lm.m22 == 0 && lm.m33 == 0
           && lm.m41 == -0.213 && lm.m42 == -0.715 && lm.m43 == -0.072 && lm.m44 == 0.198 && lm.m45 == 0, "legibilityMatrix")

        let m = NowPlayingModel(), t0 = Date(timeIntervalSince1970: 1000)
        ok(!m.flipsBackward(at: t0), "flipsForwardByDefault")
        m.press(.previousTrack)
        _ = m.release(now: t0)
        ok(m.flipsBackward(at: t0.addingTimeInterval(1)), "previousFlipsBackward")
        ok(!m.flipsBackward(at: t0.addingTimeInterval(M.flipBackwardTimeout + 0.1)), "backwardReverts")

        MainActor.assumeIsolated { flipRender() }
    }

    /// FlipRotation turns the face around y: 60 degrees leaves about cos 60 of its width, a half turn shows it flat.
    @MainActor static func flipRender() {
        func width(_ angle: Double) -> Int {
            let v = Color.white.frame(width: 40, height: 40)
                .modifier(FlipRotation(angle: angle, target: angle, lastFace: Int((angle / 180).rounded()), onMidFlip: { _ in }))
                .frame(width: 60, height: 60).background(Color.black)
            guard let cg = ImageRenderer(content: v).cgImage, let data = cg.dataProvider?.data as Data? else { return -1 }
            let row = cg.height / 2 * cg.bytesPerRow, bpp = cg.bitsPerPixel / 8
            return (0..<cg.width).filter { data[row + $0 * bpp + 1] > 128 }.count
        }
        let flat = width(0), turned = width(-60), half = width(-180)
        ok(flat == 40 && half == 40 && abs(turned - 20) <= 3, "flipRenderNarrows (\(flat), \(turned), \(half))")

        // ArtworkLegibilityModifier: black artwork is lifted to grey 0.402 at alpha 0.198 (about 20 / 255), white stays.
        func centre(_ c: NSColor) -> Int {
            let img = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { r in c.setFill(); r.fill(); return true }
            let png = NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])
            let m = NowPlayingModel()
            m.update(.init(info: NowPlayingInfo(title: "a", artist: nil, duration: nil, elapsed: 0, rate: 0, timestamp: Date(),
                                                artwork: png), isPlaying: true, bundleID: nil))
            let v = NowPlayingArtwork(model: m, side: 40, radius: 5).background(Color.black).environment(\.colorScheme, .dark)
            // The renderer may hand back extended-range float pixels: read the centre through an 8-bit sRGB context.
            guard let cg = ImageRenderer(content: v).cgImage else { return -1 }
            var px = [UInt8](repeating: 0, count: 4)
            let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            ctx?.draw(cg, in: CGRect(x: -cg.width / 2, y: -cg.height / 2, width: cg.width, height: cg.height))
            return Int(px[1])
        }
        let black = centre(.black), white = centre(.white)
        ok(abs(black - 20) <= 6 && white >= 250, "legibilityLiftsDarkArtwork (\(black), \(white))")
    }

    /// The animated glyphs are the system's own MediaCoreUI packages (macOS 26.6 ships NowPlaying.PlayPauseStop.ca and
    /// NowPlaying.ForwardBackward.ca), driven by CAStateController like 27.3 PackageView, patched to the 27.3 values.
    static func packages() {
        guard let pp = PackageGlyph(.playPause), let fb = PackageGlyph(.nextPrevious) else {
            ok(false, "systemPackagesLoad")
            return
        }
        ok(pp.stateNames == ["play", "pause", "stop"], "playPauseStates (\(pp.stateNames))")
        ok(fb.stateNames == ["State 1", "State 2", "State 3", "State 4"], "nextPreviousStates (\(fb.stateNames))")
        // 27.3 PlayPauseStop.caar: root sublayerTransform 0.97 in 'play', 0.93 in 'pause', nothing on 'origin'.
        ok(pp.stateValue("play", "Root Layer", "sublayerTransform.scale.xy") == 0.97
           && pp.stateValue("pause", "Root Layer", "sublayerTransform.scale.xy") == 0.93, "playPausePatchedTo27_3")
        ok(!pp.stateTargets.contains("origin"), "playPauseNoOriginScale")
        // The glyph through every layer transform (root sublayerTransform included, as on screen) times the package
        // scale. ControlCenter 2026-11-23 with scale 1.05 showed the pause 22 x 29 where footage has 20.4 x 27.4.
        func glyphSize(_ state: String) -> CGSize {
            pp.setState(state, animated: false)
            guard let shape = pp.layer(named: "path-\(state)-tint-shape") as? CAShapeLayer, let path = shape.path else { return .zero }
            let s = NowPlayingMetrics.packageScale(.playPause), r = shape.convert(path.boundingBoxOfPath, to: pp.root)
            return CGSize(width: r.width * s, height: r.height * s)
        }
        let pause = glyphSize("pause"), play = glyphSize("play")
        ok(near(pause.height, 27.4, 0.3) && near(pause.width, 20.4, 0.4), "pauseGlyphOnScreen (\(pause))")
        // [?] play is 29.2 tall in the 778.5 s footage: the one scale cannot fit both states; it stays within 1.2.
        ok(near(play.height, 29.2, 1.2), "playGlyphOnScreen (\(play))")
        // 27.3 ForwardBackward.caar origin scale 0.333 (26.6: 0.86).
        ok(near(Double(fb.originScale), 0.333), "nextPreviousOriginScale")
        pp.setState("pause", animated: false)
        ok(pp.layerValue("pause shape", "opacity") == 1 && pp.layerValue("play shape", "opacity") == 0, "playPauseSetState")
        // PackageAsset.scale 2.6 for both (0x2a15fea40, 0x2a15fcdd0); how CAPackageViewLayer maps the 84 canvas is not
        // read [?], so the on-screen scale per package comes from footage (expandedLayout).
        ok(NowPlayingMetrics.packageScale(.playPause) > NowPlayingMetrics.packageScale(.nextPrevious), "packageScale")
        ok(NowPlayingMetrics.nextPreviousState(taps: 0) == "State 1" && NowPlayingMetrics.nextPreviousState(taps: 5) == "State 2",
           "nextPreviousCycle")
    }

    private static func ok(_ c: Bool, _ name: String) { expect(c, "nowPlaying." + name) }

    static func parse() {
        let t0 = Date(timeIntervalSince1970: 1000)
        let info = NowPlayingInfo(mediaRemote: [
            "kMRMediaRemoteNowPlayingInfoTitle": "Song",
            "kMRMediaRemoteNowPlayingInfoArtist": "Artist",
            "kMRMediaRemoteNowPlayingInfoDuration": 200.0,
            "kMRMediaRemoteNowPlayingInfoElapsedTime": 30.0,
            "kMRMediaRemoteNowPlayingInfoPlaybackRate": 1.0,
            "kMRMediaRemoteNowPlayingInfoTimestamp": t0,
            "kMRMediaRemoteNowPlayingInfoArtworkData": Data([1, 2, 3]),
        ])
        ok(info?.title == "Song" && info?.artist == "Artist", "parseText")
        ok(info?.duration == 200 && info?.elapsed == 30 && info?.rate == 1 && info?.timestamp == t0, "parseTiming")
        ok(info?.artwork == Data([1, 2, 3]), "parseArtwork")
        ok(NowPlayingInfo(mediaRemote: [:]) == nil, "parseEmptyIsNil")
        // No timestamp: elapsed is taken as of now; no duration: nil.
        let bare = NowPlayingInfo(mediaRemote: ["kMRMediaRemoteNowPlayingInfoTitle": "Live"])
        ok(bare?.duration == nil && bare?.elapsed == 0 && bare?.rate == 0, "parseDefaults")
    }

    static func interpolation() {
        let t0 = Date(timeIntervalSince1970: 1000)
        let i = NowPlayingInfo(title: "a", artist: nil, duration: 100, elapsed: 10, rate: 1, timestamp: t0, artwork: nil)
        ok(near(i.elapsed(at: t0.addingTimeInterval(5)), 15), "elapsedAdvancesWithRate")
        ok(near(i.elapsed(at: t0.addingTimeInterval(500)), 100), "elapsedClampedToDuration")
        var paused = i; paused.rate = 0
        ok(near(paused.elapsed(at: t0.addingTimeInterval(5)), 10), "elapsedFrozenWhenPaused")
        var fast = i; fast.rate = 2
        ok(near(fast.elapsed(at: t0.addingTimeInterval(5)), 20), "elapsedUsesRate")
        ok(near(i.progress(at: t0.addingTimeInterval(40)), 0.5), "progress")
        // Negative elapsed, future timestamp, and non-positive duration edge cases.
        let neg = NowPlayingInfo(title: "n", artist: nil, duration: 100, elapsed: -10, rate: 0, timestamp: t0, artwork: nil)
        ok(neg.elapsed(at: t0) == 0 && neg.progress(at: t0) == 0, "negativeElapsedClamped")
        ok(near(i.elapsed(at: t0.addingTimeInterval(-20)), 10), "futureTimestampDoesNotRewind")
        let negDur = NowPlayingInfo(title: "nd", artist: nil, duration: -5, elapsed: 12, rate: 1, timestamp: t0, artwork: nil)
        ok(near(negDur.elapsed(at: t0.addingTimeInterval(3)), 15) && negDur.progress(at: t0) == 0, "nonPositiveDurationDoesNotClampNegative")
    }

    static func timeLabels() {
        ok(NowPlayingInfo.label(42) == "0:42", "labelSeconds")
        ok(NowPlayingInfo.label(198) == "3:18", "labelMinutes")
        ok(NowPlayingInfo.label(3725) == "1:02:05", "labelHours")
        // Remaining time uses U+2212: the dash is 5.6 pt wide at caption2 in drlYGnbWurM 775.9 s (a hyphen is ~3).
        ok(NowPlayingInfo.label(-198) == "\u{2212}3:18", "labelRemaining")
        ok(NowPlayingInfo.label(.nan) == "0:00" && NowPlayingInfo.label(.infinity) == "0:00", "labelNonFiniteSafe")
    }

    static func presence() {
        var p = NowPlayingPresence()
        ok(p.mode == nil, "hiddenWithoutTrack")
        p.update(hasTrack: true, isPlaying: true, now: 0)
        ok(p.mode == .compact, "compactWhilePlaying")
        p.toggleExpanded()
        ok(p.mode == .expanded, "clickExpands")
        p.toggleExpanded()
        ok(p.mode == .compact, "clickCollapses")
        p.update(hasTrack: true, isPlaying: false, now: 10)
        p.tick(now: 10 + NowPlayingPresence.pausedHideDelay - 0.1)
        ok(p.mode == .compact, "pausedStaysBriefly")
        p.tick(now: 10 + NowPlayingPresence.pausedHideDelay)
        ok(p.mode == nil, "pausedHidesAfterDelay")
        // User setting (2026-11-26): a paused track keeps the island for 10 minutes.
        var q = NowPlayingPresence()
        q.update(hasTrack: true, isPlaying: true, now: 0)
        q.update(hasTrack: true, isPlaying: false, now: 0)
        q.tick(now: 9 * 60)
        ok(q.mode == .compact, "pausedStaysNineMinutes")
        q.tick(now: 10 * 60)
        ok(q.mode == nil, "pausedHidesAtTenMinutes")
        p.update(hasTrack: true, isPlaying: true, now: 20)
        ok(p.mode == .compact, "resumeShowsAgain")
        p.toggleExpanded()
        p.update(hasTrack: true, isPlaying: false, now: 22)
        p.tick(now: 22 + NowPlayingPresence.pausedHideDelay + 1)
        ok(p.mode == .expanded, "expandedNotHiddenWhilePaused")
        p.update(hasTrack: false, isPlaying: false, now: 30)
        ok(p.mode == nil, "noTrackHides")
    }

    static func waveform() {
        // 16 x 16, six bars: bw = 16 * 0.125 * 5/6 = 1.6667, slot 1.8, spacing (16 - 10.8) / 5 = 1.04.
        let w = NowPlayingMetrics.waveformBars(side: 16, values: [0, 1, 0.5, 0, 0, 0], scale: 2)
        ok(w.count == 6, "sixBars")
        ok(near(Double(w[0].width), 16 * 0.125 * 5 / 6) && near(Double(w[0].height), 16 * 0.125 * 5 / 6), "restBarIsDot")
        ok(near(Double(w[0].minX), (1.8 - 16 * 0.125 * 5 / 6) / 2), "firstBarCenteredInSlot")
        ok(near(Double(w[1].height), 16) && near(Double(w[1].width), 1.12 * 16 * 0.125 * 5 / 6), "fullBar")
        ok(near(Double(w[1].midX), 1.8 + 1.04 + 0.9), "secondBarSlot")
        ok(near(Double(w[2].height), 8) && near(Double(w[2].midY), 8), "halfBarCentered")
        ok(near(Double(w[5].maxX), 16 - (1.8 - Double(w[5].width)) / 2), "lastBarEndsAtEdge")
        // Level without an audio tap = MediaCoreUI BouncyBars.caar (canned fallback): per bar a keyframed
        // bounds.size.height (% of the frame), duration 2.66 s, repeat forever, calculationMode cubic; variant A row 0 is
        // [49, 51, 42.9, 78.9, ...] at keyTimes [0, 0.091, 0.1818, 0.273, ...].
        typealias M = NowPlayingMetrics
        ok(M.bouncePeriod == 2.66, "bouncePeriod")
        ok(near(M.bounce(0, bar: 0, variant: 0), 0.49) && near(M.bounce(0.091 * 2.66, bar: 0, variant: 0), 0.51)
           && near(M.bounce(2.66 + 0.4545 * 2.66, bar: 0, variant: 0), 0.31), "bounceHitsKeyframes")
        ok(near(M.bounce(0, bar: 0, variant: 1), 0.40) && near(M.bounce(0, bar: 0, variant: 2), 0.33), "bounceVariantsPermuteRows")
        ok(near(M.bounce(1.234, bar: 3, variant: 0), M.bounce(1.234 + 2.66, bar: 3, variant: 0)), "bounceRepeats")
        let samples = stride(from: 0.0, to: 10.64, by: 1.0 / 30).map { t in (0..<6).map { M.bounce(t, bar: $0, variant: 0) } }
        ok(samples.allSatisfy { $0.allSatisfy { (0.2...1).contains($0) } }, "bounceRange")
        // Footage (PROLED review, expanded, live FFT): about 1.9 peaks per second per bar. Canned rows: 3-5 peaks per 2.66 s.
        var peaks = [Int](repeating: 0, count: 6)
        for k in 1..<(samples.count - 1) { for i in 0..<6 where samples[k][i] > samples[k - 1][i] && samples[k][i] >= samples[k + 1][i] { peaks[i] += 1 } }
        ok(peaks.allSatisfy { (1.0...2.2).contains(Double($0) / 10.64) }, "bounceSpeedLikeFootage (\(peaks))")
    }

    static func treatment() {
        let dark = ArtworkTreatment(luminance: 0.2)
        // MediaCoreUI 0x2268246cc: saturation 1.25 baseline, + 4 (0.6 - L) when lightening.
        ok(near(dark.lightening, 0.4) && dark.darkening == 0 && near(dark.saturation, 2.85), "treatmentDark")
        let mid = ArtworkTreatment(luminance: 0.65)
        ok(mid.lightening == 0 && mid.darkening == 0 && mid.saturation == 1.25, "treatmentNeutral")
        let light = ArtworkTreatment(luminance: 0.9)
        ok(near(light.darkening, 0.2) && light.lightening == 0 && light.saturation == 1.25, "treatmentLight")
        ok(ArtworkTreatment(luminance: 0) == ArtworkTreatment.neutral, "treatmentInvalidIsNeutral")
    }

    /// Minimal (27.3): IntegratedViewGroup_V1 gets (Leading, Leading, Trailing, Expanded) surfaces and the minimal closure
    /// 0x2a166757c is `b 0x2a1667414` (the compact-leading one): minimal = the artwork, same view for split primary and
    /// adjunct. NowPlayingLeadingActivitySurface (0x2a166ac4c) only branches on the obstruction the host sends:
    /// non-zero -> artwork 20, padding 4, radius 5, placeholder 10; zero -> 16, 5, 3, 9.
    @MainActor static func minimal() {
        typealias M = NowPlayingMetrics
        let o = M.leadingArtwork(obstructed: true), n = M.leadingArtwork(obstructed: false)
        ok(o.side == 20 && o.padding == 4 && o.radius == 5 && o.placeholder == 10, "leadingArtworkObstructed")
        ok(n.side == 16 && n.padding == 5 && n.radius == 3 && n.placeholder == 9, "leadingArtworkUnobstructed")
        ok(M.minimalSize(sensorHeight: 34, obstructed: true) == CGSize(width: 28, height: 34)
           && M.minimalSize(sensorHeight: 34, obstructed: false) == CGSize(width: 26, height: 34), "minimalSize")
        ok(M.minimalSize(sensorHeight: 34, obstructed: true) == M.compactLeadingSize(sensorHeight: 34), "minimalIsCompactLeading")
        let model = NowPlayingModel()
        func fit<V: View>(_ v: V) -> CGSize { NSHostingController(rootView: v).sizeThatFits(in: CGSize(width: 500, height: 500)) }
        ok(fit(NowPlayingMinimal(model: model, sensorHeight: 34, obstructed: false)) == CGSize(width: 26, height: 34)
           && fit(NowPlayingMinimal(model: model, sensorHeight: 34)) == CGSize(width: 28, height: 34), "minimalViewSize")
    }

    static func metrics() {
        MainActor.assumeIsolated { minimal() }
        ok(NowPlayingMetrics.compactLeadingSize(sensorHeight: 34) == CGSize(width: 28, height: 34), "compactLeadingSize")
        ok(NowPlayingMetrics.compactTrailingSize(sensorHeight: 34) == CGSize(width: 24, height: 34), "compactTrailingSize")
        ok(NowPlayingMetrics.expandedWidth == 286, "expandedWidth")
        let h = NowPlayingMetrics.expandedHeight
        ok(h > 91 && h <= 160, "expandedHeightInHIGRange (\(h))")
        // 27.3 sub_2a15fa7ac: constant hidden sizing symbols ("stop.fill" 32 x 28 @ 30 pt;
        // "30.arrow.trianglehead.clockwise" 28 x 31 @ 24 pt), spacing 45 -> constant centers 68 / 143 / 218.
        ok(NowPlayingMetrics.sizingSymbol("play.fill") == "stop.fill"
           && NowPlayingMetrics.sizingSymbol("pause.fill") == "stop.fill"
           && NowPlayingMetrics.sizingSymbol("stop.fill") == "stop.fill"
           && NowPlayingMetrics.sizingSymbol("backward.fill") == "30.arrow.trianglehead.clockwise"
           && NowPlayingMetrics.sizingSymbol("forward.fill") == "30.arrow.trianglehead.clockwise"
           && NowPlayingMetrics.sizingSymbol("15.arrow.trianglehead.counterclockwise") == "30.arrow.trianglehead.clockwise"
           && NowPlayingMetrics.sizingSymbol("music.note") == "music.note",
           "sub_2a15fa7acSizingSymbols")
        let y = 121.0
        for playing in [true, false] {
            let c = NowPlayingMetrics.controlCenters(isPlaying: playing)
            ok(near(c[0], 68) && near(c[1], 143) && near(c[2], 218), "constantControlCenters(\(playing) -> \(c))")
            ok(NowPlayingMetrics.control(at: CGPoint(x: c[1], y: y), isPlaying: playing) == .togglePlayPause, "hitPlayPause(\(playing))")
            ok(NowPlayingMetrics.control(at: CGPoint(x: c[0], y: y), isPlaying: playing) == .previousTrack, "hitPrevious(\(playing))")
            ok(NowPlayingMetrics.control(at: CGPoint(x: c[2], y: y), isPlaying: playing) == .nextTrack, "hitNext(\(playing))")
        }
        ok(NowPlayingMetrics.controlCenters(isPlaying: true) == NowPlayingMetrics.controlCenters(isPlaying: false),
           "playPauseNeverShiftsButtons")
        ok(NowPlayingMetrics.glyphWidth("backward.fill", 24) > 24, "glyphWiderThanPointSize")
        ok(NowPlayingMetrics.control(at: CGPoint(x: 143, y: 30), isPlaying: true) == nil, "hitOutsideControls")
        ok(NowPlayingMetrics.control(at: CGPoint(x: 20, y: y), isPlaying: true) == nil, "hitBesideControls")
        let rowTop = NowPlayingMetrics.expandedHeight - NowPlayingMetrics.margin - NowPlayingMetrics.controlsRow
        ok(NowPlayingMetrics.control(at: CGPoint(x: 100, y: y)) == nil, "gapBetweenSkipAndPauseIsNotAButton")
        ok(NowPlayingMetrics.control(at: CGPoint(x: 68, y: rowTop - 9)) == .previousTrack, "skipHitExtendsAboveGlyph")
        ok(!NowPlayingMetrics.timelineHit(CGPoint(x: 68, y: rowTop - 9), duration: 100), "timelineDoesNotStealSkipHit")
        ok(NowPlayingMetrics.control(at: CGPoint(x: 218, y: rowTop + NowPlayingMetrics.controlsRow + 9)) == .nextTrack,
           "skipHitExtendsBelowGlyph")
        ok(NowPlayingMetrics.control(at: CGPoint(x: 218, y: rowTop - 11)) == nil, "skipHitStopsBeyondTenPoints")
    }

    /// The island is always black: the compact placeholder must be visible whatever the host's appearance is.
    @MainActor static func placeholder() {
        let model = NowPlayingModel()
        model.update(.init(info: NowPlayingInfo(title: "a", artist: nil, duration: nil, elapsed: 0, rate: 0, timestamp: Date(),
                                                 artwork: nil), isPlaying: false, bundleID: nil))
        let view = NowPlayingCompactLeading(model: model, sensorHeight: 34).environment(\.colorScheme, .light)
            .background(Color.black)
        let r = ImageRenderer(content: view)
        r.scale = 1
        guard let img = r.cgImage else { ok(false, "placeholderRenders"); return }
        var px = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Sample the artwork square's corner area (inside the rounded rect, away from the glyph): x 4+3, y 7+3.
        ctx.draw(img, in: CGRect(x: -7, y: -(CGFloat(img.height) - 10 - 1), width: CGFloat(img.width), height: CGFloat(img.height)))
        ok(px[0] > 25, "compactPlaceholderVisibleOnBlack (\(px[0]))")
    }

    static func mediaRemote() {
        // Read-only: resolving symbols sends nothing and changes nothing.
        ok(MediaRemote.shared != nil, "mediaRemoteSymbolsResolve")
        ok(MediaRemote.shared?.setElapsedTime != nil, "mediaRemoteSeekResolves")
        // Construct private command descriptors in memory; never send playback commands to a player.
        typealias Create = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>
        typealias SetID = @convention(c) (AnyObject, UInt32) -> Void
        typealias SetEnabled = @convention(c) (AnyObject, DarwinBoolean) -> Void
        typealias SetOptions = @convention(c) (AnyObject, CFDictionary) -> Void
        guard let mr = MediaRemote.shared, mr.getCommands != nil, mr.skipOption != nil,
              let preferred = mr.preferredKey, let interval = mr.intervalKey,
              let h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY),
              let create = dlsym(h, "MRMediaRemoteCommandInfoCreate"), let setID = dlsym(h, "MRMediaRemoteCommandInfoSetCommand"),
              let enable = dlsym(h, "MRMediaRemoteCommandInfoSetEnabled"), let options = dlsym(h, "MRMediaRemoteCommandInfoSetOptions") else {
            ok(false, "mediaRemoteCommandDescriptors"); return
        }
        func item(_ id: UInt32, _ active: Bool, _ values: [String: Any]) -> AnyObject {
            let object = unsafeBitCast(create, to: Create.self)(nil).takeRetainedValue()
            unsafeBitCast(setID, to: SetID.self)(object, id)
            unsafeBitCast(enable, to: SetEnabled.self)(object, DarwinBoolean(active))
            unsafeBitCast(options, to: SetOptions.self)(object, values as CFDictionary)
            return object
        }
        let modes = [item(25, true, ["kMRMediaRemoteCommandInfoRepeatMode": 3]),
                     item(26, true, ["kMRMediaRemoteCommandInfoShuffleMode": 1])]
        let current = mr.playbackModes(modes as CFArray)
        ok(current.repeatMode == 3 && current.shuffleMode == 1, "readPlaybackModesFromCommands")
        ok(NowPlayingCommand.advanceRepeat.rawValue == 25 && [1, 3, 2].map { NowPlayingCommand.advanceRepeat.nextMode($0) } == [3, 2, 1], "repeatOffAllOneOff")
        ok(NowPlayingCommand.advanceShuffle.rawValue == 26 && [1, 3, 2].map { NowPlayingCommand.advanceShuffle.nextMode($0) } == [3, 1, 1], "shuffleSongsOrDisable")
        let commands = [item(17, true, [preferred: [30, 60]]), item(18, true, [interval: 15])]
        ok(mr.skipIntervals(commands as CFArray) == [.skipForward: 30, .skipBackward: 15], "mediaRemotePreferredAndFallbackIntervals")
        let mixed = [item(17, true, [preferred: ["bad", 30] as [Any]]), item(18, true, [interval: 15]),
                     item(18, true, [interval: false])]
        ok(mr.skipIntervals(mixed as CFArray)[.skipForward] == 30, "skipIntervalIgnoresMalformedPreference")
        ok(mr.skipIntervals(mixed as CFArray)[.skipBackward] == 15, "invalidDuplicateCannotEraseValidInterval")
        let invalid = [item(17, false, [interval: 15]), item(18, true, [preferred: [Double.nan, -1.0, 0.0]]), item(4, true, [interval: 30])]
        ok(mr.skipIntervals(invalid as CFArray).isEmpty, "mediaRemoteIgnoresDisabledInvalidAndTrackCommands")
    }
}
