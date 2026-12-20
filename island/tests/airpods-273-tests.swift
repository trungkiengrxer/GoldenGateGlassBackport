// Permanent regression tests for macOS 27.3 (26C5047e) proven AirPods & Bluetooth Accessory Banners
// on macOS 26.6 (25G72): payload parsing, timeout/expansion controller state, Reverse Route completion
// lifecycle (tap-only invoke, never on timeout/dismiss), LTR/RTL button hit-testing, and fail-closed
// AAAssetHelper / AABattery / CBProductInfo / private SF symbol resolvers.
import AppKit
import Foundation
import SwiftUI

private var failures = 0
private var checks = 0
private func ok(_ condition: Bool, _ name: String) {
    checks += 1
    print(condition ? "OK   airpods273.\(name)" : "FAIL airpods273.\(name)")
    if !condition { failures += 1 }
}

@main enum AirPods273Tests {
    static func main() {
        parsingListeningMode()
        parsingSmartRouting()
        parsingAccessoryAndBlocked()
        controllerTimeoutsAndExpansion()
        reverseRouteCompletionLifecycle()
        pointerAndRTLHitTesting()
        displayRoutingAndOutsideClick()
        runtimeAssetResolversAndFailClosed()
        print("airpods273 checks: \(checks), failures: \(failures)")
        exit(failures == 0 ? 0 : 1)
    }

    static func parsingListeningMode() {
        BluetoothBannerAssets.clearDeviceCache()
        let cases: [(Int, ListeningModeKind)] = [
            (0, .adaptive), (1, .noiseCancellation), (2, .transparency), (3, .off),
        ]
        for (raw, expected) in cases {
            if case let .listeningMode(info)? = parseOSD("showListeningModeChange:address:", [raw, "aa:bb:cc:dd:ee:ff"]) {
                ok(info.mode == expected && info.address == "aa:bb:cc:dd:ee:ff" && info.deviceName == "AirPods",
                   "parseListeningMode.\(raw)")
            } else {
                ok(false, "parseListeningMode.\(raw)")
            }
        }
        ok(parseOSD("showListeningModeChange:address:", [4, "aa:bb:cc:dd:ee:ff"]) == nil, "parseListeningModeUnknownFailsClosed")
        ok(parseOSD("showListeningModeChange:address:", [1, ""]) == nil, "parseListeningModeEmptyAddressFailsClosed")
        ok(parseOSD("showListeningModeChange:address:", [1, NSNull()]) == nil, "parseListeningModeNullAddressFailsClosed")

        // Device cache enrichment from prior SmartRouting userInfo
        _ = parseOSD("showSmartRoutingConnectedWithUserInfo:", [[
            "productID": 0x200e,
            "name": "Kien's AirPods Pro",
            "bluetoothAddress": "AA-BB-CC-DD-EE-FF",
            "color": 2,
            "case": false,
            "batteryLevel": 0.75,
        ]])
        if case let .listeningMode(enriched)? = parseOSD("showListeningModeChange:address:", [2, "aa:bb:cc:dd:ee:ff"]) {
            ok(enriched.mode == .transparency
               && enriched.deviceName == "Kien's AirPods Pro"
               && enriched.productID == 0x200e
               && enriched.colorCode == 2, "parseListeningModeEnrichedFromCache")
        } else {
            ok(false, "parseListeningModeEnrichedFromCache")
        }
    }

