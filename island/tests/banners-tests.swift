// Window-free tests for the battery, accessory (HID) and SmartRouting banners (island/Sources/Banners.swift).
// Expected values are computed by hand from docs/RE-27-BEHAVIOR.md sections 19 and 20 (27.3 SystemBannerUI).
// Own executable (own @main) so it needs no hook in tests.swift.
import AppKit
import Foundation
import SwiftUI

private var failures = 0
private func ok(_ c: Bool, _ name: String) { print(c ? "OK   banners.\(name)" : "FAIL banners.\(name)"); if !c { failures += 1 } }
private func near(_ a: Double, _ b: Double, _ eps: Double = 0.001) -> Bool { abs(a - b) <= eps }

@main enum BannerTests {
    static func main() {
        style()
        strings()
        battery()
        glyph()
        accessory()
        smartRouting()
        listeningMode()
        reverseRouteAndLowBattery()
        MainActor.assumeIsolated { renders() }
        exit(failures == 0 ? 0 : 1)
    }

    static let charging = BatteryState(level: 0.8, isCharging: true, isLowPowerMode: false, isWarning: false)
    static let chargingLPM = BatteryState(level: 0.8, isCharging: true, isLowPowerMode: true, isWarning: false)
    static let warning = BatteryState(level: 0.1, isCharging: false, isLowPowerMode: false, isWarning: true)
    static let warningLPM = BatteryState(level: 0.1, isCharging: false, isLowPowerMode: true, isWarning: true)

    /// Style byte +9 (0x2b1ac3e04): charging unless the warning case; colours 0x2b1ac9190 / 0x2b1ac91b4 / 0x2b1ac91d0.
    static func style() {
        typealias M = BannerMetrics
        ok(M.batteryRGB(charging) == (0.1834, 0.8199, 0.3428), "greenWhenCharging")
        ok(M.batteryRGB(chargingLPM) == (1.0, 0.8383, 0.0) && M.batteryRGB(warningLPM) == (1.0, 0.8383, 0.0), "yellowWithLPM")
        ok(M.batteryRGB(warning) == (0.9979, 0.2579, 0.2698), "redWarning")
        // isLowBattery = level <= 0.2 (ControlCenter 0x1004a53b8).
        ok(M.isLowBattery(0.2) && !M.isLowBattery(0.21), "lowBatteryThreshold")
    }

    /// SystemBannerUI.loctable / SystemBannerUI-K114.loctable (27.3), en and vi.
    static func strings() {
        typealias M = BannerMetrics
        ok(M.batteryCompactText(charging, language: "en") == "Charging" && M.batteryCompactText(charging, language: "vi") == "Đang sạc",
           "compactCharging")
        ok(M.batteryCompactText(warning, language: "en") == "Low Battery" && M.batteryCompactText(warning, language: "vi") == "Pin yếu",
           "compactLowBattery")
        ok(M.batteryCompactText(warningLPM, language: "en") == "Low Power"
           && M.batteryCompactText(warningLPM, language: "vi") == "Nguồn điện thấp", "compactLowPower")
        ok(M.percentText(0.8) == "80%" && M.percentText(0.105) == "11%", "percent")
        ok(M.batteryTitle(warning, language: "en") == "10% Battery" && M.batteryTitle(warning, language: "vi") == "10% pin", "title")
        ok(M.batteryBottomText(warning, language: "en") == "Tap to turn on Low Power Mode"
           && M.batteryBottomText(warning, language: "vi") == "Chạm để bật Chế độ nguồn điện thấp", "bottomTap")
        ok(M.batteryBottomText(warningLPM, language: "en") == "Low Power Mode Enabled"
           && M.batteryBottomText(warningLPM, language: "vi") == "Đã bật Chế độ nguồn điện thấp", "bottomEnabled")
        ok(M.accessoryMessage(nil, language: "en") == "Connected" && M.accessoryMessage(nil, language: "vi") == "Đã kết nối"
           && M.accessoryMessage("Hi", language: "en") == "Hi", "accessoryMessage")
    }

