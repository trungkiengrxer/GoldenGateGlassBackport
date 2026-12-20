// System banners from 27.3 SystemBannerUI: battery (LowBatterySystemBannerContent), HID accessory
// (AccessorySystemBannerContent) and headphones/speaker connect (SmartRoutingSystemBannerContent).
// Values and addresses: docs/RE-27-BEHAVIOR.md sections 19 and 20. [V] read from the binary, [I] inferred, [?] unknown.
import AppKit
import ObjectiveC
import SwiftUI

struct BatteryState: Equatable {
    var level: Double
    var isCharging: Bool
    var isLowPowerMode: Bool
    var isWarning: Bool   // IOPS warning level Early
}

enum AccessoryKind: String {
    case keyboard, mouse, trackpad, gameController   // userInfo "type" (sub_2b1afe198) [V]

    /// Verified 26.6 SystemBanner.framework SystemBannerAccessoryType raw values: 0=keyboard, 1=mouse, 2=trackpad, 3=gameController.
    init?(bannerType: Int) {
        switch bannerType {
        case 0: self = .keyboard
        case 1: self = .mouse
        case 2: self = .trackpad
        case 3: self = .gameController
        default: return nil
        }
    }

    func defaultName(language: String = BannerMetrics.language) -> String {
        let vi = language.hasPrefix("vi")
        switch self {
        case .keyboard: return vi ? "Bàn phím" : "Keyboard"
        case .mouse: return vi ? "Chuột" : "Mouse"
        case .trackpad: return vi ? "Bàn di chuột" : "Trackpad"
        case .gameController: return vi ? "Tay cầm chơi game" : "Game Controller"
        }
    }
}

struct AccessoryInfo: Equatable {
    var kind: AccessoryKind
    var name: String
    var message: String?
    var batteryLevel: Double?
    var isLowBattery: Bool
    var productID: UInt32? = nil
    var colorCode: UInt8 = 0

    init(kind: AccessoryKind, name: String, message: String?, batteryLevel: Double?, isLowBattery: Bool,
         productID: UInt32? = nil, colorCode: UInt8 = 0) {
        self.kind = kind
        self.name = name
        self.message = message
        self.batteryLevel = batteryLevel
        self.isLowBattery = isLowBattery
        self.productID = productID
        self.colorCode = colorCode
    }
}

/// Verified 27.3 ListeningModeSystemBannerContent.Mode (0x2b1ac151c..0x2b1ac32e8) and 26.6 SystemBannerListeningMode.
enum ListeningModeKind: Int, Equatable, CaseIterable {
    case adaptive = 0
    case noiseCancellation = 1
    case transparency = 2
    case off = 3
}

struct ListeningModeInfo: Equatable {
    var mode: ListeningModeKind
    var deviceName: String
    var address: String? = nil
    var productID: UInt32? = nil
    var colorCode: UInt8 = 0
    var imageBundleIdentifier: String? = nil
    var imageName: String? = nil
    var fallbackSymbol: String? = nil

    init(mode: ListeningModeKind, deviceName: String, address: String? = nil, productID: UInt32? = nil,
         colorCode: UInt8 = 0, imageBundleIdentifier: String? = nil, imageName: String? = nil,
         fallbackSymbol: String? = nil) {
        self.mode = mode
        self.deviceName = deviceName
        self.address = address
        self.productID = productID
        self.colorCode = colorCode
        self.imageBundleIdentifier = imageBundleIdentifier
        self.imageName = imageName
        self.fallbackSymbol = fallbackSymbol
    }
}

/// Verified 27.3 SmartRoutingSystemBannerContent.Event (autoConnected=3 is [BLOCKED ON 26.6] and intentionally excluded).
enum SmartRoutingEvent: Int, Equatable {
    case connected = 0
    case reverseRoute = 1
    case lowBattery = 2
}

struct SmartRoutingInfo: Equatable {
    var title: String
    var message: String?
    var batteryLevel: Double?
    var needsAlerting: Bool
    var event: SmartRoutingEvent
    var isLowBattery: Bool
    var isCase: Bool
    var productID: UInt32?
    var colorCode: UInt8
    var deviceType: UInt32?
    var imageBundleIdentifier: String?
    var imageName: String?
    var fallbackSymbol: String?
    var completionToken: UInt64

    var hasCompletion: Bool { completionToken != 0 }

    init(title: String, message: String?, batteryLevel: Double?, needsAlerting: Bool,
         event: SmartRoutingEvent = .connected, isLowBattery: Bool? = nil, isCase: Bool = false,
         productID: UInt32? = nil, colorCode: UInt8 = 0, deviceType: UInt32? = nil,
         imageBundleIdentifier: String? = nil, imageName: String? = nil, fallbackSymbol: String? = nil,
         completionToken: UInt64 = 0) {
        self.title = title
        self.message = message
        self.batteryLevel = batteryLevel
        self.needsAlerting = needsAlerting
        self.event = event
        self.isLowBattery = isLowBattery ?? (event == .lowBattery ? true : (batteryLevel.map { $0 < 0.1 } ?? false))
        self.isCase = isCase
        self.productID = productID
        self.colorCode = colorCode
        self.deviceType = deviceType
        self.imageBundleIdentifier = imageBundleIdentifier
        self.imageName = imageName
        self.fallbackSymbol = fallbackSymbol
        self.completionToken = completionToken
    }
}

/// Fail-closed runtime resolvers for 26.6 Bluetooth artwork (`AAAssetHelper` + `com.apple.BTUserNotifications`),
/// low-battery thresholds (`AABattery.isLow`), `CBProductInfo` fallback symbols/names, and private SF Symbols.
enum BluetoothBannerAssets {
    static let btUserNotificationsBundleID = "com.apple.BTUserNotifications"
    static let defaultAudioAccessoryFrameworks = [
        "/System/Library/PrivateFrameworks/AudioAccessoryServices.framework",
        "/System/Library/Frameworks/CoreBluetooth.framework",
        "/System/Library/Frameworks/UserNotifications.framework",
    ]

    private struct CacheKey: Hashable {
        let productID: UInt32
        let colorCode: UInt8
        let isCase: Bool
        let bundleID: String
        let imageName: String
    }

    struct KnownDevice: Equatable {
        var name: String
        var productID: UInt32?
        var colorCode: UInt8
    }

    private static let lock = NSLock()
    private static var runtimeFrameworksAttempted = false
    private static var imageCache: [CacheKey: NSImage?] = [:]
    private static var deviceByAddress: [String: KnownDevice] = [:]

    private static func ensureRuntimeFrameworksLoadedIfDefault(_ isDefaultLookup: Bool) {
        guard isDefaultLookup else { return }
        lock.lock()
        let already = runtimeFrameworksAttempted
        runtimeFrameworksAttempted = true
        lock.unlock()
        guard !already else { return }
        for path in defaultAudioAccessoryFrameworks {
            _ = Bundle(path: path)?.load()
        }
    }

