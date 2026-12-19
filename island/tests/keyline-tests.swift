// Focused tests for macOS 27.3 adaptive color matrix KeyLine: exact CAColorMatrix values, luminance curve
// (CPU math + Metal CARenderer GPU verification), Reduce Transparency, fail-closed fallback, and lifecycle gating.
import AppKit
import Metal
import QuartzCore

private var failures = 0

private func check(_ condition: Bool, _ name: String) {
    if condition { print("OK   \(name)") }
    else { print("FAIL \(name)"); failures += 1 }
}

private func near(_ a: Double, _ b: Double, _ eps: Double = 1e-4) -> Bool {
    abs(a - b) <= eps
}

private func makeTestMetrics() -> CenterHUDDisplayMetrics {
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let desc = DisplayDescriptor(displayID: 1, frame: screen, scale: 2, millimeters: .zero, isMain: true)
    return DisplayComponent.displayMetrics(emulate: true, descriptor: desc)!
}

private func keyLineGroupLayer(in panel: IslandPanel) -> CALayer? {
    panel.contentView?.layer?.sublayers?.first { $0.mask is CAShapeLayer }
}

@main
struct KeyLineTests {
    static func main() {
        _ = NSApplication.shared

        // 1. Exact macOS 27.3 binary-verified constants (MenuBarAgent.arm64e sub_10058dd84, 0x10058de28..0x10058decc).
        let expected: [Float] = [
            0, 0, 0, 0, 0.943,
            0, 0, 0, 0, 0.943,
            0, 0, 0, 0, 0.943,
            -0.213, -0.715, -0.072, 0.12, 0
        ]
        let actual = KeyLine.adaptiveColorMatrix.elements
        check(actual.count == 20 && zip(actual, expected).allSatisfy { abs($0 - $1) < 1e-6 },
              "keyline.matrixExact273Values")
        check(KeyLine.thickness == 2 && KeyLine.darkOpacity == 0.35 && KeyLine.lightOpacity == 1.0
              && KeyLine.lumaThreshold == 0.05 && KeyLine.mitosisRestorationProgress == 0.7
              && KeyLine.appearSpring.damping == 1.0 && KeyLine.appearSpring.response == 0.75
              && KeyLine.disappearSpring.damping == 1.0 && KeyLine.disappearSpring.response == 1.2,
              "keyline.settingsExact273Values")

        // 2. CAFilter("colorMatrix") creation and round-trip 80-byte CAColorMatrix verification.
        check(keyLineColorMatrixFailure() == nil, "keyline.caFilterContractPasses")
        if let filter = makeKeyLineColorMatrixFilter() {
            let typeOk = (filter.value(forKey: "type") as? String) == "colorMatrix"
            var decoded = [Float](repeating: -999, count: 20)
            var objCTypeOk = false
            if let nsVal = filter.value(forKey: "inputColorMatrix") as? NSValue {
                objCTypeOk = String(cString: nsVal.objCType) == "{CAColorMatrix=ffffffffffffffffffff}"
                decoded.withUnsafeMutableBytes { buf in
                    nsVal.getValue(buf.baseAddress!, size: buf.count)
                }
            }
            check(typeOk && objCTypeOk && zip(decoded, expected).allSatisfy { abs($0 - $1) < 1e-6 },
                  "keyline.caFilterRoundTripMatrix")
        } else {
            check(false, "keyline.caFilterRoundTripMatrix")
        }

        // 3. Adaptive luminance response (CPU model matching 27.3 kCAFilterColorMatrix).
        let m = KeyLine.adaptiveColorMatrix
        let blackRaw = m.evaluate(r: 0, g: 0, b: 0)
        let blackComp = m.compositeOver(r: 0, g: 0, b: 0)
        check(near(blackRaw.r, 0.943) && near(blackRaw.a, 0.12)
              && near(blackComp.r, 0.11316, 1e-3) && blackComp.r > 0.10,
              "keyline.adaptiveBlackVisibleLightRim")

        let darkComp = m.compositeOver(r: 0.06, g: 0.06, b: 0.06)
        check(near(m.evaluate(r: 0.06, g: 0.06, b: 0.06).a, 0.06)
              && near(darkComp.r, 0.113, 1e-3) && darkComp.r > 0.06,
              "keyline.adaptiveDarkGreySmoothRim")

        let threshRaw = m.evaluate(r: 0.12, g: 0.12, b: 0.12)
        check(near(threshRaw.a, 0, 1e-6), "keyline.adaptiveThresholdSeamlessZero")

        let midRaw = m.evaluate(r: 0.5, g: 0.5, b: 0.5)
        let midComp = m.compositeOver(r: 0.5, g: 0.5, b: 0.5)
        check(near(midRaw.a, 0, 1e-6) && near(midComp.r, 0.5) && near(midComp.g, 0.5) && near(midComp.b, 0.5),
              "keyline.adaptiveMidGreyTransparent")

        let whiteRaw = m.evaluate(r: 1, g: 1, b: 1)
        let whiteComp = m.compositeOver(r: 1, g: 1, b: 1)
        check(near(whiteRaw.a, 0, 1e-6) && near(whiteComp.r, 1) && near(whiteComp.g, 1) && near(whiteComp.b, 1),
              "keyline.adaptiveWhiteTransparentNoHalo")

        // Saturated green (0, 0.2, 0): L_709 = 0.143 > 0.12 -> alpha 0 (no per-channel lighten halo).
        let greenComp = m.compositeOver(r: 0, g: 0.2, b: 0)
        check(near(greenComp.r, 0) && near(greenComp.g, 0.2) && near(greenComp.b, 0),
              "keyline.adaptiveSaturatedGreenNoChannelHalo")

        // Dark saturated blue (0, 0, 0.3): L_709 = 0.0216 < 0.12 -> proportional lift preserving blue hue.
        let blueRaw = m.evaluate(r: 0, g: 0, b: 0.3)
        let blueComp = m.compositeOver(r: 0, g: 0, b: 0.3)
        check(near(blueRaw.a, 0.0984, 1e-3) && near(blueComp.r, 0.0928, 1e-3) && blueComp.b > 0.35,
              "keyline.adaptiveDarkBlueCleanLift")

        // 4. GPU CARenderer verification of actual QuartzCore CAFilter("colorMatrix") pixel output.
        if let device = MTLCreateSystemDefaultDevice(), let filter = makeKeyLineColorMatrixFilter() {
            func renderPixel(r: CGFloat, g: CGFloat, b: CGFloat) -> (UInt8, UInt8, UInt8, UInt8) {
                let desc = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .bgra8Unorm, width: 16, height: 16, mipmapped: false
                )
                desc.usage = [.renderTarget, .shaderRead]
                desc.storageMode = .shared
                let tex = device.makeTexture(descriptor: desc)!
                var zeros = [UInt8](repeating: 0, count: 16 * 16 * 4)
                tex.replace(region: MTLRegionMake2D(0, 0, 16, 16), mipmapLevel: 0, withBytes: &zeros, bytesPerRow: 16 * 4)

                let root = CALayer()
                root.frame = CGRect(x: 0, y: 0, width: 16, height: 16)
                root.backgroundColor = CGColor(srgbRed: r, green: g, blue: b, alpha: 1)

                let filtered = CALayer()
                filtered.frame = CGRect(x: 0, y: 0, width: 16, height: 16)
                filtered.backgroundColor = CGColor(srgbRed: r, green: g, blue: b, alpha: 1)
                filtered.filters = [filter]
                root.addSublayer(filtered)

                let renderer = CARenderer(
                    mtlTexture: tex,
                    options: [kCARendererColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!]
                )
                renderer.layer = root
                renderer.bounds = CGRect(x: 0, y: 0, width: 16, height: 16)
                CATransaction.flush()
                renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
                renderer.addUpdate(CGRect(x: 0, y: 0, width: 16, height: 16))
                renderer.render()
                renderer.endFrame()
                Thread.sleep(forTimeInterval: 0.03)

                var px = [UInt8](repeating: 0, count: 4)
                tex.getBytes(&px, bytesPerRow: 16 * 4, from: MTLRegionMake2D(8, 8, 1, 1), mipmapLevel: 0)
                return (px[2], px[1], px[0], px[3]) // RGBA
            }

            let pxBlack = renderPixel(r: 0, g: 0, b: 0)
            let pxMid = renderPixel(r: 0.5, g: 0.5, b: 0.5)
            let pxWhite = renderPixel(r: 1, g: 1, b: 1)
            let pxGreen = renderPixel(r: 0, g: 0.2, b: 0)
            let pxBlue = renderPixel(r: 0, g: 0, b: 0.3)
            check(abs(Int(pxBlack.0) - 29) <= 2 && pxBlack.0 == pxBlack.1 && pxBlack.1 == pxBlack.2,
                  "keyline.gpuBlackLightRim")
            check(abs(Int(pxMid.0) - 128) <= 2 && abs(Int(pxWhite.0) - 255) <= 1,
                  "keyline.gpuMidAndWhiteTransparent")
            check(pxGreen.0 == 0 && abs(Int(pxGreen.1) - 51) <= 2 && pxGreen.2 == 0,
                  "keyline.gpuSaturatedGreenNoHalo")
            check(abs(Int(pxBlue.0) - 24) <= 2 && abs(Int(pxBlue.2) - 93) <= 2,
                  "keyline.gpuDarkBlueCleanLift")
        }