    static func parsingSmartRouting() {
        // Connected plain & with batteryLevel
        if case let .smartRouting(c0)? = parseOSD("showSmartRoutingConnected:", ["AirPods Max"]) {
            ok(c0.title == "AirPods Max" && c0.event == .connected && !c0.needsAlerting && c0.batteryLevel == nil,
               "parseConnectedPlain")
        } else {
            ok(false, "parseConnectedPlain")
        }

        // ConnectedWithUserInfo normal device (deviceType != 0x33 -> needsAlerting == false)
        if case let .smartRouting(c1)? = parseOSD("showSmartRoutingConnectedWithUserInfo:", [[
            "productID": 0x200e,
            "name": "AirPods Pro",
            "bluetoothAddress": "11:22:33:44:55:66",
            "case": false,
            "color": 0,
            "batteryLevel": 0.85,
            "deviceType": 0x10,
        ]]) {
            ok(c1.title == "AirPods Pro" && c1.event == .connected && !c1.needsAlerting
               && c1.productID == 0x200e && !c1.isCase && c1.batteryLevel == 0.85 && !c1.isLowBattery,
               "parseConnectedUserInfoNormal")
        } else {
            ok(false, "parseConnectedUserInfoNormal")
        }

        // ConnectedWithUserInfo deviceType == 0x33 -> needsAlerting == true (expanded)
        if case let .smartRouting(c33)? = parseOSD("showSmartRoutingConnectedWithUserInfo:", [[
            "productID": 0x200e,
            "name": "Hearing Aid",
            "deviceType": 0x33,
        ]]) {
            ok(c33.needsAlerting && c33.deviceType == 0x33, "parseConnectedUserInfoDeviceType33")
        } else {
            ok(false, "parseConnectedUserInfoDeviceType33")
        }

        // Empty userInfo fails closed
        ok(parseOSD("showSmartRoutingConnectedWithUserInfo:", [[:]]) == nil, "parseConnectedUserInfoEmptyFailsClosed")

        // ReverseRoute plain & WithUserInfo (with and without completionToken)
        if case let .smartRouting(r0)? = parseOSD("showSmartRoutingReverseRoute:text:completion:",
                                                  ["AirPods Pro", "Moved to iPhone"], completionToken: 42) {
            ok(r0.event == .reverseRoute && r0.title == "AirPods Pro" && r0.message == "Moved to iPhone"
               && !r0.needsAlerting && r0.completionToken == 42 && r0.hasCompletion, "parseReverseRoutePlain")
        } else {
            ok(false, "parseReverseRoutePlain")
        }
        if case let .smartRouting(r1)? = parseOSD("showSmartRoutingReverseRouteWithUserInfo:text:completion:",
                                                  [["productID": 0x200e, "name": "AirPods Pro", "deviceType": 0x33], "Moved to iPad"],
                                                  completionToken: 99) {
            ok(r1.event == .reverseRoute && r1.needsAlerting && r1.productID == 0x200e
               && r1.message == "Moved to iPad" && r1.completionToken == 99, "parseReverseRouteUserInfoDeviceType33")
        } else {
            ok(false, "parseReverseRouteUserInfoDeviceType33")
        }

        // showSmartRoutingLowBatteryWithUserInfo: -> needsAlerting == true (starts EXPANDED!)
        if case let .smartRouting(lbCase)? = parseOSD("showSmartRoutingLowBatteryWithUserInfo:", [[
            "productID": 0x200e,
            "name": "AirPods Pro",
            "case": true,
            "batteryLevel": 0.08,
        ]]) {
            ok(lbCase.event == .lowBattery && lbCase.needsAlerting && lbCase.isCase
               && lbCase.isLowBattery && lbCase.batteryLevel == 0.08
               && lbCase.message == BannerMetrics.smartRoutingLowBatteryText(isCase: true),
               "parseLowBatteryUserInfoCaseExpanded")
        } else {
            ok(false, "parseLowBatteryUserInfoCaseExpanded")
        }

        if case let .smartRouting(lbBuds)? = parseOSD("showSmartRoutingLowBatteryWithUserInfo:", [[
            "productID": 0x200e,
            "name": "AirPods Pro",
            "case": false,
            "batteryLevel": 0.09,
        ]]) {
            ok(lbBuds.event == .lowBattery && lbBuds.needsAlerting && !lbBuds.isCase
               && lbBuds.isLowBattery
               && lbBuds.message == BannerMetrics.smartRoutingLowBatteryText(isCase: false),
               "parseLowBatteryUserInfoBudsExpanded")
        } else {
            ok(false, "parseLowBatteryUserInfoBudsExpanded")
        }

        // Legacy showSmartRoutingLowBattery:productID:forCase:... -> needsAlerting == false (starts COMPACT!)
        if case let .smartRouting(lbLegacy)? = parseOSD(
            "showSmartRoutingLowBattery:productID:forCase:imageBundleIdentifier:imageName:batteryLevel:",
            ["AirPods Pro", 0x200e, true, "com.apple.BTUserNotifications", "Banner-PID-8206-Case", 0.07]
        ) {
            ok(lbLegacy.event == .lowBattery && !lbLegacy.needsAlerting && lbLegacy.isCase
               && lbLegacy.isLowBattery && lbLegacy.productID == 0x200e
               && lbLegacy.imageBundleIdentifier == "com.apple.BTUserNotifications"
               && lbLegacy.imageName == "Banner-PID-8206-Case" && lbLegacy.batteryLevel == 0.07,
               "parseLowBatteryLegacyCompact")
        } else {
            ok(false, "parseLowBatteryLegacyCompact")
        }
    }

