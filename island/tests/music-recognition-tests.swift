// Maintained, window-free Shazam (MusicRecognitionMac 27.3) state, metrics, obstruction, action,
// lock-screen, ActivityRegistry, and ObjC SHManagedSession bridge regression tests.
import AppKit
import Foundation
import ObjectiveC
import SwiftUI

private var failures = 0
private func check(_ value: Bool, _ name: String) {
    print("\(value ? "OK  " : "FAIL") musicRecognition.\(name)")
    if !value { failures += 1 }
}

// MARK: - Synthetic ObjC fixtures matching 26.6 ShazamKit exact encodings

@objc final class FakeMediaItem: NSObject {
    @objc var title: NSString?
    @objc var subtitle: NSString?
    @objc var artist: NSString?
    @objc var artworkURL: NSURL?
    @objc var appleMusicURL: NSURL?
    @objc var webURL: NSURL?
    @objc var explicitContent: ObjCBool = false

    init(title: String?, subtitle: String? = nil, artist: String? = nil,
         artworkURL: URL? = nil, appleMusicURL: URL? = nil, webURL: URL? = nil, explicit: Bool = false) {
        self.title = title as NSString?
        self.subtitle = subtitle as NSString?
        self.artist = artist as NSString?
        self.artworkURL = artworkURL as NSURL?
        self.appleMusicURL = appleMusicURL as NSURL?
        self.webURL = webURL as NSURL?
        self.explicitContent = ObjCBool(explicit)
    }
}

@objc final class FakeMatch: NSObject {
    @objc var mediaItems: NSArray
    init(items: [FakeMediaItem]) { self.mediaItems = items as NSArray }
}

