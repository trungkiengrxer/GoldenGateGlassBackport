// Permanent cross-feature hard-scenario stress tests (Section 10 parity matrix).
// Window-free / offscreen / isolated: uses private NotificationCenter, fake cursor driver,
// isolated Darwin notification prefix, and fake LockScreenObserver clock. Never touches live system UI.
import AppKit
import Foundation

private var passed = 0
private var failures = 0

private func check(_ cond: Bool, _ name: String) {
    if cond {
        passed += 1
        print("OK   hard.\(name)")
    } else {
        failures += 1
        print("FAIL hard.\(name)")
    }
}

private final class FakeClock {
    var locked = false
    var onConsole = true
    var now: TimeInterval = 0
    var jobs: [(TimeInterval, DispatchWorkItem)] = []

    func session() -> (isLocked: Bool, onConsole: Bool) { (locked, onConsole) }
    func schedule(_ delay: TimeInterval, _ work: DispatchWorkItem) { jobs.append((now + delay, work)) }
    func advance(to target: TimeInterval) {
        while let idx = jobs.indices.min(by: { jobs[$0].0 < jobs[$1].0 }), jobs[idx].0 <= target {
            let (deadline, work) = jobs.remove(at: idx)
            now = deadline
            work.perform()
        }
        now = target
    }
}

@MainActor
@main
enum HardScenariosTests {
    static func main() {
        _ = NSApplication.shared
        NSApplication.shared.setActivationPolicy(.accessory)
        testMultiActivityPriorityStorm()
        testAirDropHardEdgeCases()
        testSpotlightIsland30CycleSpam()
        testLockUnlockAndSleepWakeLoad()
        testDisplaySwitchAndTeardownMidTransition()
        testNowPlayingRapidChurn()
        testRemoteClientDeathAndQueueSaturation()
        print("hard-scenarios-tests: \(passed) OK, \(failures) FAIL")
        exit(failures == 0 ? 0 : 1)
    }

    private static func makeDescriptor(id: CGDirectDisplayID = 901,
                                       frame: CGRect = CGRect(x: 0, y: 0, width: 1920, height: 1080),
                                       scale: CGFloat = 1,
                                       isMain: Bool = true) -> DisplayDescriptor {
        DisplayDescriptor(displayID: id, frame: frame, scale: scale,
                          millimeters: CGSize(width: 527, height: 296),
                          isMain: isMain, hasHardwareAperture: true, hardwareEnabled: true)
    }

    private static func makePanel(id: CGDirectDisplayID = 901,
                                  frame: CGRect = CGRect(x: 0, y: 0, width: 1920, height: 1080),
                                  scale: CGFloat = 1) -> IslandPanel {
        let m = DisplayComponent.displayMetrics(emulate: true, descriptor: makeDescriptor(id: id, frame: frame, scale: scale))!
        return IslandPanel(displayMetrics: m)
    }

    private static func makeClient(token: UInt64, bundleID: String, activityID: String,
                                   kind: String = "live", order: Int,
                                   hidesAV: Bool = false) -> ClientActivity {
        ClientActivity(
            token: token, pid: Int32(2000 + token), bundleID: bundleID, activityID: activityID,
            kind: kind, priority: .standard,
            surfaces: [
                .compactLeading: ActivitySurface(contextID: UInt32(100 + token), width: 22, height: 34),
                .minimal: ActivitySurface(contextID: UInt32(200 + token), width: 22, height: 34),
                .expanded: ActivitySurface(contextID: UInt32(300 + token), width: 285, height: 140)
            ],
            order: order,
            showsOnLockScreen: kind == "timer" || kind == "call",
            allowsLockScreenExpansion: kind == "timer" || kind == "call",
            hidesAttachedAVModule: hidesAV
        )
    }