    private static func normalizeAddress(_ address: String) -> String {
        address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "-", with: ":")
    }

    static func recordDevice(address: String?, name: String?, productID: UInt32?, colorCode: UInt8) {
        guard let address, !address.isEmpty, let name, !name.isEmpty else { return }
        let key = normalizeAddress(address)
        lock.lock()
        if deviceByAddress.count > 64 { deviceByAddress.removeAll() }
        deviceByAddress[key] = KnownDevice(name: name, productID: productID, colorCode: colorCode)
        lock.unlock()
    }

    static func lookupDevice(address: String) -> KnownDevice? {
        let key = normalizeAddress(address)
        lock.lock()
        defer { lock.unlock() }
        return deviceByAddress[key]
    }

    static func clearDeviceCache() {
        lock.lock()
        deviceByAddress.removeAll()
        lock.unlock()
    }

    static func looksLikeBluetoothAddress(_ value: String) -> Bool {
        let normalized = normalizeAddress(value)
        let parts = normalized.split(separator: ":")
        guard parts.count == 6 else { return false }
        return parts.allSatisfy { $0.count == 2 && $0.allSatisfy(\.isHexDigit) }
    }

    static func assetHelperFailure(classes: GGClassLookup? = nil) -> String? {
        ensureRuntimeFrameworksLoadedIfDefault(classes == nil)
        let lookup = classes ?? NSClassFromString
        return ggMethodFailure(lookup("AAAssetHelper"), "bluetoothProductIDToAsset:withColor:isCase:", "@28@0:8I16C20c24", classMethod: true)
    }

    static func userNotificationsBundleFailure(classes: GGClassLookup? = nil) -> String? {
        ensureRuntimeFrameworksLoadedIfDefault(classes == nil)
        let lookup = classes ?? NSClassFromString
        return ggMethodFailure(lookup("NSBundle"), "userNotificationsBundleWithIdentifier:", "@24@0:8@16", classMethod: true)
    }

    static func batteryThresholdFailure(classes: GGClassLookup? = nil) -> String? {
        ensureRuntimeFrameworksLoadedIfDefault(classes == nil)
        let lookup = classes ?? NSClassFromString
        let cls: AnyClass? = lookup("AABattery")
        return ggMethodFailure(cls, "initWithLevel:productID:state:type:", "@44@0:8d16I24q28q36")
            ?? ggMethodFailure(cls, "isLow", "c16@0:8")
    }

    static func productInfoFailure(classes: GGClassLookup? = nil) -> String? {
        ensureRuntimeFrameworksLoadedIfDefault(classes == nil)
        let lookup = classes ?? NSClassFromString
        let cls: AnyClass? = lookup("CBProductInfo")
        return ggMethodFailure(cls, "productInfoWithProductID:", "@20@0:8I16", classMethod: true)
            ?? ggMethodsFailure(cls, [
                ("productName", "@16@0:8"),
                ("sfSymbolNameMain", "@16@0:8"),
                ("sfSymbolNameCase", "@16@0:8"),
            ])
    }

    static func internalSymbolFailure(classes: GGClassLookup? = nil) -> String? {
        let lookup = classes ?? NSClassFromString
        return ggMethodFailure(lookup("NSImage"), "_imageWithSystemSymbolName:", "@24@0:8@16", classMethod: true)
    }

    static func assetName(productID: UInt32, colorCode: UInt8 = 0, isCase: Bool = false,
                          classes: GGClassLookup? = nil) -> String? {
        guard productID != 0, assetHelperFailure(classes: classes) == nil else { return nil }
        let lookup = classes ?? NSClassFromString
        guard let cls = lookup("AAAssetHelper") else { return nil }
        let sel = NSSelectorFromString("bluetoothProductIDToAsset:withColor:isCase:")
        guard let method = class_getClassMethod(cls, sel) else { return nil }
        typealias Fn = @convention(c) (AnyObject, Selector, UInt32, UInt8, Int8) -> NSString?
        let fn = unsafeBitCast(method_getImplementation(method), to: Fn.self)
        guard let name = fn(cls, sel, productID, colorCode, isCase ? 1 : 0) as String?, !name.isEmpty else { return nil }
        return name
    }

    static func userNotificationsBundle(identifier: String = btUserNotificationsBundleID,
                                        classes: GGClassLookup? = nil) -> Bundle? {
        guard !identifier.isEmpty, userNotificationsBundleFailure(classes: classes) == nil else { return nil }
        let lookup = classes ?? NSClassFromString
        guard let cls = lookup("NSBundle") else { return nil }
        let sel = NSSelectorFromString("userNotificationsBundleWithIdentifier:")
        guard let method = class_getClassMethod(cls, sel) else { return nil }
        typealias Fn = @convention(c) (AnyObject, Selector, NSString) -> AnyObject?
        let fn = unsafeBitCast(method_getImplementation(method), to: Fn.self)
        return fn(cls, sel, identifier as NSString) as? Bundle
    }

    static func productImage(productID: UInt32?, colorCode: UInt8 = 0, isCase: Bool = false,
                             imageBundleIdentifier: String? = nil, imageName: String? = nil,
                             classes: GGClassLookup? = nil) -> NSImage? {
        let resolvedBundleID = (imageBundleIdentifier?.isEmpty == false ? imageBundleIdentifier : nil) ?? btUserNotificationsBundleID
        let explicitName = (imageName?.isEmpty == false ? imageName : nil)
        let pid = productID ?? 0
        guard explicitName != nil || pid != 0 else { return nil }

        let useCache = (classes == nil)
        let key = CacheKey(productID: pid, colorCode: colorCode, isCase: isCase,
                           bundleID: resolvedBundleID, imageName: explicitName ?? "")
        if useCache {
            lock.lock()
            if let hit = imageCache[key] {
                lock.unlock()
                return hit
            }
            lock.unlock()
        }

        var found: NSImage?
        let targetName = explicitName ?? (pid != 0 ? assetName(productID: pid, colorCode: colorCode, isCase: isCase, classes: classes) : nil)
        if let targetName, !targetName.isEmpty {
            if let bundle = userNotificationsBundle(identifier: resolvedBundleID, classes: classes) ?? Bundle(identifier: resolvedBundleID),
               let img = bundle.image(forResource: targetName), img.size.width > 0, img.size.height > 0 {
                found = img
            }
        }

        if useCache {
            lock.lock()
            if imageCache.count > 128 { imageCache.removeAll() }
            imageCache[key] = found
            lock.unlock()
        }
        return found
    }

    private static func productInfoObject(productID: UInt32, classes: GGClassLookup? = nil) -> NSObject? {
        guard productID != 0, productInfoFailure(classes: classes) == nil else { return nil }
        let lookup = classes ?? NSClassFromString
        guard let cls = lookup("CBProductInfo") else { return nil }
        let sel = NSSelectorFromString("productInfoWithProductID:")
        guard let method = class_getClassMethod(cls, sel) else { return nil }
        typealias Fn = @convention(c) (AnyObject, Selector, UInt32) -> AnyObject?
        let fn = unsafeBitCast(method_getImplementation(method), to: Fn.self)
        return fn(cls, sel, productID) as? NSObject
    }

    static func productName(productID: UInt32, classes: GGClassLookup? = nil) -> String? {
        guard let info = productInfoObject(productID: productID, classes: classes) else { return nil }
        let sel = NSSelectorFromString("productName")
        guard info.responds(to: sel), let name = info.perform(sel)?.takeUnretainedValue() as? String, !name.isEmpty else { return nil }
        return name
    }

    static func productSymbolName(productID: UInt32, isCase: Bool = false, classes: GGClassLookup? = nil) -> String? {
        guard let info = productInfoObject(productID: productID, classes: classes) else { return nil }
        let sel = NSSelectorFromString(isCase ? "sfSymbolNameCase" : "sfSymbolNameMain")
        guard info.responds(to: sel), let sym = info.perform(sel)?.takeUnretainedValue() as? String, !sym.isEmpty else { return nil }
        return sym
    }

    /// 27.3 `0x1004a7678` / 26.6 `0x1001b62e0`: queries `AABattery(level:productID:state:1, type: isCase ? 1 : 4).isLow`
    /// with fail-closed encoding check; falls back to `< 0.1` (`0x1004a838c`) when productID or AABattery is unavailable.
    static func isLowBattery(level: Double, productID: UInt32?, isCase: Bool = false,
                             classes: GGClassLookup? = nil) -> Bool {
        let clamped = min(max(level, 0), 1)
        guard let productID, productID != 0, batteryThresholdFailure(classes: classes) == nil else {
            return clamped < 0.1
        }
        let lookup = classes ?? NSClassFromString
        guard let cls = lookup("AABattery") as? NSObject.Type else { return clamped < 0.1 }
        let initSel = NSSelectorFromString("initWithLevel:productID:state:type:")
        let isLowSel = NSSelectorFromString("isLow")
        guard let initMethod = class_getInstanceMethod(cls, initSel),
              let lowMethod = class_getInstanceMethod(cls, isLowSel) else { return clamped < 0.1 }
        typealias AllocFn = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
        typealias InitFn = @convention(c) (UnsafeMutableRawPointer, Selector, Double, UInt32, Int, Int) -> Unmanaged<AnyObject>?
        typealias IsLowFn = @convention(c) (AnyObject, Selector) -> Int8
        let allocSel = NSSelectorFromString("alloc")
        guard let allocMethod = class_getClassMethod(cls, allocSel) else { return clamped < 0.1 }
        let allocFn = unsafeBitCast(method_getImplementation(allocMethod), to: AllocFn.self)
        let initFn = unsafeBitCast(method_getImplementation(initMethod), to: InitFn.self)
        let isLowFn = unsafeBitCast(method_getImplementation(lowMethod), to: IsLowFn.self)
        guard let allocated = allocFn(cls, allocSel) else { return clamped < 0.1 }
        // Verified 26.6 ControlCenter 0x1001b62e0: state = 1, type = isCase ? 1 (Case) : 4 (Main).
        guard let battery = initFn(allocated.toOpaque(), initSel, clamped, productID, 1, isCase ? 1 : 4)?.takeRetainedValue() else {
            return clamped < 0.1
        }
        return isLowFn(battery, isLowSel) != 0
    }

    /// Resolves a private SF symbol via `+[NSImage _imageWithSystemSymbolName:]` (26.6 verified `[V]`),
    /// falling back to `+[NSImage imageWithPrivateSystemSymbolName:]` and then a safe public symbol.
    static func privateSymbolNSImage(_ name: String, fallbackPublic: String,
                                     pointSize: CGFloat? = nil, weight: NSFont.Weight = .regular,
                                     classes: GGClassLookup? = nil) -> NSImage? {
        let lookup = classes ?? NSClassFromString
        var image: NSImage?
        if internalSymbolFailure(classes: classes) == nil, let cls = lookup("NSImage") {
            let sel = NSSelectorFromString("_imageWithSystemSymbolName:")
            if let method = class_getClassMethod(cls, sel) {
                typealias Fn = @convention(c) (AnyObject, Selector, NSString) -> AnyObject?
                let fn = unsafeBitCast(method_getImplementation(method), to: Fn.self)
                image = fn(cls, sel, name as NSString) as? NSImage
            }
        }
        if image == nil, classes == nil, privateSymbolFailure() == nil {
            let sel = NSSelectorFromString("imageWithPrivateSystemSymbolName:")
            image = NSImage.perform(sel, with: name)?.takeUnretainedValue() as? NSImage
        }
        if image == nil {
            image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
                ?? NSImage(systemSymbolName: fallbackPublic, accessibilityDescription: nil)
        }
        if let pointSize, let configured = image?.withSymbolConfiguration(.init(pointSize: pointSize, weight: weight)) {
            return configured
        }
        return image
    }
}