    /// Compact insets {0, 11, 0, 11} (0x2e1f4cbe8), GreedyText max 120, trailing HStack spacing 5 { percent; glyph }.
    static func battery() {
        typealias M = BannerMetrics
        let lead = M.batteryCompactLeadingSize(charging, sensorHeight: 34)
        ok(lead.height == 34 && near(lead.width, 11 + M.textWidth(M.batteryCompactText(charging))), "compactLeadingWidth")
        ok(M.textWidth(String(repeating: "W", count: 60)) == 120, "compactTextCapped")
        let trail = M.batteryCompactTrailingSize(charging, sensorHeight: 34)
        ok(near(trail.width, M.textWidth(M.percentText(0.8)) + 5 + M.glyphSize(.compact).width + 11), "compactTrailingWidth")
        ok(M.glyphSize(.compact) == CGSize(width: 33, height: 15) && M.glyphSize(.banner) == CGSize(width: 39, height: 20), "glyphSize")

        // Expanded 300 x 60 with a bottom line, 220 x 50 without (0x2b1ac4f7c); the warning always has one.
        ok(M.batteryExpandedSize(hasBottomLine: true) == CGSize(width: 300, height: 60)
           && M.batteryExpandedSize(hasBottomLine: false) == CGSize(width: 220, height: 50), "expandedSize")
        // Button 54 x 35, right margin (60 - 35) / 2 = 12.5, centred (0x2b1ac73ac, 0x2b1ac7708). Top-left origin.
        ok(M.lowPowerButtonFrame(in: CGSize(width: 300, height: 60)) == CGRect(x: 233.5, y: 12.5, width: 54, height: 35), "buttonFrame")
        ok(M.lowPowerButtonRadius == 16.333, "buttonRadius")
        // Text column: leading 13 + 8, trailing 12.5 + 54 + 7 (0x2b1ac5e94).
        ok(M.warningTextLeading == 21 && near(M.warningTextTrailing(height: 60), 73.5), "textInsets")
    }

    /// LowBatterySystemBannerView 0x2b1ac7e50 / 0x2b1ac7ba0 / 0x2b1ac80d0 (compact = expanded = minimal; banner).
    static func glyph() {
        typealias M = BannerMetrics
        // compact fill: full-bleed 30 x level; expanded: fixed 4 x 10 capsule at (3, 2.5); banner: fixed 6 x 11 capsule at (3, 4.5).
        ok(near(M.glyphFill(.compact, level: 0.5).width, 15) && M.glyphFill(.compact, level: 0.5).height == 15, "fillCompact")
        let e = M.glyphFill(.expanded, level: 0.5)
        ok(e == CGRect(x: 3, y: 2.5, width: 4, height: 10), "fillExpanded")
        let bn = M.glyphFill(.banner, level: 0.5)
        ok(bn == CGRect(x: 3, y: 4.5, width: 6, height: 11), "fillBanner")
        ok(M.glyphFill(.compact, level: 1.4).width == 30 && M.glyphFill(.compact, level: -1).width == 0, "fillClamped")
        ok(M.nubOpacity(level: 1) == 1 && M.nubOpacity(level: 0.5) == 0.5 && M.nubOpacity(level: 0.5, isLowPowerMode: true) == 0.3, "nubOpacity")
        ok(M.bodyOpacity(charging, .compact) == 0.5 && M.bodyOpacity(warning, .expanded) == 0.5
           && M.bodyOpacity(warningLPM, .expanded) == 1.0 && M.bodyOpacity(warningLPM, .compact) == 0.3, "bodyOpacity")
        // Expanded warning without LPM: white fill behind red body/nub; LPM: yellow fill on black body/nub (0x2b1ac7a6c, 0x2b1ac7854).
        ok(M.glyphColors(warning, .expanded) == (.white, .style, .style), "expandedWarningColors")
        ok(M.glyphColors(warning, .compact) == (.style, .style, .style), "compactColors")
        ok(M.glyphColors(warningLPM, .expanded) == (.style, .black, .black), "expandedLPMColors")
        // Outline only on the expanded warning without LPM (0x2b1ac85a4); chargeScale 8/9 -> 1, easeOut 0.48 after 0.5.
        ok(M.hasChargeOutline(warning, .expanded) && !M.hasChargeOutline(warningLPM, .expanded)
           && !M.hasChargeOutline(warning, .compact) && !M.hasChargeOutline(charging, .expanded), "chargeOutlineScope")
        ok(near(M.chargeScaleStart, 8.0 / 9) && M.chargeAnimation == .easeOut(duration: 0.48).delay(0.5), "chargeAnimation")
        ok(M.chargeOutlineWidth == 0.5 && M.chargeOutlineFrameWidth == 13
           && M.chargeOutlineOutset == CGSize(width: 5, height: 3) && M.chargeOutlineOffsetX == 3, "chargeOutline")
    }