        // 5. Mode policy + fail-closed contract checks.
        check(resolveKeyLineRenderMode(reduceTransparency: false, hasBackdrop: true, hasColorMatrixFilter: true) == .adaptiveColorMatrix,
              "keyline.modePolicyAdaptive")
        check(resolveKeyLineRenderMode(reduceTransparency: false, hasBackdrop: true, hasColorMatrixFilter: false) == .lightenFallback,
              "keyline.modePolicyMissingFilterFallback")
        check(resolveKeyLineRenderMode(reduceTransparency: false, hasBackdrop: false, hasColorMatrixFilter: true) == .lightenFallback,
              "keyline.modePolicyMissingBackdropFallback")
        check(resolveKeyLineRenderMode(reduceTransparency: true, hasBackdrop: true, hasColorMatrixFilter: true) == .reduceTransparency,
              "keyline.modePolicyReduceTransparencyOverrides")
        check(keyLineColorMatrixFailure(classes: { _ in nil }) != nil
              && makeKeyLineColorMatrixFilter(classes: { _ in nil }) == nil,
              "keyline.missingCAFilterFailsClosed")

        // 6. IslandPanel live wiring: adaptive matrix, Reduce Transparency toggle, and fail-closed init.
        let metrics = makeTestMetrics()
        let panel = IslandPanel(displayMetrics: metrics)
        panel.reduceTransparency = false
        let group = keyLineGroupLayer(in: panel)
        check(panel.keyLineRenderMode == .adaptiveColorMatrix, "keyline.panelAdaptiveMode")
        check(panel.keyLineBackdrop != nil && panel.keyLineBackdrop?.isHidden == false
              && panel.keyLineBackdrop?.filters?.count == 1,
              "keyline.panelBackdropHasColorMatrixFilter")
        let fallbackInGroup = group?.sublayers?.first { $0 !== panel.keyLineBackdrop }
        check(fallbackInGroup?.isHidden == true, "keyline.panelFallbackHiddenInAdaptiveMode")