/// Release-matched pointer state for AirPods & Bluetooth Accessory banners (click-to-expand, click-to-collapse,
/// and compact/expanded Reverse Route button tap).
struct BannerPointerState: Equatable {
    enum Outcome: Equatable { case none, expand, collapse, reverseRoute }

    private struct Press: Equatable {
        var expanded: Bool
        var point: CGPoint
        var onReverseRouteButton: Bool
    }

    private var press: Press?
    mutating func cancel() { press = nil }

    mutating func handle(phase: IslandPanel.DragPhase, point: CGPoint, expanded: Bool,
                         onReverseRouteButton: Bool) -> Outcome {
        if phase == .began {
            press = Press(expanded: expanded, point: point, onReverseRouteButton: onReverseRouteButton)
            return .none
        }
        guard let press, press.expanded == expanded,
              hypot(point.x - press.point.x, point.y - press.point.y) <= PanMetrics.startSideDeadZone,
              !press.onReverseRouteButton || onReverseRouteButton else {
            cancel()
            return .none
        }
        guard phase == .ended else { return .none }
        cancel()
        if press.onReverseRouteButton { return .reverseRoute }
        return expanded ? .collapse : .expand
    }
}

enum BannerVariant { case compact, expanded, banner }
enum GlyphColor: Equatable { case style, white, black }

enum BannerMetrics {
    // MARK: Battery style and strings

    /// Style byte +9 (0x2b1ac3e04): charging unless the warning case. Color.Resolved floats (0x2b1ac91f4): green
    /// 0x2b1ac9190, LPM yellow 0x2b1ac91b4 (both cases), warning red 0x2b1ac91d0 [V]; colour space [?] (sRGB assumed).
    static func batteryRGB(_ s: BatteryState) -> (Double, Double, Double) {
        s.isLowPowerMode ? (1.0, 0.8383, 0.0) : s.isCharging ? (0.1834, 0.8199, 0.3428) : (0.9979, 0.2579, 0.2698)
    }
    static func batteryColor(_ s: BatteryState) -> Color { let c = batteryRGB(s); return Color(red: c.0, green: c.1, blue: c.2) }
    static func isLowBattery(_ level: Double) -> Bool { level <= 0.2 }   // ControlCenter 0x1004a53b8 [V]

    static var language: String { Locale.preferredLanguages.first ?? "en" }

    /// Compact leading text (0x2b1ac4938), SystemBannerUI.loctable en / vi [V].
    static func batteryCompactText(_ s: BatteryState, language: String = language) -> String {
        let vi = language.hasPrefix("vi")
        if s.isCharging { return vi ? "Đang sạc" : "Charging" }
        if s.isLowPowerMode { return vi ? "Nguồn điện thấp" : "Low Power" }
        return vi ? "Pin yếu" : "Low Battery"
    }

    /// Text(level, format: percent) (0x2b1ac64d0) [V]; whole percent [I] (IOPS capacities are integer percent).
    static func percentText(_ level: Double) -> String { "\(Int((level * 100).rounded()))%" }

    /// "%@ Battery" / "%@ pin" (0x2b1ac503c) [V].
    static func batteryTitle(_ s: BatteryState, language: String = language) -> String {
        if s.isCharging { return language.hasPrefix("vi") ? "Đang sạc" : "Charging" }
        return percentText(s.level) + (language.hasPrefix("vi") ? " pin" : " Battery")
    }

    /// Bottom line of the warning (0x2b1ac5e94): LPM -> enabled (yellow), else the tap hint (SystemBannerUI-K114) [V].
    static func batteryBottomText(_ s: BatteryState, language: String = language) -> String {
        let vi = language.hasPrefix("vi")
        return s.isLowPowerMode ? (vi ? "Đã bật Chế độ nguồn điện thấp" : "Low Power Mode Enabled")
                                : (vi ? "Chạm để bật Chế độ nguồn điện thấp" : "Tap to turn on Low Power Mode")
    }

    /// HID_DEVICE_CONNECTED (0x2b1afc4bc) when the request has no message [V].
    static func accessoryMessage(_ message: String?, language: String = language) -> String {
        message ?? (language.hasPrefix("vi") ? "Đã kết nối" : "Connected")
    }

    // MARK: Battery compact

    /// Font of the compact texts: CompactTextModifier font 0x2e1f4c830 = system(.callout, weight: .semibold)
    /// .leading(.tight) (initialiser 0x2b1aaa354) [V]; the same font as the Focus compact text.
    static var font: NSFont { FocusMetrics.font }
    static let compactInset: CGFloat = 11, maxTextWidth: CGFloat = 120, trailingSpacing: CGFloat = 5   // 0x2e1f4cbe8, 0x2b1ac6798 [V]

