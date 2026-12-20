// What the island shows, decided from bridge events (window-free). M3 scope: volume and display brightness (expanded
// slider, 27.3 preferredPresentationVariant = expanded) and Focus (compact, user-expandable). RE: docs/RE-27-CENTERHUD.md section 6.3b.
import CoreGraphics
import Foundation

enum LevelKind: Equatable { case volume, displayBrightness, keyboardBrightness }

struct FocusActivity: Equatable {
    var identifier, name, symbol, colorName: String
}

enum IslandEvent: Equatable {
    case level(LevelKind, value: Double, fadeMs: Int)
    case disabledLevel(LevelKind, value: Double, fadeMs: Int)
    case focus(FocusActivity?)
    case power(level: Double, isCharging: Bool, lowPowerMode: Bool)   // IOPS / Low Power Mode update (Bootstrap)
    case lowBattery(level: Double)                                    // showLowBattery: (IOPS warning Early)
    case accessory(AccessoryInfo)
    case smartRouting(SmartRoutingInfo)
    case smartRoutingRemoved
    case listeningMode(ListeningModeInfo)
}

enum Presentation: Equatable {
    case level(LevelKind, Double)
    case focus(FocusActivity, isOn: Bool)
    case battery(BatteryState)
    case accessory(AccessoryInfo)
    case smartRouting(SmartRoutingInfo)
    case listeningMode(ListeningModeInfo)
}

private let chicletsSelector = "showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:"