        // Reduce Transparency on -> opaque non-translucent stroke, backdrop hidden & unfiltered.
        panel.reduceTransparency = true
        check(panel.keyLineRenderMode == .reduceTransparency, "keyline.panelReduceTransparencyMode")
        check(panel.keyLineBackdrop?.isHidden == true && panel.keyLineBackdrop?.filters == nil,
              "keyline.panelReduceTransparencyHidesBackdrop")
        check(fallbackInGroup?.isHidden == false && fallbackInGroup?.compositingFilter == nil,
              "keyline.panelReduceTransparencyOpaqueStroke")

        // Reduce Transparency back off -> adaptive color matrix cleanly restored.
        panel.reduceTransparency = false
        check(panel.keyLineRenderMode == .adaptiveColorMatrix
              && panel.keyLineBackdrop?.isHidden == false
              && panel.keyLineBackdrop?.filters?.count == 1
              && fallbackInGroup?.isHidden == true,
              "keyline.panelRestoresAdaptiveAfterReduceTransparency")

        // Fail-closed init when CAFilter is missing -> clean fallback to lightenBlendMode without crash.
        let fallbackPanel = IslandPanel(displayMetrics: metrics, keyLineClasses: { name in
            name == "CAFilter" ? nil : NSClassFromString(name)
        })
        fallbackPanel.reduceTransparency = false
        let fallbackGroup = keyLineGroupLayer(in: fallbackPanel)
        let lightenLayer = fallbackGroup?.sublayers?.first { $0 !== fallbackPanel.keyLineBackdrop }
        check(fallbackPanel.keyLineRenderMode == .lightenFallback
              && fallbackPanel.keyLineBackdrop != nil
              && fallbackPanel.keyLineBackdrop?.filters == nil
              && lightenLayer?.isHidden == false
              && (lightenLayer?.compositingFilter as? String) == "lightenBlendMode",
              "keyline.panelFailsClosedToLightenWithoutCAFilter")