    static func textWidth(_ s: String) -> CGFloat {
        min(ceil((s as NSString).size(withAttributes: [.font: font]).width), maxTextWidth)
    }
    static func batteryCompactLeadingSize(_ s: BatteryState, sensorHeight h: CGFloat) -> CGSize {
        CGSize(width: compactInset + textWidth(batteryCompactText(s)), height: h)
    }
    static func batteryCompactTrailingSize(_ s: BatteryState, sensorHeight h: CGFloat) -> CGSize {
        CGSize(width: textWidth(percentText(s.level)) + trailingSpacing + glyphSize(.compact).width + compactInset, height: h)
    }

    // MARK: Battery expanded (warning)

    /// 300 x 60 with a bottom line, 220 x 50 without (0x2b1ac4f7c) [V].
    static func batteryExpandedSize(hasBottomLine: Bool) -> CGSize {
        hasBottomLine ? CGSize(width: 300, height: 60) : CGSize(width: 220, height: 50)
    }
    static let expandedLeadingInset: CGFloat = 13, warningTitlePadding: CGFloat = 8, titleBottom: CGFloat = 4   // 0x2e1f4cc10, 0x2b1ac547c [V]
    static let lowPowerButton = CGSize(width: 54, height: 35), lowPowerButtonRadius: CGFloat = 16.333       // 0x2b1ac7708 [V]
    static let bottomGap: CGFloat = 7                                                                   // 0x2b1ac6020 [V]
    static var warningTextLeading: CGFloat { expandedLeadingInset + warningTitlePadding }
    static func warningTextTrailing(height: CGFloat) -> CGFloat { (height - lowPowerButton.height) / 2 + lowPowerButton.width + bottomGap }

    /// Top-left origin; trailing margin (H - 35) / 2, vertically centred (0x2b1ac5698) [V]. The island view hit-tests this.
    static func lowPowerButtonFrame(in s: CGSize,
                                    isRTL: Bool = (NSApp?.userInterfaceLayoutDirection == .rightToLeft)) -> CGRect {
        let m = (s.height - lowPowerButton.height) / 2
        let x = isRTL ? m : s.width - m - lowPowerButton.width
        return CGRect(x: x, y: m, width: lowPowerButton.width, height: lowPowerButton.height)
    }

    // MARK: Battery glyph (LowBatterySystemBannerView 0x2b1ac7e50; compact = expanded = minimal, banner)

    static func glyphSize(_ v: BannerVariant) -> CGSize {
        v == .banner ? CGSize(width: 34 + 2 + 3, height: 20) : CGSize(width: 30 + 1 + 2, height: 15)
    }
    static func glyphBody(_ v: BannerVariant) -> (width: CGFloat, radius: CGFloat) { v == .banner ? (34, 7) : (30, 5) }
    static func glyphNub(_ v: BannerVariant) -> (size: CGSize, radius: CGFloat, spacing: CGFloat) {
        v == .banner ? (CGSize(width: 3, height: 7), 2, 2) : (CGSize(width: 2, height: 5), 1, 1)
    }

    /// Fill in body coordinates (top-left): compact full-bleed 30 x level; expanded 4 x 10 capsule at (3, 2.5);
    /// banner 6 x 11 capsule at (3, 4.5) (0x2b1ac7ba0) [V].
    static func glyphFill(_ v: BannerVariant, level: Double) -> CGRect {
        let l = CGFloat(min(max(level, 0), 1)), w = glyphBody(v).width, h = glyphSize(v).height
        if v == .compact { return CGRect(x: 0, y: 0, width: w * l, height: h) }
        let dy: CGFloat = v == .banner ? 4.5 : 2.5
        return CGRect(x: 3, y: dy, width: v == .banner ? 6 : 4, height: h - 2 * dy)
    }

    /// Nub opacity: 1 when full (|level - 1| <= epsilon), 0.3 in LPM, 0.5 otherwise (0x2b1ac9270) [V].
    static func nubOpacity(level: Double, isLowPowerMode: Bool = false) -> Double {
        abs(level - 1) <= 0.001 ? 1 : (isLowPowerMode ? 0.3 : 0.5)
    }

    /// Expanded warning LPM ON uses solid black body (1.0); LPM OFF uses translucent red (0.5); compact follows nub rule (0x2b1ac7854, 0x2b1ac9270) [V].
    static func bodyOpacity(_ s: BatteryState, _ v: BannerVariant) -> Double {
        if v == .expanded { return s.isLowPowerMode ? 1.0 : 0.5 }
        return nubOpacity(level: s.level, isLowPowerMode: s.isLowPowerMode)
    }

    /// Expanded: LPM ON -> yellow fill on black body & nub; warning LPM OFF -> white fill behind translucent red body & nub (0x2b1ac7a6c, 0x2b1ac7854) [V].
    static func glyphColors(_ s: BatteryState, _ v: BannerVariant) -> (fill: GlyphColor, body: GlyphColor, nub: GlyphColor) {
        if v == .expanded && s.isLowPowerMode { return (.style, .black, .black) }
        if v == .expanded && !s.isCharging && !s.isLowPowerMode { return (.white, .style, .style) }
        return (.style, .style, .style)
    }

    /// Expanded warning without LPM adds a thin Capsule stroke halo around the left vertical pill: lineWidth 0.5,
    /// frame width 13, scaleEffect(chargeScale) 8/9 -> 1 with easeOut(0.48).delay(0.5), outset (-5, -3), offset x 3 (0x2b1ac8a10..0x2b1ac9068) [V].
    static func hasChargeOutline(_ s: BatteryState, _ v: BannerVariant) -> Bool {
        v == .expanded && s.isWarning && !s.isCharging && !s.isLowPowerMode
    }
    static let chargeScaleStart: CGFloat = 8.0 / 9
    static let chargeAnimation = Animation.easeOut(duration: 0.48).delay(0.5)
    static let chargeOutlineWidth: CGFloat = 0.5
    static let chargeOutlineFrameWidth: CGFloat = 13
    static let chargeOutlineOutset = CGSize(width: 5, height: 3)
    static let chargeOutlineOffsetX: CGFloat = 3

    // MARK: Accessory, SmartRouting, and ListeningMode (27.3 SystemBannerUI [V])

    private static let bannerLoctables: [String: [String: Any]] = {
        let paths = [
            "Sound": "/System/Library/CoreServices/ControlCenter.app/Contents/Resources/Sound.loctable",
            "ListeningMode": "/System/Library/CoreServices/ControlCenter.app/Contents/Resources/ListeningMode.loctable",
            "Bluetooth": "/System/Library/CoreServices/ControlCenter.app/Contents/Resources/Bluetooth.loctable",
        ]
        var result: [String: [String: Any]] = [:]
        for (name, path) in paths {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  let table = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else { continue }
            result[name] = table
        }
        return result
    }()

    private static func localizedString(tableName: String, key: String, language: String,
                                        resources: [String: [String: Any]]? = nil) -> String? {
        guard let table = (resources ?? bannerLoctables)[tableName] else { return nil }
        let languages = table.keys.filter { table[$0] is [String: String] }
        let normalized = languages.map { $0.replacingOccurrences(of: "_", with: "-") }
        guard let selected = Bundle.preferredLocalizations(from: normalized + ["en"], forPreferences: [language, "en"]).first,
              let index = normalized.firstIndex(of: selected),
              let values = table[languages[index]] as? [String: String] else { return nil }
        return values[key]
    }

