// Window-free tests for the system activity views (island/Sources/SystemActivities.swift): screen recording
// (27.3 screencaptureui) and the camera / microphone AV module
// (27.3 ControlCenter AudioVideoLAMinimalView). Expected values come from docs/RE-27-BEHAVIOR.md section 22.
// Own executable (own @main) so it needs no hook in tests.swift.
import AppKit
import Foundation
import SwiftUI

private var failures = 0
private func ok(_ c: Bool, _ name: String) { print(c ? "OK   activities.\(name)" : "FAIL activities.\(name)"); if !c { failures += 1 } }
private func near(_ a: Double, _ b: Double, _ eps: Double = 0.001) -> Bool { abs(a - b) <= eps }

private final class AttributedApp: NSObject {
    @objc var bundleIdentifier: NSString? = "test.call"
    @objc var bundlePath: NSString? = "/Applications/Test Call.app"
    @objc var localizedDisplayName: NSString? = "Localized Call"
    @objc var localizedExecutableDisplayName: NSString? = "Executable Call"
}
private final class ActivityAttribution: NSObject {
    @objc let attributedEntity: AttributedApp
    init(_ entity: AttributedApp) { attributedEntity = entity }
}
private final class SensorAttribution: NSObject {
    @objc let activityAttribution: ActivityAttribution
    init(_ entity: AttributedApp) { activityAttribution = ActivityAttribution(entity) }
}
private final class AttributionSnapshot: NSObject {
    @objc var cameraAttributions: NSObject = NSArray()
}

@main enum ActivitiesTests {
    static func main() {
        screenRecording()
        avModule()
        avAttribution()
        attributionSnapshot()
        privacyIndicator()
        metaball()
        MainActor.assumeIsolated { renders(); privacyDotLayer(); keepsContent(); splitTransitions(); splitHoverMetaball() }
        exit(failures == 0 ? 0 : 1)
    }

    /// RecordingDot 11 x 11 Color.red in a 17 x 17 frame (0x10002c02c, 0x100028cbc); FlashingModifier opacity
    /// dimmed ? (intense ? 0.6 : 0.8) : 1, linear(intense ? 0.5 : 0.75).repeatForever(autoreverses: true) (0x10002c0c0).
    static func screenRecording() {
        typealias M = ScreenRecordingMetrics
        ok(M.dotSize == 11 && M.frameSize == 17, "recording.sizes")
        ok(M.flashOpacity(dimmed: false, intense: false) == 1 && M.flashOpacity(dimmed: true, intense: false) == 0.8
           && M.flashOpacity(dimmed: true, intense: true) == 0.6, "recording.flashOpacity")
        ok(M.flashDuration(intense: false) == 0.75 && M.flashDuration(intense: true) == 0.5, "recording.flashDuration")
        // ExpandedView (body 0x10002b0f4): containerSize = max(minimumSize, (260, 60)) (0x100027ea8, 0x100027edc); the
        // expanded HostedMetrics minimum is 0 and its margins 11 (RE-27-BEHAVIOR line 38).
        ok(M.expandedMinSize == CGSize(width: 260, height: 60) && M.layoutMargin == 11, "recording.expandedMin")
        // 0x10002a550: text top = max(obstruction + 1.5, container.h / 2 + 5.5), nil without an obstruction.
        ok(M.textTop(obstruction: 34) == 35.5 && M.textTop(obstruction: 34.5) == 36.0
           && M.textTop(obstruction: 50) == 51.5 && M.textTop(obstruction: 0) == nil, "recording.textTop")
        // MenuBarAgent sub_100200cd0: expanded obstruction extends physicalSensorFrame by 1 framebuffer pixel.
        let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        ok(IslandGeometry(screen: screen, scale: 2).expandedObstructionHeight == 34.5
           && IslandGeometry(screen: screen, scale: 1).expandedObstructionHeight == 35.0, "recording.expandedObstruction")
        // 0x10002a5c0: height = max(container.h, textTop + capHeight + descent + margins.bottom).
        ok(M.expandedHeight(obstruction: 0, capHeight: 9, descent: 3) == 60 && M.expandedHeight(obstruction: 34, capHeight: 9, descent: 3) == 60
           && M.expandedHeight(obstruction: 34.5, capHeight: 9, descent: 3) == 60
           && M.expandedHeight(obstruction: 50, capHeight: 9, descent: 3) == 74.5, "recording.expandedHeight")
        // Label padding .leading 15 + margins.leading (0x10002b4e4); StopButton 40 x 40 ring (0x10002cc30) centred in a
        // height x height frame at the trailing edge (0x10002b5a4).
        ok(M.labelLeading == 26, "recording.labelLeading")
        // RecordingDurationView (0x10002d664): HStack(.center, spacing: 5) { RecordingDot, stopwatch } with
        // FlashingModifier(intense: true) on the row.
        ok(M.durationSpacing == 5, "recording.durationSpacing")
        ok(M.stopButtonFrame(in: CGSize(width: 260, height: 60)) == CGRect(x: 210, y: 10, width: 40, height: 40), "recording.stopButtonFrame")
        ok(M.stopRingAngle(spinning: false) == -2 * .pi && M.stopRingAngle(spinning: true) == 0, "recording.stopRingAngle")
        ok(expandedType(height: 60, preference: .liveActivity) == .shortPill, "recording.expandedType")
    }

