// Window-free unit tests for macOS 27.3 RankKey priority, two-pass Adjunct selection, AVModulePresence anchoring,
// A1/A2/A4 transition & mode wiring, OSD disabled/locked HUD wiring, and AirDrop release-inside interaction.
import AppKit
import Foundation

private var passed = 0
private var failures = 0

private func check(_ cond: Bool, _ name: String) {
    if cond {
        passed += 1
        print("OK   rankkey.\(name)")
    } else {
        failures += 1
        print("FAIL rankkey.\(name)")
    }
}

private func makeClient(
    token: UInt64 = 1,
    bundleID: String,
    activityID: String,
    kind: String = "live",
    priority: ActivityPriority = .standard,
    order: Int = 1,
    hidesAttachedAVModule: Bool = false,
    replacesMicrophoneActivity: Bool = false,
    hasMinimal: Bool = true
) -> ClientActivity {
    var surfaces: [ActivityVariant: ActivitySurface] = [
        .compactLeading: ActivitySurface(contextID: 10, width: 22, height: 34),
        .expanded: ActivitySurface(contextID: 11, width: 280, height: 140),
    ]
    if hasMinimal {
        surfaces[.minimal] = ActivitySurface(contextID: 12, width: 22, height: 34)
    }
    return ClientActivity(
        token: token,
        pid: 100,
        bundleID: bundleID,
        activityID: activityID,
        kind: kind,
        priority: priority,
        surfaces: surfaces,
        order: order,
        hidesAttachedAVModule: hidesAttachedAVModule,
        replacesMicrophoneActivity: replacesMicrophoneActivity
    )
}

@main
enum RankKeyTests {
    static func main() {
        _ = NSApplication.shared
        NSApplication.shared.setActivationPolicy(.accessory)
        MainActor.assumeIsolated {
            testRankKeyComparator()
            testScreenRecordingAndNowPlaying()
            testNowPlayingAndTimerPassiveAndFiring()
            testFaceTimeAVVsScreenRecording()
            testVoiceMemosMicVsNowPlayingAndTwoPassAdjunct()
            testGlanceOrdinaryVsExpandedAlerting()
            testMomentaryHUDAdjunctPreservation()
            testGlanceAtomicBatchAndNoSpuriousHidden()
            testA4ExpandedReplacementResponseScale()
            testOSDDisabledAndAirDropReleaseInside()
        }
        print("RankKey tests: \(passed)/\(passed + failures) passed")
        exit(failures == 0 ? 0 : 1)
    }

    // 1. Direct RankKey comparator (MenuBarAgent 0x10046c1f4 / 0x1000dc344..0x1000dc448)
    static func testRankKeyComparator() {
        // Prominence desc
        let passive = RankKey(prominence: .passive, band: .avModuleAnchored, importance: .consequential, at: 1, tieBreaker: "a")
        let alerting = RankKey(prominence: .alerting, band: .default, importance: .ordinary, at: 10, tieBreaker: "z")
        let userExpanded = RankKey(prominence: .userExpanded, band: .default, importance: .ordinary, at: 5, tieBreaker: "z")
        let userInitiated = RankKey(prominence: .userInitiatedAlert, band: .default, importance: .ordinary, at: 2, tieBreaker: "z")
        check(RankKey.outranks(alerting, passive), "comparator.prominenceAlertingOverPassive")
        check(RankKey.outranks(userExpanded, alerting), "comparator.prominenceExpandedOverAlerting")
        check(RankKey.outranks(userInitiated, userExpanded), "comparator.prominenceUserInitiatedOverExpanded")

        // Band desc (avModuleAnchored > default) before importance
        let anchoredOrd = RankKey(prominence: .passive, band: .avModuleAnchored, importance: .ordinary, at: 99, tieBreaker: "z")
        let defaultConseq = RankKey(prominence: .passive, band: .default, importance: .consequential, at: 1, tieBreaker: "a")
        check(RankKey.outranks(anchoredOrd, defaultConseq), "comparator.bandBeforeImportance")

        // Importance desc (consequential > systemExperience > ordinary)
        let conseq = RankKey(prominence: .passive, band: .default, importance: .consequential, at: 10, tieBreaker: "z")
        let sysExp = RankKey(prominence: .passive, band: .default, importance: .systemExperience, at: 5, tieBreaker: "m")
        let ordinary = RankKey(prominence: .passive, band: .default, importance: .ordinary, at: 1, tieBreaker: "a")
        check(RankKey.outranks(conseq, sysExp) && RankKey.outranks(sysExp, ordinary), "comparator.importanceTierOrder")

        // `at` direction split: passive -> OLDER wins; non-passive -> NEWER wins
        let passiveOlder = RankKey(prominence: .passive, band: .default, importance: .systemExperience, at: 10, tieBreaker: "z")
        let passiveNewer = RankKey(prominence: .passive, band: .default, importance: .systemExperience, at: 20, tieBreaker: "a")
        check(RankKey.outranks(passiveOlder, passiveNewer) && !RankKey.outranks(passiveNewer, passiveOlder),
              "comparator.passiveOlderWins")

        let alertOlder = RankKey(prominence: .alerting, band: .default, importance: .systemExperience, at: 10, tieBreaker: "a")
        let alertNewer = RankKey(prominence: .alerting, band: .default, importance: .systemExperience, at: 20, tieBreaker: "z")
        check(RankKey.outranks(alertNewer, alertOlder) && !RankKey.outranks(alertOlder, alertNewer),
              "comparator.nonPassiveNewerWins")

        // Deterministic ID tie-breaker
        let tieA = RankKey(prominence: .passive, band: .default, importance: .ordinary, at: 5, tieBreaker: "client:a")
        let tieB = RankKey(prominence: .passive, band: .default, importance: .ordinary, at: 5, tieBreaker: "client:b")
        check(RankKey.outranks(tieA, tieB) && !RankKey.outranks(tieB, tieA), "comparator.deterministicTieBreaker")
    }