/// Bridge event -> island event. Verified OSDUIHelper 26.6 jump table (0x10000a660, table 0x10000a8a4):
/// Brightness: 1, 2, 7, 8; Volume: 3, 5, 17, 22, 23; Mute: 4, 16, 21;
/// kBright: 11, 13, 25, 27; kBrightOff: 12, 14, 26, 28. Anything else returns nil and stays with 26.6.
func parseOSD(_ event: String, _ args: [Any], completionToken: UInt64 = 0) -> IslandEvent? {
    func num(_ i: Int) -> Double? {
        guard i < args.count, let value = (args[i] as? NSNumber)?.doubleValue, value.isFinite else { return nil }
        return value
    }
    if event == chicletsSelector {
        guard let image = num(0).flatMap(Int.init(exactly:)), let fade = num(3).flatMap(UInt32.init(exactly:)),
              let filled = num(4), let total = num(5), total > 0, let locked = num(6) else { return nil }
        let kind: LevelKind
        switch image {
        case 1, 2, 7, 8: kind = .displayBrightness
        case 3, 4, 5, 16, 17, 21, 22, 23: kind = .volume
        case 11, 12, 13, 14, 25, 26, 27, 28:
            guard SystemControls.keyboardBrightnessFailure() == nil else { return nil }
            kind = .keyboardBrightness
        default: return nil
        }
        let v = min(max(filled / total, 0), 1)
        return locked == 0 ? .level(kind, value: v, fadeMs: Int(fade))
                           : .disabledLevel(kind, value: v, fadeMs: Int(fade))
    }
    if event == "activeActivityDidChangeForManager:" {
        if args.count == 1, args[0] is NSNull { return .focus(nil) }
        let s = args.map { $0 as? String }
        guard s.count == 4, let id = s[0], !id.isEmpty, let name = s[1], !name.isEmpty,
              let symbol = s[2], !symbol.isEmpty, let color = s[3], !color.isEmpty else { return nil }
        return .focus(FocusActivity(identifier: id, name: name, symbol: symbol, colorName: color))
    }
    if event == "showDisplayBrightness:value:max:isEnabled:" {
        guard let value = num(1), let maximum = num(2), maximum > 0, let enabled = num(3) else { return nil }
        let v = min(max(value / maximum, 0), 1)
        return enabled != 0 ? .level(.displayBrightness, value: v, fadeMs: 1000)
                            : .disabledLevel(.displayBrightness, value: v, fadeMs: 1000)
    }
    if event == "showKeyboardBrightness:max:isEnabled:" || event == "showVolume:max:isEnabled:" || event == "showMute:max:isEnabled:" {
        guard let value = num(0), let maximum = num(1), maximum > 0, let enabled = num(2),
              event != "showKeyboardBrightness:max:isEnabled:" || SystemControls.keyboardBrightnessFailure() == nil else { return nil }
        let kind: LevelKind = event == "showKeyboardBrightness:max:isEnabled:" ? .keyboardBrightness : .volume
        let v = min(max(value / maximum, 0), 1)
        return enabled != 0 ? .level(kind, value: v, fadeMs: 1000)
                            : .disabledLevel(kind, value: v, fadeMs: 1000)
    }
    // SystemBannerService (RE-27-BEHAVIOR s20 & 27.3/26.6 verified payloads).
    let text = { (i: Int) -> String? in
        guard i < args.count, let s = args[i] as? String else { return nil }
        return s
    }
    let dict = { (i: Int) -> [AnyHashable: Any]? in
        guard i < args.count else { return nil }
        return args[i] as? [AnyHashable: Any]
    }
    switch event {
    case "showFocusMode:isOn:":
        guard num(1) == 1, let name = text(0), !name.isEmpty else { return .focus(nil) }
        return .focus(FocusActivity(identifier: name, name: name, symbol: "moon.fill", colorName: "systemIndigoColor"))
    case "showLowBattery:":
        guard let level = num(0), (0...1).contains(level) else { return nil }
        return .lowBattery(level: level)
    case "showAccessory:text:", "showAccessory:text:batteryLevel:":
        guard let name = text(0) else { return nil }
        let level = num(2).flatMap(fraction)
        return .accessory(AccessoryInfo(kind: accessoryKind(name), name: name, message: text(1), batteryLevel: level,
                                        isLowBattery: level.map { $0 <= 0.2 } ?? false))   // ControlCenter 0x1004a53b8
    case "showAccessoryWithType:text:batteryLevel:":
        guard let rawType = num(0).flatMap(Int.init(exactly:)), let kind = AccessoryKind(bannerType: rawType) else { return nil }
        let level = num(2).flatMap(fraction)
        let msg = text(1).flatMap { $0.isEmpty ? nil : $0 }
        return .accessory(AccessoryInfo(kind: kind, name: kind.defaultName(), message: msg, batteryLevel: level,
                                        isLowBattery: level.map { $0 <= 0.2 } ?? false))
    case "showListeningModeChange:address:":
        guard let modeRaw = num(0).flatMap(Int.init(exactly:)), let mode = ListeningModeKind(rawValue: modeRaw),
              let address = text(1), !address.isEmpty else { return nil }
        let cached = BluetoothBannerAssets.lookupDevice(address: address)
        let deviceName = cached?.name ?? (BluetoothBannerAssets.looksLikeBluetoothAddress(address) ? "AirPods" : address)
        return .listeningMode(ListeningModeInfo(
            mode: mode, deviceName: deviceName, address: address,
            productID: cached?.productID, colorCode: cached?.colorCode ?? 0
        ))
    case "showSmartRoutingConnected:", "showSmartRoutingConnected:batteryLevel:":
        guard let name = text(0), !name.isEmpty else { return nil }
        return .smartRouting(SmartRoutingInfo(title: name, message: nil, batteryLevel: num(1).flatMap(fraction), needsAlerting: false))
    case "showSmartRoutingConnectedWithUserInfo:":
        guard let info = dict(0),
              let parsed = parseSmartRoutingUserInfo(info, event: .connected, message: nil,
                                                     forceNeedsAlerting: nil, completionToken: 0) else { return nil }
        return .smartRouting(parsed)
    case "showSmartRoutingReverseRoute:text:completion:":
        guard let name = text(0), !name.isEmpty else { return nil }
        let msg = text(1).flatMap { $0.isEmpty ? nil : $0 }
        return .smartRouting(SmartRoutingInfo(
            title: name, message: msg, batteryLevel: nil, needsAlerting: false,
            event: .reverseRoute, isLowBattery: false, completionToken: completionToken
        ))
    case "showSmartRoutingReverseRouteWithUserInfo:text:completion:":
        guard let info = dict(0),
              let parsed = parseSmartRoutingUserInfo(info, event: .reverseRoute,
                                                     message: text(1).flatMap { $0.isEmpty ? nil : $0 },
                                                     forceNeedsAlerting: nil,
                                                     completionToken: completionToken) else { return nil }
        return .smartRouting(parsed)
    case "showSmartRoutingLowBatteryWithUserInfo:":
        // 27.3 ControlCenter 0x1004ad978: hardcodes mov w6, #0x1 (needsAlerting = true -> starts EXPANDED).
        guard let info = dict(0),
              let parsed = parseSmartRoutingUserInfo(info, event: .lowBattery, message: nil,
                                                     forceNeedsAlerting: true, completionToken: 0) else { return nil }
        return .smartRouting(parsed)
    case "showSmartRoutingLowBattery:productID:forCase:imageBundleIdentifier:imageName:batteryLevel:":
        // 27.3 ControlCenter 0x1004ae980: legacy low-battery passes mov w6, #0x0 (starts COMPACT).
        guard let name = text(0), !name.isEmpty,
              let pidRaw = num(1), pidRaw >= 0, pidRaw <= Double(UInt32.max),
              let forCaseRaw = num(2), let levelRaw = num(5) else { return nil }
        let pid = UInt32(pidRaw)
        let isCase = forCaseRaw != 0
        let level = fraction(levelRaw)
        let bundleID = text(3).flatMap { $0.isEmpty ? nil : $0 }
        let imageName = text(4).flatMap { $0.isEmpty ? nil : $0 }
        return .smartRouting(SmartRoutingInfo(
            title: name,
            message: BannerMetrics.smartRoutingLowBatteryText(isCase: isCase),
            batteryLevel: level,
            needsAlerting: false,
            event: .lowBattery,
            isLowBattery: true,
            isCase: isCase,
            productID: pid != 0 ? pid : nil,
            colorCode: 0,
            imageBundleIdentifier: bundleID,
            imageName: imageName
        ))
    case "removeSmartRoutingForEvent:":
        return .smartRoutingRemoved
    default:
        return nil
    }
}