    private static func makeTinyPNG(r: UInt8, g: UInt8, b: UInt8) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        rep.setColor(NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1),
                     atX: 0, y: 0)
        return rep.representation(using: .png, properties: [:])!
    }

    // 1. Multi-activity priority storm & adversarial non-LIFO unwind.
    static func testMultiActivityPriorityStorm() {
        let timer = makeClient(token: 1, bundleID: "com.apple.ClockAngel", activityID: "timer-1", kind: "timer", order: 2)
        let alarm = makeClient(token: 2, bundleID: "com.apple.ClockAngel", activityID: "alarm-1", kind: "alarm", order: 3)
        let stopwatch = makeClient(token: 3, bundleID: "com.apple.ClockAngel", activityID: "sw-1", kind: "stopwatch", order: 4)
        let ft = makeClient(token: 4, bundleID: "com.apple.InCallService", activityID: "ft-1", kind: "call", order: 5, hidesAV: true)
        var hidden = HiddenLiveActivityStack<PassiveElement>()
        var expanded: String?

        // Step A: Now Playing playing + expanded, Timer starts passive -> NP stays primary (userExpanded), Timer adjunct.
        let r1 = rankPassiveCandidates(
            airDrop: false, media: [], activities: [timer],
            clientAt: [timer.id: 2], hasNowPlaying: true, nowPlayingAt: 1,
            expandedElement: .nowPlaying, expandedAt: 1
        )
        check(r1.first?.element == .nowPlaying, "storm.npExpandedBeatsPassiveTimer")

        // Step B: Timer gets swipe-hidden then fires -> reveal & jump to alerting primary.
        hidden.hide(.client(timer.id))
        let timerRevealed = applyClientAutoExpand(id: timer.id, trigger: .timer, lockMode: .unlocked,
                                                    hidden: &hidden, clientExpanded: &expanded)
        check(timerRevealed && !hidden.contains(.client(timer.id)) && expanded == timer.id,
              "storm.firingTimerRevealsFromSwipeHidden")

        // Step C: Storm adds Alarm (alerting newer), Stopwatch, FaceTime (AV-anchored), AirDrop, Screen Recording.
        let storm = rankPassiveCandidates(
            airDrop: true, airDropAt: 6,
            media: [.screenRecording], screenRecordingAt: 7,
            activities: [timer, alarm, stopwatch, ft],
            clientAt: [timer.id: 2, alarm.id: 3, stopwatch.id: 4, ft.id: 5],
            clientProminence: [timer.id: .alerting, alarm.id: .alerting],
            hasNowPlaying: true, nowPlayingAt: 1,
            activeAVBundles: ["com.apple.InCallService"],
            faceTimeID: ft.id
        )
        // Newer alerting Alarm (at=3) outranks older alerting Timer (at=2)
        check(storm.first?.element == .client(alarm.id), "storm.newerAlertingAlarmOutranksOlderTimer")
        // Beside alerting Alarm (tightened), AV-anchored FaceTime qualifies as adjunct over passive Now Playing.
        let stormAdj = selectAdjunct(beside: storm.first?.element, candidates: storm, tightened: true)
        check(stormAdj == .client(ft.id), "storm.avAnchoredFaceTimeWinsAdjunctBesideAlertingAlarm")

        // Step D: Momentary OSD HUD (tightened, primary = nil): Pass 1 keeps AV-anchored FaceTime;
        // without FaceTime, Pass 2 keeps consequential AirDrop (ClockAngel is .systemExperience per 0x1006d98f8).
        let hudAdj = selectAdjunct(beside: nil, candidates: storm, tightened: true)
        check(hudAdj == .client(ft.id), "storm.momentaryHUDKeepsAVAnchoredAdjunct")
        let hudNoAV = rankPassiveCandidates(
            airDrop: true, airDropAt: 6, media: [.screenRecording], screenRecordingAt: 7,
            activities: [timer, alarm, stopwatch],
            clientAt: [timer.id: 2, alarm.id: 3, stopwatch.id: 4],
            clientProminence: [timer.id: .alerting, alarm.id: .alerting],
            hasNowPlaying: true, nowPlayingAt: 1
        )
        let hudAdjPass2 = selectAdjunct(beside: nil, candidates: hudNoAV, tightened: true)
        check(hudAdjPass2 == .airDrop, "storm.momentaryHUDPass2KeepsConsequentialAirDrop")

        // Step E: Adversarial non-LIFO unwind: drop Alarm -> Timer still alerting wins -> drop Timer ->
        // FaceTime (AV-anchored) beats Screen Recording & AirDrop -> drop FaceTime -> Screen Recording & AirDrop
        // (older passive AirDrop at=6 beats Screen Recording at=7) -> drop AirDrop -> Screen Recording ->
        // drop Screen Recording -> Now Playing -> drop Now Playing -> empty.
        let u1 = rankPassiveCandidates(
            airDrop: true, airDropAt: 6, media: [.screenRecording], screenRecordingAt: 7,
            activities: [timer, stopwatch, ft],
            clientAt: [timer.id: 2, stopwatch.id: 4, ft.id: 5],
            clientProminence: [timer.id: .alerting],
            hasNowPlaying: true, nowPlayingAt: 1,
            activeAVBundles: ["com.apple.InCallService"], faceTimeID: ft.id
        )
        check(u1.first?.element == .client(timer.id), "storm.unwind1TimerPrimary")

        let u2 = rankPassiveCandidates(
            airDrop: true, airDropAt: 6, media: [.screenRecording], screenRecordingAt: 7,
            activities: [stopwatch, ft],
            clientAt: [stopwatch.id: 4, ft.id: 5],
            hasNowPlaying: true, nowPlayingAt: 1,
            activeAVBundles: ["com.apple.InCallService"], faceTimeID: ft.id
        )
        check(u2.first?.element == .client(ft.id), "storm.unwind2FaceTimeAVPrimary")

        let u3 = rankPassiveCandidates(
            airDrop: true, airDropAt: 6, media: [.screenRecording], screenRecordingAt: 7,
            activities: [stopwatch], clientAt: [stopwatch.id: 4],
            hasNowPlaying: true, nowPlayingAt: 1
        )
        check(u3.first?.element == .airDrop, "storm.unwind3OlderAirDropBeatsScreenRecording")

        let u4 = rankPassiveCandidates(
            airDrop: false, media: [.screenRecording], screenRecordingAt: 7,
            activities: [], hasNowPlaying: true, nowPlayingAt: 1
        )
        check(u4.first?.element == .media(.screenRecording)
              && selectAdjunct(beside: .media(.screenRecording), candidates: u4, tightened: false) == .nowPlaying,
              "storm.unwind4ScreenRecPrimaryNPAdjunct")

        let u5 = rankPassiveCandidates(airDrop: false, media: [], activities: [], hasNowPlaying: true, nowPlayingAt: 1)
        check(u5.first?.element == .nowPlaying && selectAdjunct(beside: .nowPlaying, candidates: u5, tightened: false) == nil,
              "storm.unwind5NowPlayingAlone")

        let u6 = rankPassiveCandidates(airDrop: false, media: [], activities: [], hasNowPlaying: false)
        check(u6.isEmpty, "storm.unwind6Empty")

        // Panel transition storm + unwind back to .inert
        let panel = makePanel()
        let npView = NSView(frame: CGRect(x: 0, y: 0, width: 280, height: 140))
        let adjView = NSView(frame: CGRect(x: 0, y: 0, width: 34, height: 34))
        let compactL = NSView(frame: CGRect(x: 0, y: 0, width: 24, height: 34))
        panel.show(.expanded(npView, size: npView.frame.size, type: .standard, shape: .liveActivity, adjunct: adjView))
        panel.advance(dt: 1.0 / 60)
        panel.show(.compact(leading: compactL, trailing: nil), momentary: true)
        panel.advance(dt: 1.0 / 60)
        panel.show(.inert)
        for _ in 0..<120 { panel.advance(dt: 1.0 / 60) }
        check(panel.zone == .inert && !panel.isThroughInertPending && !panel.isCampoCovered,
              "storm.panelSettlesCleanlyToInert")
        panel.retireDisplay()
    }

    // 2. AirDrop hard edge cases (multi-transfer, partial cancel, ReadyForOpen with receivedFile == nil, correlation slots).
    static func testAirDropHardEdgeCases() {
        let send1 = AirDropTransferRow(id: "TX-1", direction: .sending, fraction: 0.4, peerName: "Mac A")
        let rx1 = AirDropTransferRow(id: "RX-1", direction: .receiving, fraction: 0.7, peerName: "iPhone B")
        let rx2 = AirDropTransferRow(id: "RX-2", direction: .receiving, fraction: 0.2, peerName: "iPad C")
        var group = AirDropProgress(fraction: 0.43, itemCount: 3, isFinished: false,
                                    direction: .receiving, transfers: [send1, rx1, rx2])
        check(group.receiveTransferIDs == ["RX-1", "RX-2"], "airdrop.receiveIDsExcludeSends")

        // Cancel 1 transfer inside group: remaining transfers keep group non-terminal (count stays 2).
        group.transfers.removeAll { $0.id == "RX-1" }
        group.itemCount = group.transfers.count
        check(!group.isTerminalFailure && group.receiveTransferIDs == ["RX-2"] && group.itemCount == 2,
              "airdrop.cancelOneKeepsRemainingTransfers")

        // Terminal single failure card size & flag
        let failed = AirDropProgress(fraction: 0.5, itemCount: 1, isFinished: false,
                                     direction: .receiving, terminalState: .cancelled)
        check(failed.isTerminalFailure && !airDropShouldShowReadyForOpen(failed), "airdrop.terminalCancelledNotReadyForOpen")
        let failedSize = AirDropMetrics.cancelledFailedSize(terminalState: .cancelled, subtitle: nil,
                                                            obstruction: .zero, language: "en")
        check(failedSize.width == AirDropMetrics.cancelledFailedWidth && failedSize.height.isFinite && failedSize.height > 0,
              "airdrop.cancelledFailedSizeValid")

        // ReadyForOpen with receivedFile == nil: must not crash and must return finite layout size.
        let readyNoFile = AirDropProgress(fraction: 1.0, itemCount: 1, isFinished: true,
                                          direction: .receiving, peerName: "iPhone", receivedFile: nil)
        check(airDropShouldShowReadyForOpen(readyNoFile) && readyNoFile.receivedFile == nil,
              "airdrop.readyForOpenFlagTrueWithoutFile")
        let readySize = AirDropMetrics.expandedReadyForOpenSize(
            title: "AirDrop", subtitle: "Received", hasShowInFinder: true,
            previewImage: nil, isLocked: false, language: "en"
        )
        check(readySize.width.isFinite && readySize.height.isFinite && readySize.width > 0 && readySize.height > 0,
              "airdrop.readyForOpenNilFileSizeFinite")
        // Verify outgoing send never enters ReadyForOpen.
        let sendDone = AirDropProgress(fraction: 1.0, itemCount: 1, isFinished: true, direction: .sending)
        check(!airDropShouldShowReadyForOpen(sendDone), "airdrop.sendDoneNeverReadyForOpen")

        // Isolated AirDropReceiveCorrelation publish, idempotence, 5-transfer overflow, and clear.
        let prefix = "com.goldengate.test.hard.\(getpid()).airdrop.rx"
        // First publish initializes meta + all 4 slots (clearing unused slots 2..3 from nil -> 0) = 5 writes.
        let w1 = AirDropReceiveCorrelation.publishPresented(transferIDs: ["RX-A", "RX-B"], pid: getpid(), prefix: prefix)
        check(w1 == 5, "airdrop.correlationInitialPublishWritesMetaAndAllSlots (w=\(w1))")
        let wRepeat = AirDropReceiveCorrelation.publishPresented(transferIDs: ["RX-A", "RX-B"], pid: getpid(), prefix: prefix)
        check(wRepeat == 0, "airdrop.correlationDuplicatePublishNoOp")
        let wOverflow = AirDropReceiveCorrelation.publishPresented(
            transferIDs: ["R1", "R2", "R3", "R4", "R5"], pid: getpid(), prefix: prefix
        )
        check(wOverflow > 0, "airdrop.correlationOverflowSetsOverflowMeta")
        let wClear = AirDropReceiveCorrelation.clear(pid: getpid(), prefix: prefix)
        check(wClear > 0, "airdrop.correlationClearResetsSlots")
        let wClearAgain = AirDropReceiveCorrelation.clear(pid: getpid(), prefix: prefix)
        check(wClearAgain == 0, "airdrop.correlationClearIdempotent")
    }

    // 3. Spotlight x Island 30-cycle rapid spam & race matrix (inert, compact, expanded, mid-throughInert, clientDied, multi-display).
    static func testSpotlightIsland30CycleSpam() {
        let panel1 = makePanel(id: 901, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let panel2 = makePanel(id: 902, frame: CGRect(x: 1920, y: 0, width: 1920, height: 1080))
        let panels: [UInt32: IslandPanel] = [901: panel1, 902: panel2]
        var geomAvailable: Set<UInt32> = [901, 902]
        var stateEvents: [(UInt32, SpotlightCampoHostState)] = []

        let router = SpotlightCampoRouter(
            geometryProvider: { id in
                guard geomAvailable.contains(id), let p = panels[id] else { return nil }
                return SpotlightCampoHostGeometry(
                    displayID: id, sensorRect: p.geometry.sensor, displayFrame: p.geometry.screen,
                    showWhenIdle: true, inertRect: p.geometry.inert.frame, hasActiveLiveActivity: true
                )
            },
            onStateChange: { id, st in
                stateEvents.append((id, st))
                panels[id]?.setCampoState(st)
            }
        )

        func send(_ ev: SpotlightStateEvent) -> SpotlightAckReply? {
            guard let data = router.handle(SpotlightCampoMessage.stateUpdate.rawValue, encodeSpotlightWire(ev)) else { return nil }
            return decodeSpotlightWire(SpotlightAckReply.self, from: data)
        }

        let pid: Int32 = 5555
        let pill = SpotlightWireRect(x: 720, y: 980, width: 480, height: 90)
        var seq: UInt64 = 1
        var session: UInt64 = 1
        let compactLead = NSView(frame: CGRect(x: 0, y: 0, width: 22, height: 34))
        let expandedView = NSView(frame: CGRect(x: 0, y: 0, width: 280, height: 120))
        let altExpanded = NSView(frame: CGRect(x: 0, y: 0, width: 240, height: 100))

        var allOk = true
        for cycle in 0..<30 {
            // Rotate starting Island zone across inert, compact, expanded, and mid-throughInert.
            switch cycle % 4 {
            case 0:
                panel1.show(.inert)
            case 1:
                panel1.show(.compact(leading: compactLead, trailing: nil))
            case 2:
                panel1.show(.expanded(expandedView, size: expandedView.frame.size, type: .standard, shape: .liveActivity, adjunct: nil))
            default:
                panel1.show(.expanded(expandedView, size: expandedView.frame.size, type: .standard, shape: .liveActivity, adjunct: nil))
                panel1.advance(dt: 1.0 / 60)
                panel1.show(.expanded(altExpanded, size: altExpanded.frame.size, type: .standard, shape: .liveActivity, adjunct: nil),
                            throughInert: true, responseScale: 0.6)
            }
            panel1.advance(dt: 1.0 / 60)

            let release = UUID()
            let ackOpen = send(SpotlightStateEvent(pid: pid, displayID: 901, phase: .willShow,
                                                   panelFrame: pill, cornerRadius: 28,
                                                   session: session, sequence: seq, releaseID: release))
            seq += 1
            if ackOpen?.ok != true || !panel1.isCampoCovered { allOk = false }

            // Stale out-of-order frame from previous sequence must be rejected.
            let ackStale = send(SpotlightStateEvent(pid: pid, displayID: 901, phase: .frameChanged,
                                                    panelFrame: pill, cornerRadius: 28,
                                                    session: session, sequence: seq - 2, releaseID: release))
            if ackStale?.ok != false { allOk = false }

            // Mismatched releaseID dismiss must be refused.
            let ackBadRel = send(SpotlightStateEvent(pid: pid, displayID: 901, phase: .dismissed,
                                                     panelFrame: pill, cornerRadius: 28,
                                                     session: session, sequence: seq, releaseID: UUID()))
            seq += 1
            if ackBadRel?.ok != false || !panel1.isCampoCovered { allOk = false }

            // Every 5th cycle: Live Activity ends mid-takeover before Spotlight dismisses.
            if cycle % 5 == 0 {
                panel1.show(.inert)
                panel1.advance(dt: 1.0 / 60)
            }

            // Valid dismiss.
            let ackClose = send(SpotlightStateEvent(pid: pid, displayID: 901, phase: .dismissed,
                                                    panelFrame: pill, cornerRadius: 28,
                                                    session: session, sequence: seq, releaseID: release))
            let closeSeq = seq
            seq += 1
            if ackClose?.ok != true || panel1.isCampoCovered { allOk = false }

            // Duplicate terminal replay at same seq must ack idempotently without re-firing state change.
            let eventsBeforeReplay = stateEvents.count
            let ackDup = send(SpotlightStateEvent(pid: pid, displayID: 901, phase: .dismissed,
                                                  panelFrame: pill, cornerRadius: 28,
                                                  session: session, sequence: closeSeq, releaseID: release))
            if ackDup?.ok != true || stateEvents.count != eventsBeforeReplay { allOk = false }

            // Late non-terminal event on dismissed session must be refused.
            let ackLate = send(SpotlightStateEvent(pid: pid, displayID: 901, phase: .frameChanged,
                                                   panelFrame: pill, cornerRadius: 28,
                                                   session: session, sequence: seq, releaseID: release))
            seq += 1
            if ackLate?.ok != false { allOk = false }

            session += 1
            panel1.advance(dt: 1.0 / 60)
        }
        check(allOk, "spotlight.30CycleSpamNoStuckCoverOrStaleAccept")

        // Host claim + Spotlight client death -> cover cleared immediately.
        let crashRel = UUID()
        let crashAck = send(SpotlightStateEvent(pid: pid, displayID: 901, phase: .willShow,
                                                panelFrame: pill, cornerRadius: 28,
                                                session: session, sequence: seq, releaseID: crashRel))
        seq += 1
        check(crashAck?.ok == true && panel1.isCampoCovered, "spotlight.claimActiveBeforeClientDeath")
        router.clientDied(pid: pid)
        check(router.state(for: 901) == .idle && !panel1.isCampoCovered, "spotlight.clientDeathReleasesClaimAndCover")

        // Multi-display claim on 902 followed by display disconnect (removeDisplay) while active.
        let d2Rel = UUID()
        let d2Pill = SpotlightWireRect(x: 2640, y: 980, width: 480, height: 90)
        let d2Ack = send(SpotlightStateEvent(pid: pid + 1, displayID: 902, phase: .willShow,
                                             panelFrame: d2Pill, cornerRadius: 28,
                                             session: 1, sequence: 1, releaseID: d2Rel))
        check(d2Ack?.ok == true && panel2.isCampoCovered, "spotlight.display2ClaimActive")
        geomAvailable.remove(902)
        router.removeDisplay(902)
        check(router.state(for: 902) == .idle && !panel2.isCampoCovered, "spotlight.display2DisconnectClearsClaim")

        // Final settle check on panel1 after spam.
        panel1.show(.inert)
        for _ in 0..<120 { panel1.advance(dt: 1.0 / 60) }
        check(panel1.zone == .inert && !panel1.isThroughInertPending && !panel1.isCampoCovered,
              "spotlight.panel1SettlesCleanlyAfterSpam")

        panel1.retireDisplay()
        panel2.retireDisplay()
    }

    // 4. Lock / Unlock & Sleep / Wake under multi-activity load + balanced cursor hiding.
    static func testLockUnlockAndSleepWakeLoad() {
        let clock = FakeClock()
        var observedModes: [LockScreenMode] = []
        let observer = LockScreenObserver(sessionProvider: clock.session, schedule: clock.schedule, observeSystem: false)
        observer.onChange = { mode, _ in observedModes.append(mode) }

        // Private NotificationCenter so we NEVER post to NSWorkspace.shared.notificationCenter.
        let privateNC = NotificationCenter()
        var hideCount = 0
        var showCount = 0
        var pointerInside = true
        let fakeDriver = IslandCursorDriver(
            enableBackgroundCursor: { true },
            hideCursor: { hideCount += 1; return true },
            showCursor: { showCount += 1 }
        )
        let hider = IslandCursorHider(
            driver: fakeDriver,
            watchdogInterval: 0,
            notificationCenter: privateNC,
            isPointerStillInside: { pointerInside }
        )

        // Hover compact pill while unlocked -> cursor hidden (1:1).
        hider.update(context: IslandCursorContext(pointerInside: true, zone: .compact,
                                                  campoCoveredOrCollapsing: false, isDraggingOrPanning: false,
                                                  isPanelHiddenOrIdleHidden: false))
        check(hider.isHidden && hideCount == 1 && showCount == 0, "lock.cursorHiddenOnUnlockedCompact")

        // Lock fires -> LockScreenPolicy gates actions/expansion accurately.
        clock.locked = true
        observer.handleLockSignal(locked: true)
        check(observer.mode == .lockedLogin, "lock.observerEntersLockedLogin")
        check(LockScreenPolicy.allowsDisplay(.nowPlaying, bundleID: nil, isAirDropFinished: false, mode: .lockedLogin),
              "lock.nowPlayingVisible")
        check(!LockScreenPolicy.allowsDisplay(.airDrop, bundleID: nil, isAirDropFinished: true, mode: .lockedLogin),
              "lock.airDropFinishedHidden")
        check(!LockScreenPolicy.allowsAction(.openFile, mode: .lockedLogin)
              && !LockScreenPolicy.allowsAction(.stopScreenRecording, mode: .lockedLogin)
              && LockScreenPolicy.allowsAction(.timerControl, mode: .lockedLogin),
              "lock.actionGatesEnforced")
        check(LockScreenPolicy.shouldCollapseOnLock(expanded: .airDrop, bundleID: nil, mode: .lockedLogin)
              && LockScreenPolicy.shouldCollapseOnLock(expanded: .media(.screenRecording), bundleID: nil, mode: .lockedLogin)
              && !LockScreenPolicy.shouldCollapseOnLock(expanded: .nowPlaying, bundleID: nil, mode: .lockedLogin),
              "lock.collapsePolicyCorrect")

        // Simulate sleep / session resign on private NotificationCenter -> forces unhide 1:1.
        privateNC.post(name: NSWorkspace.willSleepNotification, object: nil)
        check(!hider.isHidden && hideCount == 1 && showCount == 1, "lock.willSleepForcesUnhide")

        // Re-hide then simulate session resign.
        hider.update(context: IslandCursorContext(pointerInside: true, zone: .inert,
                                                  campoCoveredOrCollapsing: false, isDraggingOrPanning: false,
                                                  isPanelHiddenOrIdleHidden: false))
        privateNC.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        check(!hider.isHidden && hideCount == 2 && showCount == 2, "lock.sessionResignForcesUnhide")

        // Watchdog unhide when pointer leaves unexpectedly.
        hider.update(context: IslandCursorContext(pointerInside: true, zone: .minimal,
                                                  campoCoveredOrCollapsing: false, isDraggingOrPanning: false,
                                                  isPanelHiddenOrIdleHidden: false))
        pointerInside = false
        hider.checkWatchdog()
        check(!hider.isHidden && hideCount == 3 && showCount == 3, "lock.watchdogUnhidesBalanced")

        // Spoofed early unlock notification while CGSession still locked stays locked.
        observer.handleLockSignal(locked: false)
        check(observer.mode == .lockedLogin, "lock.spoofedUnlockRejectedWhileSessionLocked")

        // Real unlock arrives during reconciliation retry.
        clock.locked = false
        clock.advance(to: 1.0)
        check(observer.mode == .unlocked && observedModes.contains(.lockedLogin) && observedModes.last == .unlocked,
              "lock.delayedUnlockRecoversCleanly")
        hider.invalidate()
        check(hideCount == showCount, "lock.cursorCountsStrictlyBalancedAfterInvalidate")
    }

    // 5. Display switch / geometry change / retireDisplay mid-transition & Reduce Motion flip.
    static func testDisplaySwitchAndTeardownMidTransition() {
        let panelA = makePanel(id: 910, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), scale: 1)
        let panelB = makePanel(id: 920, frame: CGRect(x: 1920, y: 0, width: 2560, height: 1440), scale: 2)
        let panels: [CGDirectDisplayID: IslandPanel] = [910: panelA, 920: panelB]
        var primaryDrags: [CGDirectDisplayID] = []
        var secondaryDrags: [CGDirectDisplayID] = []
        var primaryID: CGDirectDisplayID = 910
        var current = panelA

        func wire(_ win: IslandPanel, _ id: CGDirectDisplayID) {
            wirePanelRoleCallbacks(
                win, displayID: id, primaryDisplayID: primaryID,
                onHover: { _ in },
                onPrimaryDirectDrag: { _, _, _, _ in primaryDrags.append(id) },
                onPrimaryPointerMove: { _ in },
                onPrimaryScrollGesture: { _, _, _, _, _, _, _, _ in },
                onSecondaryDirectDrag: { _, _, _, _ in secondaryDrags.append(id) }
            )
        }
        wire(panelA, 910)
        wire(panelB, 920)

        // Start mid-throughInert transition on panelA.
        let v1 = NSView(frame: CGRect(x: 0, y: 0, width: 280, height: 140))
        let v2 = NSView(frame: CGRect(x: 0, y: 0, width: 240, height: 100))
        panelA.show(.expanded(v1, size: v1.frame.size, type: .standard, shape: .liveActivity, adjunct: nil))
        panelA.advance(dt: 1.0 / 60)
        panelA.show(.expanded(v2, size: v2.frame.size, type: .standard, shape: .liveActivity, adjunct: nil),
                    throughInert: true, responseScale: 0.6)
        panelA.advance(dt: 1.0 / 60)

        // Update display metrics mid-transition (e.g., resolution/scale change).
        let updatedM = DisplayComponent.displayMetrics(
            emulate: true, descriptor: makeDescriptor(id: 910, frame: CGRect(x: 0, y: 0, width: 2560, height: 1440), scale: 2)
        )!
        panelA.updateDisplayMetrics(updatedM)
        check(panelA.geometry.screen.width == 2560 && panelA.geometry.scale == 2,
              "display.metricsUpdatedMidThroughInert")

        // Switch primary display 910 -> 920 mid-transition.
        let prevID = primaryID
        let prevPanel = current
        primaryID = 920
        current = panelB
        reconcilePrimaryPanelRoleSwitch(previousPrimaryID: prevID, previousPanel: prevPanel,
                                        primaryDisplayID: primaryID, currentPanel: &current,
                                        panels: panels, wire: wire)
        panelA.onDirectDrag?(.zero, .zero, .began, 0)
        panelB.onDirectDrag?(.zero, .zero, .began, 0)
        check(secondaryDrags == [910] && primaryDrags == [920], "display.roleSwitchMidTransitionRoutesCleanly")

        // Retire panelA mid-transition (simulating disconnect / disable): cursor must not stay hidden.
        panelA.retireDisplay()
        check(!panelA.cursorHider.isHidden, "display.retireMidTransitionLeavesCursorUnhidden")
        panelB.retireDisplay()
        check(!panelB.cursorHider.isHidden, "display.retireBLeavesCursorUnhidden")
    }

    // 6. Now Playing rapid churn (mid-flip nil gap, late artwork, skip/scrub cancel on track/player switch).
    static func testNowPlayingRapidChurn() {
        let imgA = NSImage(data: makeTinyPNG(r: 255, g: 0, b: 0))!
        let imgB = NSImage(data: makeTinyPNG(r: 0, g: 255, b: 0))!
        let imgC = NSImage(data: makeTinyPNG(r: 0, g: 0, b: 255))!
        let imgD = NSImage(data: makeTinyPNG(r: 255, g: 255, b: 0))!

        var flip = FlipModel()
        check(flip.react(to: imgA, backward: false) == .firstDraw, "np.firstDrawA")
        check(flip.react(to: imgB, backward: false) == .flip && flip.isFlipping, "np.flipAtoBStarts")
        // Transient nil gap mid-flip must NOT reset seed or finish flip prematurely.
        check(flip.react(to: nil, backward: false) == .placeholder && flip.isFlipping && flip.seed === imgA,
              "np.nilGapMidFlipKeepsSeedAndInFlight")
        // Late artwork C arrives while still flipping -> buffered onto active rotation.
        check(flip.react(to: imgC, backward: false) == .buffered && flip.pending === imgC,
              "np.lateArtworkBuffersDuringFlip")
        // Midpoint reveals C and clears pending.
        let revealed = flip.edge(flip.targetFace)
        check(revealed === imgC && flip.seed === imgC && !flip.isFlipping && flip.pending == nil,
              "np.midpointRevealsLatestBufferedC")
        // Backward flip to D then forward spam back to B.
        check(flip.react(to: imgD, backward: true) == .flip, "np.backwardFlipToD")
        check(flip.edge(flip.targetFace) === imgD && !flip.isFlipping, "np.backwardFlipSettlesD")
        check(flip.react(to: imgB, backward: false) == .flip && flip.edge(flip.targetFace) === imgB,
              "np.forwardFlipToBSettles")

        // NowPlayingModel scrub + skip press cancelled cleanly on track/player switch.
        let model = NowPlayingModel()
        let t0 = Date()
        let track1 = NowPlayingInfo(title: "Track 1", artist: "Artist 1", duration: 180,
                                    elapsed: 30, rate: 1, timestamp: t0, artwork: makeTinyPNG(r: 10, g: 20, b: 30))
        model.update(.init(info: track1, isPlaying: true, bundleID: "com.apple.Music",
                           skipIntervals: [.skipForward: 15, .skipBackward: 15], playerPID: 101))
        model.beginScrub(x: 100, now: t0)
        model.moveScrub(x: 140)
        model.press(.nextTrack)
        check(model.scrub != nil && model.pressed == .nextTrack, "np.scrubAndPressActive")

        // Switch player PID while scrubbing and holding skip button.
        let track2 = NowPlayingInfo(title: "Episode 2", artist: "Podcast", duration: 600,
                                    elapsed: 10, rate: 1, timestamp: t0, artwork: nil)
        model.update(.init(info: track2, isPlaying: true, bundleID: "com.apple.podcasts",
                           skipIntervals: [.skipForward: 30], playerPID: 202))
        check(model.scrub == nil && model.pressed == nil && model.image == nil,
              "np.playerSwitchCancelsScrubPressAndClearsOldArtwork")

        // Skip-interval change on same track also cancels held press.
        model.press(.previousTrack)
        model.update(.init(info: track2, isPlaying: true, bundleID: "com.apple.podcasts",
                           skipIntervals: [.skipForward: 30, .skipBackward: 15], playerPID: 202))
        check(model.pressed == nil, "np.skipIntervalChangeCancelsPress")
    }

    // 7. Remote Activity client death mid-drag, surface replacement, queue saturation, and ID reuse.
    static func testRemoteClientDeathAndQueueSaturation() {
        let reg = ActivityRegistry {
            HostMetrics(compactMaxWidth: 112, compactHeight: 34, minimalMaxWidth: 45, minimalHeight: 34, expandedMaxWidth: 408)
        }
        func hello(pid: Int32, bundle: String) -> UInt64 {
            let d = reg.handle(ActivityMessage.hello.rawValue,
                               encodeActivity(HelloRequest(version: 2, pid: pid, bundleID: bundle)))!
            return decodeActivity(HelloReply.self, d)!.token
        }
        func start(token: UInt64, id: String, ctx: UInt32) -> Bool {
            let s: [String: ActivitySurface] = [
                ActivityVariant.compactLeading.rawValue: ActivitySurface(contextID: ctx, width: 22, height: 34),
                ActivityVariant.expanded.rawValue: ActivitySurface(contextID: ctx + 1, width: 260, height: 100)
            ]
            let d = reg.handle(ActivityMessage.start.rawValue,
                               encodeActivity(StartRequest(token: token, activityID: id, kind: "live",
                                                           priority: .standard, surfaces: s)))!
            return decodeActivity(ActivityReply.self, d)!.ok
        }
        func poll(token: UInt64) -> [ActivityEvent] {
            let d = reg.handle(ActivityMessage.poll.rawValue, encodeActivity(PollRequest(token: token)))!
            return decodeActivity(PollReply.self, d)!.events
        }

        // A: Client holds pointer capture then dies mid-drag -> capture cleared and activity removed.
        let tokA = hello(pid: 7001, bundle: "com.test.clientA")
        check(start(token: tokA, id: "drag-a", ctx: 10), "registry.startA")
        let idA = "\(tokA)/drag-a"
        reg.reportPointer(activityID: idA, variant: .expanded, phase: .down, point: CGPoint(x: 10, y: 10))
        check(reg.pointerTarget?.id == idA, "registry.captureAcquiredA")
        reg.clientDied(pid: 7001)
        check(reg.pointerTarget == nil && reg.activities.isEmpty, "registry.clientDeathClearsCaptureAndActivity")

        // B: Update replacing pressed surface contextID releases capture.
        let tokB = hello(pid: 7002, bundle: "com.test.clientB")
        check(start(token: tokB, id: "act-b", ctx: 20), "registry.startB")
        let idB = "\(tokB)/act-b"
        reg.reportPointer(activityID: idB, variant: .expanded, phase: .down, point: CGPoint(x: 12, y: 12))
        check(reg.pointerTarget?.id == idB, "registry.captureAcquiredB")
        let newSurfaces: [String: ActivitySurface] = [
            ActivityVariant.compactLeading.rawValue: ActivitySurface(contextID: 20, width: 22, height: 34),
            ActivityVariant.expanded.rawValue: ActivitySurface(contextID: 99, width: 260, height: 100)
        ]
        _ = reg.handle(ActivityMessage.update.rawValue,
                       encodeActivity(UpdateRequest(token: tokB, activityID: "act-b", surfaces: newSurfaces)))
        check(reg.pointerTarget == nil, "registry.surfaceReplaceReleasesCapture")

        // C: Same-bundle new activity replaces old one, releases capture, and queues .ended for old.
        reg.reportPointer(activityID: idB, variant: .expanded, phase: .down, point: CGPoint(x: 5, y: 5))
        check(start(token: tokB, id: "act-b2", ctx: 30), "registry.replaceSameBundle")
        check(reg.pointerTarget == nil && reg.activities.count == 1 && reg.activities[0].activityID == "act-b2",
              "registry.sameBundleReplacementCleansOldCapture")
        let evB = poll(token: tokB)
        check(evB.contains(.ended(activityID: "act-b")), "registry.sameBundleQueuesEndedForOld")

        // D: Re-registering same activityID immediately clears stale queued .ended so first poll won't tear it down.
        check(start(token: tokB, id: "act-b", ctx: 40), "registry.reregisterOldID")
        let evReuse = poll(token: tokB)
        check(!evReuse.contains(.ended(activityID: "act-b")), "registry.reregisterPurgesStaleEnded")

        // E: Queue saturation with scroll/drag/hoverMove still preserves accepted .down and .up.
        let idReuse = "\(tokB)/act-b"
        reg.reportPointer(activityID: idReuse, variant: .expanded, phase: .down, point: CGPoint(x: 1, y: 1))
        for i in 0..<300 {
            reg.reportScroll(activityID: idReuse, variant: .expanded, point: CGPoint(x: i, y: 1), deltaX: 1, deltaY: 0)
            reg.reportPointer(activityID: idReuse, variant: .expanded, phase: .drag, point: CGPoint(x: i, y: 2))
        }
        reg.reportPointer(activityID: idReuse, variant: .expanded, phase: .up, point: CGPoint(x: 300, y: 2))
        let satEvents = poll(token: tokB)
        let sawDown = satEvents.contains { if case .pointer("act-b", .expanded, .down, _, _) = $0 { return true }; return false }
        let sawUp = satEvents.contains { if case .pointer("act-b", .expanded, .up, _, _) = $0 { return true }; return false }
        check(sawDown && sawUp && reg.pointerTarget == nil, "registry.saturationPreservesDownAndUp")

        // F: End immediately clears activity cleanly.
        let endData = reg.handle(ActivityMessage.end.rawValue,
                                 encodeActivity(EndRequest(token: tokB, activityID: "act-b", dismissAfter: 0)))!
        check(decodeActivity(ActivityReply.self, endData)?.ok == true && reg.activities.isEmpty,
              "registry.endRemovesActivityCleanly")
    }
}