    /// AccessorySystemBannerContent: compact insets {0, 10, 0, 8.5} (0x2b1abe86c), asset 20 (0x2b1aaa178), ring 23 / 36
    /// (0x2b1aaa324); no battery -> no trailing.
    static func accessory() {
        typealias M = BannerMetrics
        let info = AccessoryInfo(kind: .keyboard, name: "Keyboard", message: nil, batteryLevel: 0.15, isLowBattery: true)
        ok(M.accessoryCompactLeadingSize(sensorHeight: 34) == CGSize(width: 30, height: 34), "leadingSize")
        ok(M.accessoryCompactTrailingSize(batteryLevel: 0.5, sensorHeight: 34) == CGSize(width: 31.5, height: 34), "trailingSize")
        ok(M.accessoryCompactTrailingSize(batteryLevel: nil, sensorHeight: 34).width == 0, "noBatteryNoTrailing")
        ok(M.ringDiameter(.compact) == 23 && M.ringDiameter(.expanded) == 36, "ringDiameter")
        // CircularProgressView line width per variant (0x2b1aecb58): minimal nil, compact 2.45, expanded 3, banner 4.
        ok(M.ringLineWidth(.compact) == 2.45 && M.ringLineWidth(.expanded) == 3 && M.ringLineWidth(.banner) == 4, "ringLineWidth")
        ok(M.ringIsRed(info) && !M.ringIsRed(AccessoryInfo(kind: .mouse, name: "m", message: nil, batteryLevel: 0.9, isLowBattery: false)),
           "ringColor")
        for k in [AccessoryKind.keyboard, .mouse, .trackpad, .gameController] {
            ok(NSImage(systemSymbolName: M.symbol(k), accessibilityDescription: nil) != nil, "symbolExists.\(k.rawValue)")
        }
        ok(AccessoryKind(rawValue: "gameController") == .gameController && AccessoryKind(rawValue: "pen") == nil, "kindRawValues")
    }