    static func parsingAccessoryAndBlocked() {
        let typeMap: [(Int, AccessoryKind)] = [(0, .keyboard), (1, .mouse), (2, .trackpad), (3, .gameController)]
        for (raw, kind) in typeMap {
            if case let .accessory(acc)? = parseOSD("showAccessoryWithType:text:batteryLevel:", [raw, "Connected", 0.15]) {
                ok(acc.kind == kind && acc.message == "Connected" && acc.batteryLevel == 0.15 && acc.isLowBattery,
                   "parseAccessoryWithType.\(raw)")
            } else {
                ok(false, "parseAccessoryWithType.\(raw)")
            }
        }
        ok(parseOSD("showAccessoryWithType:text:batteryLevel:", [4, "Unknown", 0.5]) == nil, "parseAccessoryWithTypeInvalidFailsClosed")
        // Blocked on 26.6: showSmartRoutingAutoConnectedWithUserInfo:completion: MUST NOT be consumed!
        ok(parseOSD("showSmartRoutingAutoConnectedWithUserInfo:completion:", [["productID": 0x200e, "name": "AirPods"]]) == nil,
           "autoConnectedBlockedNotConsumed")
    }

    static func controllerTimeoutsAndExpansion() {
        // 1. ListeningMode: starts compact, 4.0s timeout, click toggles compact <-> expanded
        var c = IslandController()
        let lm = ListeningModeInfo(mode: .noiseCancellation, deviceName: "AirPods Pro", productID: 0x200e)
        ok(c.handle(.listeningMode(lm), now: 10) && !c.isBannerExpanded && c.deadline == 14, "listeningModeCompact4s")
        ok(c.toggleBannerExpansion(now: 12) && c.isBannerExpanded && c.deadline == 16, "listeningModeExpand")
        ok(c.toggleBannerExpansion(now: 13) && !c.isBannerExpanded && c.deadline == 17, "listeningModeCollapse")
        c.tick(now: 17)
        ok(c.presentation == nil, "listeningModeExpires")

        // 2. SmartRouting Connected: starts compact, click toggles expanded
        let conn = SmartRoutingInfo(title: "AirPods Pro", message: nil, batteryLevel: 0.8, needsAlerting: false)
        ok(c.handle(.smartRouting(conn), now: 20) && !c.isBannerExpanded && c.deadline == 24, "connectedCompact4s")
        ok(c.toggleBannerExpansion(now: 21) && c.isBannerExpanded && c.deadline == 25, "connectedExpand")

        // 3. SmartRouting LowBattery WithUserInfo: starts EXPANDED (needsAlerting = true)
        let lowExp = SmartRoutingInfo(title: "AirPods Pro", message: "Case Low Battery", batteryLevel: 0.08,
                                      needsAlerting: true, event: .lowBattery, isLowBattery: true, isCase: true)
        ok(c.handle(.smartRouting(lowExp), now: 30) && c.isBannerExpanded && c.deadline == 34, "lowBatteryUserInfoStartsExpanded")
        ok(c.toggleBannerExpansion(now: 31) && !c.isBannerExpanded && c.deadline == 35, "lowBatteryCanCollapse")

        // 4. SmartRouting LowBattery legacy: starts COMPACT (needsAlerting = false), expands on click
        let lowLegacy = SmartRoutingInfo(title: "AirPods Pro", message: "Low Battery", batteryLevel: 0.08,
                                         needsAlerting: false, event: .lowBattery, isLowBattery: true, isCase: false)
        ok(c.handle(.smartRouting(lowLegacy), now: 40) && !c.isBannerExpanded && c.deadline == 44, "lowBatteryLegacyStartsCompact")
        ok(c.toggleBannerExpansion(now: 41) && c.isBannerExpanded && c.deadline == 45, "lowBatteryLegacyExpandsOnClick")

        // 5. Accessory: starts compact, expands on click
        let acc = AccessoryInfo(kind: .mouse, name: "Magic Mouse", message: "Connected", batteryLevel: 0.4, isLowBattery: false)
        ok(c.handle(.accessory(acc), now: 50) && !c.isBannerExpanded && c.deadline == 54, "accessoryCompact4s")
        ok(c.toggleBannerExpansion(now: 51) && c.isBannerExpanded && c.deadline == 55, "accessoryExpandsOnClick")

        // 6. ReverseRoute timeout: completion != nil -> 20.0s, completion == nil -> 4.0s
        let rrNoCompletion = SmartRoutingInfo(title: "AirPods", message: "Moved to iPhone", batteryLevel: nil,
                                              needsAlerting: false, event: .reverseRoute, completionToken: 0)
        ok(c.handle(.smartRouting(rrNoCompletion), now: 60) && !c.isBannerExpanded && c.deadline == 64, "reverseRouteNoCompletion4s")

        let rrWithCompletion = SmartRoutingInfo(title: "AirPods", message: "Moved to iPhone", batteryLevel: nil,
                                                needsAlerting: false, event: .reverseRoute, completionToken: 77)
        ok(c.handle(.smartRouting(rrWithCompletion), now: 70) && !c.isBannerExpanded && c.deadline == 90, "reverseRouteWithCompletion20s")
        ok(c.toggleBannerExpansion(now: 75) && c.isBannerExpanded && c.deadline == 95, "reverseRouteExpandRefreshes20s")
    }