    /// 27.3 ControlCenter 0x1004ad4c4 / 0x1004ad4d0: CASE_LOW_BATTERY vs HEADPHONES_LOW_BATTERY (Sound.loctable + fallback).
    static func smartRoutingLowBatteryText(isCase: Bool, language: String = language,
                                           resources: [String: [String: Any]]? = nil) -> String {
        let key = isCase ? "CASE_LOW_BATTERY" : "HEADPHONES_LOW_BATTERY"
        if let value = localizedString(tableName: "Sound", key: key, language: language, resources: resources) {
            return value
        }
        let vi = language.hasPrefix("vi")
        return isCase ? (vi ? "Hộp sắp hết pin" : "Case Low Battery")
                      : (vi ? "Pin yếu" : "Low Battery")
    }

    static func smartRoutingConnectedText(language: String = language,
                                          resources: [String: [String: Any]]? = nil) -> String {
        if let value = localizedString(tableName: "Sound", key: "HEADPHONES_CONNECTED", language: language, resources: resources) {
            return value
        }
        return language.hasPrefix("vi") ? "Đã kết nối" : "Connected"
    }

    static func smartRoutingMovedAwayText(language: String = language,
                                          resources: [String: [String: Any]]? = nil) -> String {
        if let value = localizedString(tableName: "Sound", key: "HEADPHONES_MOVED_AWAY", language: language, resources: resources) {
            return value
        }
        return language.hasPrefix("vi") ? "Đã di chuyển ra xa" : "Moved Away"
    }

    static func smartRoutingSubtitle(_ info: SmartRoutingInfo, language: String = language,
                                     resources: [String: [String: Any]]? = nil) -> String {
        if let msg = info.message, !msg.isEmpty { return msg }
        switch info.event {
        case .connected: return smartRoutingConnectedText(language: language, resources: resources)
        case .reverseRoute: return smartRoutingMovedAwayText(language: language, resources: resources)
        case .lowBattery: return smartRoutingLowBatteryText(isCase: info.isCase, language: language, resources: resources)
        }
    }

    /// ListeningMode titles (ListeningMode.loctable + explicit English/Vietnamese fallback).
    static func listeningModeTitle(_ mode: ListeningModeKind, language: String = language,
                                   resources: [String: [String: Any]]? = nil) -> String {
        let key: String
        let viFallback: String
        switch mode {
        case .adaptive: key = "Adaptive"; viFallback = "Thích ứng"
        case .noiseCancellation: key = "Noise Cancellation"; viFallback = "Khử tiếng ồn"
        case .transparency: key = "Transparency"; viFallback = "Xuyên âm"
        case .off: key = "Off"; viFallback = "Tắt"
        }
        if let value = localizedString(tableName: "ListeningMode", key: key, language: language, resources: resources) {
            return value
        }
        return language.hasPrefix("vi") ? viFallback : key
    }

    /// Verified 27.3 SystemBannerUI sub_2b1ac2ff0 private SF Symbols + safe public fallbacks.
    static func listeningModeSymbol(_ mode: ListeningModeKind) -> (privateName: String, fallbackName: String, secondaryHierarchical: Bool) {
        switch mode {
        case .adaptive: return ("person.and.sparkles.fill", "waveform.circle.fill", false)
        case .noiseCancellation: return ("person.closed.fill", "earbuds", false)
        case .transparency: return ("person.open.fill", "ear", false)
        case .off: return ("person.closed.fill", "speaker.slash.fill", true)
        }
    }

    /// Verified 27.3 SystemBannerAssetView sizes: compact 20x20, expanded 35x30 (0x2b1b0ff90), banner 32x32 (0x2b1aaa1a4) [V].
    static let assetSize: CGFloat = 20
    static let assetCompactSize = CGSize(width: 20, height: 20)
    static let assetExpandedSize = CGSize(width: 35, height: 30)
    static let assetBannerSize = CGSize(width: 32, height: 32)
    static let expandedCenterMaxWidth: CGFloat = 200          // 0x2b1b117d0 [V]
    static let expandedTextLeadingGap: CGFloat = 12           // assetWidth + 12 [V]
    static let expandedTextBottomPadding: CGFloat = 4         // bottom 4 [V]
    static let expandedMinHeight: CGFloat = 60                // 0x2b1acbcbc [V]

