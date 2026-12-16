// Maintained tests for the native AV snapshot boundary and 27.3 presentation state.
import AppKit
import Foundation
import os
import SwiftUI
import ScreenCaptureKit

private var failures = 0
private func check(_ value: Bool, _ name: String) {
    print("\(value ? "OK  " : "FAIL") avNative.\(name)")
    if !value { failures += 1 }
}

private struct BundleIdentity: CustomStringConvertible { var rawValue: String; var description: String { rawValue } }
private enum NativeMode { case standard, voiceIsolation, wideSpectrum }
private enum NativeEffect: CustomStringConvertible {
    case portrait, gestures, backgroundReplacement
    var description: String {
        switch self {
        case .portrait: return "portrait"
        case .gestures: return "gestures"
        case .backgroundReplacement: return "background"
        }
    }
}
private struct NativeIntensity {
    var current = 0.5
    var min = 0.0
    var max = 1.0
}
private struct NativeMic {
    var modes = [NativeMode.standard, .voiceIsolation, .wideSpectrum]
    var unsupportedModes: [Unsupported] = [.init(micMode: .wideSpectrum)]
    var activeMode = NativeMode.voiceIsolation
    struct Unsupported { var micMode: NativeMode }
}
private struct NativeAppEffects {
    var bundleIDs: Set<String> = ["com.apple.FaceTime"]
    var enabledEffects: Set<NativeEffect> = [.portrait]
    var unavailableEffects: Set<NativeEffect> = [.gestures]
    var effectIntensities: [NativeEffect: NativeIntensity] = [.portrait: NativeIntensity()]
}
private struct NativeCamera {
    var id = "camera-1"
    var name = "USB Camera"
    var aspectRatio: CGFloat? = 16 / 9
    var supportedEffects: [NativeEffect] = [.portrait, .gestures]
    var adjustableEffects: [NativeEffect] = [.portrait]
    var appEffects = [NativeAppEffects()]
}
private struct NativeApp {
    var bundleID = BundleIdentity(rawValue: "com.apple.FaceTime")
    var displayName: String? = "FaceTime"
    var cameras = [NativeCamera()]
    var frameSenders = ["camera-1": "sender-1"]
    var microphone: NativeMic? = NativeMic()
    var sharedContentStreams: [NativeSharedStream] = []
    var isSharingViaLegacyAPI = false
    var pickerInfo: NativePickerInfo? = NativePickerInfo()
}
private struct NativePickerInfo { var picker = NativePicker() }
private struct NativePicker {
    var defaultConfiguration = NativePickerConfiguration()
    var customConfigurations: [Int: NativePickerConfiguration] = [:]
}
private struct NativePickerConfiguration {
    var allowsRepicking = true
    var allowedModes = SCContentSharingPickerMode.singleDisplay
}
private struct NativeSharedStream {
    var id = 42
    var frameworkID = "stream-42"
    var bundleID = BundleIdentity(rawValue: "com.apple.FaceTime")
    var aspectRatio: CGFloat = 16 / 9
    var selection: NativeSelection? = .display(7)
}
private enum NativeSelection { case display(UInt32), window(UInt32), windows([UInt32], UInt32) }
private struct NativeSensor {
    var bundleIdentifier: String? = "com.apple.FaceTime"
    var displayName = "FaceTime"
    var sensorIdentifiers: Set<String>? = ["camera-1"]
}
private final class RawSharedStream: NSObject {
    @objc var streamID: NSString = "stream-42"
    @objc var bundleID: NSString = "com.apple.FaceTime"
    @objc var mainAppBundleID: NSString = "com.apple.FaceTime"
    @objc var captureID: UInt32 = 42
    @objc var canReplace: CChar = 1
    @objc var canAdd: CChar = 0
}