    static func reverseRouteCompletionLifecycle() {
        // Explicit user tap consumes token ONCE and leaves zero discarded tokens
        var c = IslandController()
        let rr1 = SmartRoutingInfo(title: "AirPods", message: "Moved", batteryLevel: nil,
                                   needsAlerting: false, event: .reverseRoute, completionToken: 101)
        _ = c.handle(.smartRouting(rr1), now: 0)
        let consumed = c.consumeReverseRouteCompletion()
        ok(consumed == 101 && c.presentation == nil && c.consumeReverseRouteCompletion() == nil
           && c.drainDiscardedCompletionTokens().isEmpty, "reverseRouteTapConsumesOnce")

        // Timeout discards token (never invoked!)
        let rr2 = SmartRoutingInfo(title: "AirPods", message: "Moved", batteryLevel: nil,
                                   needsAlerting: false, event: .reverseRoute, completionToken: 102)
        _ = c.handle(.smartRouting(rr2), now: 0)
        c.tick(now: 20)
        ok(c.presentation == nil && c.drainDiscardedCompletionTokens() == [102], "reverseRouteTimeoutDiscards")

        // removeSmartRoutingForEvent: discards token (never invoked!)
        let rr3 = SmartRoutingInfo(title: "AirPods", message: "Moved", batteryLevel: nil,
                                   needsAlerting: false, event: .reverseRoute, completionToken: 103)
        _ = c.handle(.smartRouting(rr3), now: 0)
        _ = c.handle(.smartRoutingRemoved, now: 1)
        ok(c.presentation == nil && c.drainDiscardedCompletionTokens() == [103], "reverseRouteRemoveDiscards")

        // Replacement by another banner discards previous token (never invoked!)
        let rr4 = SmartRoutingInfo(title: "AirPods", message: "Moved", batteryLevel: nil,
                                   needsAlerting: false, event: .reverseRoute, completionToken: 104)
        _ = c.handle(.smartRouting(rr4), now: 0)
        _ = c.handle(.listeningMode(ListeningModeInfo(mode: .off, deviceName: "AirPods")), now: 1)
        ok(c.drainDiscardedCompletionTokens() == [104], "reverseRouteReplacedDiscards")

        // MultiDisplayController display removal discards pending token
        var mdc = MultiDisplayController(disabled: false, emulate: true)
        let d1 = DisplayDescriptor(displayID: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                   scale: 2, isMain: true, hasHardwareAperture: true)
        _ = mdc.updateDisplays([d1])
        _ = mdc.handleOSD("showSmartRoutingReverseRoute:text:completion:", ["AirPods", "Moved"], completionToken: 105, now: 0)
        _ = mdc.updateDisplays([])
        ok(mdc.drainDiscardedCompletionTokens() == [105], "multiDisplayRemoveDiscardsToken")
    }