    /// AudioVideoLAActivityIcon: camera video.fill green, mic mic.fill orange (0x10035c864, 0x10035c9d8, inits
    /// 0x1003b0ab0 / 0x1003b0b54 / 0x1003b0ae8 / 0x1003b0b88); the shown icon has opacity 1, the others 0 (0x1003a872c).
    static func avModule() {
        ok(AVActivityIcon.camera.symbol == "video.fill" && AVActivityIcon.mic.symbol == "mic.fill", "av.symbols")
        ok(AVActivityIcon.current(camera: true, mic: true) == .camera && AVActivityIcon.current(camera: false, mic: true) == .mic
           && AVActivityIcon.current(camera: false, mic: false) == nil, "av.current")
        ok(AVActivityIcon.opacity(of: .mic, current: .mic) == 1 && AVActivityIcon.opacity(of: .camera, current: .mic) == 0, "av.opacity")
        // A standalone AV module is PrimaryZoneLayout.minimal(detachedMinimal, edge: .trailing) (strb #1 at 0x1000d13ec,
        // content case 2 = avModule): the mirror of the leading minimal (tests.swift minimalOneSided, x 892.5 w 126).
        let g = IslandGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), scale: 1)
        let t = g.minimal(width: 30, edge: .trailing)
        ok(t.shape.frame == CGRect(x: 901.5, y: 1039, width: 126, height: 34) && t.contentX == 1027.5 - 8 - 30, "av.minimalTrailing")
        ok(g.minimal(width: 30, edge: .leading).shape.frame == g.minimal(width: 30).shape.frame, "av.minimalDefaultLeading")
        split(g)
    }

    static func avAttribution() {
        let booth = MediaAttribution(bundleID: "com.apple.PhotoBooth", displayName: "Photo Booth", bundlePath: "/System/Applications/Photo Booth.app")
        let call = MediaAttribution(bundleID: "test.call", displayName: "Test Call", bundlePath: nil)
        let apps = avApplications(camera: [booth, booth], microphone: [call, booth])
        ok(apps.count == 2 && apps[0].attribution == booth && apps[0].camera && apps[0].microphone,
           "av.attributionDeduplicatesSensors")
        ok(apps[1].attribution == call && !apps[1].camera && apps[1].microphone, "av.attributionKeepsOtherApp")
        ok(avApplications(camera: [], microphone: [call]).map(\.attribution.bundleID) == ["test.call"], "av.attributionRemovesStoppedApp")
        ok(avApplications(camera: [], microphone: []).isEmpty, "av.attributionClears")
        ok(visibleMicrophoneModes(supported: [0, 1, 2], hidden: [1, 2]) == [0], "av.micStandardVisible")
        ok(visibleMicrophoneModes(supported: [], hidden: []).isEmpty, "av.micUnsupportedDotOnly")
        ok(visibleMicrophoneModes(supported: [0, 1], hidden: [0, 1, 2]).isEmpty, "av.micHiddenDotOnly")
        ok(visibleMicrophoneModes(supported: [0], hidden: [0]) == [1, 2], "av.micVisibleUnsupportedModes")
        ok(visibleMicrophoneModes(supported: [0, 1, 2], hidden: [], voiceProcessingBypassed: true).isEmpty,
           "av.micBypassedDotOnly")
        ok(visibleMicrophoneModes(supported: [0, 1, 2], hidden: [], modulesAllowed: false).isEmpty,
           "av.micExcludedAppDotOnly")
        ok(visibleMicrophoneModes(supported: [99], hidden: []).isEmpty, "av.micUnknownModeIgnored")
        ok(privacyKinds(camera: [], mic: [call.bundleID], screen: [], systemAudio: []) == [.microphone],
           "av.dotIndependentOfMicModes")
        ok(mediaExpansionAfterUpdate(.av(.camera), activities: [.av(.mic)]) == .av(.mic), "av.expansionSurvivesCameraStop")
        ok(mediaExpansionAfterUpdate(.av(.mic), activities: []) == nil, "av.expansionClosesWhenStopped")
        ok(mediaExpansionAfterUpdate(.screenRecording, activities: [.av(.camera)]) == nil, "av.recordingDoesNotSwitchToAV")
        ok(mediaActivities(camera: [], mic: [], screen: ["test.capture"], sharing: true) == [.av(.sharingContent)],
           "av.sharingHasExpandableModuleWithoutSensors")
        ok(mediaActivities(camera: [], mic: [], screen: ["test.capture"]).isEmpty,
           "av.rawPrivacyAttributionDoesNotInventSharingStream")
        ok(effectiveMediaActivities([.screenRecording, .av(.sharingContent)], clientBundles: ["com.apple.screencaptureui"])
           == [.av(.sharingContent)], "av.nativeRecordingClientReplacesFallbackOnly")

        let nativeMicApp = AVAppState(id: "test.existing", name: "Existing", cameras: [],
                                      microphone: AVMicrophoneState(modes: [.standard], unsupported: [], selected: .standard),
                                      usesMicrophone: true)
        let nativeNoModesApp = AVAppState(id: "test.nomodes", name: "NoModes", cameras: [],
                                          microphone: nil, usesMicrophone: true)
        ok(MediaStatusMonitor.microphoneBundlesWithModes(mic: [], nativeApplications: [nativeMicApp], supportsActivity: { _ in true }).isEmpty,
           "av.emptyMicClearsStaleNativeApplications")
        ok(MediaStatusMonitor.microphoneBundlesWithModes(mic: ["test.existing", "test.new", "test.nomodes"],
                                                         nativeApplications: [nativeMicApp, nativeNoModesApp],
                                                         supportsActivity: { $0 == "test.new" || $0 == "test.nomodes" })
           == ["test.existing", "test.new"],
           "av.micFallsBackImmediatelyForNewBundleWhileRespectingNative")

        let ftActivity = ClientActivity(token: 1, pid: 10, bundleID: "com.apple.FaceTime", activityID: "ft", kind: "call",
                                        priority: .high, surfaces: [:], order: 0, hidesAttachedAVModule: true)
        ok(shouldHideAttachedAVModule(activities: [ftActivity], hiddenClientIDs: [], activeAVBundles: ["com.apple.FaceTime"]),
           "av.hidesAttachedModuleForOwnBundle")
        ok(!shouldHideAttachedAVModule(activities: [ftActivity], hiddenClientIDs: [], activeAVBundles: ["com.apple.PhotoBooth"]),
           "av.preservesAttachedModuleForOtherBundle")
        ok(!shouldHideAttachedAVModule(activities: [ftActivity], hiddenClientIDs: [],
                                        activeAVBundles: ["com.apple.FaceTime", "com.apple.PhotoBooth"]),
           "av.preservesAttachedModuleWhenMixedBundlesActive")
        ok(!shouldHideAttachedAVModule(activities: [ftActivity], hiddenClientIDs: [ftActivity.id],
                                        activeAVBundles: ["com.apple.FaceTime"]),
           "av.preservesAttachedModuleWhenClientSwipeHidden")
        ok(!shouldHideAttachedAVModule(activities: [ftActivity], hiddenClientIDs: [], activeAVBundles: []),
           "av.doesNotHideWhenNoActiveAVBundles")
        let inCallActivity = ClientActivity(token: 3, pid: 12, bundleID: "com.apple.InCallService", activityID: "facetime-call",
                                            kind: "facetime-call", priority: .high, surfaces: [:], order: 0, hidesAttachedAVModule: true)
        ok(shouldHideAttachedAVModule(activities: [inCallActivity], hiddenClientIDs: [], activeAVBundles: ["com.apple.FaceTime"]),
           "av.inCallServiceHidesAttachedFaceTimeAVModule")
        ok(!shouldHideAttachedAVModule(activities: [inCallActivity], hiddenClientIDs: [],
                                        activeAVBundles: ["com.apple.FaceTime", "com.apple.PhotoBooth"]),
           "av.inCallServicePreservesMixedAVBundles")
        ok(!shouldHideAttachedAVModule(activities: [inCallActivity], hiddenClientIDs: [inCallActivity.id],
                                        activeAVBundles: ["com.apple.FaceTime"]),
           "av.inCallServicePreservesAVWhenSwipeHidden")

        let countdownRec = ClientActivity(token: 2, pid: 11, bundleID: "com.apple.screencaptureui", activityID: "sr",
                                          kind: "screenRecording", priority: .high,
                                          surfaces: [.compactTrailing: ActivitySurface(contextID: 1, width: 16, height: 34)], order: 1)
        let activeRec = ClientActivity(token: 2, pid: 11, bundleID: "com.apple.screencaptureui", activityID: "sr",
                                       kind: "screenRecording", priority: .high,
                                       surfaces: [.compactTrailing: ActivitySurface(contextID: 1, width: 0, height: 34)], order: 1)
        ok(!isCompactScreenRecordingActivity(countdownRec) && isCompactScreenRecordingActivity(activeRec),
           "recording.countdownDoesNotTriggerStopTip")
    }

    static func attributionSnapshot() {
        let app = AttributedApp(), snapshot = AttributionSnapshot()
        snapshot.cameraAttributions = NSArray(object: SensorAttribution(app))
        func read() -> [MediaAttribution] { MediaStatusMonitor.attributions(snapshot, "cameraAttributions") }
        ok(read().first?.displayName == "Localized Call", "av.localizedApplicationName")
        app.localizedDisplayName = ""
        ok(read().first?.displayName == "Executable Call", "av.executableNameFallback")
        app.localizedExecutableDisplayName = nil
        ok(read().first?.displayName == "Test Call", "av.bundleNameFallback")
        app.bundlePath = nil
        ok(read().first?.displayName == "test.call", "av.bundleIDFallback")
        app.bundleIdentifier = nil
        ok(read().count == 1 && read().first?.displayName == "Unknown application", "av.missingIdentityStillHasPrivacyAttribution")
        app.bundleIdentifier = "test.call"
        snapshot.cameraAttributions = NSSet(object: SensorAttribution(app))
        ok(read().first?.bundleID == "test.call", "av.setAttributions")
        snapshot.cameraAttributions = NSString(string: "unsupported")
        ok(read().isEmpty && MediaStatusMonitor.attributions(NSObject(), "cameraAttributions").isEmpty, "av.invalidSnapshotFailsClosed")
    }

    /// Two containers (mitosis). Primary = minimal with hasAdjunctZone: leading minimal drops its trailing extension
    /// (sub_1001fa96c `movi v3, #0` at 0x1001fabf8). Adjunct (sub_1001f7570): height = sensor, width =
    /// max(sensorH, aspect * sensorH - 2 * adjunctAspectWidthInset 8), radius h/2; placed interContainerPadding 8 past the
    /// primary. Hidden adjunct (sub_1001f79c4): size x initialScaleFactor 0.5, right edge 8 before the final left edge.
    static func split(_ g: IslandGeometry) {
        let p = g.minimal(width: 30, edge: .leading, hasAdjunct: true).shape
        ok(p.frame == CGRect(x: 892.5, y: 1039, width: 97, height: 34), "split.primaryNoTrailing \(p.frame)")
        let a = g.adjunct(after: p, content: CGSize(width: 17, height: 17))
        ok(a == IslandShape(frame: CGRect(x: 997.5, y: 1039, width: 34, height: 34), cornerRadius: 17), "split.adjunctCircle \(a)")
        ok(g.adjunct(after: p, content: CGSize(width: 60, height: 20)).frame.width == 86, "split.adjunctWide")
        let h = g.adjunctHidden(a)
        ok(h.frame == CGRect(x: 972.5, y: 1047.5, width: 17, height: 17) && h.cornerRadius == 8.5, "split.adjunctHidden \(h.frame)")
        // Expanded coverage is independent of the adjunct's hidden-to-visible motion.
        let body = IslandShape(frame: CGRect(x: 960 - 143.25, y: 1073 - 147, width: 286.5, height: 147), cornerRadius: 32)
        let vm = g.expanded(content: CGSize(width: 292, height: 86), type: nil, preference: .systemBanner).shape
        ok(body.covers(a) && vm.covers(a) && !p.covers(a), "split.covers \(vm.frame)")
        splitTimeline(g)
        // throughInert (CenterHUDPrimaryThroughInertZoneModelComponent): toInert, then fromInert once the collapse passes
        // settling.collisionProgress 0.9668 (0x100186b60); the boundary uses a normalized spring timeline.
        ok(Springs.collisionProgress == 0.9668, "through.collisionProgress")
        var boundary = Tween(0)
        boundary.set(1, response: Springs.transition.response, damping: Springs.transition.damping)
        _ = boundary.step(0.19)
        ok(boundary.value < Springs.collisionProgress, "through.progressBeforeBoundary")
        _ = boundary.step(0.01)
        ok(boundary.value >= Springs.collisionProgress, "through.boundary")

        var transition = Tween(0)
        transition.transition(to: 1)
        for _ in 0..<12 { _ = transition.step(1.0 / 60) }
        ok(near(transition.value, 0.952921011367, 1e-8) && transition.value < Springs.collisionProgress,
           "through.transitionBeforeCollision")
        _ = transition.step(1.0 / 60)
        ok(near(transition.value, 0.982030992607, 1e-8) && transition.value >= Springs.collisionProgress,
           "through.transitionAtCollision")
    }

    /// Binary hidden/visible endpoints and spring continuity (RE 22.29), sampled at 60 fps like IslandPanel.tick.
    /// A 4 pt gap is a geometric milestone, not an Apple timing measurement or a filter-disable condition.
    static func splitTimeline(_ g: IslandGeometry) {
        typealias Frame = (t: Double, p: IslandShape, a: IslandShape, apart: Bool)
        let r = Springs.transition.response, c = CGSize(width: 17, height: 17)
        let split = g.minimal(width: 30, edge: .leading, hasAdjunct: true).shape, final = g.adjunct(after: split, content: c)
        let body = g.expanded(content: CGSize(width: 286.5, height: 147), type: nil, preference: .systemBanner).shape
        func run(_ from: IslandShape, _ to: IslandShape, _ a: AdjunctMotion) -> [Frame] {
            var p = IslandAnimator(from), a = a, out: [Frame] = []
            p.setTarget(to)
            for i in 1...48 {
                let s = p.step(1.0 / 60)
                _ = a.step(1.0 / 60, primary: s, in: g)
                out.append((Double(i) / 60, s, a.shape(primary: s, in: g), a.reveal.value >= 1))
            }
            return out
        }
        func gap(_ f: Frame) -> CGFloat { f.a.frame.minX - f.p.frame.maxX }
        var steady = AdjunctMotion(dividing: nil, content: c, target: split, current: split, in: g, response: r)
        for _ in 0..<240 { _ = steady.step(1.0 / 60, primary: split, in: g) }
        ok(steady.shape(primary: split, in: g) == final, "timeline.steady")

        // Recombination follows the moving guide and shrinks while approaching the primary.
        var merging = steady
        merging.recombine(target: g.inert, current: split, in: g, response: r)
        let leg1 = run(split, g.inert, merging)
        let contact = leg1.first { gap($0) <= 4 }
        ok(contact.map { $0.a.frame.width < final.frame.width && $0.a.frame.width > final.frame.width / 2 } == true,
           "timeline.tapAdjunctContact \(String(describing: contact.map { ($0.t, $0.a.frame.width) }))")
        var boundary = Tween(0)
        boundary.transition(to: 1, response: r)
        let boundaryIndex = leg1.indices.first { _ in
            _ = boundary.step(1.0 / 60)
            return boundary.value >= Springs.collisionProgress
        }
        let leg2At = boundaryIndex.map { leg1[$0] }
        ok(leg2At.map { $0.a.frame.maxX < $0.p.frame.maxX } == true,
           "timeline.tapAdjunctNeutral \(String(describing: leg2At.map { ($0.t, $0.a.frame.maxX - $0.p.frame.maxX) }))")

        // Mitosis starts behind the edge, then reaches the visible top-aligned capsule with final gap 8.
        let leg2 = run(g.inert, body, AdjunctMotion(dividing: nil, content: c, target: body, current: g.inert, in: g, response: r))
        let off = leg2.first { gap($0) >= 4 }
        let bud = leg2[0]
        ok(abs(bud.a.frame.midY - g.sensor.midY) <= 1 && bud.a.frame.maxX - bud.p.frame.maxX <= 2,
           "timeline.budCentreRightEnd midY \(bud.a.frame.midY - g.sensor.midY) past \(bud.a.frame.maxX - bud.p.frame.maxX)")
        ok(off.map { $0.a.frame.width > final.frame.width / 2 && abs($0.a.frame.maxY - $0.p.frame.maxY) <= 2 } == true,
           "timeline.pinchTopRight \(String(describing: off.map { ($0.t, $0.a.frame.width, $0.p.frame.maxY - $0.a.frame.maxY) }))")
        ok(abs(gap(leg2.last!) - 8) < 0.05, "timeline.expandedAdjunctGap \(gap(leg2.last!))")
        // The local spring reaches the visible endpoint before settling; primary motion cannot change that milestone.
        let out = leg2.first { $0.apart }
        ok(out.map { gap($0) >= 7.9 && $0.t < 0.4 } == true && leg2.prefix { !$0.apart }.allSatisfy { gap($0) < 8 },
           "timeline.visibleEndpoint \(String(describing: out.map { ($0.t, gap($0)) }))")

        // Both minimal and expanded targets use the same local hidden-to-visible spring.
        let budding = run(g.inert, split, AdjunctMotion(dividing: nil, content: c, target: split, current: g.inert, in: g, response: r))
        let broke = budding.first { gap($0) >= 4 }
        ok(broke != nil && budding[0].a.frame.width < budding.last!.a.frame.width,
           "timeline.splitBreak \(String(describing: broke?.t))")

        // Binary 0x10010d65c: recombination targets the hidden layout even when expanded will cover the old capsule.
        var swallowed = steady
        swallowed.recombine(target: body, current: split, in: g, response: r)
        let grow = run(split, body, swallowed)
        ok(grow[0].a.frame.width < final.frame.width && grow[0].a.frame != final.frame,
           "timeline.tapPrimaryRecombines")
        ok(abs(grow.last!.a.frame.width - final.frame.width * 0.5) < 0.01,
           "timeline.recombinationHiddenScale")
        // Binary 0x100106704: a fresh mitosis starts hidden, independently of primary's current coverage.
        let emerging = AdjunctMotion(dividing: nil, content: c, target: split, current: body, in: g, response: r)
        let rawHidden = g.adjunctHidden(g.adjunct(after: body, content: c))
        let hiddenInset = CGFloat(cornerInset(8.5, radius: Double(split.cornerRadius)))
        ok(abs(emerging.shape(primary: body, in: g).frame.minX - (rawHidden.frame.minX - hiddenInset)) < 0.001,
           "timeline.hiddenContainerCornerTranslation")
        let shrink = run(body, split, emerging)
        let apart = shrink.first { gap($0) >= 4 }
        ok(emerging.shape(primary: body, in: g).frame == rawHidden.frame.offsetBy(dx: -hiddenInset, dy: 0),
           "timeline.collapseStartsHidden")
        ok(shrink[0].a.frame.width > final.frame.width * 0.5 && shrink[0].a.frame.width < final.frame.width,
           "timeline.collapseGrowsFromHalfScale")
        ok(apart != nil && apart!.p.frame.width > split.frame.width,
           "timeline.budsBeforePrimaryArrives")
        for f in shrink.prefix(10) {
            let visible = g.adjunct(after: f.p, content: c)
            let progress = (f.a.frame.width / visible.frame.width - 0.5) / 0.5
            let expectedGap = -visible.frame.width * 0.5 + (8 + visible.frame.width * 0.5) * progress - hiddenInset * (1 - progress)
            ok(abs(gap(f) - expectedGap) < 0.001, "timeline.animatedGuide.\(f.t)")
            ok(abs(f.a.frame.midY - (f.p.frame.maxY - visible.frame.height / 2)) < 0.001,
               "timeline.topAlignment.\(f.t)")
        }
        var interrupted = emerging
        _ = interrupted.step(0.05, primary: body, in: g)
        interrupted.recombine(target: body, current: body, in: g, response: r)
        let before = interrupted.reveal.spring
        let reversed = AdjunctMotion(dividing: interrupted, content: c, target: split, current: body, in: g, response: r)
        ok(reversed.reveal.value == before.value && reversed.reveal.spring.velocity == before.velocity,
           "timeline.interruptedMitosisPreservesVelocity")
        ok(reversed.shape(primary: body, in: g) == interrupted.shape(primary: body, in: g),
           "timeline.interruptedMitosisPreservesTranslation")
        ok(interrupted.recombinationProgress == 0, "timeline.recombinationStartsNewBoundary")
        _ = interrupted.step(0.05, primary: body, in: g)
        var clock = Tween(0)
        clock.transition(to: 1, response: r)
        _ = clock.step(0.05)
        ok(interrupted.recombinationProgress == clock.value, "timeline.boundaryIndependentOfGeometry")
        let square = g.expanded(content: CGSize(width: 152, height: 153), type: .square, preference: .systemBanner).shape
        ok(g.adjunct(after: square, content: c).frame.maxY == square.frame.maxY,
           "timeline.squareAdjunctUsesPrimaryTop")
        // Local spring overshoot is allowed. Moving the guide translates both endpoints without changing size or gap.
        let reached = shrink.firstIndex { gap($0) >= 7.99 }
        let shifted = IslandShape(frame: body.frame.offsetBy(dx: -6, dy: 3), cornerRadius: body.cornerRadius)
        let original = interrupted.shape(primary: body, in: g), translated = interrupted.shape(primary: shifted, in: g)
        ok(reached != nil && translated.frame == original.frame.offsetBy(dx: -6, dy: 3),
           "timeline.collapseDriftsWithPrimary")

        // Binary contentSpring has the transition parameters, not the old footage-derived 0.08 response.
        var fade = Tween(1)
        fade.set(0, response: r, damping: Springs.transition.damping)
        for _ in 0..<6 { _ = fade.step(0.01) }
        ok(abs(fade.value - 0.7100851195) < 0.000001, "timeline.mergeContentFade \(fade.value)")
    }

    /// Mitosis background (CenterHUDMultiZoneMitosisBackgroundViewsComponent, sub_1001a85c8): gaussian blur
    /// mitosis.blurRadius 6.667 then alpha threshold 0.5 over the shared black fill. A primary capsule and the adjunct
    /// circle 4 pt apart join at mid height only (FOOTAGE-MAC-PROLED 5b neck); 12 pt apart they stay apart; a straight
    /// edge stays where it was.
    static func metaball() {
        ok(Metaball.blurRadius == 6.6667 && Metaball.threshold == 0.5, "split.metaballConstants")
        let capsule = IslandShape(frame: CGRect(x: 10, y: 13, width: 50, height: 34), cornerRadius: 17)
        ok(Metaball.source(capsule, scale: 2) == IslandShape(frame: CGRect(x: 10.5, y: 13.5, width: 49, height: 33), cornerRadius: 16.5),
           "split.metaballSourceInsetOnePixel")
        let tiny = IslandShape(frame: CGRect(x: 0, y: 0, width: 0.4, height: 1), cornerRadius: 0.2)
        ok(Metaball.source(tiny, scale: 1).frame.width == 0 && Metaball.source(tiny, scale: 1).cornerRadius == 0,
           "split.metaballSourceInsetClamped")
        func alpha(gap: CGFloat, _ x: CGFloat, _ y: CGFloat) -> Double {
            let w = Int(10 + 50 + gap + 34 + 10)
            let ctx = CGContext(data: nil, width: w, height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(.black)
            ctx.addPath(CGPath(roundedRect: CGRect(x: 10, y: 13, width: 50, height: 34), cornerWidth: 17, cornerHeight: 17, transform: nil))
            ctx.addEllipse(in: CGRect(x: 60 + gap, y: 13, width: 34, height: 34))
            ctx.fillPath()
            var img = CIImage(cgImage: ctx.makeImage()!)
            for f in Metaball.filters(scale: 1) { f.setValue(img, forKey: kCIInputImageKey); img = f.outputImage! }
            var px = [UInt8](repeating: 0, count: 4)
            CIContext().render(img, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
            return Double(px[3]) / 255
        }
        ok(alpha(gap: 4, 62, 30) > 0.9, "split.metaballNeck \(alpha(gap: 4, 62, 30))")
        ok(alpha(gap: 4, 62, 15) < 0.1, "split.metaballNeckMidHeightOnly \(alpha(gap: 4, 62, 15))")
        ok(alpha(gap: 12, 66, 30) < 0.1, "split.metaballApart \(alpha(gap: 12, 66, 30))")
        ok(alpha(gap: 12, 30, 14) > 0.9 && alpha(gap: 12, 30, 11) < 0.1, "split.metaballEdgeKept")
    }

    static func privacyIndicator() {
        typealias K = PrivacyIndicatorKind
        typealias M = PrivacyIndicatorMetrics
        func rgb(_ k: K, _ dark: Bool) -> [Int] { let c = k.rgb(dark: dark); return [c.r, c.g, c.b] }
        ok(rgb(.camera, false) == [40, 205, 65] && rgb(.camera, true) == [50, 215, 75]
           && rgb(.microphone, false) == [255, 149, 0] && rgb(.microphone, true) == [255, 159, 10]
           && rgb(.screenRecording, false) == [84, 82, 204] && rgb(.screenRecording, true) == [99, 97, 241]
           && rgb(.systemAudio, false) == [175, 82, 222] && rgb(.systemAudio, true) == [191, 90, 242], "privacy.colors")
        ok(M.isSquare(.microphone, differentiateWithoutColor: true) && !M.isSquare(.microphone, differentiateWithoutColor: false)
           && !M.isSquare(.camera, differentiateWithoutColor: true), "privacy.square")
        // First entry whose density exceeds the key or lies within 0.1 of it, else the last; key = max of both axes.
        let d = [100, 110.05, 112, 116.4, 127, 128, 141.8, 150, 160, 180, 200, 250].map { M.diameter(pointsPerInch: $0) }
        ok(d == [5, 5, 5.5, 5.5, 6, 6, 7, 7, 8, 8.5, 10, 10], "privacy.diameter \(d)")
        ok(near(M.pointsPerInch(points: CGSize(width: 1920, height: 1080), millimeters: CGSize(width: 344, height: 194)), 1920 / (344 / 25.4)),
           "privacy.pointsPerInch")
        ok(M.centerOffset == 6 && M.padding == 6 && M.centerHUDRectExpansion == 4, "privacy.offsets")
        ok(K.shown(in: [.microphone, .camera]) == .camera && K.shown(in: [.systemAudio, .microphone]) == .microphone
           && K.shown(in: []) == nil, "privacy.priority")

        var g = IslandGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), scale: 1)
        let idle = g.inert, avPlain = g.minimal(width: 30, edge: .trailing)
        g.privacyIndicatorDiameter = 7
        // Centre at the CenterHUD default rect's maxX + 6, midY; that rect is the sensor widened by 4 per side.
        ok(g.privacyIndicatorCenter == CGPoint(x: 999.5, y: 1056), "privacy.center \(String(describing: g.privacyIndicatorCenter))")
        // Inert: dynamic frame inset by -(outer edge 10 + 3.5 + pad max(8, 17 + 1 - 3.5) = 15) on both sides, radius h / 2.
        ok(g.inert == IslandShape(frame: CGRect(x: 902, y: 1039, width: 116, height: 34), cornerRadius: 17), "privacy.inert \(g.inert)")
        // Trailing minimal: + privacyIndicatorPadding 6 + outer edge 13.5 on the trailing side, then balanced (0.75).
        let av = g.minimal(width: 30, edge: .trailing)
        ok(av.shape.frame == CGRect(x: 887.5, y: 1039, width: 159.5, height: 34) && av.contentX == 1009, "privacy.minimalTrailing \(av)")
        // Leading minimal with an adjunct keeps the indicator's extension (0x1001fac04) instead of 0.
        ok(g.minimal(width: 30, edge: .leading, hasAdjunct: true).shape.frame == CGRect(x: 892.5, y: 1039, width: 125.5, height: 34),
           "privacy.splitPrimary \(g.minimal(width: 30, edge: .leading, hasAdjunct: true).shape.frame)")
        // Compact (sub_1001f87e4, 0x1001f8a1c-0x1001f8a74): the trailing side adds privacyIndicatorPadding 6 + outer edge
        // 13.5 = 19.5, then balances; trailing content stays at the outer edge + pad, 6 past the dot.
        let c = g.compact(leading: 40, trailing: 40)
        ok(c.shape.frame == CGRect(x: 879.5, y: 1039, width: 177.5, height: 34) && c.trailingX == 1009,
           "privacy.compact \(c.shape.frame) \(String(describing: c.trailingX))")
        ok(c.trailingX! - (g.privacyIndicatorCenter!.x + 3.5) == M.padding, "privacy.compactClearsDot")
        // No trailing view: trailing wing uses indicatorExtension (28.5 > 0.75 x 23), giving 15 pt right cap margin.
        ok(g.compact(leading: 10, trailing: nil).shape.frame == CGRect(x: 907.5, y: 1039, width: 110.5, height: 34),
           "privacy.compactLeadingOnly \(g.compact(leading: 10, trailing: nil).shape.frame)")
        // Screen recording compact (leading 17 pt, dot 11 pt, d = 7 pt): 15 pt right cap margin (maxX 1018) matching inert.
        let rec = g.compact(leading: 17, trailing: nil)
        ok(rec.shape.frame == CGRect(x: 903.5, y: 1039, width: 114.5, height: 34) && rec.trailingX == nil,
           "privacy.compactScreenRecording \(rec)")
        let recZero = g.compact(leading: 17, trailing: 0)
        ok(recZero.shape == rec.shape && recZero.leadingX == rec.leadingX && recZero.trailingX == nil,
           "privacy.compactZeroTrailing \(recZero)")
        // FOOTAGE-MAC-PROLED 4 (2x, dot 6 pt): dot-only pill ~114 pt; camera pill grows ~47 pt right, 36-38 left, 141-145 wide.
        var f = IslandGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), scale: 2)
        f.privacyIndicatorDiameter = 6
        let cam = f.minimal(width: 20, edge: .trailing).shape.frame
        ok(f.inert.frame.width == 114 && cam.maxX - f.sensor.maxX == 47 && f.sensor.minX - cam.minX == 35.5 && cam.width == 141.5,
           "privacy.footage inert \(f.inert.frame.width) camera \(cam)")
        g.privacyIndicatorDiameter = 0
        ok(g.inert == idle && g.minimal(width: 30, edge: .trailing).shape == avPlain.shape && g.privacyIndicatorCenter == nil, "privacy.none")
        ok(M.appearDelay == 0.17 && M.appearDuration == 0.23 && M.exitHold == 0.22 && M.exitFade == 0.07, "privacy.timing")
        let api: (IslandPanel) -> (Set<PrivacyIndicatorKind>) -> Void = IslandPanel.setPrivacyIndicators
        _ = api
    }

    /// RE 22.25 (2): with the expanded primary steady (same content view) only the adjunct zone transitions, so the
    /// content keeps its container, alpha and scale; any other view (or count) runs the content choreography.
    @MainActor static func keepsContent() {
        let v = NSView(), w = NSView(), x = NSView()
        ok(keepsPresentedContent([v], shown: [v]) && keepsPresentedContent([v, x], shown: [v, x]), "content.sameViewKept")
        ok(!keepsPresentedContent([w], shown: [v]) && !keepsPresentedContent([v], shown: [v, x]) && !keepsPresentedContent([], shown: [])
           && !keepsPresentedContent([v], shown: []), "content.otherViewCrossfades")
    }

    /// Exercise the panel's real ownership and scheduling, including interrupted replacement transitions.
    @MainActor static func splitTransitions() {
        NSApplication.shared.setActivationPolicy(.accessory)
        guard let screen = NSScreen.main else { ok(false, "transition.noScreen"); return }
        func view(_ width: CGFloat = 20) -> NSView { NSView(frame: CGRect(x: 0, y: 0, width: width, height: 20)) }
        func advance(_ panel: IslandPanel, _ frames: Int = 180) {
            for _ in 0..<frames { panel.advance(dt: 1.0 / 120) }
        }
        func blobContainer(_ panel: IslandPanel) -> CALayer? {
            panel.contentView?.layer?.sublayers?.first { $0.name == "blobContainer" }
        }
        func blobPrimary(_ panel: IslandPanel) -> CALayer? {
            blobContainer(panel)?.sublayers?.first { $0.name == "blobPrimary" }
        }
        func blobAdjunct(_ panel: IslandPanel) -> CALayer? {
            blobContainer(panel)?.sublayers?.first { $0.name == "blobAdjunct" }
        }
        for expandAdjunct in [false, true] {
            for keepOther in [false, true] {
                let panel = IslandPanel(screen: screen), a = view(30), b = view(), expanded = view(286)
                let label = "transition.\(expandAdjunct ? "B" : "A").\(keepOther ? "kept" : "swallowed")"
                panel.show(.split(primary: a, adjunct: b))
                advance(panel)
                let other = expandAdjunct ? a : b
                panel.show(.expanded(expanded, size: CGSize(width: 286, height: 152), type: nil,
                                     adjunct: keepOther ? other : nil), throughInert: expandAdjunct)
                advance(panel)
                if keepOther {
                    ok(other.superview === panel.contentView && other.alphaValue > 0.99, label + ".expandedAdjunct")
                } else { ok(b.superview == nil, label + ".absorbed") }
                panel.show(.split(primary: a, adjunct: b), throughInert: expandAdjunct)
                if expandAdjunct { ok(panel.zone == .inert, label + ".throughInert") }
                else { ok(panel.zone == .minimal, label + ".direct") }
                advance(panel)
                ok(a.superview != nil && b.superview === panel.contentView && b.alphaValue > 0.99,
                   label + ".splitRestored")
                panel.close()
            }
        }

        let panel = IslandPanel(screen: screen), a = view(30), b = view(), c = view(), expanded = view(286)
        panel.show(.split(primary: a, adjunct: b)); advance(panel)
        panel.show(.expanded(expanded, size: CGSize(width: 286, height: 152), type: nil, adjunct: c))
        ok(b.superview === panel.contentView && c.superview == nil, "transition.replacementRetainsOldBeforeCollision")
        advance(panel, 12)
        ok(b.superview === panel.contentView && c.superview == nil, "transition.replacementWaitsForCollision")
        advance(panel, 18)
        ok(b.superview == nil && c.superview === panel.contentView, "transition.replacementStartsNewAfterCollision")
        advance(panel)
        panel.show(.split(primary: a, adjunct: c)); advance(panel, 1)
        ok(c.alphaValue > 0.99 && blobPrimary(panel)?.frame.width == 1 && blobAdjunct(panel)?.isHidden == true,
           "transition.steadyAdjunctDoesNotRestartMitosis")
        advance(panel)
        let d = view()
        panel.show(.split(primary: a, adjunct: d)); advance(panel, 6)
        panel.show(.split(primary: a, adjunct: c)); advance(panel)
        ok(c.superview === panel.contentView && d.superview == nil, "transition.cancelReplacementKeepsCurrent")
        panel.show(.split(primary: a, adjunct: d)); advance(panel, 6)
        panel.show(.minimal(a)); advance(panel)
        ok(c.superview == nil && d.superview == nil, "transition.hideCancelsQueuedMitosis")
        panel.close()

        let restoring = IslandPanel(screen: screen), primary = view(30), adjunct = view()
        restoring.show(.split(primary: primary, adjunct: adjunct))
        advance(restoring, 1)
        let contentBlur = (adjunct.layer?.filters?.first as? CIFilter)?.value(forKey: "inputRadius") as? Double
        ok(contentBlur.map { $0 > 15 && $0 < 16.666 } == true,
           "transition.adjunctUsesContentBlurRadius")
        let shape = restoring.currentShape.frame.offsetBy(dx: -restoring.frame.minX, dy: -restoring.frame.minY)
        let sharpFill = restoring.contentView?.layer?.sublayers?.first { $0.name == "primaryBackground" }
        ok(sharpFill.map {
            type(of: $0) == CALayer.self && $0.filters == nil && $0.backgroundColor?.alpha == 1
                && $0.cornerCurve == islandCornerCurve && !$0.isHidden
                && $0.frame.contains(CGPoint(x: shape.midX, y: shape.maxY - 0.25))
        } == true,
           "transition.metaballKeepsUnfilteredSilhouette")
        advance(restoring, 17)
        let keyLine = restoring.contentView?.layer?.sublayers?.first { $0.name == "keyLineGroup" }
        ok(keyLine.map { $0.opacity > 0 } == true, "transition.keyLineRestoredBeforeSpringSettles")
        advance(restoring, 14)
        ok(blobPrimary(restoring).map { $0.frame.width > 1 } == true && blobAdjunct(restoring)?.isHidden == false,
           "transition.metaballPersistsPastFirstSpringOvershoot")
        ok(adjunct.layer.map { abs($0.affineTransform().a - 1) > 0.0001 } == true,
           "transition.adjunctContentScalesWithContainer")
        advance(restoring)
        restoring.show(.expanded(view(286), size: CGSize(width: 286, height: 152), type: nil))
        advance(restoring, 6)
        ok(abs(adjunct.alphaValue - 0.7805410188) < 0.000001,
           "transition.recombinationUsesContentSpring")
        restoring.show(.minimal(adjunct))
        ok(adjunct.layer?.affineTransform() == .identity, "transition.adjunctToPrimaryClearsTransform")
        restoring.close()
    }

    @MainActor static func splitHoverMetaball() {
        NSApplication.shared.setActivationPolicy(.accessory)
        guard let screen = NSScreen.main else { ok(false, "transition.hoverNoScreen"); return }
        func view(_ width: CGFloat = 20) -> NSView { NSView(frame: CGRect(x: 0, y: 0, width: width, height: 20)) }
        func fillRects(_ panel: IslandPanel) -> [CGRect] {
            let subs = panel.contentView?.layer?.sublayers ?? []
            return subs.filter { ($0.name == "primaryBackground" || $0.name == "adjunctBackground") && !$0.isHidden }
                .map(\.frame)
                .sorted { $0.minX < $1.minX }
        }
        func blobRects(_ panel: IslandPanel) -> [CGRect] {
            let subs = panel.contentView?.layer?.sublayers?.first { $0.name == "blobContainer" }?.sublayers ?? []
            return subs.filter { ($0.name == "blobPrimary" || $0.name == "blobAdjunct") && !$0.isHidden && $0.frame.width > 1 }
                .map(\.frame)
        }
        func movePointer(_ panel: IslandPanel, localPoint: CGPoint) {
            guard let ev = NSEvent.mouseEvent(with: .mouseMoved, location: localPoint, modifierFlags: [],
                                              timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                              eventNumber: 0, clickCount: 0, pressure: 0) else { return }
            panel.contentView?.mouseMoved(with: ev)
        }

        let panel = IslandPanel(screen: screen), primary = view(30), adjunct = view(), expanded = view(286)
        panel.show(.split(primary: primary, adjunct: adjunct))
        for _ in 0..<180 { panel.advance(dt: 1.0 / 60) }
        let restRects = fillRects(panel)
        guard restRects.count == 2 else { ok(false, "transition.hoverRestRects"); panel.close(); return }
        let restPrimary = restRects[0], restAdj = restRects[1]

        // Cycle 1: expanded -> split while hovering primary must keep >= 8 pt settled clearance and not re-bridge.
        panel.show(.expanded(expanded, size: CGSize(width: 286, height: 152), type: nil))
        for _ in 0..<120 { panel.advance(dt: 1.0 / 60) }
        movePointer(panel, localPoint: CGPoint(x: restPrimary.midX + 18, y: restPrimary.midY))
        panel.show(.split(primary: primary, adjunct: adjunct))
        var cleared = false, rebridged = false, gapAtLastBlob: CGFloat = 0
        for _ in 0..<60 {
            panel.advance(dt: 1.0 / 60)
            let fr = fillRects(panel)
            let br = blobRects(panel)
            guard fr.count == 2 else { continue }
            let gap = fr[1].minX - fr[0].maxX
            if gap >= 5.5 { cleared = true } else if cleared && br.count == 2 { rebridged = true }
            if br.count == 2 { gapAtLastBlob = gap }
        }
        let pRects = fillRects(panel)
        ok(cleared && !rebridged && gapAtLastBlob >= 7.5 && pRects.count == 2 && pRects[0].width > restPrimary.width + 2,
           "transition.hoverPrimaryKeepsClearGap (gapLastBlob=\(gapAtLastBlob), w=\(pRects.first?.width ?? 0))")

        // Cycle 2: throughInert expanded -> split while hovering adjunct must hover adjunct only, without primary bridging into it.
        panel.show(.expanded(expanded, size: CGSize(width: 286, height: 152), type: nil), throughInert: true)
        for _ in 0..<120 { panel.advance(dt: 1.0 / 60) }
        movePointer(panel, localPoint: CGPoint(x: restAdj.midX, y: restAdj.midY))
        panel.show(.split(primary: primary, adjunct: adjunct), throughInert: true)
        var inertHovered = false, adjCleared = false, adjRebridged = false, adjGapAtLastBlob: CGFloat = 0
        for _ in 0..<75 {
            panel.advance(dt: 1.0 / 60)
            if panel.zone == .inert && panel.displayedShape.frame.width > panel.currentShape.frame.width + 0.01 {
                inertHovered = true
            }
            let fr = fillRects(panel)
            let br = blobRects(panel)
            guard panel.zone == .minimal, fr.count == 2 else { continue }
            let gap = fr[1].minX - fr[0].maxX
            if gap >= 5.5 { adjCleared = true } else if adjCleared && br.count == 2 { adjRebridged = true }
            if br.count == 2 { adjGapAtLastBlob = gap }
        }
        let aRects = fillRects(panel)
        ok(!inertHovered && adjCleared && !adjRebridged && adjGapAtLastBlob >= 6.5
           && aRects.count == 2 && near(Double(aRects[0].width), Double(restPrimary.width), 0.2)
           && aRects[1].width > restAdj.width + 0.5,
           "transition.hoverAdjunctIsolatedAndClear (gapLastBlob=\(adjGapAtLastBlob), pW=\(aRects.first?.width ?? 0), aW=\(aRects.last?.width ?? 0))")

        // Stationary pointer left outside both split capsules clears hover after collapse.
        panel.show(.expanded(expanded, size: CGSize(width: 286, height: 152), type: nil))
        for _ in 0..<120 { panel.advance(dt: 1.0 / 60) }
        movePointer(panel, localPoint: CGPoint(x: restAdj.maxX + 25, y: restAdj.midY))
        panel.show(.split(primary: primary, adjunct: adjunct))
        for _ in 0..<90 { panel.advance(dt: 1.0 / 60) }
        let outRects = fillRects(panel)
        ok(outRects.count == 2 && near(Double(outRects[0].width), Double(restPrimary.width), 0.1)
           && near(Double(outRects[1].width), Double(restAdj.width), 0.1),
           "transition.outsidePointerClearsHoverOnSplit")
        panel.close()
    }

    @MainActor static func privacyDotLayer() {
        let l = CALayer()
        PrivacyIndicatorMetrics.style(l, kind: .microphone, diameter: 7, dark: true, differentiateWithoutColor: false)
        let c = l.backgroundColor.flatMap { NSColor(cgColor: $0)?.usingColorSpace(.sRGB) }
        ok(l.bounds.size == CGSize(width: 7, height: 7) && l.cornerRadius == 3.5
           && c.map { near($0.redComponent, 1) && near($0.greenComponent, 159.0 / 255) && near($0.blueComponent, 10.0 / 255) } ?? false,
           "privacy.layer")
        PrivacyIndicatorMetrics.style(l, kind: .microphone, diameter: 7, dark: true, differentiateWithoutColor: true)
        ok(l.cornerRadius == 0, "privacy.layerSquare")

        NSApplication.shared.setActivationPolicy(.accessory)
        if let screen = NSScreen.main {
            let panel = IslandPanel(screen: screen)
            panel.setPrivacyIndicators([.camera])
            let opaque = NSView(frame: CGRect(x: 0, y: 0, width: 320, height: 362))
            opaque.wantsLayer = true
            opaque.layer?.backgroundColor = NSColor.black.cgColor
            panel.show(.expanded(opaque, size: opaque.frame.size, type: nil, shape: .liveActivity))
            let root = panel.contentView!
            root.layoutSubtreeIfNeeded()
            let dot = root.layer?.sublayers?.first { layer in
                guard let color = layer.backgroundColor.flatMap({ NSColor(cgColor: $0)?.usingColorSpace(.sRGB) }) else { return false }
                return layer.bounds.width > 0 && layer.bounds.width <= 12 && color.greenComponent > color.redComponent
            }
            let contentDepth = root.subviews.compactMap { $0.layer?.zPosition }.max() ?? 0
            ok(dot != nil && dot!.zPosition > contentDepth,
               "privacy.cameraAboveOpaqueExpandedContent")
            panel.close()

            let animPanel = IslandPanel(screen: screen)
            let savedAppearance = NSApp.appearance
            NSApp.appearance = NSAppearance(named: .aqua)
            animPanel.setPrivacyIndicators([.microphone])
            let privacyLayer = animPanel.contentView?.layer?.sublayers?.last
            let hadFade = privacyLayer?.animation(forKey: "fade") != nil
            animPanel.setPrivacyIndicators([.camera])
            let keptFade = privacyLayer?.animation(forKey: "fade") != nil
            let lightRGB = PrivacyIndicatorKind.camera.rgb(dark: false)
            let lightColor = privacyLayer?.backgroundColor.flatMap { NSColor(cgColor: $0)?.usingColorSpace(.sRGB) }
            let isLightGreen = lightColor.map {
                abs($0.redComponent - CGFloat(lightRGB.r) / 255) < 0.02
                && abs($0.greenComponent - CGFloat(lightRGB.g) / 255) < 0.02
            } ?? false
            NSApp.appearance = NSAppearance(named: .darkAqua)
            let darkRGB = PrivacyIndicatorKind.camera.rgb(dark: true)
            let darkColor = privacyLayer?.backgroundColor.flatMap { NSColor(cgColor: $0)?.usingColorSpace(.sRGB) }
            let isDarkGreen = darkColor.map {
                abs($0.redComponent - CGFloat(darkRGB.r) / 255) < 0.02
                && abs($0.greenComponent - CGFloat(darkRGB.g) / 255) < 0.02
            } ?? false
            let stillHasFade = privacyLayer?.animation(forKey: "fade") != nil
            NSApp.appearance = savedAppearance
            ok(hadFade && keptFade, "privacy.updatePreservesFadeInAnimation")
            ok(isLightGreen && isDarkGreen && stillHasFade, "privacy.appearanceChangeRefreshesDotWithoutCancellingFade")
            animPanel.close()
        } else { ok(false, "privacy.cameraAboveOpaqueExpandedContent.noScreen") }
    }

    @MainActor static func renders() {
        func image<V: View>(_ v: V, scale: CGFloat = 1) -> CGImage? {
            let r = ImageRenderer(content: v)
            r.scale = scale
            return r.cgImage
        }
        func pixel(_ i: CGImage?, _ x: Double, _ y: Double) -> (Double, Double, Double, Double)? {
            guard let i, let c = NSBitmapImageRep(cgImage: i).colorAt(x: Int(x), y: Int(y))?.usingColorSpace(.sRGB) else { return nil }
            return (Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent), Double(c.alphaComponent))
        }
        func size(_ i: CGImage?) -> String { i.map { "\($0.width)x\($0.height)" } ?? "nil" }

        let dot = image(ScreenRecordingDot(animates: false), scale: 4)
        ok(size(dot) == "68x68", "render.dotFrame (\(size(dot)))")
        let centre = pixel(dot, 34, 34), corner = pixel(dot, 2, 2)
        ok(centre.map { $0.0 > 0.9 && $0.1 < 0.4 && $0.3 > 0.9 } ?? false, "render.dotRed \(String(describing: centre))")
        ok(corner.map { $0.3 < 0.05 } ?? false, "render.dotClearOutside \(String(describing: corner))")

        let av = image(AVModuleMinimal(current: .mic).background(Color.black), scale: 4)
        let hasOrange = av.map { img -> Bool in
            for y in stride(from: 0, to: img.height, by: 2) { for x in stride(from: 0, to: img.width, by: 2) {
                if let p = pixel(img, Double(x), Double(y)), p.0 > 0.9, p.1 > 0.45, p.1 < 0.75, p.2 < 0.2 { return true }
            } }
            return false
        } ?? false
        ok(hasOrange, "render.avMicOrange")

        let model = AVPanelModel()
        model.previewsEnabled = false
        let app = AVAppState(id: "test.camera", name: "Camera Test", cameras: [],
                             microphone: AVMicrophoneState(modes: [.standard, .voiceIsolation, .wideSpectrum], unsupported: [.wideSpectrum], selected: .standard), usesMicrophone: true)
        model.update([app])
        let expanded = image(AVModuleExpanded(model: model, obstructionHeight: 34).background(Color.black), scale: 2)
        ok(expanded?.width == Int(AVModuleMetrics.width * 2) && (expanded?.height ?? 0) > 68, "render.avExpandedSize")
        ok(AVModuleMetrics.width >= 285 && AVModuleMetrics.width <= 408, "av.expandedFitsObstruction")
        model.update([app, AVAppState(id: "test.second", name: "Second App", cameras: [], microphone: nil, usesMicrophone: true)])
        ok(model.presentation.applications.count == 2 && model.presentation.selectedAppID == app.id, "av.expandedSwitchesApps")
        if let path = ProcessInfo.processInfo.environment["GG_AV_PREVIEW"], let expanded {
            try? NSBitmapImageRep(cgImage: expanded).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }

        // Screen recording expanded: 260 x 60 with a 34 pt obstruction; red square in the ring centre, white ring.
        let sr = image(ScreenRecordingExpanded(startDate: Date(), obstructionHeight: 34).background(Color.black), scale: 2)
        ok(size(sr) == "520x120", "render.recordingExpanded (\(size(sr)))")
        let sq = pixel(sr, 230 * 2, 30 * 2), rim = pixel(sr, 230 * 2, 10 * 2)   // ring stroke centred on y = 10
        ok(sq.map { $0.0 > 0.9 && $0.1 < 0.4 } ?? false, "render.recordingStopRed \(String(describing: sq))")
        ok(rim.map { $0.0 > 0.8 && $0.1 > 0.8 && $0.2 > 0.8 } ?? false, "render.recordingStopRing \(String(describing: rim))")
        // Red 11 pt dot leading the duration line: centre x = 26 + 5.5, centred on the text (baseline at h / 2 = 30).
        // The renderer may capture the flash at opacity 0.6, so only the hue is checked.
        let dotHit = sr.map { img -> Bool in
            for y in stride(from: 20.0, through: 30, by: 0.5) {
                if let p = pixel(img, 31.5 * 2, y * 2), p.0 > 0.5, p.1 < 0.25, p.2 < 0.25 { return true }
            }
            return false
        } ?? false
        ok(dotHit, "render.recordingDurationDot")
        // Label cap top at textTop = 35.5: white ink in rows 36...44 under the first letters, none in rows 0...15.
        func whiteInk(_ rows: StrideThrough<Double>) -> Bool {
            sr.map { img in rows.contains { y in stride(from: 26.0, through: 60, by: 0.5).contains { x in
                pixel(img, x * 2, y * 2).map { $0.0 > 0.8 && $0.1 > 0.8 && $0.2 > 0.8 } ?? false
            } } } ?? false
        }
        ok(whiteInk(stride(from: 36, through: 44, by: 0.5)) && !whiteInk(stride(from: 0, through: 15, by: 0.5)), "render.recordingLabelTop")
        // Even inside a light-mode ancestor, ScreenRecordingExpanded forces dark mode so .primary renders as soft white
        // (~0.85, neither pure white 1.0 nor dark-on-dark black).
        let srLight = image(ScreenRecordingExpanded(startDate: Date(), obstructionHeight: 34.5)
            .background(Color.black).environment(\.colorScheme, .light), scale: 2)
        let primaryInk = srLight.map { img in
            stride(from: 36.0, through: 44.0, by: 0.5).contains { y in
                stride(from: 26.0, through: 60.0, by: 0.5).contains { x in
                    pixel(img, x * 2, y * 2).map {
                        $0.0 > 0.75 && $0.0 < 0.96 && $0.1 > 0.75 && $0.1 < 0.96 && $0.2 > 0.75 && $0.2 < 0.96
                    } ?? false
                }
            }
        } ?? false
        ok(primaryInk, "render.recordingLabelPrimaryDarkInLightHost")
    }
}
