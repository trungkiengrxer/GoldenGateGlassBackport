import AppKit

private final class FakeHiderStatusItem: NSObject {
    var hidden = false
    @objc func _setHidden(_ flag: Bool) { hidden = flag }
    @objc func _isHidden() -> Bool { hidden }
}

private final class FakeHiderSession: NSObject {
    @objc var statusItem: FakeHiderStatusItem? = FakeHiderStatusItem()
}

private var failures = 0
private func check(_ value: Bool, _ name: String) {
    print("\(value ? "OK  " : "FAIL") screenRecordingRender.\(name)")
    if !value { failures += 1 }
}
@main enum ScreenshotRenderTests {
    @MainActor static func main() {
        _ = NSApplication.shared
        let expanded = ScreenshotActivityView(variant: .expanded, sensorHeight: 34)
        expanded.update(.recording(elapsed: 42))
        expanded.frame.size = expanded.intrinsicContentSize
        expanded.layoutSubtreeIfNeeded()
        check(expanded.intrinsicContentSize == ScreenRecordingMetrics.expandedSize(obstruction: 34), "nativeExpandedDimensions")
        let allFields = expanded.subviews.compactMap { $0 as? NSTextField }
            + expanded.subviews.flatMap { $0.subviews.compactMap { $0 as? NSTextField } }
        check(allFields.contains { $0.stringValue == "00:42" }, "rendersNativeElapsedClock")
        check(!expanded.subviews.contains { $0 is NSButton }, "remoteStopAvoidsModalMouseTracking")
        // Unified durationGroup flashes both dot and elapsed time together.
        let durationGroup = expanded.subviews.first { $0.subviews.contains { ($0 as? NSTextField)?.stringValue == "00:42" } }
        let durationField = durationGroup?.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == "00:42" }
        let titleField = expanded.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == "Screen Recording" }
        check(durationGroup?.layer?.animation(forKey: "recordingFlash") != nil, "expandedFlashesWholeDurationGroup")
        if let dg = durationGroup, let df = durationField, let tf = titleField, let tFont = tf.font {
            let durationBaseline = dg.frame.minY + df.frame.minY + df.firstBaselineOffsetFromTop
            let titleCapTop = tf.frame.minY + (tf.firstBaselineOffsetFromTop - tFont.capHeight)
            check(abs(durationBaseline - 30.0) < 0.05, "durationBaselineMatchesHalfHeight (\(durationBaseline))")
            check(abs(titleCapTop - 35.5) < 0.05, "titleCapTopMatchesObstructionTextTop (\(titleCapTop))")
        } else {
            check(false, "expandedBaselineFieldsPresent")
        }
        // StopButton press/release triggers trim, spin, and spring press effects.
        expanded.update(.recording(elapsed: 42), pressed: true)
        let stopView = expanded.subviews.first { $0.accessibilityIdentifier() == "ScreenRecording.StopButton" }
        let stopContent = stopView?.layer?.sublayers?.first
        let stopRing = stopContent?.sublayers?.first { $0 is CAShapeLayer } as? CAShapeLayer
        check(stopRing?.path?.boundingBoxOfPath == CGRect(origin: .zero, size: CGSize(width: 40, height: 40)),
              "stopRingPathMatches273Centerline40pt")
        check(stopRing?.animation(forKey: "stopTrim") != nil && stopRing?.animation(forKey: "stopSpin") != nil,
              "stopButtonPressTriggersTrimAndSpin")
        check(abs((stopContent?.opacity ?? 0) - 0.65) < 0.01
              && abs(((stopContent?.value(forKeyPath: "transform.scale.x") as? Double) ?? 0) - 0.9) < 0.01,
              "stopButtonPressAppliesScaleAndOpacity")
        expanded.update(.recording(elapsed: 42), pressed: false)
        check(stopRing?.animation(forKey: "stopSpin") == nil && (stopRing?.strokeStart ?? 1) == 0,
              "stopButtonReleaseClearsTrimAndSpin")
        expanded.layoutSubtreeIfNeeded()
        // Pixel check on expanded view: title left edge aligns with red dot, gap dot..time ~= 5 pt.
        if let rep = expanded.bitmapImageRepForCachingDisplay(in: expanded.bounds) {
            expanded.cacheDisplay(in: expanded.bounds, to: rep)
            let w = rep.pixelsWide, h = rep.pixelsHigh
            func xBounds(yRange: Range<Int>, _ pred: (Double, Double, Double, Double) -> Bool) -> ClosedRange<Int>? {
                var minX = w, maxX = -1
                for y in max(0, yRange.lowerBound)..<min(h, yRange.upperBound) {
                    for x in 0..<min(w, 180 * w / Int(expanded.bounds.width)) {
                        guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                        if pred(c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent) {
                            minX = min(minX, x); maxX = max(maxX, x)
                        }
                    }
                }
                return maxX >= minX ? minX...maxX : nil
            }
            let scale = CGFloat(w) / expanded.bounds.width
            let yMid = Int(34 * scale)
            let redMid = Int(38 * scale)
            let dotX = xBounds(yRange: 0..<yMid) { a, b, c, alpha in _ = (a,b,c,alpha); return alpha > 0.2 && a > 0.5 && b < 0.3 && c < 0.3 }
            let firstDotX = (0..<yMid).flatMap { y in
                (0..<redMid).compactMap { x -> Int? in
                    guard let col = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                          col.alphaComponent > 0.2, col.redComponent > 0.5, col.greenComponent < 0.3, col.blueComponent < 0.3 else { return nil }
                    return x
                }
            }.min()
            let timeMinX = (0..<yMid).flatMap { y in
                (redMid..<min(w, Int(140 * scale))).compactMap { x -> Int? in
                    guard let col = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                          col.alphaComponent > 0.2, col.redComponent > 0.5, col.greenComponent < 0.3, col.blueComponent < 0.3 else { return nil }
                    return x
                }
            }.min()
            let titleX = xBounds(yRange: yMid..<h) { r, g, b, alpha in alpha > 0.2 && r > 0.5 && g > 0.5 && b > 0.5 }
            if let dotL = firstDotX ?? dotX?.lowerBound, let tL = titleX?.lowerBound, let tMin = timeMinX {
                let titleAlignDiff = abs(CGFloat(tL - dotL) / scale)
                let dotToTimeGap = CGFloat(tMin - dotL) / scale - ScreenRecordingMetrics.dotSize
                check(titleAlignDiff <= 1.5, "expandedTitleAlignsWithRedDot (dotL=\(dotL) titleL=\(tL) scale=\(scale) diff=\(titleAlignDiff))")
                check(dotToTimeGap >= 4.0 && dotToTimeGap <= 6.5, "expandedDurationSpacingMatches5pt (dotL=\(dotL) timeL=\(tMin) scale=\(scale) gap=\(dotToTimeGap))")
            } else {
                check(false, "expandedPixelScanMissingInk")
            }
        }
        let trailing = ScreenshotActivityView(variant: .trailing, sensorHeight: 34)
        trailing.update(.countdown(remaining: 3, total: 5))
        let trailingLabel = trailing.subviews.compactMap { $0 as? NSTextField }.first { !$0.isHidden }
        check(trailingLabel?.font?.pointSize == 17, "countdownCompactTrailingFontIs17pt")
        check(trailing.intrinsicContentSize.width > 0, "countdownHasCompactTrailingNumber")
        trailing.update(.recording(elapsed: 42))
        check(trailing.intrinsicContentSize.width == 0, "recordingHasNoCompactTrailingIcon")
        let minimal = ScreenshotActivityView(variant: .minimal, sensorHeight: 34)
        minimal.update(.countdown(remaining: 3, total: 5))
        let minimalLabel = minimal.subviews.compactMap { $0 as? NSTextField }.first { !$0.isHidden }
        check(minimalLabel?.font?.pointSize == 10, "countdownMinimalFontIs10pt")
        check(minimal.intrinsicContentSize.width == 17, "minimalMatchesNativeWidth")

        check(!shouldHideScreenshotStatusItem(state: .countdown(remaining: 3, total: 5), hasActivity: true, hostMode: .compact),
              "countdownDoesNotHideStatusItem")
        check(shouldHideScreenshotStatusItem(state: .recording(elapsed: 1), hasActivity: true, hostMode: .compact),
              "recordingHidesStatusItemInCompact")
        check(!shouldHideScreenshotStatusItem(state: .recording(elapsed: 1), hasActivity: true, hostMode: .hidden),
              "swipeHiddenRecordingRestoresStatusItem")
        check(shouldHideScreenshotStatusItem(state: .recording(elapsed: 1), hasActivity: true, hostMode: .expanded),
              "expandedRecordingHidesStatusItem")
        let session = FakeHiderSession()
        let hider = ScreenshotStatusItemHider(statusItemClass: FakeHiderStatusItem.self)
        let recState = ScreenshotState.recording(elapsed: 5)
        let activeCompact = shouldHideScreenshotStatusItem(state: recState, hasActivity: true, hostMode: .compact)
        hider.update(session: activeCompact ? session : nil, active: activeCompact)
        check(session.statusItem?.hidden == true, "hiderHidesOnCompactRecording")
        let activeHidden = shouldHideScreenshotStatusItem(state: recState, hasActivity: true, hostMode: .hidden)
        hider.update(session: activeHidden ? session : nil, active: activeHidden)
        check(session.statusItem?.hidden == false, "hiderRestoresOnSwipeHide")
        let activeReShown = shouldHideScreenshotStatusItem(state: recState, hasActivity: true, hostMode: .minimal)
        hider.update(session: activeReShown ? session : nil, active: activeReShown)
        check(session.statusItem?.hidden == true, "hiderReHidesOnSwipeReveal")
        exit(failures == 0 ? 0 : 1)
    }
}