/// Parses verified 26.6/27.3 SmartRouting `userInfo` dictionary (`productID`, `name`/`deviceName`, `bluetoothAddress`,
/// `case`/`isCase`, `color`/`colorCode`, `batteryLevel`, `deviceType`). Fails closed (`nil`) on empty/unrecognized dicts.
func parseSmartRoutingUserInfo(
    _ userInfo: [AnyHashable: Any],
    event: SmartRoutingEvent,
    message: String?,
    forceNeedsAlerting: Bool?,
    completionToken: UInt64,
    classes: GGClassLookup? = nil
) -> SmartRoutingInfo? {
    func number(_ keys: [String]) -> Double? {
        for key in keys {
            if let n = userInfo[key] as? NSNumber, n.doubleValue.isFinite { return n.doubleValue }
        }
        return nil
    }
    func string(_ keys: [String]) -> String? {
        for key in keys {
            if let s = userInfo[key] as? String, !s.isEmpty { return s }
        }
        return nil
    }
    func flag(_ keys: [String]) -> Bool {
        for key in keys {
            if let b = userInfo[key] as? Bool { return b }
            if let n = userInfo[key] as? NSNumber { return n.boolValue }
        }
        return false
    }

    let pidVal = number(["productID"]).flatMap { $0 > 0 && $0 <= Double(UInt32.max) ? UInt32($0) : nil }
    let colorVal = number(["color", "colorCode"]).flatMap { $0 >= 0 && $0 <= Double(UInt8.max) ? UInt8($0) : nil } ?? 0
    let isCase = flag(["case", "isCase"])
    let address = string(["bluetoothAddress", "address"])
    let rawName = string(["name", "deviceName", "title"])
    let resolvedTitle = rawName ?? pidVal.flatMap { BluetoothBannerAssets.productName(productID: $0, classes: classes) } ?? address
    guard let title = resolvedTitle, !title.isEmpty else { return nil }

    let deviceType = number(["deviceType"]).flatMap { $0 >= 0 && $0 <= Double(UInt32.max) ? UInt32($0) : nil }
    let batteryLevel = number(["batteryLevel"]).flatMap(fraction)
    let isLow: Bool
    if event == .lowBattery {
        isLow = true
    } else if let batteryLevel {
        isLow = BluetoothBannerAssets.isLowBattery(level: batteryLevel, productID: pidVal, isCase: isCase, classes: classes)
    } else {
        isLow = false
    }
    // 27.3 ControlCenter 0x1004a7b9c / 0x1004a85bc: connected/reverseRoute set needsAlerting = (deviceType == 0x33).
    // 27.3 ControlCenter 0x1004ad978: showSmartRoutingLowBatteryWithUserInfo: forces needsAlerting = true.
    let needsAlerting = forceNeedsAlerting ?? (deviceType == 0x33)
    let resolvedMessage = message ?? (event == .lowBattery ? BannerMetrics.smartRoutingLowBatteryText(isCase: isCase) : nil)
    let fallbackSym = pidVal.flatMap { BluetoothBannerAssets.productSymbolName(productID: $0, isCase: isCase, classes: classes) }

    if let address {
        BluetoothBannerAssets.recordDevice(address: address, name: title, productID: pidVal, colorCode: colorVal)
    }

    return SmartRoutingInfo(
        title: title,
        message: resolvedMessage,
        batteryLevel: batteryLevel,
        needsAlerting: needsAlerting,
        event: event,
        isLowBattery: isLow,
        isCase: isCase,
        productID: pidVal,
        colorCode: colorVal,
        deviceType: deviceType,
        fallbackSymbol: fallbackSym,
        completionToken: completionToken
    )
}

/// Battery level as 0...1; negative means unknown. [?] 26.6 scale not observed yet: values above 1 are read as percent.
private func fraction(_ v: Double) -> Double? { v < 0 ? nil : min(v > 1 ? v / 100 : v, 1) }

// ponytail: [I] the 26.6 call carries only a name; kind is guessed from it (27.3 gets userInfo "type").
private func accessoryKind(_ name: String) -> AccessoryKind {
    let n = name.lowercased()
    if n.contains("mouse") { return .mouse }
    if n.contains("trackpad") { return .trackpad }
    if n.contains("controller") { return .gameController }
    return .keyboard
}

struct IslandController {
    // MBSystemBannerAssertion.TimeoutMode (docs/RE-27-BEHAVIOR.md, island-re finding (e)): short 1, standard 4, long 20 s.
    static let levelDuration = 1.0             // volume/brightness: ControlCenter 27.3 passes custom(duration 1.0)
    static let focusDuration = 4.0             // Focus: standard
    static let bannerDuration = 4.0            // battery, accessory, listening mode, SmartRouting (completion == nil): standard
    static let longBannerDuration = 20.0       // SmartRouting with completion != nil (SystemBannerUI 0x2b1acb3d8 = 20.0 s) [V]
    static let focusSuppression = 1.5          // [I] 26.6 posts the queued Focus banner ~0.25 s after the change
    static let idleAfterInteraction = 0.5      // pointer over the island holds it; released 0.5 s after it leaves
    // CenterHUDClientElementAutoDismissComponent (RE-27-BEHAVIOR §3). The remaining-time formula is inferred.
    private var deferred: (remaining: Double, expires: Double)?
    private var discardedTokens: [UInt64] = []
    private var consumedToken: UInt64 = 0