    /// Compact insets {0, 10, 0, 8.5} (0x2b1abe86c / 0x2b1b117f0), ring 23 / 36 (0x2b1aaa324) [V].
    static let accessoryLeading: CGFloat = 10, accessoryTrailing: CGFloat = 8.5
    static let smartRoutingCompactInsets = EdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 8.5)      // 0x2b1b117f0 [V]
    static let smartRoutingExpandedInsets = EdgeInsets(top: 5, leading: 15, bottom: 5, trailing: 10)      // 0x2b1b12b50 [V]

    /// ListeningMode insets: compact (0, 9.5, 0, 9.5) (0x2b1b11ed0), expanded (5, 9, 5, 12) (0x2b1b11810) [V].
    static let listeningModeCompactInsets = EdgeInsets(top: 0, leading: 9.5, bottom: 0, trailing: 9.5)    // 0x2b1b11ed0 [V]
    static let listeningModeExpandedInsets = EdgeInsets(top: 5, leading: 9, bottom: 5, trailing: 12)      // 0x2b1b11810 [V]
    static let listeningModeCompactIconSize: CGFloat = 20
    static let listeningModeExpandedIconSize: CGFloat = 24

    /// ReverseRouteButton (0x2b1acd8a0..0x2b1acdc84, 0x2b1af5664): arrow.uturn.backward in CircularActionButton [V].
    static let reverseRouteSymbol = "arrow.uturn.backward"
    static let reverseRouteCompactSize: CGFloat = 23
    static let reverseRouteCompactGlyphSize: CGFloat = 11     // bold
    static let reverseRouteExpandedSize: CGFloat = 40
    static let reverseRouteExpandedGlyphSize: CGFloat = 14    // semibold

    static func ringDiameter(_ v: BannerVariant) -> CGFloat { v == .compact ? 23 : 36 }
    /// CircularProgressView line width table (0x2b1aecb58): minimal nil, compact 2.45, expanded 3, banner 4 [V].
    static func ringLineWidth(_ v: BannerVariant) -> CGFloat {
        switch v { case .compact: return 2.45; case .expanded: return 3; case .banner: return 4 }
    }

    static func accessoryCompactLeadingSize(sensorHeight h: CGFloat) -> CGSize { CGSize(width: accessoryLeading + assetSize, height: h) }
    static func accessoryCompactTrailingSize(batteryLevel: Double?, sensorHeight h: CGFloat) -> CGSize {
        CGSize(width: batteryLevel == nil ? 0 : ringDiameter(.compact) + accessoryTrailing, height: h)
    }
    static func ringIsRed(_ info: AccessoryInfo) -> Bool { info.isLowBattery }   // red if low, else green (0x2b1abdf90) [V]
    static func ringIsRed(_ info: SmartRoutingInfo) -> Bool { info.isLowBattery }

    /// [I] SF Symbols stand in for the product images when no BTUserNotifications bundle asset is available.
    static func symbol(_ k: AccessoryKind) -> String {
        switch k {
        case .keyboard: return "keyboard"
        case .mouse: return "magicmouse"
        case .trackpad: return "rectangle.and.hand.point.up.left"
        case .gameController: return "gamecontroller"
        }
    }

    static let smartRoutingSymbol = "airpods"
    static let smartRoutingCaseSymbol = "airpods.chargingcase.fill"

    static func smartRoutingCompactLeadingSize(sensorHeight h: CGFloat) -> CGSize { accessoryCompactLeadingSize(sensorHeight: h) }
    static func smartRoutingCompactTrailingSize(batteryLevel: Double?, sensorHeight h: CGFloat) -> CGSize {
        accessoryCompactTrailingSize(batteryLevel: batteryLevel, sensorHeight: h)
    }
    static func smartRoutingCompactTrailingSize(_ info: SmartRoutingInfo, sensorHeight h: CGFloat) -> CGSize {
        if info.event == .reverseRoute {
            return CGSize(width: reverseRouteCompactSize + smartRoutingCompactInsets.trailing, height: h)
        }
        return smartRoutingCompactTrailingSize(batteryLevel: info.batteryLevel, sensorHeight: h)
    }

    static func listeningModeCompactLeadingSize(sensorHeight h: CGFloat) -> CGSize {
        CGSize(width: listeningModeCompactInsets.leading + assetCompactSize.width, height: h)
    }
    static func listeningModeCompactTrailingSize(sensorHeight h: CGFloat) -> CGSize {
        CGSize(width: listeningModeCompactIconSize + listeningModeCompactInsets.trailing, height: h)
    }

    private static var subtitleFont: NSFont { NSFont.preferredFont(forTextStyle: .footnote) }

    static func expandedTextWidth(title: String, subtitle: String?) -> CGFloat {
        let titleW = ceil((title as NSString).size(withAttributes: [.font: font]).width)
        let subW = subtitle.map { ceil(($0 as NSString).size(withAttributes: [.font: subtitleFont]).width) } ?? 0
        return min(max(titleW, subW), expandedCenterMaxWidth)
    }

    static func listeningModeExpandedSize(_ info: ListeningModeInfo, language: String = language) -> CGSize {
        let insets = listeningModeExpandedInsets
        let textW = expandedTextWidth(title: listeningModeTitle(info.mode, language: language), subtitle: info.deviceName)
        let width = insets.leading + assetExpandedSize.width + expandedTextLeadingGap
            + max(textW, 120) + expandedTextLeadingGap + listeningModeExpandedIconSize + insets.trailing
        return CGSize(width: ceil(width), height: expandedMinHeight)
    }

    static func smartRoutingExpandedSize(_ info: SmartRoutingInfo, language: String = language) -> CGSize {
        let insets = smartRoutingExpandedInsets
        let subtitle = smartRoutingSubtitle(info, language: language)
        let textW = expandedTextWidth(title: info.title, subtitle: subtitle)
        let trailingW: CGFloat
        if info.event == .reverseRoute {
            trailingW = expandedTextLeadingGap + reverseRouteExpandedSize
        } else if info.batteryLevel != nil {
            trailingW = expandedTextLeadingGap + ringDiameter(.expanded)
        } else {
            trailingW = 0
        }
        let width = insets.leading + assetExpandedSize.width + expandedTextLeadingGap
            + max(textW, 120) + trailingW + insets.trailing
        return CGSize(width: ceil(width), height: expandedMinHeight)
    }

    static func accessoryExpandedSize(_ info: AccessoryInfo, language: String = language) -> CGSize {
        let insets = smartRoutingExpandedInsets
        let subtitle = accessoryMessage(info.message, language: language)
        let textW = expandedTextWidth(title: info.name, subtitle: subtitle)
        let trailingW: CGFloat = info.batteryLevel != nil ? expandedTextLeadingGap + ringDiameter(.expanded) : 0
        let width = insets.leading + assetExpandedSize.width + expandedTextLeadingGap
            + max(textW, 120) + trailingW + insets.trailing
        return CGSize(width: ceil(width), height: expandedMinHeight)
    }

    /// Top-left origin inside the compact trailing container (`width == 31.5`, `height == sensorHeight`), LTR/RTL aware.
    static func reverseRouteCompactButtonFrame(in trailingSize: CGSize,
                                               isRTL: Bool = (NSApp?.userInterfaceLayoutDirection == .rightToLeft)) -> CGRect {
        let d = reverseRouteCompactSize
        let x = isRTL ? trailingSize.width - d : 0
        return CGRect(x: x, y: (trailingSize.height - d) / 2, width: d, height: d)
    }

    /// Top-left origin inside the expanded SmartRouting banner (`size`), LTR/RTL aware.
    static func reverseRouteExpandedButtonFrame(in size: CGSize,
                                                isRTL: Bool = (NSApp?.userInterfaceLayoutDirection == .rightToLeft)) -> CGRect {
        let d = reverseRouteExpandedSize
        let trailing = smartRoutingExpandedInsets.trailing
        let x = isRTL ? trailing : size.width - trailing - d
        return CGRect(x: x, y: (size.height - d) / 2, width: d, height: d)
    }
}

// MARK: - Views

private func resolve(_ c: GlyphColor, style: Color) -> Color {
    switch c { case .style: return style; case .white: return .white; case .black: return .black }
}

struct BatteryGlyph: View {
    var state: BatteryState
    var variant: BannerVariant

    var body: some View {
        typealias M = BannerMetrics
        let style = M.batteryColor(state), colors = M.glyphColors(state, variant)
        let b = M.glyphBody(variant), n = M.glyphNub(variant), h = M.glyphSize(variant).height
        let fill = M.glyphFill(variant, level: state.level)
        let bodyOp = M.bodyOpacity(state, variant)
        let nubOp = variant == .expanded ? bodyOp : M.nubOpacity(level: state.level, isLowPowerMode: state.isLowPowerMode)
        let fillColor = resolve(colors.fill, style: style)
        let bodyColor = resolve(colors.body, style: style)
        let nubColor = resolve(colors.nub, style: style)
        let pillFill = Capsule(style: .continuous)
            .fill(fillColor)
            .frame(width: fill.width, height: fill.height)
            .padding(.leading, fill.minX)
        let warningBackgroundPill = variant == .expanded && !state.isCharging && !state.isLowPowerMode

        return HStack(spacing: n.spacing) {
            Group {
                if variant == .compact {
                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: b.radius, style: .continuous).fill(bodyColor.opacity(bodyOp))
                        Rectangle()
                            .foregroundStyle(fillColor)
                            .frame(width: fill.width, height: fill.height)
                    }
                    .frame(width: b.width, height: h)
                    .clipShape(RoundedRectangle(cornerRadius: b.radius, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: b.radius, style: .continuous)
                        .fill(bodyColor.opacity(bodyOp))
                        .frame(width: b.width, height: h)
                        .background(alignment: .leading) { if warningBackgroundPill { pillFill } }
                        .overlay(alignment: .leading) { if !warningBackgroundPill { pillFill } }
                        .overlay(alignment: .leading) { if M.hasChargeOutline(state, variant) { ChargeOutline(color: style) } }
                }
            }
            UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0, bottomTrailingRadius: n.radius, topTrailingRadius: n.radius)
                .fill(nubColor.opacity(nubOp))
                .frame(width: n.size.width, height: n.size.height)
        }
        .frame(height: h)
    }
}

/// See BannerMetrics.hasChargeOutline: thin Capsule halo around the 4 x 10 pill growing from 8/9 to 1 once on appear.
private struct ChargeOutline: View {
    var color: Color
    @State private var scale = BannerMetrics.chargeScaleStart
    private typealias M = BannerMetrics
    var body: some View {
        Capsule(style: .continuous)
            .stroke(color, lineWidth: M.chargeOutlineWidth)
            .frame(width: M.chargeOutlineFrameWidth)
            .scaleEffect(scale)
            .padding(.horizontal, -M.chargeOutlineOutset.width)
            .padding(.vertical, -M.chargeOutlineOutset.height)
            .offset(x: M.chargeOutlineOffsetX)
            .onAppear {
                scale = M.chargeScaleStart
                DispatchQueue.main.async { withAnimation(M.chargeAnimation) { scale = 1 } }
            }
    }
}