    /// SmartRouting compact reuses the accessory insets (0x2b1acbdc8 -> 0x2b1abe8c8).
    static func smartRouting() {
        typealias M = BannerMetrics
        ok(M.smartRoutingCompactLeadingSize(sensorHeight: 34) == M.accessoryCompactLeadingSize(sensorHeight: 34), "leadingSize")
        ok(M.smartRoutingCompactTrailingSize(batteryLevel: 0.4, sensorHeight: 34).width == 31.5
           && M.smartRoutingCompactTrailingSize(batteryLevel: nil, sensorHeight: 34).width == 0, "trailingSize")
        ok(NSImage(systemSymbolName: M.smartRoutingSymbol, accessibilityDescription: nil) != nil, "symbolExists")
        ok(M.smartRoutingCompactInsets == EdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 8.5), "smartRoutingCompactInsets")
        ok(M.smartRoutingExpandedInsets == EdgeInsets(top: 5, leading: 15, bottom: 5, trailing: 10), "smartRoutingExpandedInsets")
        ok(M.expandedMinHeight == 60 && M.expandedCenterMaxWidth == 200, "smartRoutingExpandedBounds")
        ok(M.assetCompactSize == CGSize(width: 20, height: 20) && M.assetExpandedSize == CGSize(width: 35, height: 30)
           && M.assetBannerSize == CGSize(width: 32, height: 32), "assetSizes")
    }

    /// ListeningModeSystemBannerContent (0x2b1ac151c..0x2b1ac32e8): insets, asset, private SF symbols.
    static func listeningMode() {
        typealias M = BannerMetrics
        ok(M.listeningModeCompactInsets == EdgeInsets(top: 0, leading: 9.5, bottom: 0, trailing: 9.5), "listeningModeCompactInsets")
        ok(M.listeningModeExpandedInsets == EdgeInsets(top: 5, leading: 9, bottom: 5, trailing: 12), "listeningModeExpandedInsets")
        ok(M.listeningModeCompactLeadingSize(sensorHeight: 34) == CGSize(width: 29.5, height: 34), "listeningModeCompactLeading")
        ok(M.listeningModeCompactTrailingSize(sensorHeight: 34) == CGSize(width: 29.5, height: 34), "listeningModeCompactTrailing")
        ok(M.listeningModeSymbol(.adaptive) == ("person.and.sparkles.fill", "waveform.circle.fill", false), "listeningModeSymbolAdaptive")
        ok(M.listeningModeSymbol(.noiseCancellation) == ("person.closed.fill", "earbuds", false), "listeningModeSymbolANC")
        ok(M.listeningModeSymbol(.transparency) == ("person.open.fill", "ear", false), "listeningModeSymbolTransparency")
        ok(M.listeningModeSymbol(.off) == ("person.closed.fill", "speaker.slash.fill", true), "listeningModeSymbolOff")
        ok(M.listeningModeTitle(.adaptive, language: "en", resources: [:]) == "Adaptive"
           && M.listeningModeTitle(.noiseCancellation, language: "en", resources: [:]) == "Noise Cancellation"
           && M.listeningModeTitle(.transparency, language: "en", resources: [:]) == "Transparency"
           && M.listeningModeTitle(.off, language: "en", resources: [:]) == "Off", "listeningModeTitlesEn")
        for mode in ListeningModeKind.allCases {
            let spec = M.listeningModeSymbol(mode)
            let img = BluetoothBannerAssets.privateSymbolNSImage(spec.privateName, fallbackPublic: spec.fallbackName)
            ok(img != nil, "listeningModePrivateSymbol.\(mode.rawValue)")
            let fallback = BluetoothBannerAssets.privateSymbolNSImage(spec.privateName, fallbackPublic: spec.fallbackName, classes: { _ in nil })
            ok(fallback != nil, "listeningModeFallbackSymbol.\(mode.rawValue)")
        }
    }

    /// ReverseRouteButton geometry (LTR/RTL) + LowBattery isCase localized copy (single ring only).
    static func reverseRouteAndLowBattery() {
        typealias M = BannerMetrics
        ok(M.reverseRouteSymbol == "arrow.uturn.backward", "reverseRouteSymbol")
        ok(M.reverseRouteCompactSize == 23 && M.reverseRouteCompactGlyphSize == 11, "reverseRouteCompactMetrics")
        ok(M.reverseRouteExpandedSize == 40 && M.reverseRouteExpandedGlyphSize == 14, "reverseRouteExpandedMetrics")
        let rr = SmartRoutingInfo(title: "AirPods Pro", message: "Moved to iPhone", batteryLevel: nil,
                                  needsAlerting: false, event: .reverseRoute, completionToken: 1)
        ok(M.smartRoutingCompactTrailingSize(rr, sensorHeight: 34) == CGSize(width: 31.5, height: 34), "reverseRouteCompactTrailingSize")
        let compactLTR = M.reverseRouteCompactButtonFrame(in: CGSize(width: 31.5, height: 34), isRTL: false)
        let compactRTL = M.reverseRouteCompactButtonFrame(in: CGSize(width: 31.5, height: 34), isRTL: true)
        ok(compactLTR == CGRect(x: 0, y: 5.5, width: 23, height: 23)
           && compactRTL == CGRect(x: 8.5, y: 5.5, width: 23, height: 23), "reverseRouteCompactButtonFrames")
        let expSize = CGSize(width: 280, height: 60)
        let expLTR = M.reverseRouteExpandedButtonFrame(in: expSize, isRTL: false)
        let expRTL = M.reverseRouteExpandedButtonFrame(in: expSize, isRTL: true)
        ok(expLTR == CGRect(x: 230, y: 10, width: 40, height: 40)
           && expRTL == CGRect(x: 10, y: 10, width: 40, height: 40), "reverseRouteExpandedButtonFrames")
        ok(M.smartRoutingLowBatteryText(isCase: true, language: "en", resources: [:]) == "Case Low Battery"
           && M.smartRoutingLowBatteryText(isCase: false, language: "en", resources: [:]) == "Low Battery", "lowBatteryCopyFallbackEn")
        ok(M.smartRoutingLowBatteryText(isCase: true, language: "vi", resources: [:]) == "Hộp sắp hết pin"
           && M.smartRoutingLowBatteryText(isCase: false, language: "vi", resources: [:]) == "Pin yếu", "lowBatteryCopyFallbackVi")
    }

    /// Every view renders at its metrics size (no fixed-size overflow).
    @MainActor static func renders() {
        func size<V: View>(_ v: V) -> CGSize? {
            let r = ImageRenderer(content: v)
            r.scale = 1
            return r.cgImage.map { CGSize(width: $0.width, height: $0.height) }
        }
        typealias M = BannerMetrics
        let h: CGFloat = 34
        let acc = AccessoryInfo(kind: .trackpad, name: "Trackpad", message: nil, batteryLevel: 0.5, isLowBattery: false)
        let sr = SmartRoutingInfo(title: "AirPods", message: nil, batteryLevel: 0.7, needsAlerting: false)
        let rr = SmartRoutingInfo(title: "AirPods Pro", message: "Moved to iPhone", batteryLevel: nil,
                                  needsAlerting: false, event: .reverseRoute, completionToken: 7)
        let lowCase = SmartRoutingInfo(title: "AirPods Pro", message: nil, batteryLevel: 0.08,
                                       needsAlerting: true, event: .lowBattery, isLowBattery: true,
                                       isCase: true, productID: 0x200e)
        let lm = ListeningModeInfo(mode: .adaptive, deviceName: "AirPods Pro", productID: 0x200e)
        let cases: [(String, CGSize?, CGSize)] = [
            ("batteryLeading", size(BatteryCompactLeading(state: charging).frame(height: h)), M.batteryCompactLeadingSize(charging, sensorHeight: h)),
            ("batteryTrailing", size(BatteryCompactTrailing(state: charging).frame(height: h)), M.batteryCompactTrailingSize(charging, sensorHeight: h)),
            ("warningExpanded", size(BatteryWarningExpanded(state: warning, onLowPowerMode: {})), M.batteryExpandedSize(hasBottomLine: true)),
            ("accessoryLeading", size(AccessoryCompactLeading(info: acc).frame(height: h)), M.accessoryCompactLeadingSize(sensorHeight: h)),
            ("accessoryTrailing", size(AccessoryCompactTrailing(info: acc).frame(height: h)), M.accessoryCompactTrailingSize(batteryLevel: 0.5, sensorHeight: h)),
            ("accessoryExpanded", size(AccessoryExpanded(info: acc)), M.accessoryExpandedSize(acc)),
            ("smartRoutingLeading", size(SmartRoutingCompactLeading(info: sr).frame(height: h)), M.smartRoutingCompactLeadingSize(sensorHeight: h)),
            ("smartRoutingTrailing", size(SmartRoutingCompactTrailing(info: sr).frame(height: h)), M.smartRoutingCompactTrailingSize(batteryLevel: 0.7, sensorHeight: h)),
            ("smartRoutingExpanded", size(SmartRoutingExpanded(info: sr)), M.smartRoutingExpandedSize(sr)),
            ("reverseRouteCompactTrailing", size(SmartRoutingCompactTrailing(info: rr).frame(height: h)), M.smartRoutingCompactTrailingSize(rr, sensorHeight: h)),
            ("reverseRouteExpanded", size(SmartRoutingExpanded(info: rr)), M.smartRoutingExpandedSize(rr)),
            ("lowBatteryCaseExpanded", size(SmartRoutingExpanded(info: lowCase)), M.smartRoutingExpandedSize(lowCase)),
            ("listeningModeLeading", size(ListeningModeCompactLeading(info: lm).frame(height: h)), M.listeningModeCompactLeadingSize(sensorHeight: h)),
            ("listeningModeTrailing", size(ListeningModeCompactTrailing(info: lm).frame(height: h)), M.listeningModeCompactTrailingSize(sensorHeight: h)),
            ("listeningModeExpanded", size(ListeningModeExpanded(info: lm)), M.listeningModeExpandedSize(lm)),
        ]
        for (name, got, want) in cases {
            ok(got.map { abs($0.width - ceil(want.width)) <= 1 && $0.height == ceil(want.height) } ?? false,
               "renders.\(name) (\(got.map { "\($0.width)x\($0.height)" } ?? "nil") vs \(want.width)x\(want.height))")
        }
    }
}