    private(set) var presentation: Presentation? {
        didSet {
            if case let .smartRouting(oldInfo)? = oldValue, oldInfo.completionToken != 0 {
                let keptSameToken: Bool = {
                    if case let .smartRouting(curInfo)? = presentation {
                        return curInfo.completionToken == oldInfo.completionToken
                    }
                    return false
                }()
                if !keptSameToken && oldInfo.completionToken != consumedToken {
                    discardedTokens.append(oldInfo.completionToken)
                }
            }
            consumedToken = 0
            if dragging, case let .level(previous, _)? = oldValue {
                if case let .level(current, _)? = presentation { dragging = current == previous }
                else { dragging = false }
            }
            if case let .focus(current, _)? = presentation,
               case let .focus(previous, _)? = oldValue,
               current.identifier == previous.identifier {
                // keep focusExpanded across On/Off updates of the same Focus
            } else {
                focusExpanded = false
            }
            switch presentation {
            case let .smartRouting(info)?:
                bannerExpanded = info.needsAlerting
            case .listeningMode?, .accessory?:
                bannerExpanded = false
            default:
                bannerExpanded = false
            }
        }
    }
    private(set) var deadline: Double? { didSet { deferred = nil } }
    private(set) var focusExpanded = false
    private(set) var bannerExpanded = false
    private(set) var levelEnabled = true
    var nextDeadline: Double? { deferred?.expires ?? (hovering || dragging ? nil : deadline) }

    var isBannerExpanded: Bool {
        guard bannerExpanded else { return false }
        switch presentation {
        case .listeningMode?, .smartRouting?, .accessory?: return true
        default: return false
        }
    }

    static func duration(for info: SmartRoutingInfo) -> Double {
        info.hasCompletion ? longBannerDuration : bannerDuration
    }

    static func bannerTimeout(for presentation: Presentation?) -> Double {
        if case let .smartRouting(info)? = presentation { return duration(for: info) }
        return bannerDuration
    }

    mutating func drainDiscardedCompletionTokens() -> [UInt64] {
        guard !discardedTokens.isEmpty else { return [] }
        let out = discardedTokens
        discardedTokens.removeAll()
        return out
    }

    mutating func setPresented(_ ready: Bool, now: Double) {
        guard let deadline, presentation != nil else { return }
        if ready, let deferred {
            self.deadline = now >= deferred.expires ? now : now + deferred.remaining
        } else if !ready, deferred == nil {
            let remaining = max(0, deadline - now)
            deferred = (remaining, now + min(remaining * 5, 30))
        }
    }
    private var hovering = false, dragging = false
    private var lastFocus: FocusActivity?
    private var power: (isCharging: Bool, lowPowerMode: Bool)?
    private var suppressUntil = -Double.infinity

    /// Returns true when the island takes the event (the 26.6 presentation must then be skipped).
    mutating func handle(_ e: IslandEvent, now: Double) -> Bool {
        switch e {
        case let .level(kind, value, fadeMs):
            levelEnabled = true
            if dragging, case .level(kind, _)? = presentation {
                // our own drag sets the value; the OSD echo must not make the slider jump
            } else {
                presentation = .level(kind, value)
            }
            _ = fadeMs   // 26.6 msecUntilFade is ignored: 27.3 uses its own timeout
            deadline = now + Self.levelDuration
            return true
        case let .disabledLevel(kind, value, fadeMs):
            levelEnabled = false
            dragging = false
            presentation = .level(kind, value)
            _ = fadeMs
            deadline = now + Self.levelDuration
            return true
        case let .focus(activity):
            // Off carries no activity: 27.3 shows the last one greyed with "Off" (RE-27-BEHAVIOR s18).
            guard let a = activity ?? lastFocus else { return false }
            lastFocus = a
            presentation = .focus(a, isOn: activity != nil)
            deadline = now + Self.focusDuration
            suppressUntil = now + Self.focusSuppression
            return true
        case let .power(level, isCharging, lpm):
            defer { power = (isCharging, lpm) }
            guard let old = power else { return false }   // first update: previous state unknown (RE s19.2)
            if isCharging && !old.isCharging {
                present(.battery(BatteryState(level: level, isCharging: true, isLowPowerMode: lpm, isWarning: false)), now)
            } else if case var .battery(b)? = presentation {
                if b.isCharging && !isCharging { presentation = nil; deadline = nil; return false }   // unplugged
                b.level = level
                if b.isLowPowerMode != lpm { b.isLowPowerMode = lpm; deadline = now + Self.bannerDuration }
                presentation = .battery(b)
            }
            return false
        case let .lowBattery(level):
            present(.battery(BatteryState(level: level, isCharging: false, isLowPowerMode: power?.lowPowerMode ?? false, isWarning: true)), now)
            return true
        case let .accessory(info):
            present(.accessory(info), now, duration: Self.bannerDuration)
            return true
        case let .smartRouting(info):
            present(.smartRouting(info), now, duration: Self.duration(for: info))
            return true
        case .smartRoutingRemoved:
            if case .smartRouting? = presentation { presentation = nil; deadline = nil }
            return false
        case let .listeningMode(info):
            present(.listeningMode(info), now, duration: Self.bannerDuration)
            return true
        }
    }

    /// System banners (kind 2, 3, 4, 6): standard (4 s) or long (20 s for Reverse Route with completion),
    /// and the 26.6 banner window for the same event is suppressed.
    private mutating func present(_ p: Presentation, _ now: Double, duration: Double = IslandController.bannerDuration) {
        presentation = p
        deadline = now + duration
        suppressUntil = now + Self.focusSuppression
    }

    mutating func tick(now: Double) {
        guard let d = nextDeadline, now >= d else { return }
        presentation = nil
        deadline = nil
    }

    mutating func setHovering(_ h: Bool, now: Double) {
        guard hovering != h else { return }
        hovering = h
        if !h, presentation != nil, deferred == nil { deadline = now + Self.idleAfterInteraction }
    }

    mutating func cancelInteraction(now: Double) {
        guard dragging || hovering else { return }
        hovering = false
        setDragging(false, now: now)
    }

