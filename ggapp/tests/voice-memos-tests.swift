// Maintained client geometry, rendering and historical stop contracts moved from island/tests.
import AppKit
import Foundation
import SwiftUI
import ObjectiveC

private var failures = 0
func expect(_ c: Bool, _ name: String) {
    print(c ? "OK   \(name)" : "FAIL \(name)")
    if !c { failures += 1 }
}
private func ok(_ c: Bool, _ name: String) { expect(c, "voiceClient." + name) }
private func near(_ a: Double, _ b: Double, _ eps: Double = 0.001) -> Bool { abs(a - b) <= eps }

@main enum VoiceMemosTests {
    static func main() {
        guard let logHome = ProcessInfo.processInfo.environment["GG_HOME"], !logHome.isEmpty,
              logHome != NSHomeDirectory() else {
            ok(false, "isolatedLogHome")
            exit(1)
        }
        if ProcessInfo.processInfo.environment["GG_TEST_VOICE_FAULT"] != nil {
            dlopen("/System/Library/PrivateFrameworks/LinkServices.framework/LinkServices", RTLD_NOW)
            let cls: AnyClass = NSClassFromString("LNAction")!
            var count: UInt32 = 0
            let methods = class_copyMethodList(cls, &count)!
            defer { free(methods) }
            let method = (0..<Int(count)).map { methods[$0] }.first {
                NSStringFromSelector(method_getName($0)) == "initWithIdentifier:mangledTypeName:openAppWhenRun:parameters:"
            }!
            var actionCalls = 0
            let fake: @convention(block) (AnyObject, AnyObject, AnyObject, Bool, AnyObject) -> AnyObject? = { _, _, _, _, _ in
                actionCalls += 1
                return nil
            }
            let original = method_setImplementation(method, imp_implementationWithBlock(fake))
            defer { method_setImplementation(method, original) }
            ok(voiceMemosStopFailure()?.contains("wrong encoding") == true, "voiceWrongEncoding")
            VoiceMemosStopper.stop()
            ok(actionCalls == 0, "voiceWrongEncodingPreventsPrivateAction")
            ok(MobileTimerBridge.compatibilityFailure() == nil && MediaRemote.compatibilityFailure() == nil,
               "voiceFailureKeepsIndependentFeaturesOn")
            exit(failures == 0 ? 0 : 1)
        }
        let missing = { (_: String) -> AnyClass? in nil }
        ok(voiceMemosStopFailure() == nil, "voiceMemosOn")
        ok(voiceMemosStopFailure(classes: missing) != nil, "voiceMemosMissingClass")
        ok(voiceMemosActionFailure(path: "/nonexistent/golden-gate") != nil, "voiceMemosMissingResource")
        let actions = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try! Data("{}".utf8).write(to: actions)
        defer { try? FileManager.default.removeItem(at: actions) }
        ok(voiceMemosActionFailure(path: actions.path) != nil, "voiceMemosMalformedResource")
        ok(PackageGlyph.compatibilityFailure() == nil && privateSymbolFailure() == nil,
           "actionResourceFailureRemainsIsolated")
        ok(voiceMemosStopFailure() == nil && SystemControls.brightnessFailure() == nil,
           "packageResourceFailureRemainsIsolated")
        ContractsTests.voiceMemosStop()
        sliceWindow()
        layout()
        MainActor.assumeIsolated { renders() }
        exit(failures == 0 ? 0 : 1)
    }

    static func sliceWindow() {
        let s0 = voiceMemosSliceIndices(recordingTime: 0)
        let s1 = voiceMemosSliceIndices(recordingTime: 0.124)
        let s2 = voiceMemosSliceIndices(recordingTime: 0.125)
        let s3 = voiceMemosSliceIndices(recordingTime: 2.0)
        ok(VoiceMemosMetrics.sliceDuration == 0.125 && s0 == Array(-15...0)
           && s1.last == 0 && s1.count == 16 && s2.last == 1 && s2.count == 16
           && s3 == Array(1...16), "vmSliceWindow")
        typealias M = VoiceMemosMetrics
        func close(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1e-6 }
        let x0 = M.sliceX(index: 0, recordingTime: 2.0, slices: 16)
        let x15 = M.sliceX(index: 15, recordingTime: 2.0, slices: 16)
        let x0Half = M.sliceX(index: 0, recordingTime: 2.0625, slices: 16)
        let x16Half = M.sliceX(index: 16, recordingTime: 2.0625, slices: 16)
        let xExpHalf = M.sliceX(index: 0, recordingTime: 2.0625, slices: 16, scale: M.expandedSliceScale)
        let vis = voiceMemosVisibleSliceIndices(recordingTime: 2.0625, count: 16)
        ok(close(x0, 0) && close(x15, 15 * 2.2) && close(x0Half, -1.1) && close(x16Half, 15.5 * 2.2)
           && close(xExpHalf, -0.5 * 2.2 * M.expandedSliceScale)
           && M.edgeTaper(x: 0, slices: 16, scale: M.expandedSliceScale) == 0
           && M.edgeTaper(x: -1, slices: 16, scale: M.expandedSliceScale) == 0
           && M.edgeTaper(x: 40, slices: 16, scale: M.expandedSliceScale) == 1
           && vis == Array(0...16), "vmSliceScrollOffset")
        // 27.3 TimeIntervalGate, 0x1000fa33c; minimum interval 1/30 s at 0x100137ef4.
        var gate = VoiceMemosTimeGate()
        let g0 = gate.shouldAccept(0.0), g1 = gate.shouldAccept(0.016)
        let g2 = gate.shouldAccept(1.0 / 30.0), g3 = gate.shouldAccept(1.0 / 30.0 + 0.01)
        let g4 = gate.shouldAccept(2.0 / 30.0), gBack = gate.shouldAccept(0.0)
        ok(VoiceMemosTimeGate.defaultInterval == 1.0 / 30.0 && g0 && !g1 && g2 && !g3 && g4 && gBack, "vmTimeGate")
    }