        // Fail-closed init when CABackdropLayer is missing.
        let noBackdropPanel = IslandPanel(displayMetrics: metrics, keyLineClasses: { name in
            name == "CABackdropLayer" ? nil : NSClassFromString(name)
        })
        noBackdropPanel.reduceTransparency = false
        check(noBackdropPanel.keyLineRenderMode == .lightenFallback && noBackdropPanel.keyLineBackdrop == nil,
              "keyline.panelFailsClosedWithoutBackdrop")

        // 7. Lifecycle gating: active visible, campoOwnsPrimary hidden, idle hidden, mitosis restoration.
        panel.reduceMotion = true
        let leading = NSView(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
        let trailing = NSView(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
        panel.show(.compact(leading: leading, trailing: trailing))
        panel.advance(dt: 0.016)
        check((group?.opacity ?? 0) > 0.99, "keyline.visibleInCompact")

        // campoOwnsPrimary hides keyline immediately.
        panel.setCampoState(.active(frame: panel.geometry.inert.frame, cornerRadius: panel.geometry.inert.cornerRadius))
        panel.advance(dt: 0.016)
        check(group?.opacity == 0, "keyline.hiddenWhenCampoOwnsPrimary")

        panel.setCampoState(.idle)
        panel.advance(dt: 0.016)
        check((group?.opacity ?? 0) > 0.99, "keyline.restoredAfterCampoIdle")

        // Idle / inert hides keyline completely.
        panel.show(.inert)
        panel.advance(dt: 0.016)
        check(group?.opacity == 0, "keyline.hiddenWhenInertAndIdleHidden")

        // Non-reduced-motion mitosis: hidden below mitosisRestorationProgress (0.7), restored once >= 0.7.
        panel.reduceMotion = false
        let primary = NSView(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
        let adjunct = NSView(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
        panel.show(.split(primary: primary, adjunct: adjunct))
        panel.advance(dt: 0.016)
        check(group?.opacity == 0, "keyline.hiddenDuringEarlyMitosis")
        for _ in 0..<40 { panel.advance(dt: 0.016) }
        check((group?.opacity ?? 0) > 0, "keyline.restoredAfterMitosisMilestone")

        if failures > 0 { exit(1) }
        print("all KeyLine tests passed")
    }
}