    // 2. Screen Recording + Now Playing -> Screen Recording primary, Now Playing adjunct
    static func testScreenRecordingAndNowPlaying() {
        let ranked = rankPassiveCandidates(
            airDrop: false,
            media: [.screenRecording],
            screenRecordingAt: 20,
            activities: [],
            hasNowPlaying: true,
            nowPlayingAt: 10
        )
        let primary = ranked.first?.element
        let adjunct = selectAdjunct(beside: primary, candidates: ranked, tightened: false)
        check(primary == .media(.screenRecording) && adjunct == .nowPlaying,
              "screenRecordingPrimaryNowPlayingAdjunct")

        // Beside expanded Now Playing, Screen Recording stays as adjunct; beside expanded Screen Recording, Now Playing recombines.
        let adjBesideExpNP = selectAdjunct(beside: .nowPlaying, candidates: ranked, tightened: true)
        let adjBesideExpSR = selectAdjunct(beside: .media(.screenRecording), candidates: ranked, tightened: true)
        check(adjBesideExpNP == .media(.screenRecording) && adjBesideExpSR == nil,
              "screenRecordingAdjunctBesideExpandedNPAndNPRecombines")
    }

    // 3. Now Playing + Timer passive (older wins primary, newer adjunct) & Timer firing (alerting jumps to primary)
    static func testNowPlayingAndTimerPassiveAndFiring() {
        let timer = makeClient(token: 1, bundleID: "com.apple.ClockAngel", activityID: "timer-1", kind: "timer", order: 2)

        // Now Playing started first (at=1), Timer started second (at=2) -> Now Playing primary, Timer adjunct
        let npFirst = rankPassiveCandidates(
            airDrop: false,
            media: [],
            activities: [timer],
            clientAt: [timer.id: 2],
            hasNowPlaying: true,
            nowPlayingAt: 1
        )
        check(npFirst.first?.element == .nowPlaying
              && selectAdjunct(beside: .nowPlaying, candidates: npFirst, tightened: false) == .client(timer.id),
              "nowPlayingOlderPrimaryTimerAdjunct")

        // Timer started first (at=1), Now Playing started second (at=2) -> Timer primary, Now Playing adjunct
        let timerFirst = rankPassiveCandidates(
            airDrop: false,
            media: [],
            activities: [timer],
            clientAt: [timer.id: 1],
            hasNowPlaying: true,
            nowPlayingAt: 2
        )
        check(timerFirst.first?.element == .client(timer.id)
              && selectAdjunct(beside: .client(timer.id), candidates: timerFirst, tightened: false) == .nowPlaying,
              "timerOlderPrimaryNowPlayingAdjunct")

        // Timer fires while Now Playing was older -> alerting prominence jumps Timer to primary
        let timerFiring = rankPassiveCandidates(
            airDrop: false,
            media: [],
            activities: [timer],
            clientAt: [timer.id: 2],
            clientProminence: [timer.id: .alerting],
            hasNowPlaying: true,
            nowPlayingAt: 1
        )
        check(timerFiring.first?.element == .client(timer.id), "timerFiringAlertingJumpsToPrimary")
        // Beside alerting primary (tightened policy), passive Now Playing recombines.
        check(selectAdjunct(beside: .client(timer.id), candidates: timerFiring, tightened: true) == nil,
              "nowPlayingRecombinesBesideFiringTimer")
    }