    mutating func setDragging(_ d: Bool, now: Double) {
        if d && !levelEnabled { return }
        dragging = d
        if !d, presentation != nil { deadline = now + Self.idleAfterInteraction }
    }

    @discardableResult mutating func dragged(to value: Double) -> Bool {
        guard dragging, levelEnabled, case let .level(kind, _)? = presentation else { return false }
        presentation = .level(kind, min(max(value, 0), 1))
        return true
    }

    @discardableResult
    mutating func toggleFocusExpansion(now: Double) -> Bool {
        guard case .focus? = presentation else { return false }
        focusExpanded.toggle()
        deadline = now + Self.focusDuration
        return true
    }

    @discardableResult
    mutating func toggleBannerExpansion(now: Double) -> Bool {
        switch presentation {
        case .listeningMode?, .smartRouting?, .accessory?:
            bannerExpanded.toggle()
            deadline = now + Self.bannerTimeout(for: presentation)
            return true
        default:
            return false
        }
    }

    /// Atomically consumes the active Reverse Route completion token on explicit user tap and dismisses the banner.
    /// Returns nil when no Reverse Route banner is active; returns 0 if active without a completion block.
    mutating func consumeReverseRouteCompletion() -> UInt64? {
        guard case let .smartRouting(info)? = presentation, info.event == .reverseRoute else { return nil }
        let token = info.completionToken
        consumedToken = token
        presentation = nil
        deadline = nil
        return token
    }

    func suppressesBanner(now: Double) -> Bool {
        guard let presentation, now < suppressUntil else { return false }
        if case .level = presentation { return false }
        return true
    }
}

struct RecordingStopPress {
    private var recording: Date?
    var active: Bool { recording != nil }
    mutating func cancel() { recording = nil }

    mutating func handle(_ phase: IslandPanel.DragPhase, start: Date?, inside: Bool) -> Bool {
        if phase == .began { recording = inside ? start : nil; return false }
        guard let recording, recording == start else { cancel(); return false }
        guard phase == .ended else { return false }
        cancel()
        return inside
    }
}

enum PanCapability: Equatable { case none, revealOnly, hideOrReveal }

enum SwipeZone: Equatable { case inert, compact, split, expanded, momentary }

protocol SwipeHideable: Hashable {
    var isUserHideable: Bool { get }
}

/// LIFO stack of user-hidden Live Activities (MenuBarCore.HiddenLiveActivityStack).
struct HiddenLiveActivityStack<Element: Hashable> {
    private(set) var items: [Element] = []

    var isEmpty: Bool { items.isEmpty }
    func contains(_ e: Element) -> Bool { items.contains(e) }

    mutating func hide(_ e: Element) {
        items.removeAll { $0 == e }
        items.append(e)
    }

    mutating func revealLast(where predicate: (Element) -> Bool = { _ in true }) -> Element? {
        guard let idx = items.lastIndex(where: predicate) else { return nil }
        return items.remove(at: idx)
    }

    mutating func prune(keeping active: Set<Element>) {
        items.removeAll { !active.contains($0) }
    }
}

enum SwipePolicy {
    static func capability(for zone: SwipeZone, primary: PassiveElement?, hasHidden: Bool) -> PanCapability {
        switch zone {
        case .inert: return hasHidden ? .revealOnly : .none
        case .compact, .split:
            if primary?.isUserHideable == true { return .hideOrReveal }
            return hasHidden ? .revealOnly : .none
        case .expanded, .momentary: return .none
        }
    }

    static func capability<Element: SwipeHideable>(for zone: SwipeZone, element: Element?, hasHidden: Bool) -> PanCapability {
        switch zone {
        case .inert: return hasHidden ? .revealOnly : .none
        case .compact, .split:
            if element?.isUserHideable == true { return .hideOrReveal }
            return hasHidden ? .revealOnly : .none
        case .expanded, .momentary: return .none
        }
    }
}

/// Disambiguates 0.2s press-and-hold expansion from quick click release and horizontal pan drags.
struct PressHoldState<Target: Equatable> {
    private(set) var target: Target?
    private(set) var hasFired = false
    private var startPoint: CGPoint = .zero
    private var generation: UInt64 = 0

    mutating func begin(target: Target?, at point: CGPoint) -> UInt64? {
        cancel()
        guard let target else { return nil }
        generation &+= 1
        self.target = target
        self.startPoint = point
        return generation
    }

    mutating func updateMove(to point: CGPoint, inside: Bool, deadZone: Double = PanMetrics.startSideDeadZone) {
        guard target != nil, !hasFired else { return }
        if !inside || hypot(Double(point.x - startPoint.x), Double(point.y - startPoint.y)) >= deadZone {
            cancel()
        }
    }

    mutating func fire(generation: UInt64) -> Target? {
        guard self.generation == generation, let target, !hasFired else { return nil }
        hasFired = true
        return target
    }

    mutating func end() -> Bool {
        let fired = hasFired
        cancel()
        return fired
    }

    mutating func cancel() {
        target = nil
        hasFired = false
        startPoint = .zero
        generation &+= 1
    }
}

/// 27.3 CenterHUDRootStateMachineComponent.Output.armsOutsideClickDismissal: expanded content collapses on outside clicks.
enum OutsideClickDismissal {
    static func shouldArm(isPassiveOrLiveExpanded: Bool, isFocusExpanded: Bool, isBannerExpanded: Bool = false) -> Bool {
        isPassiveOrLiveExpanded || isFocusExpanded || isBannerExpanded
    }
}