@objc final class FakeInternetError: NSError, @unchecked Sendable {
    private let internetFlag: Bool
    init(internet: Bool) {
        self.internetFlag = internet
        super.init(domain: "com.apple.ShazamKit", code: internet ? 202 : 200, userInfo: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc func sh_containsInternetConnectionError() -> Bool { internetFlag }
}

@objc final class FakeSHManagedSession: NSObject {
    var receivedSendNotifications: [Bool] = []
    var singleMatchCalls = 0
    var cancelCalls = 0
    var ambientCalls = 0
    var stopAmbientCalls = 0
    @objc dynamic var isMatching: ObjCBool = false
    private var _sendNotifications: ObjCBool = false

    @objc dynamic func sendNotifications() -> ObjCBool { _sendNotifications }
    @objc dynamic func setSendNotifications(_ value: ObjCBool) {
        _sendNotifications = value
        receivedSendNotifications.append(value.boolValue)
    }
    @objc dynamic func matchAmbientAudioSnippet() {
        ambientCalls += 1
        isMatching = true
    }
    @objc dynamic func matchWithCallback(_ block: @escaping (AnyObject?, NSError?) -> Void) {
        isMatching = true
    }
    @objc dynamic func singleMatchWithCompletionHandler(_ block: @escaping (AnyObject?, NSError?) -> Void) {
        singleMatchCalls += 1
        isMatching = true
    }
    @objc dynamic func prepareMatchWithPreparedCallback(_ prepared: @escaping () -> Void,
                                                        withCompletionHandler completion: @escaping (AnyObject?, NSError?) -> Void) {
        singleMatchCalls += 1
        isMatching = true
        prepared()
    }
    @objc dynamic func didCalculateSpectralData(_ data: NSArray) {}
    @objc dynamic func session(_ session: AnyObject?, didFindMatch match: AnyObject?) {
        isMatching = false
    }
    @objc dynamic func session(_ session: AnyObject?, didNotFindMatchForSignature signature: AnyObject?, error: NSError?) {
        isMatching = false
    }
    @objc dynamic func cancel() {
        cancelCalls += 1
        isMatching = false
    }
    @objc dynamic func stopMatchingAmbientAudioSnippet() {
        stopAmbientCalls += 1
        isMatching = false
    }
}

@objc final class BrokenSHManagedSession: NSObject {
    @objc func cancel() {}
}

@main
struct MusicRecognitionTests {
    static func main() {
        // 1. Verified 27.3 constants & listening label schedule (0s -> 9s -> 17s)
        check(MusicRecognitionMetrics.bundleID == "com.apple.musicrecognition.mac", "bundleID")
        check(MusicRecognitionMetrics.extendedStage1Delay == 9.0, "stage1Delay9s")
        check(MusicRecognitionMetrics.extendedStage2Delay == 17.0, "stage2Delay17s")
        check(MusicRecognitionMetrics.matchDismissDelay == 15.0, "matchDismiss15s")
        check(MusicRecognitionMetrics.noMatchDismissDelay == 10.0, "noMatchDismiss10s")
        check(MusicRecognitionMetrics.cancelDismissDelay == 0.0, "cancelDismiss0s")
        check(MusicRecognitionMetrics.expandedMinSize == CGSize(width: 315, height: 60), "expandedMin315x60")
        check(MusicRecognitionMetrics.compactIconSize == 20, "compactIcon20")
        check(MusicRecognitionMetrics.compactListeningLeadingPadding == 0, "compactListeningLead0")
        check(MusicRecognitionMetrics.compactListeningTrailingPadding == 8, "compactListeningTrail8")
        check(MusicRecognitionMetrics.compactArtworkLeadingPadding == 4, "compactArtworkLead4")
        check(MusicRecognitionMetrics.compactArtworkTrailingPadding == 4, "compactArtworkTrail4")
        check(MusicRecognitionMetrics.compactWaveformSide == 16, "compactWaveform16")
        check(MusicRecognitionMetrics.compactWaveformLeadingPadding == 4, "compactWaveformLead4")
        check(MusicRecognitionMetrics.compactWaveformTrailingPadding == 6, "compactWaveformTrail6")
        check(MusicRecognitionMetrics.expandedRadarSize == 72, "expandedRadar72")
        check(MusicRecognitionMetrics.expandedRadarInsets == EdgeInsets(top: -20, leading: -7, bottom: -17, trailing: 0), "expandedRadarInsets27_3")
        check(MusicRecognitionMetrics.expandedArtworkSize == 72, "expandedArtwork72")
        check(MusicRecognitionMetrics.expandedArtworkInsets == EdgeInsets(top: -2, leading: -2, bottom: -12, trailing: -21), "expandedArtworkInsets27_3")
        check(MusicRecognitionMetrics.expandedArtworkCornerRadius == 12, "expandedArtworkCornerRadius12")
        check(MusicRecognitionMetrics.expandedArtworkStrokeOpacity == 0.3, "expandedArtworkStrokeOpacity0_3")
        check(MusicRecognitionMetrics.expandedArtworkStrokeWidth == 0.5, "expandedArtworkStrokeWidth0_5")
        check(MusicRecognitionMetrics.expandedArtworkLeadingInset == 11, "expandedArtworkLeading11")
        check(MusicRecognitionMetrics.expandedSubtitleOpacity == 0.6, "expandedSubtitleOpacity0_6")
        check(MusicRecognitionMetrics.expandedWaveformSide == 22, "expandedWaveform22")
        check(MusicRecognitionMetrics.expandedButtonSize == 44, "expandedButton44")
        check(MusicRecognitionMetrics.compactTransitionBlurRadius == 10, "compactBlur10")
        check(MusicRecognitionMetrics.expandedTransitionBlurRadius == 32, "expandedBlur32")

        check(MusicRecognitionMetrics.listeningStage(elapsed: 0) == .listening, "stage.0s")
        check(MusicRecognitionMetrics.listeningStage(elapsed: 8.99) == .listening, "stage.8.99s")
        check(MusicRecognitionMetrics.listeningStage(elapsed: 9.0) == .workingOnIt, "stage.9s")
        check(MusicRecognitionMetrics.listeningStage(elapsed: 16.99) == .workingOnIt, "stage.16.99s")
        check(MusicRecognitionMetrics.listeningStage(elapsed: 17.0) == .stillTrying, "stage.17s")
        check(MusicRecognitionMetrics.listeningStage(elapsed: -1) == .listening, "stage.negativeClamped")

        // Localized strings verified verbatim from MusicRecognitionMac.app/Contents/Resources/Localizable.loctable
        check(MusicRecognitionMetrics.listeningTitle(for: .listening, languageCode: "en") == "Listening…", "loc.en.listening")
        check(MusicRecognitionMetrics.listeningTitle(for: .workingOnIt, languageCode: "en") == "Working on it…", "loc.en.extended1")
        check(MusicRecognitionMetrics.listeningTitle(for: .stillTrying, languageCode: "en") == "Still trying…", "loc.en.extended2")
        check(MusicRecognitionMetrics.listeningTitle(for: .listening, languageCode: "vi") == "Đang nghe…", "loc.vi.listening")
        check(MusicRecognitionMetrics.listeningTitle(for: .workingOnIt, languageCode: "vi") == "Đang xử lý…", "loc.vi.extended1")
        check(MusicRecognitionMetrics.listeningTitle(for: .stillTrying, languageCode: "vi") == "Vẫn đang thử…", "loc.vi.extended2")
        check(MusicRecognitionMetrics.noMatchTitle(for: .notFound, languageCode: "en") == "No Song Found.", "loc.en.noMatch")
        check(MusicRecognitionMetrics.noMatchTitle(for: .noConnection, languageCode: "en") == "Your device has no connection.", "loc.en.noConn")
        check(MusicRecognitionMetrics.noMatchTitle(for: .notFound, languageCode: "vi") == "Không tìm thấy bài hát nào.", "loc.vi.noMatch")
        check(MusicRecognitionMetrics.noMatchTitle(for: .noConnection, languageCode: "vi") == "Thiết bị không có kết nối.", "loc.vi.noConn")

        // 2. Dismissal policy
        let track = MusicRecognitionTrack(
            title: "Midnight City", artist: "M83",
            artworkURL: URL(string: "https://example.com/art.jpg"),
            appleMusicURL: URL(string: "https://music.apple.com/song/123"),
            webURL: URL(string: "https://shazam.com/track/123"),
            isExplicit: true
        )
        check(MusicRecognitionMetrics.dismissDelay(for: .listening(startedAt: Date())) == nil, "dismiss.listeningNil")
        check(MusicRecognitionMetrics.dismissDelay(for: .matched(track)) == 15.0, "dismiss.matched15s")
        check(MusicRecognitionMetrics.dismissDelay(for: .noMatch(reason: .notFound)) == 10.0, "dismiss.noMatch10s")
        check(MusicRecognitionMetrics.dismissDelay(for: .noMatch(reason: .noConnection)) == 10.0, "dismiss.noConn10s")

        // 3. ObstructionAvoidance (sub_100023310: delta = ascender - capHeight)
        let bodyFont = NSFont.preferredFont(forTextStyle: .body)
        let delta = bodyFont.ascender - bodyFont.capHeight
        let rawObs = CGRect(x: 100, y: 0, width: 120, height: 32)
        let adjObs = MusicRecognitionMetrics.obstructionAdjustedRect(rawObs, font: bodyFont)
        check(abs(adjObs.minX - 100) < 0.001, "obstruction.minX")
        check(abs(adjObs.minY - delta) < 0.001, "obstruction.minY")
        check(abs(adjObs.width - 120) < 0.001, "obstruction.width")
        check(abs(adjObs.height - max(32 - delta, 0)) < 0.001, "obstruction.height")
        let tinyObs = MusicRecognitionMetrics.obstructionAdjustedRect(CGRect(x: 0, y: 0, width: 50, height: 1), font: bodyFont)
        check(tinyObs.height == 0, "obstruction.heightClampsToZero")
        // sub_1000227c8 ObstructionPaddingCalculator exact overlap vs non-overlap vs zero-obstruction
        let overlapPad = MusicRecognitionMetrics.obstructionTopPadding(
            textRect: CGRect(x: 70, y: 13.5, width: 180, height: 33),
            containerWidth: 315, obstructionSize: CGSize(width: 59, height: 34), font: bodyFont)
        check(abs(overlapPad - max(34 - (13.5 + delta), 0)) < 0.001, "obstruction.sub227c8OverlapPad")
        let noOverlapPad = MusicRecognitionMetrics.obstructionTopPadding(
            textRect: CGRect(x: 10, y: 13.5, width: 80, height: 33),
            containerWidth: 315, obstructionSize: CGSize(width: 59, height: 34), font: bodyFont)
        check(noOverlapPad == 0, "obstruction.sub227c8NoHorizontalOverlap")
        let zeroObsPad = MusicRecognitionMetrics.obstructionTopPadding(
            textRect: CGRect(x: 70, y: 13.5, width: 180, height: 33),
            containerWidth: 315, obstructionSize: .zero, font: bodyFont)
        check(zeroObsPad == 0, "obstruction.sub227c8ZeroSize")

        // Expanded sizing clamps to >= 315 x 60 and <= maximumExpandedWidth
        let baseExpanded = MusicRecognitionMetrics.expandedSize(minimumSize: .zero, obstruction: nil)
        check(baseExpanded == CGSize(width: 315, height: 60), "expandedSize.base")
        let tallExpanded = MusicRecognitionMetrics.expandedSize(minimumSize: CGSize(width: 280, height: 74), obstruction: nil)
        check(tallExpanded == CGSize(width: 315, height: 74), "expandedSize.respectsMinHeight")
        let wideExpanded = MusicRecognitionMetrics.expandedSize(minimumSize: CGSize(width: 900, height: 60), obstruction: nil)
        check(wideExpanded.width == IslandGeometry.maximumExpandedWidth, "expandedSize.clampsMaxWidth")

        // 4. Spectral output -> 6 bars mapping
        let emptyBars = MusicRecognitionMetrics.sixBarLevels(from: [])
        check(emptyBars.count == 6 && emptyBars.allSatisfy { $0 == 0 }, "spectral.emptySixZeros")
        let sampleBars = MusicRecognitionMetrics.sixBarLevels(from: [0.1, 0.2, 0.5, 0.9, 1.5, -0.3, Float.nan, 0.8, 0.6, 0.4, 0.2, 0.7])
        check(sampleBars.count == 6 && sampleBars.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 }, "spectral.clampedFinite")
        check(sampleBars[2] > sampleBars[0], "spectral.preservesPeakEnergy")

        // 5. Hit-testing & action policy (including RTL and lock-screen fail-closed)
        let sz = CGSize(width: 315, height: 60)
        let cancelRect = MusicRecognitionMetrics.actionFrame(for: .listening(startedAt: Date()), in: sz, isRTL: false)
        check(cancelRect != nil && cancelRect!.width == 44 && cancelRect!.height == 44 && cancelRect!.maxX <= sz.width, "hit.cancelRectLTR")
        let cancelCenter = CGPoint(x: cancelRect!.midX, y: cancelRect!.midY)
        check(MusicRecognitionMetrics.action(at: cancelCenter, phase: .listening(startedAt: Date()), in: sz, isRTL: false) == .cancel, "hit.cancel")
        check(MusicRecognitionMetrics.action(at: CGPoint(x: 10, y: 30), phase: .listening(startedAt: Date()), in: sz, isRTL: false) == nil, "hit.cancelMiss")

        let cancelRTL = MusicRecognitionMetrics.actionFrame(for: .listening(startedAt: Date()), in: sz, isRTL: true)!
        check(cancelRTL.minX < sz.width / 2, "hit.cancelRectRTL")

        let retryRect = MusicRecognitionMetrics.actionFrame(for: .noMatch(reason: .notFound), in: sz, isRTL: false)!
        check(MusicRecognitionMetrics.action(at: CGPoint(x: retryRect.midX, y: retryRect.midY),
                                             phase: .noMatch(reason: .notFound), in: sz, isRTL: false) == .retry, "hit.retry")

        check(MusicRecognitionMetrics.action(at: CGPoint(x: 120, y: 30), phase: .matched(track), in: sz, isRTL: false) == .openTrack, "hit.openTrack")
        let noURLTrack = MusicRecognitionTrack(title: "No Link", artist: "Artist", artworkURL: nil, appleMusicURL: nil, webURL: nil, isExplicit: false)
        check(MusicRecognitionMetrics.action(at: CGPoint(x: 120, y: 30), phase: .matched(noURLTrack), in: sz, isRTL: false) == nil, "hit.openTrackNilWithoutURL")

        let listeningSnap = MusicRecognitionSnapshot(sessionID: 1, phase: .listening(startedAt: Date()))
        let staleSnap = MusicRecognitionSnapshot(sessionID: 2, phase: .listening(startedAt: Date()))
        let matchedSnap = MusicRecognitionSnapshot(sessionID: 1, phase: .matched(track))
        let noMatchSnap = MusicRecognitionSnapshot(sessionID: 1, phase: .noMatch(reason: .notFound))
        check(MusicRecognitionActionPolicy.allows(.cancel, expected: listeningSnap, current: listeningSnap, locked: false), "policy.cancelAllowed")
        check(!MusicRecognitionActionPolicy.allows(.cancel, expected: listeningSnap, current: listeningSnap, locked: true), "policy.cancelBlockedWhenLocked")
        check(!MusicRecognitionActionPolicy.allows(.cancel, expected: listeningSnap, current: staleSnap, locked: false), "policy.cancelBlockedStaleSession")
        check(!MusicRecognitionActionPolicy.allows(.retry, expected: listeningSnap, current: listeningSnap, locked: false), "policy.retryBlockedWhileListening")
        check(MusicRecognitionActionPolicy.allows(.retry, expected: noMatchSnap, current: noMatchSnap, locked: false), "policy.retryAllowedNoMatch")
        check(!MusicRecognitionActionPolicy.allows(.retry, expected: noMatchSnap, current: noMatchSnap, locked: true), "policy.retryBlockedWhenLocked")
        check(MusicRecognitionActionPolicy.allows(.openTrack, expected: matchedSnap, current: matchedSnap, locked: false), "policy.openAllowedMatched")
        check(!MusicRecognitionActionPolicy.allows(.openTrack, expected: matchedSnap, current: matchedSnap, locked: true), "policy.openBlockedWhenLocked")

        // 6. ActivityRegistry integration + lock-screen fail-closed + auto-expand on result
        let hostMetrics = HostMetrics(compactMaxWidth: 112, compactHeight: 32, minimalMaxWidth: 45, minimalHeight: 32, expandedMaxWidth: 408)
        let registry = ActivityRegistry { hostMetrics }
        var locked = false
        var autoExpandedIDs: [String] = []
        let client = MusicRecognitionActivityClient(registry: registry, sensorHeight: 32, connectBridge: false)
        client.isLocked = { locked }
        client.onAutoExpand = { autoExpandedIDs.append($0) }

        client.apply(listeningSnap)
        check(registry.activities.count == 1, "registry.startedCount1")
        let act = registry.activities.first
        check(act?.bundleID == "com.apple.musicrecognition.mac", "registry.bundleID")
        check(act?.priority == .standard, "registry.prioritySystemExperience")
        check(act?.showsOnLockScreen == false, "registry.showsOnLockScreenFalse")
        check(act?.allowsLockScreenExpansion == false, "registry.allowsLockScreenExpansionFalse")
        check(autoExpandedIDs.isEmpty, "registry.noAutoExpandWhileListening")

        client.apply(matchedSnap)
        check(autoExpandedIDs.count == 1 && autoExpandedIDs[0] == client.activityID, "registry.autoExpandsOnMatch")

        // Locked must NOT auto-expand on NoMatch
        locked = true
        client.apply(noMatchSnap)
        check(autoExpandedIDs.count == 1, "registry.noAutoExpandWhenLocked")

        // Cancel clears immediately
        locked = false
        client.apply(nil)
        check(registry.activities.isEmpty && client.activityID == nil, "registry.clearsImmediatelyOnNil")

        // 7. ObjC SHManagedSession swizzle bridge contract (against synthetic class with exact 26.6 encodings)
        check(ShazamSessionBridge.compatibilityFailure(for: BrokenSHManagedSession.self) != nil, "bridge.brokenClassFailClosed")
        check(ShazamSessionBridge.compatibilityFailure(for: FakeSHManagedSession.self) == nil, "bridge.fakeClassCompatible")

        var events: [String] = []
        let bridge = ShazamSessionBridge(targetClass: FakeSHManagedSession.self, suppressNotifications: true)
        bridge?.onStart = { _ in events.append("start") }
        bridge?.onSpectral = { bars in events.append("spectral:\(bars.count)") }
        bridge?.onMatch = { t in events.append("match:\(t.title):\(t.artist):\(t.isExplicit)") }
        bridge?.onNoMatch = { reason in events.append("noMatch:\(reason == .noConnection ? "conn" : "notFound")") }
        bridge?.onCancel = { events.append("cancel") }
        check(bridge != nil, "bridge.installsOnFakeClass")

        let fake = FakeSHManagedSession()
        // Suppress ControlCenter duplicate sendNotifications=true -> forced false
        fake.setSendNotifications(ObjCBool(true))
        check(fake.sendNotifications().boolValue == false, "bridge.suppressesDuplicateSendNotifications")

        fake.singleMatchWithCompletionHandler { _, _ in }
        fake.didCalculateSpectralData([0.2, 0.6, 0.8, 0.4, 0.5, 0.9] as NSArray)
        let item = FakeMediaItem(title: "One More Time", artist: "Daft Punk",
                                 appleMusicURL: URL(string: "https://music.apple.com/1"), explicit: true)
        fake.session(nil, didFindMatch: FakeMatch(items: [item]))

        fake.matchAmbientAudioSnippet()
        fake.session(nil, didNotFindMatchForSignature: nil, error: FakeInternetError(internet: true))
        fake.matchAmbientAudioSnippet()
        fake.session(nil, didNotFindMatchForSignature: nil, error: FakeInternetError(internet: false))
        // Retry via bridge invokes singleMatchWithCompletionHandler: on tracked session
        bridge?.retryActiveSession()
        check(fake.singleMatchCalls == 2, "bridge.retryInvokesSingleMatch")
        // Cancel via bridge invokes cancel on tracked session
        bridge?.cancelActiveSession()
        check(fake.cancelCalls == 1, "bridge.cancelInvokesSessionCancel")

        check(events == [
            "start",
            "spectral:6",
            "match:One More Time:Daft Punk:true",
            "start",
            "noMatch:conn",
            "start",
            "noMatch:notFound",
            "start",
            "cancel",
        ], "bridge.fullLifecycleEvents")

        let next = FakeSHManagedSession()
        events.removeAll()
        fake.session(nil, didFindMatch: FakeMatch(items: [item]))
        check(events.isEmpty, "bridge.cancelledSessionCannotRevive")
        next.matchAmbientAudioSnippet()
        fake.didCalculateSpectralData([0.5] as NSArray)
        fake.session(nil, didNotFindMatchForSignature: nil, error: nil)
        fake.cancel()
        check(events == ["start"], "bridge.previousSessionCannotDisturbNewListener")
        next.session(nil, didFindMatch: FakeMatch(items: [item]))
        next.cancel()
        check(events == ["start", "match:One More Time:Daft Punk:true"], "bridge.cleanupDoesNotEraseResult")

        // AUD-P0-04 regression: reusing the exact same SHManagedSession across Attempt 1 -> cancel -> Attempt 2
        // must drop late Attempt 1 callbacks (didNotFindMatch, didFindMatch, didCalculateSpectralData) queued before cancel/restart.
        let reused = FakeSHManagedSession()
        events.removeAll()
        reused.singleMatchWithCompletionHandler { _, _ in }
        let queuedNoMatch = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            reused.didCalculateSpectralData([0.9, 0.8, 0.7, 0.6, 0.5, 0.4] as NSArray)
            reused.session(nil, didNotFindMatchForSignature: nil, error: FakeInternetError(internet: false))
            queuedNoMatch.signal()
        }
        _ = queuedNoMatch.wait(timeout: .now() + 2.0)
        // Before main drains the queued Attempt 1 callbacks: cancel Attempt 1 and start Attempt 2 on the SAME object.
        reused.cancel()
        reused.singleMatchWithCompletionHandler { _, _ in }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        check(events == ["start", "cancel", "start"],
              "bridge.reusedSessionDropsLateAttempt1NoMatchAndSpectral (events=\(events))")
        // Attempt 2 must remain alive and accept its own match.
        let item2 = FakeMediaItem(title: "Around the World", artist: "Daft Punk",
                                  appleMusicURL: URL(string: "https://music.apple.com/2"), explicit: false)
        reused.session(nil, didFindMatch: FakeMatch(items: [item2]))
        check(events == ["start", "cancel", "start", "match:Around the World:Daft Punk:false"],
              "bridge.reusedSessionAttempt2StillMatches (events=\(events))")

        // Also verify late Attempt 1 didFindMatch queued off-main cannot hijack Attempt 2 on the SAME session.
        events.removeAll()
        reused.singleMatchWithCompletionHandler { _, _ in }
        let queuedMatch = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            reused.session(nil, didFindMatch: FakeMatch(items: [item]))
            queuedMatch.signal()
        }
        _ = queuedMatch.wait(timeout: .now() + 2.0)
        reused.cancel()
        reused.singleMatchWithCompletionHandler { _, _ in }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        check(events == ["start", "cancel", "start"],
              "bridge.reusedSessionDropsLateAttempt1Match (events=\(events))")
        reused.session(nil, didFindMatch: FakeMatch(items: [item2]))
        check(events == ["start", "cancel", "start", "match:Around the World:Daft Punk:false"],
              "bridge.reusedSessionAttempt2MatchesAfterLateMatchDropped (events=\(events))")