    static func pointerAndRTLHitTesting() {
        // Compact tap on ReverseRouteButton -> .reverseRoute (both LTR & RTL)
        let trailingSize = CGSize(width: 31.5, height: 34)
        let ltrCompactRect = BannerMetrics.reverseRouteCompactButtonFrame(in: trailingSize, isRTL: false)
        let rtlCompactRect = BannerMetrics.reverseRouteCompactButtonFrame(in: trailingSize, isRTL: true)
        ok(ltrCompactRect.contains(CGPoint(x: 11, y: 17)) && !ltrCompactRect.contains(CGPoint(x: 28, y: 17)), "compactButtonHitLTR")
        ok(rtlCompactRect.contains(CGPoint(x: 20, y: 17)) && !rtlCompactRect.contains(CGPoint(x: 3, y: 17)), "compactButtonHitRTL")

        // Expanded tap on ReverseRouteButton -> .reverseRoute (both LTR & RTL)
        let expSize = CGSize(width: 280, height: 60)
        let ltrExpRect = BannerMetrics.reverseRouteExpandedButtonFrame(in: expSize, isRTL: false)
        let rtlExpRect = BannerMetrics.reverseRouteExpandedButtonFrame(in: expSize, isRTL: true)
        ok(ltrExpRect.contains(CGPoint(x: 250, y: 30)) && !ltrExpRect.contains(CGPoint(x: 30, y: 30)), "expandedButtonHitLTR")
        ok(rtlExpRect.contains(CGPoint(x: 30, y: 30)) && !rtlExpRect.contains(CGPoint(x: 250, y: 30)), "expandedButtonHitRTL")

        var ptr = BannerPointerState()
        // Compact tap on ReverseRoute button triggers .reverseRoute (not expand)
        ok(ptr.handle(phase: .began, point: CGPoint(x: 10, y: 17), expanded: false, onReverseRouteButton: true) == .none
           && ptr.handle(phase: .ended, point: CGPoint(x: 10, y: 17), expanded: false, onReverseRouteButton: true) == .reverseRoute,
           "pointerCompactReverseRoute")
        // Compact tap outside button triggers .expand
        ok(ptr.handle(phase: .began, point: CGPoint(x: 10, y: 17), expanded: false, onReverseRouteButton: false) == .none
           && ptr.handle(phase: .ended, point: CGPoint(x: 10, y: 17), expanded: false, onReverseRouteButton: false) == .expand,
           "pointerCompactExpand")
        // Expanded tap outside button triggers .collapse
        ok(ptr.handle(phase: .began, point: CGPoint(x: 120, y: 30), expanded: true, onReverseRouteButton: false) == .none
           && ptr.handle(phase: .ended, point: CGPoint(x: 120, y: 30), expanded: true, onReverseRouteButton: false) == .collapse,
           "pointerExpandedCollapse")
        // Drag off button cancels reverse route
        ok(ptr.handle(phase: .began, point: CGPoint(x: 250, y: 30), expanded: true, onReverseRouteButton: true) == .none
           && ptr.handle(phase: .changed, point: CGPoint(x: 250, y: 30), expanded: true, onReverseRouteButton: false) == .none
           && ptr.handle(phase: .ended, point: CGPoint(x: 250, y: 30), expanded: true, onReverseRouteButton: false) == .none,
           "pointerDragOffCancelsButton")
        // Press outside then release inside button does NOT trigger button
        ok(ptr.handle(phase: .began, point: CGPoint(x: 200, y: 30), expanded: true, onReverseRouteButton: false) == .none
           && ptr.handle(phase: .ended, point: CGPoint(x: 250, y: 30), expanded: true, onReverseRouteButton: true) == .none,
           "pointerDragOntoButtonIgnored")
    }