struct SwipeContext<Element: SwipeHideable> {
    let zone: SwipeZone
    let primary: Element?
    let isInteractiveControlHit: Bool
    let eligibleRaw: Set<Element>
    let lockEligible: Set<Element>
    let isRTL: Bool
    let isPointInsideTarget: Bool
    let isAdjunctTarget: Bool

    init(zone: SwipeZone, primary: Element?, isInteractiveControlHit: Bool,
         eligibleRaw: Set<Element>, lockEligible: Set<Element>, isRTL: Bool,
         isPointInsideTarget: Bool = true, isAdjunctTarget: Bool = false) {
        self.zone = zone
        self.primary = primary
        self.isInteractiveControlHit = isInteractiveControlHit
        self.eligibleRaw = eligibleRaw
        self.lockEligible = lockEligible
        self.isRTL = isRTL
        self.isPointInsideTarget = isPointInsideTarget
        self.isAdjunctTarget = isAdjunctTarget
    }
}

enum SwipeOutcome<Element: Hashable>: Equatable {
    case none
    case interactive
    case tap
    case panning(CGPoint)
    case cancelPan
    case hide(Element)
    case reveal(Element)
}

/// Disambiguates taps, interactive control drags, and horizontal hide/reveal pans.
struct SwipeInteractionState<Element: SwipeHideable> {
    enum Phase { case began, changed, ended }

    var hidden = HiddenLiveActivityStack<Element>()
    private(set) var activePanOnAdjunct = false
    var activePanStartY: Double? { startPoint.map { Double($0.y) } }
    private var tracker: PanTracker?
    private var startPoint: CGPoint?
    private var lastPoint: CGPoint?
    private var lastTime: Double = 0
    private var owningInteractive = false
    private var engagedPan = false
    private var latchedPrimary: Element?
    private var latchedZone: SwipeZone?
    private var latchedCapability: PanCapability = .none

    private var scrollTracker: PanTracker?
    private var scrollDelta: CGPoint = .zero
    private var scrollLastTime: Double = 0
    private var scrollActive = false
    private var scrollLatchedPrimary: Element?
    private var scrollLatchedZone: SwipeZone?
    private var scrollLatchedCapability: PanCapability = .none

    mutating func cancelDirect() {
        startPoint = nil
        lastPoint = nil
        tracker = nil
        owningInteractive = false
        engagedPan = false
        latchedPrimary = nil
        latchedZone = nil
        latchedCapability = .none
        activePanOnAdjunct = false
    }

    private func clampedVisualTranslation(_ vt: CGPoint, capability: PanCapability) -> CGPoint {
        capability == .revealOnly ? CGPoint(x: max(0, vt.x), y: vt.y) : vt
    }

    mutating func handleDirect(phase: Phase, pointX: Double, pointY: Double, timestamp: Double,
                               context: SwipeContext<Element>) -> SwipeOutcome<Element> {
        hidden.prune(keeping: context.eligibleRaw)
        switch phase {
        case .began:
            engagedPan = false
            owningInteractive = context.isInteractiveControlHit
            startPoint = CGPoint(x: pointX, y: pointY)
            lastPoint = startPoint
            lastTime = timestamp
            latchedPrimary = context.primary
            latchedZone = context.zone
            activePanOnAdjunct = context.isAdjunctTarget
            guard !owningInteractive else {
                latchedCapability = .none
                activePanOnAdjunct = false
                return .interactive
            }
            let cap = SwipePolicy.capability(for: context.zone, element: context.primary, hasHidden: !hidden.isEmpty)
            latchedCapability = cap
            tracker = cap == .none ? nil : PanTracker(source: .direct, isRTL: context.isRTL)
            return .none

        case .changed:
            if owningInteractive { return .interactive }
            guard let start = startPoint, var t = tracker else { return .none }
            let dx = pointX - Double(start.x), dy = Double(start.y) - pointY
            let dt = max(timestamp - lastTime, 1.0 / 240.0)
            let vx = (pointX - Double(lastPoint?.x ?? start.x)) / dt
            lastPoint = CGPoint(x: pointX, y: pointY)
            lastTime = timestamp
            if !engagedPan {
                guard abs(dx) >= PanMetrics.startSideDeadZone, abs(dx) >= abs(dy) else { return .none }
                engagedPan = true
            }
            t.update(translation: CGPoint(x: dx, y: dy), velocityX: vx)
            tracker = t
            return .panning(clampedVisualTranslation(t.visualTranslation, capability: latchedCapability))

        case .ended:
            let activeZone = latchedZone ?? context.zone
            let activePrimary = latchedPrimary ?? context.primary
            defer { cancelDirect() }
            if owningInteractive { return .interactive }
            // Suppress tap when cursor left the pill vertically without engaging a pan; inert cannot tap either.
            guard engagedPan, let t = tracker else {
                guard startPoint != nil, context.isPointInsideTarget, latchedPrimary == context.primary,
                      latchedZone == context.zone, activePanOnAdjunct == context.isAdjunctTarget else { return .none }
                return .tap
            }
            let cap = SwipePolicy.capability(for: activeZone, element: activePrimary, hasHidden: !hidden.isEmpty)
            let latchedContext = SwipeContext(zone: activeZone, primary: activePrimary,
                                              isInteractiveControlHit: context.isInteractiveControlHit,
                                              eligibleRaw: context.eligibleRaw, lockEligible: context.lockEligible,
                                              isRTL: context.isRTL, isPointInsideTarget: context.isPointInsideTarget,
                                              isAdjunctTarget: activePanOnAdjunct)
            return resolve(direction: t.releaseDirection(canCollapse: cap == .hideOrReveal), context: latchedContext)
        }
    }

