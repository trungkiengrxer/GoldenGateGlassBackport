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
    panel.contentView?.layer?.sublayers?.first { $0.name == "keyLineGroup" }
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

        // 8. Native CALayer + kCACornerCurveID1 migration: layer hierarchy, contentsScale, and Metal CARenderer GPU checks.
        let id1Panel = IslandPanel(displayMetrics: metrics)
        let rootSubs = id1Panel.contentView?.layer?.sublayers ?? []
        let primaryBg = rootSubs.first { $0.name == "primaryBackground" }
        let adjunctBg = rootSubs.first { $0.name == "adjunctBackground" }
        let campoNeck = rootSubs.first { $0.name == "campoNeck" }
        let blobContainer = rootSubs.first { $0.name == "blobContainer" }
        let blobPrimary = blobContainer?.sublayers?.first { $0.name == "blobPrimary" }
        let blobAdjunct = blobContainer?.sublayers?.first { $0.name == "blobAdjunct" }
        let blobCampoNeck = blobContainer?.sublayers?.first { $0.name == "blobCampoNeck" }
        let id1KeyLineGroup = keyLineGroupLayer(in: id1Panel)
        let keyLineMaskContainer = id1KeyLineGroup?.mask
        let primaryKeyLineMask = keyLineMaskContainer?.sublayers?.first { $0.name == "primaryKeyLineMask" }
        let adjunctKeyLineMask = keyLineMaskContainer?.sublayers?.first { $0.name == "adjunctKeyLineMask" }
        let contentMasks = (id1Panel.contentView?.subviews ?? []).compactMap { $0.layer?.mask }.filter { $0.name == "contentMask" }

        let nativeID1Layers: [CALayer?] = [
            primaryBg, adjunctBg, blobPrimary, blobAdjunct, primaryKeyLineMask, adjunctKeyLineMask
        ] + contentMasks.map { Optional($0) }
        check(contentMasks.count == 2 && nativeID1Layers.allSatisfy { layer in
            guard let layer else { return false }
            return type(of: layer) == CALayer.self && !(layer is CAShapeLayer)
                && layer.cornerCurve == islandCornerCurve
                && layer.cornerCurve == CALayerCornerCurve(rawValue: "id1")
        }, "id1.islandPanelUsesNativeCALayersWithID1Curve")

        check(primaryKeyLineMask?.backgroundColor == nil
              && primaryKeyLineMask?.borderWidth == KeyLine.thickness
              && primaryKeyLineMask?.borderColor != nil
              && adjunctKeyLineMask?.isHidden == true,
              "id1.keyLineMasksUseNativeBorderLayers")

        check(campoNeck is CAShapeLayer && campoNeck?.isHidden == true
              && blobCampoNeck is CAShapeLayer && blobCampoNeck?.isHidden == true,
              "id1.campoNeckShapeLayersHiddenAtRest")

        check(primaryBg?.shadowPath == nil && primaryBg?.shadowOpacity == 0
              && adjunctBg?.shadowPath == nil && adjunctBg?.shadowOpacity == 0,
              "id1.shadowIdleOpacityZeroAndNoShadowPath")

        // contentsScale initialized to metrics.scale (2.0) and updated when display scale changes to 1.0.
        let scaledLayers: [CALayer?] = [
            primaryBg, adjunctBg, campoNeck, blobContainer, blobPrimary, blobAdjunct, blobCampoNeck,
            keyLineMaskContainer, primaryKeyLineMask, adjunctKeyLineMask
        ] + contentMasks.map { Optional($0) }
        check(scaledLayers.allSatisfy { $0?.contentsScale == 2.0 }, "id1.contentsScaleInitializedToMetricsScale")
        let desc1x = DisplayDescriptor(displayID: 1, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), scale: 1, millimeters: .zero, isMain: true)
        let metrics1x = DisplayComponent.displayMetrics(emulate: true, descriptor: desc1x)!
        id1Panel.updateDisplayMetrics(metrics1x)
        check(scaledLayers.allSatisfy { $0?.contentsScale == 1.0 }, "id1.contentsScaleUpdatedOnDisplayMetricsChange")

        // Shadow opacity active when expanded, cleared when campoOwnsPrimary.
        id1Panel.reduceMotion = true
        let expView = NSView(frame: NSRect(x: 0, y: 0, width: 286, height: 153))
        id1Panel.show(.expanded(expView, size: CGSize(width: 286, height: 153), type: .standard))
        id1Panel.advance(dt: 0.016)
        check((primaryBg?.shadowOpacity ?? 0) > 0.35 && primaryBg?.cornerRadius == 32 && primaryBg?.shadowPath == nil,
              "id1.expandedShadowAndCornerRadiusActive")
        id1Panel.setCampoState(.active(frame: id1Panel.geometry.inert.frame, cornerRadius: id1Panel.geometry.inert.cornerRadius))
        id1Panel.advance(dt: 0.016)
        check(primaryBg?.shadowOpacity == 0 && adjunctBg?.shadowOpacity == 0,
              "id1.campoOwnsPrimaryClearsShadowOpacity")
        id1Panel.close()

        // GPU CARenderer verification of kCACornerCurveID1 profile, KeyLine border mask, ContentLayer sublayerTransform mask, and shadow.
        if let device = MTLCreateSystemDefaultDevice() {
            func renderToBGRA(_ root: CALayer, width: Int, height: Int, scale: CGFloat = 1) -> [UInt8] {
                let pw = Int(CGFloat(width) * scale)
                let ph = Int(CGFloat(height) * scale)
                let desc = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .bgra8Unorm, width: pw, height: ph, mipmapped: false
                )
                desc.usage = [.renderTarget, .shaderRead]
                desc.storageMode = .shared
                let tex = device.makeTexture(descriptor: desc)!
                var zeros = [UInt8](repeating: 0, count: pw * ph * 4)
                tex.replace(region: MTLRegionMake2D(0, 0, pw, ph), mipmapLevel: 0, withBytes: &zeros, bytesPerRow: pw * 4)

                let wrapper = CALayer()
                wrapper.frame = CGRect(x: 0, y: 0, width: pw, height: ph)
                root.transform = CATransform3DMakeScale(scale, scale, 1)
                root.anchorPoint = .zero
                root.position = .zero
                wrapper.addSublayer(root)

                let renderer = CARenderer(
                    mtlTexture: tex,
                    options: [kCARendererColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!]
                )
                renderer.layer = wrapper
                renderer.bounds = CGRect(x: 0, y: 0, width: pw, height: ph)
                CATransaction.flush()
                renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
                renderer.addUpdate(CGRect(x: 0, y: 0, width: pw, height: ph))
                renderer.render()
                renderer.endFrame()
                Thread.sleep(forTimeInterval: 0.04)

                var out = [UInt8](repeating: 0, count: pw * ph * 4)
                tex.getBytes(&out, bytesPerRow: pw * 4, from: MTLRegionMake2D(0, 0, pw, ph), mipmapLevel: 0)
                return out
            }
            func redAt(_ buf: [UInt8], width: Int, x: Int, y: Int) -> UInt8 {
                buf[(y * width + x) * 4 + 2]
            }

            // 8b. ID1 1.20 * r bend span vs .circular (1.0 * r) and .continuous (1.528665 * r).
            func renderCurve(_ curve: CALayerCornerCurve) -> [UInt8] {
                let root = CALayer()
                root.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
                root.backgroundColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
                let box = CALayer()
                box.frame = CGRect(x: 50, y: 50, width: 200, height: 200)
                box.backgroundColor = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
                box.cornerRadius = 60
                box.cornerCurve = curve
                root.addSublayer(box)
                return renderToBGRA(root, width: 300, height: 300)
            }
            let circBuf = renderCurve(.circular)
            let id1Buf = renderCurve(islandCornerCurve)
            let contBuf = renderCurve(.continuous)
            // At x = 50 + 63 (1.05 * r), y = 50: circular is already flat black (0), ID1 is still inset (> 20).
            // At x = 50 + 81 (1.35 * r), y = 50: ID1 has reached flat black (0), continuous is still inset (> 20).
            let circAt105 = redAt(circBuf, width: 300, x: 50 + 63, y: 50)
            let id1At105 = redAt(id1Buf, width: 300, x: 50 + 63, y: 50)
            let id1At120 = redAt(id1Buf, width: 300, x: 50 + 72, y: 50)
            let id1At135 = redAt(id1Buf, width: 300, x: 50 + 81, y: 50)
            let contAt135 = redAt(contBuf, width: 300, x: 50 + 81, y: 50)
            check(circAt105 == 0 && id1At105 > 20 && id1At120 == 0 && id1At135 == 0 && contAt135 > 20,
                  "id1.gpuCornerProfileDistinctFromCircularAndContinuous")

            // 8c. KeyLine borderWidth = 2 CALayer mask renders clean 2 pt outset ring with zero center bleed.
            do {
                let root = CALayer()
                root.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
                root.backgroundColor = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
                let grp = CALayer()
                grp.frame = root.bounds
                let fill = CALayer()
                fill.frame = root.bounds
                fill.backgroundColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
                grp.addSublayer(fill)

                let maskContainer = CALayer()
                maskContainer.frame = root.bounds
                let ring = CALayer()
                ring.frame = CGRect(x: 50, y: 50, width: 100, height: 100).insetBy(dx: -KeyLine.thickness, dy: -KeyLine.thickness)
                ring.backgroundColor = nil
                ring.borderColor = NSColor.white.cgColor
                ring.borderWidth = KeyLine.thickness
                ring.cornerRadius = 32 + KeyLine.thickness
                ring.cornerCurve = islandCornerCurve
                maskContainer.addSublayer(ring)
                grp.mask = maskContainer
                root.addSublayer(grp)

                let buf = renderToBGRA(root, width: 200, height: 200)
                let leftRingOk = redAt(buf, width: 200, x: 47, y: 100) == 0
                    && redAt(buf, width: 200, x: 48, y: 100) == 255
                    && redAt(buf, width: 200, x: 49, y: 100) == 255
                    && redAt(buf, width: 200, x: 50, y: 100) == 0
                var maxInterior: UInt8 = 0
                for y in 70...130 { for x in 70...130 { maxInterior = max(maxInterior, redAt(buf, width: 200, x: x, y: y)) } }
                check(leftRingOk && maxInterior == 0, "id1.gpuKeyLineBorderMaskCleanRingZeroCenterBleed")
            }

            // 8d. ContentLayer native CALayer mask under sublayerTransform (hover scale + entry scale) at 1x and 2x.
            var contentMaskOk = true
            for scale in [CGFloat(1), CGFloat(2)] {
                for s in [CGFloat(1.0), CGFloat(1.05), CGFloat(0.7)] {
                    let root = CALayer()
                    root.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
                    root.backgroundColor = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)

                    let host = CALayer()
                    host.anchorPoint = .zero
                    host.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
                    let content = CALayer()
                    content.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
                    content.backgroundColor = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
                    host.addSublayer(content)

                    let panRect = CGRect(x: 50, y: 60, width: 100, height: 80)
                    let shownRect = CGRect(x: 47, y: 58, width: 106, height: 84)
                    let shownR: CGFloat = 24
                    let offset = CGPoint(x: 2, y: -1)
                    let d = CGPoint(x: panRect.midX, y: panRect.midY)
                    let a = CGAffineTransform(translationX: d.x + offset.x, y: d.y + offset.y)
                        .scaledBy(x: s, y: s)
                        .translatedBy(x: -d.x, y: -d.y)
                    host.sublayerTransform = CATransform3DMakeAffineTransform(a)

                    let mask = CALayer()
                    mask.backgroundColor = NSColor.black.cgColor
                    mask.cornerCurve = islandCornerCurve
                    mask.contentsScale = scale
                    mask.frame = shownRect.applying(a.inverted())
                    mask.cornerRadius = shownR / abs(s)
                    host.mask = mask
                    root.addSublayer(host)

                    let buf = renderToBGRA(root, width: 200, height: 200, scale: scale)
                    let pw = Int(200 * scale)
                    var minX = pw, maxX = -1, minY = pw, maxY = -1
                    for y in 0..<pw {
                        for x in 0..<pw {
                            if redAt(buf, width: pw, x: x, y: y) > 128 {
                                minX = min(minX, x); maxX = max(maxX, x)
                                minY = min(minY, y); maxY = max(maxY, y)
                            }
                        }
                    }
                    let gotMinX = Double(minX) / Double(scale), gotMaxX = Double(maxX + 1) / Double(scale)
                    let gotMinY = Double(minY) / Double(scale), gotMaxY = Double(maxY + 1) / Double(scale)
                    if !(near(gotMinX, 47, 0.6) && near(gotMaxX, 153, 0.6) && near(gotMinY, 58, 0.6) && near(gotMaxY, 142, 0.6)) {
                        contentMaskOk = false
                    }
                }
            }
            check(contentMaskOk, "id1.gpuContentMaskClipsPreciselyUnderSublayerTransform")

            // 8e. Native CALayer ID1 shadow casts smooth rounded drop shadow without clipping.
            do {
                let root = CALayer()
                root.frame = CGRect(x: 0, y: 0, width: 520, height: 480)
                root.backgroundColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
                let box = CALayer()
                box.frame = CGRect(x: 117, y: 310, width: 286, height: 153)
                box.backgroundColor = NSColor.black.cgColor
                box.cornerRadius = 32
                box.cornerCurve = islandCornerCurve
                box.shadowColor = NSColor.black.cgColor
                box.shadowOpacity = 0.4
                box.shadowRadius = 16.6667
                box.shadowOffset = CGSize(width: 0, height: -10.6667)
                if box.responds(to: NSSelectorFromString("setShadowPathIsBounds:")) {
                    box.setValue(true, forKey: "shadowPathIsBounds")
                }
                root.addSublayer(box)
                let buf = renderToBGRA(root, width: 520, height: 480)
                let pNear = redAt(buf, width: 520, x: 260, y: 309)
                let pMid = redAt(buf, width: 520, x: 260, y: 290)
                let pFar = redAt(buf, width: 520, x: 260, y: 240)
                let pCornerOutside = redAt(buf, width: 520, x: 119, y: 461)
                check(pNear < pMid && pMid < pFar && pFar >= 253 && pCornerOutside > 220,
                      "id1.gpuNativeShadowSmoothRoundedFalloff")
            }
        }

        if failures > 0 { exit(1) }
        print("all KeyLine tests passed")
    }
}