    // 4. FaceTime + AV vs Screen Recording (avModuleAnchored wins primary)
    static func testFaceTimeAVVsScreenRecording() {
        let faceTime = makeClient(
            token: 2,
            bundleID: "com.apple.InCallService",
            activityID: "call-1",
            kind: "call",
            priority: .high,
            order: 2,
            hidesAttachedAVModule: true
        )
        // FaceTime arrived AFTER Screen Recording, with FaceTime camera/mic active -> avModuleAnchored beats default!
        let withAV = rankPassiveCandidates(
            airDrop: false,
            media: [.screenRecording],
            screenRecordingAt: 1,
            activities: [faceTime],
            clientAt: [faceTime.id: 2],
            hasNowPlaying: false,
            activeAVBundles: ["com.apple.FaceTime"],
            faceTimeID: faceTime.id
        )
        check(withAV.first?.element == .client(faceTime.id)
              && withAV.first?.rankKey.band == .avModuleAnchored
              && selectAdjunct(beside: .client(faceTime.id), candidates: withAV, tightened: false) == .media(.screenRecording),
              "faceTimeAVAnchoredOutranksScreenRecording")

        // Without active AV, both FaceTime and Screen Recording are consequential + default -> older (Screen Recording) wins!
        let withoutAV = rankPassiveCandidates(
            airDrop: false,
            media: [.screenRecording],
            screenRecordingAt: 1,
            activities: [faceTime],
            clientAt: [faceTime.id: 2],
            hasNowPlaying: false,
            activeAVBundles: [],
            faceTimeID: faceTime.id
        )
        check(withoutAV.first?.element == .media(.screenRecording)
              && selectAdjunct(beside: .media(.screenRecording), candidates: withoutAV, tightened: false) == .client(faceTime.id),
              "consequentialEqualTierOlderWinsWithoutAV")
    }

    // 5. Voice Memos + mic vs Now Playing (avModuleAnchored outranks Now Playing & survives as adjunct beside expanded)
    static func testVoiceMemosMicVsNowPlayingAndTwoPassAdjunct() {
        let voiceMemos = makeClient(
            token: 3,
            bundleID: "com.apple.VoiceMemos",
            activityID: "memo-1",
            kind: "recording",
            priority: .standard,
            order: 2,
            replacesMicrophoneActivity: true
        )
        // With mic active: band = avModuleAnchored (1) outranks default-band Now Playing (systemExperience).
        let withMic = rankPassiveCandidates(
            airDrop: false,
            media: [],
            activities: [voiceMemos],
            clientAt: [voiceMemos.id: 2],
            hasNowPlaying: true,
            nowPlayingAt: 1,
            activeAVBundles: ["com.apple.VoiceMemos"]
        )
        check(withMic.first?.element == .client(voiceMemos.id)
              && withMic.first?.rankKey.band == .avModuleAnchored
              && withMic.first?.rankKey.importance == .ordinary,
              "voiceMemosMicAnchoredOutranksNowPlaying")
        check(selectAdjunct(beside: .nowPlaying, candidates: withMic, tightened: true) == .client(voiceMemos.id),
              "voiceMemosMicSurvivesAsAdjunctBesideExpandedNP")

        // Without mic: Voice Memos drops to default + ordinary -> loses to Now Playing & recombines beside expanded!
        let withoutMic = rankPassiveCandidates(
            airDrop: false,
            media: [],
            activities: [voiceMemos],
            clientAt: [voiceMemos.id: 1],
            hasNowPlaying: true,
            nowPlayingAt: 2,
            activeAVBundles: []
        )
        check(withoutMic.first?.element == .nowPlaying, "voiceMemosWithoutMicLosesToNowPlaying")
        check(selectAdjunct(beside: .nowPlaying, candidates: withoutMic, tightened: true) == nil,
              "voiceMemosWithoutMicRecombinesBesideExpandedNP")

        // Two-pass Adjunct verification (sub_1000d5f3c):
        // Even if AirDrop (default band) is alerting (ranked ahead of passive Voice Memos in candidates),
        // Pass 1 over band == .avModuleAnchored picks Voice Memos + mic BEFORE Pass 2 picks AirDrop!
        let twoPass = rankPassiveCandidates(
            airDrop: true,
            airDropAt: 3,
            airDropProminence: .alerting,
            media: [],
            activities: [voiceMemos],
            clientAt: [voiceMemos.id: 2],
            hasNowPlaying: true,
            nowPlayingAt: 1,
            activeAVBundles: ["com.apple.VoiceMemos"],
            expandedElement: .nowPlaying,
            expandedAt: 4
        )
        // Candidate order: [nowPlaying(userExpanded), airDrop(alerting,default), voiceMemos(passive,avModuleAnchored)]
        check(twoPass.map(\.element) == [.nowPlaying, .airDrop, .client(voiceMemos.id)],
              "twoPassCandidateOrderHasDefaultAlertBeforeAnchoredPassive")
        check(selectAdjunct(beside: .nowPlaying, candidates: twoPass, tightened: true) == .client(voiceMemos.id),
              "twoPassAdjunctPrefersAVAnchoredPass1OverDefaultPass2")
    }