    static func layout() {
        typealias M = VoiceMemosMetrics
        ok(M.compactSlices == 16 && M.minimalSlices == 10, "voice.sliceCounts")
        ok(near(Double(M.waveformWidth(slices: 16)), 35.2) && near(Double(M.waveformWidth(slices: 10)), 22), "voice.waveformWidth")
        ok(M.minimalSize == CGSize(width: 35, height: 15), "voice.minimalSize")
        ok(near(Double(M.compactWaveformHeight(sensorHeight: 34)), 18.02), "voice.compactHeight")
        ok(M.sliceHeight(level: 0, maxHeight: 18) == M.sliceWidth && M.sliceHeight(level: 1, maxHeight: 18) == 18
           && M.sliceHeight(level: 2, maxHeight: 18) == 18, "voice.sliceHeight")
        ok(M.timeText(5) == "0:05" && M.timeText(65) == "1:05" && M.timeText(3725) == "1:02:05", "voice.timeText")
        ok(M.expandedSize == CGSize(width: 292, height: 86) && M.expandedPadding == 21 && M.stopButtonSize == 44, "voice.expandedSizes")
        ok(M.expandedWaveformWidth == 121 && near(Double(M.expandedWaveformHeight), 86 * 0.53), "voice.expandedWaveformFrame")
        ok(near(Double(M.expandedActiveWidth), 80.96) && M.expandedInactiveSlices == 7, "voice.expandedPlayhead")
        ok(near(Double(M.sliceHeight(level: 0, maxHeight: 86, scale: 2.3)), 2.76)
           && near(Double(M.sliceHeight(level: 0.5, maxHeight: 86, scale: 2.3)), 2.76 + 0.5 * (86 - 2.76)), "voice.expandedSliceHeight")
        ok(M.stopButtonFrame(in: M.expandedSize) == CGRect(x: 227, y: 21, width: 44, height: 44), "voice.stopButtonFrame")
        let k = 44.0 / 23
        ok(near(Double(M.stopRingDiameter), 19.598 * k) && near(Double(M.stopRingLine), 1.3612 * k)
           && near(Double(M.stopSquareSize), 9.708 * k) && near(Double(M.stopSquareRadius), 2.5278 * k), "voice.stopGlyph")
        ok(expandedType(height: M.expandedSize.height, preference: .liveActivity) == .pill, "voice.expandedType")
        ok(M.edgeTaper(index: 0, slices: 16, scale: 2.3) == 0 && near(Double(M.edgeTaper(index: 1, slices: 16, scale: 2.3)), 0.81223)
           && M.edgeTaper(index: 8, slices: 16, scale: 2.3) == 1 && near(Double(M.edgeTaper(index: 15, slices: 16, scale: 2.3)), 0.58559),
           "voice.edgeTaper")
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
        let minimal = image(VoiceMemosMinimal(levels: Array(repeating: 1, count: 10)), scale: 4)
        ok(size(minimal) == "140x60", "render.voiceMinimal")
        let slice = pixel(minimal, (6.5 + 5) * 4, 30)
        ok(slice.map { $0.0 > 0.9 && $0.1 < 0.5 && $0.3 > 0.9 } ?? false, "render.voiceSliceRed")
        let vm = image(VoiceMemosExpanded(levels: Array(repeating: 1, count: 16), seconds: 65).background(Color.black), scale: 2)
        ok(size(vm) == "584x172", "render.voiceExpanded")
        let stop = pixel(vm, 249 * 2, 43 * 2), ring = pixel(vm, 249 * 2, (43 - 18.75) * 2)
        ok(stop.map { $0.0 > 0.9 && $0.1 < 0.5 } ?? false, "render.voiceStopRed")
        ok(ring.map { $0.0 > 0.8 && $0.1 > 0.8 && $0.2 > 0.8 } ?? false, "render.voiceStopRing")
        let bar = pixel(vm, (21 + 4 * 5.06 + 1.38) * 2, 43 * 2)
        ok(bar.map { $0.0 > 0.9 && $0.1 < 0.5 } ?? false, "render.voiceExpandedSlice")
        let barX: Double = (21 + 4 * 5.06 + 1.38) * 2
        let top = pixel(vm, barX, 23 * 2), above = pixel(vm, barX, 18 * 2)
        let topRed = top.map { $0.0 > 0.9 && $0.1 < 0.5 } ?? false, aboveBlack = above.map { $0.0 < 0.1 } ?? false
        ok(topRed && aboveBlack, "render.voiceExpandedHeight")
        let waiting = pixel(vm, (21 + 80.96 + 1.38) * 2, 43 * 2)
        let grey = waiting.map { $0.0 > 0.15 && $0.0 < 0.5 && abs($0.0 - $0.1) < 0.05 } ?? false
        ok(grey, "render.voiceExpandedInactive")
    }
}