    static func displayRoutingAndOutsideClick() {
        // DisplayRouter consumes parsed AirPods/Accessory banners when an active display exists,
        // and forwards when no active display or unparsed payload.
        ok(!DisplayRouter.shouldForwardToClassicOSD("showListeningModeChange:address:", [0, "aa:bb"], activeDisplayIDs: [1], mainDisplayID: 1),
           "routerConsumesListeningMode")
        ok(DisplayRouter.shouldForwardToClassicOSD("showListeningModeChange:address:", [99, "aa:bb"], activeDisplayIDs: [1], mainDisplayID: 1),
           "routerForwardsInvalidListeningMode")
        ok(DisplayRouter.shouldForwardToClassicOSD("showListeningModeChange:address:", [0, "aa:bb"], activeDisplayIDs: [], mainDisplayID: nil),
           "routerForwardsWhenNoDisplay")
        ok(!DisplayRouter.shouldForwardToClassicOSD("showSmartRoutingConnectedWithUserInfo:", [["productID": 0x200e, "name": "AirPods"]],
                                                    activeDisplayIDs: [1], mainDisplayID: 1), "routerConsumesSmartRoutingUserInfo")
        ok(!DisplayRouter.shouldForwardToClassicOSD("showSmartRoutingReverseRouteWithUserInfo:text:completion:",
                                                    [["productID": 0x200e, "name": "AirPods"], "Moved"],
                                                    activeDisplayIDs: [1], mainDisplayID: 1), "routerConsumesReverseRoute")
        ok(!DisplayRouter.shouldForwardToClassicOSD("showSmartRoutingLowBatteryWithUserInfo:",
                                                    [["productID": 0x200e, "name": "AirPods", "case": true, "batteryLevel": 0.08]],
                                                    activeDisplayIDs: [1], mainDisplayID: 1), "routerConsumesLowBatteryUserInfo")
        ok(!DisplayRouter.shouldForwardToClassicOSD("showAccessory:text:batteryLevel:", ["Magic Mouse", "Connected", 0.5],
                                                    activeDisplayIDs: [1], mainDisplayID: 1), "routerConsumesAccessory")
        ok(DisplayRouter.shouldForwardToClassicOSD("showSmartRoutingAutoConnectedWithUserInfo:completion:",
                                                   [["productID": 0x200e, "name": "AirPods"]],
                                                   activeDisplayIDs: [1], mainDisplayID: 1), "routerForwardsBlockedAutoConnected")
        ok(OutsideClickDismissal.shouldArm(isPassiveOrLiveExpanded: false, isFocusExpanded: false, isBannerExpanded: true)
           && !OutsideClickDismissal.shouldArm(isPassiveOrLiveExpanded: false, isFocusExpanded: false, isBannerExpanded: false),
           "outsideClickArmsForExpandedBanner")
    }