    mutating func cancelScroll() {
        scrollActive = false
        scrollDelta = .zero
        scrollTracker = nil
        scrollLatchedPrimary = nil
        scrollLatchedZone = nil
        scrollLatchedCapability = .none
        activePanOnAdjunct = false
    }

    mutating func handleScroll(isBegan: Bool, isChanged: Bool, isEnded: Bool,
                               dx: Double, dy: Double, timestamp: Double,
                               context: SwipeContext<Element>) -> SwipeOutcome<Element> {
        hidden.prune(keeping: context.eligibleRaw)
        if isBegan {
            scrollActive = false
            scrollDelta = .zero
            scrollLastTime = timestamp
            scrollLatchedPrimary = context.primary
            scrollLatchedZone = context.zone
            let cap = SwipePolicy.capability(for: context.zone, element: context.primary, hasHidden: !hidden.isEmpty)
            scrollLatchedCapability = cap
            activePanOnAdjunct = context.isAdjunctTarget
            scrollTracker = cap == .none ? nil : PanTracker(source: .indirect, isRTL: context.isRTL)
        }
        if isChanged || (isBegan && (dx != 0 || dy != 0)) {
            guard var t = scrollTracker else { return .none }
            scrollDelta.x += dx
            scrollDelta.y += dy
            let dt = max(timestamp - scrollLastTime, 1.0 / 240.0)
            let vx = isBegan ? 0 : dx / dt
            scrollLastTime = timestamp
            if !scrollActive {
                guard abs(Double(scrollDelta.x)) * PanMetrics.indirectSwipeSensitivity >= PanMetrics.startSideDeadZone,
                      abs(scrollDelta.x) >= abs(scrollDelta.y) else { return .none }
                scrollActive = true
            }
            t.update(translation: scrollDelta, velocityX: vx)
            scrollTracker = t
            return .panning(clampedVisualTranslation(t.visualTranslation, capability: scrollLatchedCapability))
        }
        if isEnded {
            let activeZone = scrollLatchedZone ?? context.zone
            let activePrimary = scrollLatchedPrimary ?? context.primary
            let latchedAdjunct = activePanOnAdjunct
            defer { cancelScroll() }
            guard scrollActive, let t = scrollTracker else { return .none }
            let cap = SwipePolicy.capability(for: activeZone, element: activePrimary, hasHidden: !hidden.isEmpty)
            let latchedContext = SwipeContext(zone: activeZone, primary: activePrimary,
                                              isInteractiveControlHit: context.isInteractiveControlHit,
                                              eligibleRaw: context.eligibleRaw, lockEligible: context.lockEligible,
                                              isRTL: context.isRTL, isPointInsideTarget: context.isPointInsideTarget,
                                              isAdjunctTarget: latchedAdjunct)
            return resolve(direction: t.releaseDirection(canCollapse: cap == .hideOrReveal), context: latchedContext)
        }
        return .none
    }

    private mutating func resolve(direction: PanDirection, context: SwipeContext<Element>) -> SwipeOutcome<Element> {
        switch direction {
        case .collapse:
            if let primary = context.primary, context.eligibleRaw.contains(primary), primary.isUserHideable {
                hidden.hide(primary)
                return .hide(primary)
            }
            return .cancelPan
        case .expand:
            if let revealed = hidden.revealLast(where: { context.lockEligible.contains($0) }) {
                return .reveal(revealed)
            }
            return .cancelPan
        case .none:
            return .cancelPan
        }
    }
}

struct TargetedIslandEvent: Equatable {
    let event: IslandEvent
    let targetDisplayID: CGDirectDisplayID?
}

/// Extracts explicit targetDisplayID from OSD selector args (0 / missing -> nil fallback to main/active display).
func parseOSDTargetDisplayID(_ event: String, _ args: [Any]) -> CGDirectDisplayID? {
    func disp(_ i: Int) -> CGDirectDisplayID? {
        guard i < args.count, let n = args[i] as? NSNumber else { return nil }
        let v = n.uint32Value
        return v == 0 ? nil : CGDirectDisplayID(v)
    }
    switch event {
    case chicletsSelector,
         "showImage:onDisplayID:priority:msecUntilFade:",
         "showImage:onDisplayID:priority:msecUntilFade:withText:",
         "showImageAtPath:onDisplayID:priority:msecUntilFade:withText:",
         "showFullScreenImage:onDisplayID:priority:msecToAnimate:":
        return disp(1)
    case "showDisplayBrightness:value:max:isEnabled:", "fadeClassicImageOnDisplay:":
        return disp(0)
    default:
        return nil
    }
}

/// Parses OSD bridge event together with its explicit targetDisplayID (RouteSystemBannersStep 0x100018c6c).
func parseTargetedOSD(_ event: String, _ args: [Any], completionToken: UInt64 = 0) -> TargetedIslandEvent? {
    guard let e = parseOSD(event, args, completionToken: completionToken) else { return nil }
    return TargetedIslandEvent(event: e, targetDisplayID: parseOSDTargetDisplayID(event, args))
}