        // When bridge is deactivated, sendNotifications passes through un-suppressed
        bridge?.setSuppressNotifications(false)
        fake.setSendNotifications(ObjCBool(true))
        check(fake.sendNotifications().boolValue == true, "bridge.restoresSendNotificationsWhenDisabled")

        // 8. End-to-end handlePointer tests (openURL unlocked vs blocked when locked, cancel clears activity)
        var openedURLs: [URL] = []
        client.openURL = { openedURLs.append($0) }
        locked = false
        client.apply(matchedSnap)
        let midPoint = CGPoint(x: 150, y: 30)
        check(client.handlePointer(at: midPoint, phase: .began) == true, "pointer.openBegan")
        check(client.handlePointer(at: midPoint, phase: .ended) == true, "pointer.openEnded")
        check(openedURLs == [track.appleMusicURL!], "pointer.opensAppleMusicURL")

        locked = true
        _ = client.handlePointer(at: midPoint, phase: .began)
        _ = client.handlePointer(at: midPoint, phase: .ended)
        check(openedURLs.count == 1, "pointer.openBlockedWhenLocked")

        locked = false
        client.apply(listeningSnap)
        let cRect = MusicRecognitionMetrics.actionFrame(for: listeningSnap.phase, in: sz, isRTL: false)!
        let cPt = CGPoint(x: cRect.midX, y: cRect.midY)
        check(client.handlePointer(at: cPt, phase: .began) == true, "pointer.cancelBegan")
        check(client.handlePointer(at: cPt, phase: .ended) == true, "pointer.cancelEnded")
        check(registry.activities.isEmpty, "pointer.cancelEndsActivity")

        // 9. Host macOS 26.x real ShazamKit / ShazamKitUI ObjC contract check
        check(ShazamSessionBridge.compatibilityFailure() == nil, "host.shManagedSessionCompatible")
        _ = dlopen("/System/Library/PrivateFrameworks/ShazamKitUI.framework/ShazamKitUI", RTLD_LAZY)
        let listeningCls: AnyClass? = NSClassFromString("SHListeningLayer")
        check(ggMethodsFailure(listeningCls, [
            ("initWithIntroAnimation:", "@20@0:8c16"),
            ("processBass:treble:", "v32@0:8d16d24"),
            ("startActiveListeningAnimation", "v16@0:8"),
            ("stopAllAnimations", "v16@0:8"),
        ]) == nil, "host.shListeningLayerCompatible")

        print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
        exit(failures == 0 ? 0 : 1)
    }
}