    // 6. Glance ordinary passive vs expanded/alerting
    static func testGlanceOrdinaryVsExpandedAlerting() {
        let glance = makeClient(token: 4, bundleID: "com.glance.app", activityID: "auth-1", kind: "auth", priority: .high, order: 1)
        // Even if Glance registered with legacy .high priority, 27.3 static table classifies 3rd-party ClientKit as ordinary(0).
        let passive = rankPassiveCandidates(
            airDrop: false,
            media: [],
            activities: [glance],
            clientAt: [glance.id: 1],
            hasNowPlaying: true,
            nowPlayingAt: 2
        )
        check(passive.first?.element == .nowPlaying
              && passive.last?.rankKey.importance == .ordinary,
              "glancePassiveOrdinaryLosesToNowPlaying")
        check(selectAdjunct(beside: .nowPlaying, candidates: passive, tightened: true) == nil,
              "glancePassiveRecombinesBesideExpandedNP")

        // When Glance alerts or is expanded, prominence jumps Glance to primary.
        let alerting = rankPassiveCandidates(
            airDrop: false,
            media: [.screenRecording],
            screenRecordingAt: 1,
            activities: [glance],
            clientAt: [glance.id: 2],
            clientProminence: [glance.id: .alerting],
            hasNowPlaying: true,
            nowPlayingAt: 1
        )
        check(alerting.first?.element == .client(glance.id)
              && selectAdjunct(beside: .client(glance.id), candidates: alerting, tightened: true) == .media(.screenRecording),
              "glanceAlertingPrimaryKeepsScreenRecordingAdjunct")

        let expanded = rankPassiveCandidates(
            airDrop: false,
            media: [.screenRecording],
            screenRecordingAt: 1,
            activities: [glance],
            clientAt: [glance.id: 2],
            hasNowPlaying: true,
            nowPlayingAt: 1,
            expandedElement: .client(glance.id),
            expandedAt: 3
        )
        check(expanded.first?.element == .client(glance.id)
              && expanded.first?.rankKey.prominence == .userExpanded
              && selectAdjunct(beside: .client(glance.id), candidates: expanded, tightened: true) == .media(.screenRecording),
              "glanceExpandedPrimaryKeepsScreenRecordingAdjunct")
    }

    // 7. Momentary OSD HUD preserving Screen Recording / AirDrop / AV adjunct while recombining Now Playing
    static func testMomentaryHUDAdjunctPreservation() {
        // Screen Recording + Now Playing -> HUD keeps Screen Recording as adjunct
        let srAndNP = rankPassiveCandidates(
            airDrop: false,
            media: [.screenRecording],
            screenRecordingAt: 1,
            activities: [],
            hasNowPlaying: true,
            nowPlayingAt: 2
        )
        check(selectAdjunct(beside: nil, candidates: srAndNP, tightened: true) == .media(.screenRecording),
              "momentaryHUDPreservesScreenRecordingAdjunct")

        // AirDrop + Now Playing -> HUD keeps AirDrop as adjunct
        let adAndNP = rankPassiveCandidates(
            airDrop: true,
            airDropAt: 1,
            media: [],
            activities: [],
            hasNowPlaying: true,
            nowPlayingAt: 2
        )
        check(selectAdjunct(beside: nil, candidates: adAndNP, tightened: true) == .airDrop,
              "momentaryHUDPreservesAirDropAdjunct")

        // Standalone AV + Now Playing -> HUD keeps AV as adjunct
        let avAndNP = rankPassiveCandidates(
            airDrop: false,
            media: [.av(.camera)],
            avAt: 2,
            activities: [],
            hasNowPlaying: true,
            nowPlayingAt: 1
        )
        check(selectAdjunct(beside: nil, candidates: avAndNP, tightened: true) == .media(.av(.camera)),
              "momentaryHUDPreservesStandaloneAVAdjunct")

        // Now Playing + Timer + Glance ONLY -> HUD recombines all of them (no adjunct!)
        let timer = makeClient(token: 1, bundleID: "com.apple.ClockAngel", activityID: "t1", order: 1)
        let glance = makeClient(token: 2, bundleID: "com.glance.app", activityID: "g1", order: 2)
        let ordinaryOnly = rankPassiveCandidates(
            airDrop: false,
            media: [],
            activities: [timer, glance],
            clientAt: [timer.id: 1, glance.id: 2],
            hasNowPlaying: true,
            nowPlayingAt: 3
        )
        check(selectAdjunct(beside: nil, candidates: ordinaryOnly, tightened: true) == nil,
              "momentaryHUDRecombinesNowPlayingTimerGlance")
    }