struct BatteryCompactLeading: View {
    var state: BatteryState
    var body: some View {
        Text(BannerMetrics.batteryCompactText(state))
            .font(.system(.callout, weight: .semibold).leading(.tight))   // CompactTextModifier (0x2b1aaa354) [V]
            .foregroundStyle(.white)                                      // default (primary) on the dark island
            .lineLimit(1)
            .frame(maxWidth: BannerMetrics.maxTextWidth, alignment: .leading)
            .padding(.leading, BannerMetrics.compactInset)
    }
}

struct BatteryCompactTrailing: View {
    var state: BatteryState
    var body: some View {
        HStack(alignment: .center, spacing: BannerMetrics.trailingSpacing) {
            Text(BannerMetrics.percentText(state.level))
                .font(.system(.callout, weight: .semibold).leading(.tight))
                .foregroundStyle(BannerMetrics.batteryColor(state))
                .lineLimit(1)
            BatteryGlyph(state: state, variant: .compact)
        }
        .padding(.trailing, BannerMetrics.compactInset)
    }
}

/// Low-battery warning, expanded 300 x 60: title + bottom line on the left, Low Power Mode button on the right.
/// Fonts [?]: not read; title callout semibold, bottom line footnote.
struct BatteryWarningExpanded: View {
    var state: BatteryState
    var onLowPowerMode: () -> Void

    var body: some View {
        typealias M = BannerMetrics
        let size = M.batteryExpandedSize(hasBottomLine: true)
        let trailingMargin = (size.height - M.lowPowerButton.height) / 2
        let style = M.batteryColor(state)
        return ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                Text(M.batteryTitle(state))
                    .font(.system(.callout, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .frame(maxWidth: 200, alignment: .leading)   // GreedyText max 200 (0x2b1ac503c) [V]
                    .padding(.bottom, M.titleBottom)
                Text(M.batteryBottomText(state))
                    .font(.footnote)
                    .foregroundStyle(state.isLowPowerMode ? style : Color.white.opacity(0.6))   // [?] secondary tone
                    .lineLimit(2)
            }
            .frame(width: size.width - M.warningTextLeading - M.warningTextTrailing(height: size.height), height: size.height,
                   alignment: .leading)
            .padding(.leading, M.warningTextLeading)
            Button(action: onLowPowerMode) {
                BatteryGlyph(state: state, variant: .expanded).padding(.trailing, -2)   // label padding (0x2b1ac73ac) [V]
            }
            .buttonStyle(LowPowerButtonStyle(color: style, isLowPowerMode: state.isLowPowerMode))
            .padding(.top, trailingMargin)
            .padding(.trailing, trailingMargin)
            .frame(width: size.width, height: size.height, alignment: .topTrailing)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}

/// ExpandedLowBatterySystemBannerTrailingButtonStyle: continuous RoundedRectangle(16.333), 54 x 35, solid yellow in
/// LPM else style 0.3 (0x2b1ac7708), with ExpandedButtonPressedEffect (0x2b1ae8640) [V].
private struct LowPowerButtonStyle: ButtonStyle {
    var color: Color
    var isLowPowerMode: Bool
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .frame(width: BannerMetrics.lowPowerButton.width, height: BannerMetrics.lowPowerButton.height)
            .background(
                RoundedRectangle(cornerRadius: BannerMetrics.lowPowerButtonRadius, style: .continuous)
                    .fill(color.opacity(isLowPowerMode ? 1.0 : 0.3))
            )
            .opacity(pressed ? 0.65 : 1.0)
            .scaleEffect(pressed ? 0.9 : 1.0)
            .animation(.spring(response: pressed ? 0.3 : 0.4, dampingFraction: pressed ? 0.65 : 1.0, blendDuration: 0), value: pressed)
    }
}

/// Battery ring, CompactCircularProgressView / ExpandedCircularProgressView -> CircularProgressView: red when low,
/// green otherwise (0x2b1abdf90) [V]; fill round cap from 12 o'clock [V]; track colour (a Material in 27.3) [?].
struct BatteryRing: View {
    var level: Double
    var isLow: Bool
    var variant: BannerVariant = .compact