/// Routes banners strictly by targetDisplayID when specified, or falls back to main / first active display (0x100018c24..0x100018c88).
enum DisplayRouter {
    static func targetDisplay(requested: CGDirectDisplayID?, activeDisplayIDs: [CGDirectDisplayID],
                              mainDisplayID: CGDirectDisplayID?) -> CGDirectDisplayID? {
        if let requested {
            return activeDisplayIDs.contains(requested) ? requested : nil
        }
        if let mainDisplayID, activeDisplayIDs.contains(mainDisplayID) { return mainDisplayID }
        return activeDisplayIDs.first
    }

    static func shouldForwardToClassicOSD(_ event: String, _ args: [Any],
                                          activeDisplayIDs: [CGDirectDisplayID],
                                          mainDisplayID: CGDirectDisplayID?) -> Bool {
        guard let parsed = parseTargetedOSD(event, args) else { return true }
        switch parsed.event {
        case .level, .disabledLevel, .listeningMode, .smartRouting, .accessory:
            return targetDisplay(requested: parsed.targetDisplayID, activeDisplayIDs: activeDisplayIDs,
                                 mainDisplayID: mainDisplayID) == nil
        default:
            return true
        }
    }
}

/// Reconciles active CenterHUD displays and isolates banner controllers per displayID.
struct MultiDisplayController {
    struct DisplayDelta {
        let added: [CenterHUDDisplayMetrics]
        let updated: [CenterHUDDisplayMetrics]
        let removed: [CGDirectDisplayID]
    }

    var disabled: Bool
    var emulate: Bool
    private(set) var metricsByDisplay: [CGDirectDisplayID: CenterHUDDisplayMetrics] = [:]
    private(set) var activeDisplayIDs: [CGDirectDisplayID] = []
    private(set) var mainDisplayID: CGDirectDisplayID?
    private var controllers: [CGDirectDisplayID: IslandController] = [:]
    private var pendingDiscardedTokens: [UInt64] = []

    init(disabled: Bool = false, emulate: Bool = true) {
        self.disabled = disabled
        self.emulate = emulate
    }

    mutating func updateDisplays(_ descriptors: [DisplayDescriptor]) -> DisplayDelta {
        mainDisplayID = descriptors.first(where: \.isMain)?.displayID
        let resolved = DisplayComponent.resolveAll(descriptors, disabled: disabled, emulate: emulate)
        let nextIDs = resolved.map(\.displayID)
        let nextSet = Set(nextIDs)
        var added: [CenterHUDDisplayMetrics] = []
        var updated: [CenterHUDDisplayMetrics] = []
        let removed = activeDisplayIDs.filter { !nextSet.contains($0) }
        for id in removed {
            metricsByDisplay.removeValue(forKey: id)
            if var old = controllers.removeValue(forKey: id) {
                pendingDiscardedTokens.append(contentsOf: old.drainDiscardedCompletionTokens())
                if case let .smartRouting(info)? = old.presentation, info.completionToken != 0 {
                    pendingDiscardedTokens.append(info.completionToken)
                }
            }
        }
        for m in resolved {
            if let old = metricsByDisplay[m.displayID] {
                if old != m { updated.append(m) }
            } else {
                added.append(m)
                controllers[m.displayID] = IslandController()
            }
            metricsByDisplay[m.displayID] = m
        }
        activeDisplayIDs = nextIDs
        return DisplayDelta(added: added, updated: updated, removed: removed)
    }

    func controller(for displayID: CGDirectDisplayID) -> IslandController? { controllers[displayID] }

    mutating func updateController(for displayID: CGDirectDisplayID, _ body: (inout IslandController) -> Void) {
        guard controllers[displayID] != nil else { return }
        body(&controllers[displayID]!)
    }

    mutating func updateAllControllers(_ body: (inout IslandController) -> Void) {
        for id in activeDisplayIDs where controllers[id] != nil { body(&controllers[id]!) }
    }

    @discardableResult
    mutating func handleOSD(_ event: String, _ args: [Any], completionToken: UInt64 = 0, now: Double) -> CGDirectDisplayID? {
        guard let parsed = parseTargetedOSD(event, args, completionToken: completionToken),
              let target = DisplayRouter.targetDisplay(requested: parsed.targetDisplayID,
                                                       activeDisplayIDs: activeDisplayIDs,
                                                       mainDisplayID: mainDisplayID) else { return nil }
        _ = controllers[target]?.handle(parsed.event, now: now)
        return target
    }

    mutating func drainDiscardedCompletionTokens() -> [UInt64] {
        var tokens = pendingDiscardedTokens
        pendingDiscardedTokens.removeAll()
        for id in Array(controllers.keys) {
            if let drained = controllers[id]?.drainDiscardedCompletionTokens() {
                tokens.append(contentsOf: drained)
            }
        }
        return tokens
    }

    var nearestDeadline: Double? {
        controllers.values.compactMap(\.nextDeadline).min()
    }

    mutating func tickAll(now: Double) {
        for id in activeDisplayIDs { controllers[id]?.tick(now: now) }
    }

    func suppressesBanner(now: Double) -> Bool {
        controllers.values.contains { $0.suppressesBanner(now: now) }
    }

    func shouldForwardToClassicOSD(_ event: String, _ args: [Any]) -> Bool {
        DisplayRouter.shouldForwardToClassicOSD(event, args, activeDisplayIDs: activeDisplayIDs, mainDisplayID: mainDisplayID)
    }
}