    // 8. Glance atomic .start(preferredMode: .expanded) via onBatch + reportClientModes never emitting .minimal/.hidden during throughInert
    @MainActor static func testGlanceAtomicBatchAndNoSpuriousHidden() {
        let reg = ActivityRegistry {
            HostMetrics(compactMaxWidth: 112, compactHeight: 34, minimalMaxWidth: 45, minimalHeight: 34, expandedMaxWidth: 408)
        }
        let helloData = reg.handle(
            ActivityMessage.hello.rawValue,
            encodeActivity(HelloRequest(version: activityProtocolVersion, pid: 500, bundleID: "com.glance.app"))
        )!
        let token = decodeActivity(HelloReply.self, helloData)!.token

        let descriptor = DisplayDescriptor(
            displayID: 777,
            frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            scale: 1,
            millimeters: CGSize(width: 527, height: 296),
            isMain: true,
            hasHardwareAperture: false
        )
        let panel = IslandPanel(displayMetrics: DisplayComponent.displayMetrics(emulate: true, descriptor: descriptor)!)
        // Start with Screen Recording + Now Playing in split
        let srView = NSView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        let npView = NSView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        panel.show(.split(primary: srView, adjunct: npView))
        for _ in 0..<30 { panel.advance(dt: 1.0 / 60) }

        var batchDepth = 0
        var needsFlush = false
        var renderCount = 0
        var clientExpanded: String? = nil
        var hidden = HiddenLiveActivityStack<PassiveElement>()
        var lastPrimary: PassiveElement? = .media(.screenRecording)
        var emittedModes: [ActivityMode] = []

        func renderOnce() {
            if batchDepth > 0 { needsFlush = true; return }
            renderCount += 1
            if let ce = clientExpanded, !reg.activities.contains(where: { $0.id == ce }) { clientExpanded = nil }
            let hideModes = shouldHideClientModes(isCampoCovered: panel.isCampoCovered, lockMode: .unlocked)
            if let ce = clientExpanded, let act = reg.activities.first(where: { $0.id == ce }) {
                let expView = NSView(frame: CGRect(x: 0, y: 0, width: 354, height: 180))
                let through = panel.isThroughInertPending || needsPassiveTransition(from: lastPrimary, to: .client(act.id))
                lastPrimary = .client(act.id)
                panel.show(.expanded(expView, size: expView.frame.size, type: nil, shape: .liveActivity), throughInert: through)
                let mode: ActivityMode = hideModes ? .hidden : .expanded
                emittedModes.append(mode)
                reg.report(mode: mode, activityID: act.id)
            } else if let act = reg.activities.first {
                let mode: ActivityMode = hideModes ? .hidden : .minimal
                emittedModes.append(mode)
                reg.report(mode: mode, activityID: act.id)
            }
        }

        reg.onBatch = { body in
            batchDepth += 1
            defer {
                batchDepth -= 1
                if batchDepth == 0 && needsFlush {
                    needsFlush = false
                    renderOnce()
                }
            }
            body()
        }
        reg.onChange = { renderOnce() }
        reg.onExpandRequest = { id, expand in
            if expand, let act = reg.activities.first(where: { $0.id == id }) {
                _ = applyClientAutoExpand(id: id, trigger: .expandRequest(act), lockMode: .unlocked,
                                          hidden: &hidden, clientExpanded: &clientExpanded)
            } else if clientExpanded == id {
                clientExpanded = nil
            }
            renderOnce()
        }

        let startA = StartRequest(
            token: token,
            activityID: "auth",
            kind: "auth",
            priority: .high,
            surfaces: [
                ActivityVariant.minimal.rawValue: ActivitySurface(contextID: 1, width: 22, height: 34),
                ActivityVariant.expanded.rawValue: ActivitySurface(contextID: 2, width: 354, height: 180),
            ],
            preferredMode: .expanded
        )
        _ = reg.handle(ActivityMessage.start.rawValue, encodeActivity(startA))

        let pollAData = reg.handle(ActivityMessage.poll.rawValue, encodeActivity(PollRequest(token: token)))!
        let pollA = decodeActivity(PollReply.self, pollAData)!.events
        check(renderCount == 1, "glanceBatch.singleRenderOnStartExpanded (count=\(renderCount))")
        check(panel.isThroughInertPending && panel.isContentCovered && !panel.isCampoCovered,
              "glanceBatch.throughInertPendingButNotCampoCovered")
        check(emittedModes == [.expanded] && pollA == [.mode(activityID: "auth", mode: .expanded)],
              "glanceBatch.neverEmitsMinimalOrHiddenDuringThroughInert (modes=\(emittedModes), poll=\(pollA))")

        // Same-bundle replacement A -> B (both expanded) must also execute ONE render and keep .expanded without .minimal/.hidden.
        let startB = StartRequest(
            token: token,
            activityID: "faceid",
            kind: "auth",
            priority: .high,
            surfaces: [
                ActivityVariant.minimal.rawValue: ActivitySurface(contextID: 3, width: 22, height: 34),
                ActivityVariant.expanded.rawValue: ActivitySurface(contextID: 4, width: 150, height: 150),
            ],
            preferredMode: .expanded
        )
        _ = reg.handle(ActivityMessage.start.rawValue, encodeActivity(startB))
        let pollBData = reg.handle(ActivityMessage.poll.rawValue, encodeActivity(PollRequest(token: token)))!
        let pollB = decodeActivity(PollReply.self, pollBData)!.events
        check(renderCount == 2, "glanceBatch.sameBundleReplacementSingleRender (count=\(renderCount))")
        check(pollB.contains(.mode(activityID: "faceid", mode: .expanded))
              && !pollB.contains(.mode(activityID: "faceid", mode: .minimal))
              && !pollB.contains(.mode(activityID: "faceid", mode: .hidden)),
              "glanceBatch.sameBundleReplacementNoMinimalOrHidden (poll=\(pollB))")

        // Mid-throughInert same-primary update must NOT abort Leg 1 early.
        let updateB = UpdateRequest(
            token: token,
            activityID: "faceid",
            surfaces: [
                ActivityVariant.minimal.rawValue: ActivitySurface(contextID: 5, width: 22, height: 34),
                ActivityVariant.expanded.rawValue: ActivitySurface(contextID: 6, width: 170, height: 160),
            ],
            preferredMode: nil
        )
        _ = reg.handle(ActivityMessage.update.rawValue, encodeActivity(updateB))
        check(panel.isThroughInertPending && panel.zone == .inert,
              "glanceBatch.midThroughInertSamePrimaryUpdateKeepsLeg1 (pending=\(panel.isThroughInertPending) zone=\(panel.zone))")

        // Under real Campo cover mid-throughInert, isContentCovered stays true while isCampoCovered flips false -> true,
        // so Bootstrap's (covered != isContentCovered || campoCovered != isCampoCovered) check fires and hides client modes.
        let coveredBeforeCampo = panel.isContentCovered
        let campoBeforeCampo = panel.isCampoCovered
        panel.setCampoState(.active(frame: CGRect(x: 700, y: 980, width: 480, height: 90), cornerRadius: 45))
        check(coveredBeforeCampo && panel.isContentCovered && !campoBeforeCampo && panel.isCampoCovered,
              "glanceBatch.campoTakeoverMidThroughInertFlipsCampoCovered")
        check(shouldHideClientModes(isCampoCovered: panel.isCampoCovered, lockMode: .unlocked),
              "glanceBatch.campoCoverHidesClientModes")
        panel.setCampoState(.idle)
        check(shouldHideClientModes(isCampoCovered: false, lockMode: .screenOff),
              "glanceBatch.screenOffHidesClientModes")

        panel.retireDisplay()
    }