    var body: some View {
        let c: Color = isLow ? .red : .green, w = BannerMetrics.ringLineWidth(variant)
        ZStack {
            Circle().stroke(c.opacity(0.3), lineWidth: w)
            Circle().trim(from: 0, to: min(max(level, 0), 1))
                .stroke(c, style: StrokeStyle(lineWidth: w, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(w / 2)
        .frame(width: BannerMetrics.ringDiameter(variant), height: BannerMetrics.ringDiameter(variant))
    }
}

/// Resolves per-product artwork (`AAAssetHelper` + `com.apple.BTUserNotifications`) with `CBProductInfo` / SF Symbol fallback.
struct SystemBannerAssetView: View {
    var productID: UInt32? = nil
    var colorCode: UInt8 = 0
    var isCase: Bool = false
    var imageBundleIdentifier: String? = nil
    var imageName: String? = nil
    var fallbackSymbol: String
    var variant: BannerVariant

    private var frameSize: CGSize {
        switch variant {
        case .compact: return BannerMetrics.assetCompactSize
        case .expanded: return BannerMetrics.assetExpandedSize
        case .banner: return BannerMetrics.assetBannerSize
        }
    }

    var body: some View {
        Group {
            if let img = BluetoothBannerAssets.productImage(
                productID: productID, colorCode: colorCode, isCase: isCase,
                imageBundleIdentifier: imageBundleIdentifier, imageName: imageName
            ) {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
            } else {
                let symbolName = productID.flatMap { BluetoothBannerAssets.productSymbolName(productID: $0, isCase: isCase) }
                    ?? fallbackSymbol
                if let symImg = BluetoothBannerAssets.privateSymbolNSImage(symbolName, fallbackPublic: fallbackSymbol) {
                    Image(nsImage: symImg)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(.white)
                } else {
                    Image(systemName: fallbackSymbol)
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: frameSize.width, height: frameSize.height)
    }
}

/// Verified 27.3 `ReverseRouteButton` (`0x2b1acd8a0..0x2b1acdc84`, `0x2b1af5664`): `arrow.uturn.backward` in circular
/// accent button (23 pt / 11 pt bold compact; 40 pt / 14 pt semibold expanded, white glyph).
struct ReverseRouteButton: View {
    var variant: BannerVariant
    var action: () -> Void = {}

    var body: some View {
        let isCompact = (variant == .compact)
        let diameter = isCompact ? BannerMetrics.reverseRouteCompactSize : BannerMetrics.reverseRouteExpandedSize
        let glyphSize = isCompact ? BannerMetrics.reverseRouteCompactGlyphSize : BannerMetrics.reverseRouteExpandedGlyphSize
        let weight: Font.Weight = isCompact ? .bold : .semibold
        Button(action: action) {
            ZStack {
                Circle().fill(Color.accentColor)
                Image(systemName: BannerMetrics.reverseRouteSymbol)
                    .font(.system(size: glyphSize, weight: weight))
                    .foregroundStyle(.white)
            }
            .frame(width: diameter, height: diameter)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("smart-routing-reverse-route")
    }
}

struct ListeningModeGlyph: View {
    var mode: ListeningModeKind
    var size: CGFloat

    var body: some View {
        let spec = BannerMetrics.listeningModeSymbol(mode)
        Group {
            if let nsImg = BluetoothBannerAssets.privateSymbolNSImage(
                spec.privateName, fallbackPublic: spec.fallbackName, pointSize: size, weight: .regular
            ) {
                Image(nsImage: nsImg)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: spec.fallbackName)
                    .resizable()
                    .scaledToFit()
            }
        }
        .symbolRenderingMode(.hierarchical)
        .foregroundStyle(spec.secondaryHierarchical ? Color.white.opacity(0.5) : Color.white)
        .frame(width: size, height: size)
    }
}

private struct RingTrailing: View {
    var level: Double?
    var isLow: Bool
    var body: some View {
        if let level { BatteryRing(level: level, isLow: isLow).padding(.trailing, BannerMetrics.accessoryTrailing) }
    }
}

struct ListeningModeCompactLeading: View {
    var info: ListeningModeInfo
    var body: some View {
        SystemBannerAssetView(
            productID: info.productID, colorCode: info.colorCode, isCase: false,
            imageBundleIdentifier: info.imageBundleIdentifier, imageName: info.imageName,
            fallbackSymbol: info.fallbackSymbol ?? BannerMetrics.smartRoutingSymbol,
            variant: .compact
        )
        .padding(.leading, BannerMetrics.listeningModeCompactInsets.leading)
    }
}

struct ListeningModeCompactTrailing: View {
    var info: ListeningModeInfo
    var body: some View {
        ListeningModeGlyph(mode: info.mode, size: BannerMetrics.listeningModeCompactIconSize)
            .padding(.trailing, BannerMetrics.listeningModeCompactInsets.trailing)
    }
}

struct ListeningModeExpanded: View {
    private typealias M = BannerMetrics
    var info: ListeningModeInfo
    var size: CGSize? = nil

    var body: some View {
        let insets = M.listeningModeExpandedInsets
        let resolved = size ?? M.listeningModeExpandedSize(info)
        HStack(alignment: .center, spacing: 0) {
            SystemBannerAssetView(
                productID: info.productID, colorCode: info.colorCode, isCase: false,
                imageBundleIdentifier: info.imageBundleIdentifier, imageName: info.imageName,
                fallbackSymbol: info.fallbackSymbol ?? M.smartRoutingSymbol,
                variant: .expanded
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(M.listeningModeTitle(info.mode))
                    .font(.system(.callout, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(info.deviceName)
                    .font(.footnote)
                    .foregroundStyle(Color.white.opacity(0.6))
                    .lineLimit(1)
            }
            .frame(maxWidth: M.expandedCenterMaxWidth, alignment: .leading)
            .padding(.leading, M.expandedTextLeadingGap)
            .padding(.bottom, M.expandedTextBottomPadding)
            Spacer(minLength: M.expandedTextLeadingGap)
            ListeningModeGlyph(mode: info.mode, size: M.listeningModeExpandedIconSize)
        }
        .padding(.top, insets.top)
        .padding(.leading, insets.leading)
        .padding(.bottom, insets.bottom)
        .padding(.trailing, insets.trailing)
        .frame(width: resolved.width, height: max(resolved.height, M.expandedMinHeight), alignment: .center)
    }
}

struct AccessoryCompactLeading: View {
    var info: AccessoryInfo
    var body: some View {
        SystemBannerAssetView(
            productID: info.productID, colorCode: info.colorCode, isCase: false,
            fallbackSymbol: BannerMetrics.symbol(info.kind), variant: .compact
        )
        .padding(.leading, BannerMetrics.accessoryLeading)
    }
}

struct AccessoryCompactTrailing: View {
    var info: AccessoryInfo
    var body: some View { RingTrailing(level: info.batteryLevel, isLow: info.isLowBattery) }
}

struct AccessoryExpanded: View {
    private typealias M = BannerMetrics
    var info: AccessoryInfo
    var size: CGSize? = nil

    var body: some View {
        let insets = M.smartRoutingExpandedInsets
        let resolved = size ?? M.accessoryExpandedSize(info)
        HStack(alignment: .center, spacing: 0) {
            SystemBannerAssetView(
                productID: info.productID, colorCode: info.colorCode, isCase: false,
                fallbackSymbol: M.symbol(info.kind), variant: .expanded
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(info.name)
                    .font(.system(.callout, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(M.accessoryMessage(info.message))
                    .font(.footnote)
                    .foregroundStyle(Color.white.opacity(0.6))
                    .lineLimit(1)
            }
            .frame(maxWidth: M.expandedCenterMaxWidth, alignment: .leading)
            .padding(.leading, M.expandedTextLeadingGap)
            .padding(.bottom, M.expandedTextBottomPadding)
            Spacer(minLength: info.batteryLevel != nil ? M.expandedTextLeadingGap : 0)
            if let level = info.batteryLevel {
                BatteryRing(level: level, isLow: info.isLowBattery, variant: .expanded)
            }
        }
        .padding(.top, insets.top)
        .padding(.leading, insets.leading)
        .padding(.bottom, insets.bottom)
        .padding(.trailing, insets.trailing)
        .frame(width: resolved.width, height: max(resolved.height, M.expandedMinHeight), alignment: .center)
    }
}

struct SmartRoutingCompactLeading: View {
    var info: SmartRoutingInfo
    var body: some View {
        SystemBannerAssetView(
            productID: info.productID, colorCode: info.colorCode, isCase: info.isCase,
            imageBundleIdentifier: info.imageBundleIdentifier, imageName: info.imageName,
            fallbackSymbol: info.fallbackSymbol ?? (info.isCase ? BannerMetrics.smartRoutingCaseSymbol : BannerMetrics.smartRoutingSymbol),
            variant: .compact
        )
        .padding(.leading, BannerMetrics.smartRoutingCompactInsets.leading)
    }
}

struct SmartRoutingCompactTrailing: View {
    var info: SmartRoutingInfo
    var onReverseRoute: () -> Void = {}

    var body: some View {
        if info.event == .reverseRoute {
            ReverseRouteButton(variant: .compact, action: onReverseRoute)
                .padding(.trailing, BannerMetrics.smartRoutingCompactInsets.trailing)
        } else {
            RingTrailing(level: info.batteryLevel, isLow: info.isLowBattery)
        }
    }
}

/// Verified 27.3 SmartRouting expanded banner (connected, reverseRoute, lowBattery).
/// Single battery ring only (`[NOT ON 27.3]` for separate L/R/Case multi-ring).
struct SmartRoutingExpanded: View {
    private typealias M = BannerMetrics
    var info: SmartRoutingInfo
    var size: CGSize? = nil
    var onReverseRoute: () -> Void = {}

    var body: some View {
        let insets = M.smartRoutingExpandedInsets
        let resolved = size ?? M.smartRoutingExpandedSize(info)
        let hasTrailing = (info.event == .reverseRoute || info.batteryLevel != nil)
        HStack(alignment: .center, spacing: 0) {
            SystemBannerAssetView(
                productID: info.productID, colorCode: info.colorCode, isCase: info.isCase,
                imageBundleIdentifier: info.imageBundleIdentifier, imageName: info.imageName,
                fallbackSymbol: info.fallbackSymbol ?? (info.isCase ? M.smartRoutingCaseSymbol : M.smartRoutingSymbol),
                variant: .expanded
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(info.title)
                    .font(.system(.callout, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(M.smartRoutingSubtitle(info))
                    .font(.footnote)
                    .foregroundStyle(info.event == .lowBattery ? Color.red : Color.white.opacity(0.6))
                    .lineLimit(1)
            }
            .frame(maxWidth: M.expandedCenterMaxWidth, alignment: .leading)
            .padding(.leading, M.expandedTextLeadingGap)
            .padding(.bottom, M.expandedTextBottomPadding)
            Spacer(minLength: hasTrailing ? M.expandedTextLeadingGap : 0)
            if info.event == .reverseRoute {
                ReverseRouteButton(variant: .expanded, action: onReverseRoute)
            } else if let level = info.batteryLevel {
                BatteryRing(level: level, isLow: info.isLowBattery, variant: .expanded)
            }
        }
        .padding(.top, insets.top)
        .padding(.leading, insets.leading)
        .padding(.bottom, insets.bottom)
        .padding(.trailing, insets.trailing)
        .frame(width: resolved.width, height: max(resolved.height, M.expandedMinHeight), alignment: .center)
    }
}