@main enum AVNativeTests {
    static func main() {
        let decoded = NativeAVSnapshot.decodeApplications([NativeApp()])
        check(decoded.count == 1 && decoded[0].id == "com.apple.FaceTime" && decoded[0].name == "FaceTime", "usesNativeAppIdentity")
        check(decoded.first?.cameras.first?.name == "USB Camera" && decoded.first?.cameras.first?.frameSenderID == "sender-1", "matchesCameraToSender")
        check(decoded.first?.microphone?.selected == .voiceIsolation, "decodesActiveMicMode")
        check(decoded.first?.microphone?.unsupported == [.wideSpectrum], "preservesUnsupportedMode")
        check(decoded.first?.cameras.first?.effects.map(\.effect) == [.portrait, .gestures], "onlySupportedVideoEffects")
        check(decoded.first?.cameras.first?.effects.first?.enabled == true && decoded.first?.cameras.first?.effects.last?.available == false,
              "preservesPerAppEffectState")
        var backgroundCamera = NativeCamera()
        backgroundCamera.supportedEffects = [.backgroundReplacement]
        var backgroundEffects = NativeAppEffects()
        backgroundEffects.enabledEffects = [.backgroundReplacement]
        backgroundCamera.appEffects = [backgroundEffects]
        let background = NativeAVSnapshot.decodeCamera(backgroundCamera, bundleID: "com.apple.FaceTime", senders: [:])?.effects.first
        check(background?.effect == .backgroundReplacement && background?.enabled == true,
              "nativeBackgroundDescriptionResolvesEffect")
        check(NativeAVSnapshot.decodeApplications([NSObject()]).isEmpty, "invalidSchemaFailsClosed")
        var stopped = NativeApp()
        stopped.cameras = []
        stopped.microphone = nil
        check(NativeAVSnapshot.decodeApplications([stopped]).isEmpty, "stoppedCaptureRemovesApplication")
        var sharing = stopped
        sharing.sharedContentStreams = [NativeSharedStream()]
        check(NativeAVSnapshot.decodeApplications([sharing]).count == 1, "screenSharingWithoutCameraOrMicRemainsDisplayable")
        let shared = NativeAVSnapshot.decodeApplications([sharing])
        let rawStream = RawSharedStream()
        check(AVScreenSharingControls.match(shared[0].streams[0], in: [rawStream]) === rawStream, "streamActionMatchesExactNativeIdentity")
        rawStream.bundleID = "com.example.CaptureHelper.pid.123"
        check(AVScreenSharingControls.match(shared[0].streams[0], in: [rawStream]) === rawStream, "helperStreamUsesMainApplicationIdentity")
        let merged = AVScreenSharingControls.refresh(shared, streams: [rawStream])
        check(merged.count == 1 && merged[0].id == "com.apple.FaceTime" && merged[0].streams.count == 1 && !merged[0].streams[0].actions.isEmpty,
              "helperStreamEnrichesMainAppWithoutDuplicateTab")
        let sharingOnly = AVScreenSharingControls.refresh([], streams: [rawStream])
        check(sharingOnly.count == 1 && sharingOnly[0].id == "com.apple.FaceTime" && sharingOnly[0].streams[0].bundleID == "com.apple.FaceTime",
              "sharingOnlyHelperUsesMainAppTab")
        rawStream.bundleID = "com.apple.FaceTime"
        rawStream.streamID = "another-stream"
        check(AVScreenSharingControls.match(shared[0].streams[0], in: [rawStream]) == nil, "staleStreamIdentityCannotTargetReplacement")
        rawStream.streamID = "stream-42"
        rawStream.mainAppBundleID = "com.other.app"
        check(AVScreenSharingControls.match(shared[0].streams[0], in: [rawStream]) == nil, "streamActionRejectsOtherApp")
        rawStream.mainAppBundleID = ""
        check(AVScreenSharingControls.match(shared[0].streams[0], in: [rawStream]) == nil, "missingMainApplicationIdentityFailsClosed")
        check(AVScreenSharingControls.refresh([], streams: [rawStream]).isEmpty, "missingMainAppDoesNotCreateHelperTab")
        rawStream.mainAppBundleID = "com.apple.FaceTime"
        check(AVScreenSharingControls.hasActiveSharing(streams: [rawStream], legacyBundleIDs: []), "hasActiveSharingDetectsNativeStream")
        check(AVScreenSharingControls.hasActiveSharing(streams: [], legacyBundleIDs: ["us.zoom.xos"]), "hasActiveSharingDetectsLegacyStream")
        rawStream.mainAppBundleID = "com.apple.screencaptureui"
        check(!AVScreenSharingControls.hasActiveSharing(streams: [rawStream], legacyBundleIDs: []), "hasActiveSharingIgnoresScreenCaptureUI")
        rawStream.mainAppBundleID = "com.apple.FaceTime"
        check(AVScreenSharingControls.match(shared[0].streams[0], in: [rawStream, rawStream]) == nil, "ambiguousNativeStreamFailsClosed")
        rawStream.canReplace = 0
        check(AVScreenSharingControls.actions(shared[0].streams[0], raw: rawStream) == [.stop], "nativeCapabilitiesRemoveUnsupportedActions")
        check(shared.first?.streams.first?.actions == [.stop, .change], "displayRepickingUsesAllowedModes")
        sharing.pickerInfo?.picker.defaultConfiguration.allowedModes = .multipleWindows
        check(NativeAVSnapshot.decodeApplications([sharing]).first?.streams.first?.actions == [.stop], "displayCannotRepickWithWindowOnlyPicker")
        sharing.sharedContentStreams[0].selection = .windows([3, 4], 7)
        check(NativeAVSnapshot.decodeApplications([sharing]).first?.streams.first?.actions == [.stop, .addWindows], "windowsUseAddAction")
        sharing.pickerInfo?.picker.customConfigurations[42] = NativePickerConfiguration(allowsRepicking: false)
        check(NativeAVSnapshot.decodeApplications([sharing]).first?.streams.first?.actions == [.stop], "perStreamConfigurationOverridesDefault")
        sharing.sharedContentStreams[0].id = -42
        check(NativeAVSnapshot.decodeApplications([sharing]).count == 1, "signedNativeStreamIdentityRemainsDisplayable")
        var wrongStreamOwner = NativeSharedStream()
        wrongStreamOwner.bundleID = BundleIdentity(rawValue: "com.other.app")
        sharing.sharedContentStreams = [wrongStreamOwner]
        check(NativeAVSnapshot.decodeApplications([sharing]).isEmpty, "sharedStreamRejectsDifferentOwner")
        var streamPresentation = AVPresentation()
        streamPresentation.update(shared)
        check(streamPresentation.selectedStream?.id == "stream-42", "selectsFirstSharedStream")
        var twoStreams = shared
        var another = twoStreams[0].streams[0]
        another.id = "stream-43"
        another.nativeID = 43
        twoStreams[0].streams.append(another)
        streamPresentation.update(twoStreams)
        streamPresentation.selectStream("stream-43")
        streamPresentation.update(twoStreams)
        check(streamPresentation.selectedStream?.id == "stream-43", "refreshPreservesSelectedSharedStream")
        streamPresentation.update(shared)
        check(streamPresentation.selectedStream?.id == "stream-42", "removedStreamSelectsRemainingStream")
        let sharingPanel = AVPanelModel()
        sharingPanel.update(shared)
        var streamCalls: [(AVStreamAction, String)] = []
        sharingPanel.streamAction = { action, stream in streamCalls.append((action, stream.id)); return true }
        sharingPanel.activate(.streamAction("stream-42", .stop))
        check(streamCalls.count == 1 && streamCalls[0].0 == .stop && streamCalls[0].1 == "stream-42", "streamActionUsesSelectedNativeStream")
        sharingPanel.activate(.streamAction("stream-42", .addWindows))
        sharingPanel.activate(.streamAction("removed-stream", .stop))
        sharingPanel.update([])
        sharingPanel.activate(.streamAction("stream-42", .stop))
        check(streamCalls.count == 1, "unsupportedOrRemovedStreamCannotInvokeSystem")
        sharing.sharedContentStreams = []
        sharing.isSharingViaLegacyAPI = true
        check(NativeAVSnapshot.decodeApplications([sharing]).count == 1, "legacyScreenSharingRemainsAttributed")
        var presentation = AVPresentation()
        presentation.update(decoded)
        check(presentation.selectedAppID == "com.apple.FaceTime" && presentation.selectedTab == .videoEffects, "selectsActiveAppAndVideoTab")
        presentation.selectTab(.microphone)
        presentation.update(decoded)
        check(presentation.selectedTab == .microphone, "refreshPreservesUserTab")
        presentation.update([])
        check(presentation.selectedAppID == nil && presentation.selectedTab == nil, "clearsSelectionWhenCaptureStops")
        check(AVMicrophoneMode.voiceIsolation.rawValue == 2 && AVMicrophoneMode.wideSpectrum.rawValue == 1, "nativeModeWireValues")
        let fallback = NativeAVSnapshot.addingSensors([], cameras: [NativeCamera()], cameraAttributions: [NativeSensor()], microphoneAttributions: [])
        check(fallback.first?.id == "com.apple.FaceTime" && fallback.first?.cameras.first?.id == "camera-1", "sensorControllerResolvesDaemonAttribution")
        var secondCamera = NativeCamera()
        secondCamera.id = "camera-2"
        var activeSensor = NativeSensor()
        activeSensor.sensorIdentifiers = [secondCamera.id]
        let activeCamera = NativeAVSnapshot.addingSensors([], cameras: [NativeCamera(), secondCamera], cameraAttributions: [activeSensor], microphoneAttributions: [])
        check(activeCamera.first?.cameras.map(\.id) == [secondCamera.id], "sensorCameraIDExcludesStaleAppEffectState")
        check(presentation.detailsVisible == false, "stoppedCaptureHidesDetails")
        presentation.update(decoded)
        check(!presentation.detailsVisible, "cameraPreviewStartsWithDetailsHidden")
        presentation.toggleDetails()
        check(presentation.detailsVisible, "cameraDetailsCanExpand")
        presentation.toggleDetails()
        var microphoneOnly = decoded[0]
        microphoneOnly.cameras = []
        presentation.update([microphoneOnly])
        check(presentation.detailsVisible && presentation.selectedTab == .microphone, "cameraStopsRevealsRemainingMicrophoneControls")
        presentation.update(decoded)
        let own = AVPreviewEndpoint(id: "sender-1", cameraID: "camera-1", bundleIDs: ["com.apple.FaceTime"])
        let other = AVPreviewEndpoint(id: "sender-2", cameraID: "camera-1", bundleIDs: ["test.other"])
        check(AVPreviewEndpoint.match([other, own], camera: decoded[0].cameras[0], bundleID: decoded[0].id)?.id == own.id, "previewMatchesExactSenderAndOwner")
        check(AVPreviewEndpoint.match([other], camera: decoded[0].cameras[0], bundleID: decoded[0].id) == nil, "previewRejectsOtherApp")
        let wrongOwner = AVPreviewEndpoint(id: "sender-1", cameraID: "camera-1", bundleIDs: ["test.other"])
        check(AVPreviewEndpoint.match([wrongOwner], camera: decoded[0].cameras[0], bundleID: decoded[0].id) == nil, "previewRejectsSenderWithWrongOwner")
        var noSender = decoded[0].cameras[0]
        noSender.frameSenderID = nil
        check(AVPreviewEndpoint.match([own], camera: noSender, bundleID: decoded[0].id)?.id == own.id, "previewFallbackRequiresCameraAndOwner")
        noSender.capturePIDs = [670]
        let daemon = AVPreviewEndpoint(id: "daemon", cameraID: "camera-1", bundleIDs: [], pids: [670])
        check(AVPreviewEndpoint.match([daemon], camera: noSender, bundleID: decoded[0].id) != nil, "previewMatchesNativeSensorDaemonPID")
        check(AVPreviewEndpoint.match([own, daemon], camera: noSender, bundleID: decoded[0].id) == nil, "ambiguousPreviewFailsClosed")
        check(NativeAVSnapshot.decodeApplications(NativeAVSnapshot.values(["a": NativeApp()])).count == 1, "decodesNativeDictionaryValues")
        MainActor.assumeIsolated {
            let model = AVPanelModel()
            model.previewsEnabled = false
            model.update(decoded)
            var changes: [AVMicrophoneMode] = []
            model.setMicrophone = { mode, id in
                if id == "com.apple.FaceTime" { changes.append(mode) }
                return true
            }
            model.activate(.microphone(.wideSpectrum))
            check(changes.isEmpty, "unsupportedModeDoesNotCallSystem")
            model.activate(.microphone(.standard))
            check(changes == [.standard], "microphoneActionUsesSelectedApp")
            var effects: [AVVideoEffect] = []
            model.setEffect = { effect, enabled, id in
                if id == "com.apple.FaceTime" && !enabled { effects.append(effect) }
                return true
            }
            model.activate(.effect("camera-1", .gestures))
            check(effects.isEmpty, "unavailableEffectDoesNotCallSystem")
            model.activate(.effect("camera-1", .portrait))
            check(effects == [.portrait], "effectActionUsesSelectedAppState")
            model.activate(.details)
            check(model.presentation.detailsVisible, "detailsToggleDoesNotCollapseIsland")
            model.controlFrames = [.microphone(.standard): CGRect(x: 14, y: 80, width: 250, height: 26)]
            check(model.hit(CGPoint(x: 30, y: 90)) == .microphone(.standard) && model.hit(.zero) == nil, "hostRoutesOnlyMeasuredControlRegion")
            let intensity = AVControl.intensity("camera-1", .portrait)
            model.controlFrames = [intensity: CGRect(x: 14, y: 80, width: 200, height: 26)]
            var intensities: [Double] = []
            model.setIntensity = { effect, value, id in
                if effect == .portrait && id == "com.apple.FaceTime" { intensities.append(value) }
                return true
            }
            check(model.beginPointer(at: CGPoint(x: 114, y: 90)), "sliderPointerStarts")
            model.controlFrames = [:]
            check(model.dragPointer(to: CGPoint(x: 164, y: 90), ended: true) && intensities == [0.5, 0.75],
                  "sliderKeepsMeasuredFrameAcrossNativeRefresh")
            check(!model.dragPointer(to: CGPoint(x: 214, y: 90), ended: true), "sliderReleasesPointerAtEnd")
            model.controlFrames = [intensity: CGRect(x: 14, y: 80, width: 200, height: 26)]
            _ = model.beginPointer(at: CGPoint(x: 114, y: 90))
            model.cancelPointer()
            check(!model.dragPointer(to: CGPoint(x: 164, y: 90), ended: false), "collapseCancelsSliderGesture")
            model.controlFrames = [intensity: CGRect(x: 14, y: 80, width: 200, height: 26)]
            _ = model.beginPointer(at: CGPoint(x: 114, y: 90))
            var another = decoded[0]
            another.id = "test.another.camera.client"
            model.update([another])
            check(!model.dragPointer(to: CGPoint(x: 164, y: 90), ended: true), "switchingAppCancelsSharedCameraDrag")
            var wideApp = decoded[0]
            wideApp.name = "An application with a very long camera capture name"
            model.update([wideApp])
            let host = NSHostingView(rootView: AVModuleExpanded(model: model, obstructionHeight: 34))
            check(host.fittingSize.width > 285 && host.fittingSize.width <= 408, "panelAdaptsWidthToApplicationWithinNativeLimits")
            let preview = AVCameraPreview(frame: .zero)
            preview.setFrameSize(CGSize(width: 257, height: 144))
            check(preview.layer?.sublayers?.first?.frame.size == preview.bounds.size, "previewLayerFollowsSwiftUIFrameWithoutAutolayout")
            preview.show(camera: decoded[0].cameras[0], bundleID: decoded[0].id)
            preview.pause()
            preview.resume()
            preview.stop()
            let screenPreview = AVScreenPreview(frame: .zero)
            screenPreview.show(shared[0].streams[0])
            screenPreview.pause()
            screenPreview.resume()
            screenPreview.stop()
            check(true, "previewPauseResumeStopSafeWithoutWindow")
        }
        exit(failures == 0 ? 0 : 1)
    }
}