    // 9. A4: same-client expanded swap stays 1.0x vs different-element expanded->expanded gets 0.6x (Leg 1 + boundary + Leg 2)
    @MainActor static func testA4ExpandedReplacementResponseScale() {
        // Pure scale selector checks
        let sameClient = passiveTransitionResponseScale(
            pendingScale: nil,
            previousZone: .expanded,
            previousPrimary: .client("1/auth"),
            nextIsExpanded: true,
            nextPrimary: .client("1/auth")
        )
        let diffClient = passiveTransitionResponseScale(
            pendingScale: nil,
            previousZone: .expanded,
            previousPrimary: .client("1/auth"),
            nextIsExpanded: true,
            nextPrimary: .client("1/faceid")
        )
        let compactToExpanded = passiveTransitionResponseScale(
            pendingScale: nil,
            previousZone: .compact,
            previousPrimary: .nowPlaying,
            nextIsExpanded: true,
            nextPrimary: .client("1/auth")
        )
        let explicitLongPress = passiveTransitionResponseScale(
            pendingScale: Springs.longPressExpansionResponseScale,
            previousZone: .expanded,
            previousPrimary: .nowPlaying,
            nextIsExpanded: true,
            nextPrimary: .media(.screenRecording)
        )
        check(sameClient == nil, "a4.sameClientSwapUses1x")
        check(diffClient == Springs.expandedReplacementResponseScale, "a4.diffElementExpandedUses0.6x")
        check(compactToExpanded == nil, "a4.compactToExpandedUses1x")
        check(explicitLongPress == Springs.longPressExpansionResponseScale, "a4.explicitPendingScalePreserved")

        // Real IslandPanel timing check: different-element throughInert with 0.6x collapses & crosses boundary faster than 1.0x,
        // while same-client LayerHostView swap (scale == nil) matches 1.0x exactly!
        let descriptor = DisplayDescriptor(
            displayID: 778,
            frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            scale: 1,
            millimeters: CGSize(width: 527, height: 296),
            isMain: true,
            hasHardwareAperture: false
        )
        let metrics = DisplayComponent.displayMetrics(emulate: true, descriptor: descriptor)!
        let fastPanel = IslandPanel(displayMetrics: metrics)
        let normalPanel = IslandPanel(displayMetrics: metrics)
        let s1 = CGSize(width: 300, height: 150)
        let s2 = CGSize(width: 360, height: 190)
        fastPanel.show(.expanded(NSView(frame: CGRect(origin: .zero, size: s1)), size: s1, type: .standard))
        normalPanel.show(.expanded(NSView(frame: CGRect(origin: .zero, size: s1)), size: s1, type: .standard))
        for _ in 0..<90 { fastPanel.advance(dt: 1.0 / 60); normalPanel.advance(dt: 1.0 / 60) }

        fastPanel.show(.expanded(NSView(frame: CGRect(origin: .zero, size: s2)), size: s2, type: .standard),
                       throughInert: true, responseScale: diffClient)
        normalPanel.show(.expanded(NSView(frame: CGRect(origin: .zero, size: s2)), size: s2, type: .standard),
                         throughInert: true, responseScale: nil)
        // After 5 frames (~83 ms), 0.6x Leg 1 shrinks significantly closer to inert than 1.0x.
        for _ in 0..<5 { fastPanel.advance(dt: 1.0 / 60); normalPanel.advance(dt: 1.0 / 60) }
        check(fastPanel.displayedShape.frame.width < normalPanel.displayedShape.frame.width - 10,
              "a4.throughInertLeg1FasterAt0.6x (fast=\(fastPanel.displayedShape.frame.width) normal=\(normalPanel.displayedShape.frame.width))")

        // Count frames until each crosses the collision boundary into Leg 2 (.expanded).
        var fastFrames = 5
        var normalFrames = 5
        while fastFrames < 40 && fastPanel.isThroughInertPending {
            fastPanel.advance(dt: 1.0 / 60)
            fastFrames += 1
        }
        while normalFrames < 40 && normalPanel.isThroughInertPending {
            normalPanel.advance(dt: 1.0 / 60)
            normalFrames += 1
        }
        check(fastFrames < normalFrames && !fastPanel.isThroughInertPending && !normalPanel.isThroughInertPending,
              "a4.throughInertBoundaryAndLeg2FasterAt0.6x (fastFrames=\(fastFrames) normalFrames=\(normalFrames))")

        fastPanel.retireDisplay()
        normalPanel.retireDisplay()
    }