    static func runtimeAssetResolversAndFailClosed() {
        // Live 26.6 runtime verification (AAAssetHelper + BTUserNotifications + AABattery + CBProductInfo)
        ok(BluetoothBannerAssets.assetHelperFailure() == nil, "liveAssetHelperContract")
        ok(BluetoothBannerAssets.userNotificationsBundleFailure() == nil, "liveUserNotificationsBundleContract")
        ok(BluetoothBannerAssets.batteryThresholdFailure() == nil, "liveAABatteryContract")
        ok(BluetoothBannerAssets.productInfoFailure() == nil, "liveCBProductInfoContract")
        ok(BluetoothBannerAssets.internalSymbolFailure() == nil, "liveInternalSymbolContract")

        ok(BluetoothBannerAssets.assetName(productID: 0x200e, colorCode: 0, isCase: false) == "Banner-PID-8206",
           "liveAssetNameBuds")
        ok(BluetoothBannerAssets.assetName(productID: 0x200e, colorCode: 0, isCase: true) == "Banner-PID-8206-Case",
           "liveAssetNameCase")
        let budsImg = BluetoothBannerAssets.productImage(productID: 0x200e, colorCode: 0, isCase: false)
        let caseImg = BluetoothBannerAssets.productImage(productID: 0x200e, colorCode: 0, isCase: true)
        ok(budsImg != nil && budsImg!.size.width > 0 && budsImg!.size.height > 0, "liveProductImageBuds")
        ok(caseImg != nil && caseImg!.size.width > 0 && caseImg!.size.height > 0, "liveProductImageCase")

        ok(BluetoothBannerAssets.productName(productID: 0x200e) == "AirPods Pro", "liveCBProductName")
        ok(BluetoothBannerAssets.productSymbolName(productID: 0x200e, isCase: false) == "airpods.pro", "liveCBSymbolMain")
        ok(BluetoothBannerAssets.productSymbolName(productID: 0x200e, isCase: true) == "airpods.pro.chargingcase.wireless.fill",
           "liveCBSymbolCase")

        // AABattery.isLow live checks (AirPods Pro 0x200e: main lowLevel=0.20, case lowLevel=0.25)
        ok(BluetoothBannerAssets.isLowBattery(level: 0.15, productID: 0x200e, isCase: false)
           && !BluetoothBannerAssets.isLowBattery(level: 0.50, productID: 0x200e, isCase: false), "liveAABatteryMainThreshold")
        ok(BluetoothBannerAssets.isLowBattery(level: 0.25, productID: 0x200e, isCase: true)
           && !BluetoothBannerAssets.isLowBattery(level: 0.50, productID: 0x200e, isCase: true), "liveAABatteryCaseThreshold")

        // Fail-closed checks with injected missing classes
        let missing: GGClassLookup = { _ in nil }
        ok(BluetoothBannerAssets.assetHelperFailure(classes: missing) != nil, "failClosedAssetHelper")
        ok(BluetoothBannerAssets.userNotificationsBundleFailure(classes: missing) != nil, "failClosedBundle")
        ok(BluetoothBannerAssets.batteryThresholdFailure(classes: missing) != nil, "failClosedAABattery")
        ok(BluetoothBannerAssets.productInfoFailure(classes: missing) != nil, "failClosedCBProductInfo")
        ok(BluetoothBannerAssets.internalSymbolFailure(classes: missing) != nil, "failClosedInternalSymbol")
        ok(BluetoothBannerAssets.productImage(productID: 0x200e, classes: missing) == nil, "failClosedProductImageNil")
        ok(BluetoothBannerAssets.isLowBattery(level: 0.09, productID: 0x200e, classes: missing)
           && !BluetoothBannerAssets.isLowBattery(level: 0.10, productID: 0x200e, classes: missing),
           "failClosedBatteryFallbackThreshold")
    }
}