    // 10. OSD disabled/locked level & AirDrop release-inside button commit
    static func testOSDDisabledAndAirDropReleaseInside() {
        // OSD disabled/locked wiring checks
        let locked = parseOSD("showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:",
                              [5, 1, 500, 1000, 5000, 10000, 1])
        let disabledVol = parseOSD("showVolume:max:isEnabled:", [0.5, 1.0, false])
        check(locked.map(isOSDLevelEvent) == true && disabledVol.map(isOSDLevelEvent) == true,
              "osd.disabledEventsRecognizedAsLevelEvents")

        var controller = IslandController()
        if let disabledVol {
            _ = controller.handle(disabledVol, now: 10)
            check(!controller.levelEnabled, "osd.controllerMarksLevelDisabled")
            controller.setDragging(true, now: 10.1)
            check(!controller.dragged(to: 0.9), "osd.controllerBlocksDragWhenDisabled")
        }
        let model = SliderModel(kind: .volume, value: 0.5, enabled: controller.levelEnabled)
        check(!model.enabled && SliderMetrics.tickProgress(inflated: false, enabled: model.enabled) == 0
              && !SliderMetrics.showsKnob(inflated: true, enabled: model.enabled),
              "osd.sliderModelReflectsDisabledState")
        check(SliderMetrics.size(inflated: false, sensorHeight: 32) == CGSize(width: 309, height: 77)
              && SliderMetrics.size(inflated: true, sensorHeight: 32) == CGSize(width: 321, height: 91),
              "osd.dynamicSensorHeight32")

        // AirDrop press-and-release-inside checks (cancel rings + ReadyForOpen buttons)
        let interaction = AirDropInteractionModel()
        var tracker = AirDropPressTracker()

        // Ring press: began sets pressedRingIndex without committing; drag outside clears highlight; drag back restores; ended inside commits!
        let c1 = tracker.handleRing(phase: .began, hitIndex: 1, allowsCancel: true, interaction: interaction)
        check(c1 == nil && interaction.pressedRingIndex == 1, "airdrop.ringBeganSetsPressedNoCommit")
        let c2 = tracker.handleRing(phase: .changed, hitIndex: nil, allowsCancel: true, interaction: interaction)
        check(c2 == nil && interaction.pressedRingIndex == nil, "airdrop.ringDragOutsideClearsVisualPress")
        let c3 = tracker.handleRing(phase: .changed, hitIndex: 1, allowsCancel: true, interaction: interaction)
        check(c3 == nil && interaction.pressedRingIndex == 1, "airdrop.ringDragBackRestoresVisualPress")
        let c4 = tracker.handleRing(phase: .ended, hitIndex: 1, allowsCancel: true, interaction: interaction)
        check(c4 == 1 && interaction.pressedRingIndex == nil && tracker.activeTarget == nil,
              "airdrop.ringEndedInsideCommitsRowIndexAndClears")

        // Ring release outside MUST NOT commit.
        _ = tracker.handleRing(phase: .began, hitIndex: 0, allowsCancel: true, interaction: interaction)
        let c5 = tracker.handleRing(phase: .ended, hitIndex: nil, allowsCancel: true, interaction: interaction)
        check(c5 == nil && interaction.pressedRingIndex == nil && tracker.activeTarget == nil,
              "airdrop.ringEndedOutsideCancelsWithoutCommit")

        // Ring released on a DIFFERENT row index MUST NOT commit either row.
        _ = tracker.handleRing(phase: .began, hitIndex: 0, allowsCancel: true, interaction: interaction)
        let c6 = tracker.handleRing(phase: .ended, hitIndex: 1, allowsCancel: true, interaction: interaction)
        check(c6 == nil && interaction.pressedRingIndex == nil, "airdrop.ringEndedOnDifferentRowNoCommit")

        // ReadyForOpen button press: began highlights, release inside commits, release outside/cancel/lock clears without commit.
        let r1 = tracker.handleReadyButton(phase: .began, hitButton: .showInFinder, allowsOpen: true, interaction: interaction)
        check(r1 == nil && interaction.pressedReadyButton == .showInFinder, "airdrop.readyBeganSetsPressedNoCommit")
        let r2 = tracker.handleReadyButton(phase: .changed, hitButton: .open, allowsOpen: true, interaction: interaction)
        check(r2 == nil && interaction.pressedReadyButton == nil, "airdrop.readyDragToOtherButtonClearsHighlight")
        let r3 = tracker.handleReadyButton(phase: .ended, hitButton: .showInFinder, allowsOpen: true, interaction: interaction)
        check(r3 == .showInFinder && interaction.pressedReadyButton == nil, "airdrop.readyEndedInsideCommits")

        // Lock / dismiss cancel clears active press state cleanly.
        _ = tracker.handleReadyButton(phase: .began, hitButton: .open, allowsOpen: true, interaction: interaction)
        tracker.cancel(interaction: interaction)
        check(interaction.pressedReadyButton == nil && interaction.pressedRingIndex == nil && tracker.activeTarget == nil,
              "airdrop.cancelClearsAllPressedState")

        // Target mismatch on .ended (e.g. holding cancel ring when transfer finishes to ReadyForOpen) must clear state.
        _ = tracker.handleRing(phase: .began, hitIndex: 0, allowsCancel: true, interaction: interaction)
        let mismatchReady = tracker.handleReadyButton(phase: .ended, hitButton: .open, allowsOpen: true, interaction: interaction)
        check(mismatchReady == nil && interaction.pressedRingIndex == nil && interaction.pressedReadyButton == nil && tracker.activeTarget == nil,
              "airdrop.ringToReadyEndedMismatchClearsState")

        _ = tracker.handleReadyButton(phase: .began, hitButton: .open, allowsOpen: true, interaction: interaction)
        let mismatchRing = tracker.handleRing(phase: .ended, hitIndex: 0, allowsCancel: true, interaction: interaction)
        check(mismatchRing == nil && interaction.pressedRingIndex == nil && interaction.pressedReadyButton == nil && tracker.activeTarget == nil,
              "airdrop.readyToRingEndedMismatchClearsState")
    }
}
