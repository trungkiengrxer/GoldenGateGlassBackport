// M3 island host inside ControlCenter: wires bridge events (OSDBridge.m) to IslandController, the panel and the
// content views, and slider drags to the system volume / brightness. Started by the bridge constructor on the main
// queue; only in ControlCenter (or with GG_ISLAND_FORCE_UI) so test binaries never open a window.
import AppKit
import Darwin
import QuartzCore
import SwiftUI
import notify
import os

private let ggLogLock = NSLock()
private var ggLastFeatureLog: [String: String] = [:]

private func ggIslandErrorsOnlyLog() -> Bool {
    if let path = ProcessInfo.processInfo.environment["GG_PREFS"],
       let raw = (NSDictionary(contentsOfFile: path) as? [String: Any])?["GGApp.logLevel"] as? String {
        return raw.lowercased() == "errors"
    }
    if let raw = CFPreferencesCopyValue("GGApp.logLevel" as CFString, kCFPreferencesAnyApplication,
                                        kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String {
        return raw.lowercased() == "errors"
    }
    return false
}

/// One status file shared by the ObjC bridge and Swift host; diagnostics keep their existing os_log paths.
@_cdecl("gg_island_log_feature")
public func ggIslandLogFeature(_ name: UnsafePointer<CChar>, _ failure: UnsafePointer<CChar>?) {
    let key = String(cString: name)
    let reason = failure.map { String(cString: $0) } ?? "checks passed"
    if ggIslandErrorsOnlyLog() && (failure == nil || reason.contains("disabled in settings")) { return }
    let home = ProcessInfo.processInfo.environment["GG_HOME"] ?? NSHomeDirectory()
    let directory = home + "/Library/Logs/GoldenGate"
    let path = directory + "/ggisland.log"
    let state = "\(failure == nil ? "on" : "off") (\(reason))"
    let cacheKey = "\(path)|\(key)"
    ggLogLock.lock()
    defer { ggLogLock.unlock() }
    var st = stat()
    if stat(path, &st) != 0 {
        ggLastFeatureLog = ggLastFeatureLog.filter { !$0.key.hasPrefix(path + "|") }
    } else {
        if ggLastFeatureLog[cacheKey] == state { return }
        if st.st_size >= 512 * 1024 {
            _ = rename(path, path + ".1")
            ggLastFeatureLog = ggLastFeatureLog.filter { !$0.key.hasPrefix(path + "|") }
        }
    }
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
    guard fd >= 0 else { return }
    defer { close(fd) }
    let date = (Date() as NSDate).description
    let row = "\(date) [\(getpid())] feature \(key)=\(state)\n"
    row.withCString { _ = write(fd, $0, row.utf8.count) }
    ggLastFeatureLog[cacheKey] = state
}

func ggFeatureLog(_ name: String, _ failure: String?) {
    name.withCString { key in
        if let failure { failure.withCString { ggIslandLogFeature(key, $0) } }
        else { ggIslandLogFeature(key, nil) }
    }
}

typealias GGClassLookup = (String) -> AnyClass?
typealias GGSymbolLookup = (UnsafeMutableRawPointer?, String) -> UnsafeMutableRawPointer?
func ggLookupSymbol(_ handle: UnsafeMutableRawPointer?, _ name: String) -> UnsafeMutableRawPointer? { dlsym(handle, name) }

func ggMethodFailure(_ cls: AnyClass?, _ selector: String, _ encoding: String, classMethod: Bool = false) -> String? {
    guard let cls else { return "missing class for \(selector)" }
    let sel = NSSelectorFromString(selector)
    guard let method = classMethod ? class_getClassMethod(cls, sel) : class_getInstanceMethod(cls, sel) else {
        return "missing selector \(NSStringFromClass(cls)).\(selector)"
    }
    guard let actual = method_getTypeEncoding(method), String(cString: actual) == encoding else {
        return "wrong encoding \(NSStringFromClass(cls)).\(selector)"
    }
    return nil
}

func ggMethodsFailure(_ cls: AnyClass?, _ methods: [(String, String)]) -> String? {
    for (selector, encoding) in methods {
        if let failure = ggMethodFailure(cls, selector, encoding) { return failure }
    }
    return nil
}

func ggSymbolsFailure(_ handle: UnsafeMutableRawPointer?, _ names: [String], symbols: GGSymbolLookup = ggLookupSymbol) -> String? {
    guard let handle else { return "framework unavailable" }
    for name in names where symbols(handle, name) == nil { return "missing symbol \(name)" }
    return nil
}

func ggStringConstantFailure(_ handle: UnsafeMutableRawPointer?, _ names: [String], symbols: GGSymbolLookup = ggLookupSymbol) -> String? {
    guard let handle else { return "framework unavailable" }
    for name in names {
        guard let pointer = symbols(handle, name) else { return "missing constant \(name)" }
        let value = pointer.assumingMemoryBound(to: CFString.self).pointee
        guard CFGetTypeID(value) == CFStringGetTypeID(), value as String == name else { return "wrong constant \(name)" }
    }
    return nil
}

private typealias SinkFn = @convention(c) (NSString, NSArray) -> Void
private typealias ForwardFn = @convention(c) (NSString, NSArray) -> ObjCBool
private typealias SuppressFn = @convention(c) () -> ObjCBool
private typealias ReverseRouteSinkFn = @convention(c) (NSString, NSArray, UInt64) -> Void
private typealias InvokeReverseRouteFn = @convention(c) (UInt64) -> ObjCBool
private typealias DiscardReverseRouteFn = @convention(c) (UInt64) -> Void

/// Address of a C global exported by this image (bridge side), or nil.
private func global<T>(_ name: String, _: T.Type) -> UnsafeMutablePointer<T>? {
    dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { $0.assumingMemoryBound(to: T.self) }
}

private func ggInvokeReverseRouteCompletion(_ token: UInt64) -> Bool {
    guard token != 0, let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "gg_island_invoke_reverse_route_completion") else {
        return false
    }
    return unsafeBitCast(sym, to: InvokeReverseRouteFn.self)(token).boolValue
}

private func ggDiscardReverseRouteCompletion(_ token: UInt64) {
    guard token != 0, let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "gg_island_discard_reverse_route_completion") else {
        return
    }
    unsafeBitCast(sym, to: DiscardReverseRouteFn.self)(token)
}

private let log = Logger(subsystem: "com.goldengate.island", category: "host")
private var previousSink: SinkFn?
private var hasReverseRouteSink = false

@_cdecl("gg_island_start")
public func ggIslandStart() {
    let env = ProcessInfo.processInfo.environment
    guard Bundle.main.bundleIdentifier == "com.apple.controlcenter" || env["GG_ISLAND_FORCE_UI"] != nil else { return }
    let screens = NSScreen.screens
    guard !screens.isEmpty, let sink = global("gg_island_osd_sink", SinkFn?.self),
          let forward = global("gg_island_should_forward", ForwardFn?.self),
          let suppress = global("gg_island_suppress_banner", SuppressFn?.self) else {
        log.error("island host not started (no screen or bridge symbols): 26.6 presentation kept")
        return
    }
    IslandHost.shared = IslandHost(screens: screens)
    let reverseRouteSink = global("gg_island_reverse_route_sink", ReverseRouteSinkFn?.self)
    hasReverseRouteSink = (reverseRouteSink != nil)
    previousSink = sink.pointee
    sink.pointee = { e, a in
        previousSink?(e, a)
        let event = e as String, args = a as? [Any] ?? []
        if hasReverseRouteSink && isReverseRouteSelector(event) { return }
        // A consumed OSD/banner event already forwarded to the native 26.6 HUD/banner must not also present on Island.
        if let parsed = parseOSD(event, args), isOSDConsumedEvent(parsed), IslandHost.shared?.shouldForwardOSD(event, args) == true { return }
        IslandHost.deliverOSD(event: event, args: args) { ev, ar in
            IslandHost.shared?.receive(ev, ar)
        }
    }
    reverseRouteSink?.pointee = { e, a, token in
        let event = e as String, args = a as? [Any] ?? []
        IslandHost.deliverOSD(event: event, args: args) { ev, ar in
            guard let host = IslandHost.shared else {
                ggDiscardReverseRouteCompletion(token)
                return
            }
            host.receiveReverseRoute(ev, ar, completionToken: token)
        }
    }
    // Called on the bridge's XPC thread: decide from event + active display targets cleanly under lock.
    forward.pointee = { e, a in
        ObjCBool(IslandHost.shared?.shouldForwardOSD(e as String, a as? [Any] ?? []) ?? true)
    }
    suppress.pointee = { ObjCBool(IslandHost.shared?.suppressesBanner() ?? false) }
    if let battery = global("gg_island_suppress_low_battery", SuppressFn?.self) {
        battery.pointee = { ObjCBool(IslandHost.shared?.hasLowBatteryReplacement ?? false) }
    }
    // Debug harness: `notifyutil -p com.goldengate.island.debug` runs the commands in /tmp/gg-island-debug/cmd
    // (see IslandHost.runDebugScript). Lets the island be driven and photographed from inside ControlCenter, which
    // holds kTCCServiceScreenCapture, without user input.
    var token: Int32 = 0
    notify_register_dispatch("com.goldengate.island.debug", &token, .main) { _ in IslandHost.shared?.runDebugScript() }
    struct SettingsObserver { static var token: Int32 = 0 }
    notify_register_dispatch(islandSettingsNotification, &SettingsObserver.token, .main) { _ in IslandHost.shared?.reloadSettings() }
    log.info("island host started")
}

enum PassiveElement: Equatable, Hashable, SwipeHideable {
    case airDrop, media(MediaActivity), nowPlaying, client(String)
    var isUserHideable: Bool { if case .media(.av) = self { return false }; return true }
}

/// Camera and microphone are glyphs of the same AV module, not two primary activities.
func needsPassiveTransition(from old: PassiveElement?, to new: PassiveElement?) -> Bool {
    guard let old, let new else { return false }
    if case .media(.av) = old, case .media(.av) = new { return false }
    return old != new
}

/// RE 22.20: a click (or long press) on either split container requests that element's expansion (expandRequested ->
/// prominence userExpanded); it becomes the primary expanded in place, the other recombines into it.
func splitExpansionTarget(onAdjunct: Bool, primary: PassiveElement, adjunct: PassiveElement) -> PassiveElement? {
    onAdjunct ? adjunct : primary
}

enum PassiveClickAction: Equatable { case expand, openApp(String?), none }

func clientHasExpandedSurface(_ activity: ClientActivity, isLocal: Bool) -> Bool {
    guard let surface = activity.surfaces[.expanded] else { return false }
    return isLocal || surface.contextID != 0
}

func passiveClickAction(element: PassiveElement, activity: ClientActivity?, isLocal: Bool,
                        lockMode: LockScreenMode) -> PassiveClickAction {
    switch element {
    case let .client(id):
        guard let activity else { return .none }
        if clientHasExpandedSurface(activity, isLocal: isLocal) {
            return LockScreenPolicy.allowsUserExpansion(
                .client(id), bundleID: activity.bundleID, mode: lockMode, activityKind: activity.kind,
                showsOnLockScreen: activity.showsOnLockScreen,
                allowsLockScreenExpansion: activity.allowsLockScreenExpansion,
                isAlerting: activity.isAlerting
            ) ? .expand : .none
        }
        return LockScreenPolicy.allowsAction(.openApp, mode: lockMode) ? .openApp(activity.bundleID) : .none
    case .airDrop, .media, .nowPlaying:
        return LockScreenPolicy.allowsUserExpansion(element, bundleID: nil, mode: lockMode) ? .expand : .none
    }
}

/// macOS 27.3 MenuBarAgent RankKey ordering (0x10046c1f4 / 0x1000dc344..0x1000dc448):
/// prominence desc > band desc > importance desc > at (passive: older wins; non-passive: newer wins) > tieBreaker asc.
enum ElementProminence: Int, Comparable {
    case passive = 0
    case alerting = 1
    case userTriggered = 2
    case userExpanded = 3
    case userInitiatedAlert = 4

    static func < (lhs: ElementProminence, rhs: ElementProminence) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

enum ElementBand: Int, Comparable {
    case `default` = 0
    case avModuleAnchored = 1

    static func < (lhs: ElementBand, rhs: ElementBand) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

enum ElementImportance: Int, Comparable {
    case ordinary = 0
    case systemExperience = 1
    case consequential = 2

    static func < (lhs: ElementImportance, rhs: ElementImportance) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

struct RankKey: Equatable {
    var prominence: ElementProminence
    var band: ElementBand
    var importance: ElementImportance
    var at: Int
    var tieBreaker: String

    /// Returns true iff `lhs` outranks `rhs` (MenuBarAgent sub_10046c1f4 / 0x1000dc344..0x1000dc448).
    static func outranks(_ lhs: RankKey, _ rhs: RankKey) -> Bool {
        if lhs.prominence != rhs.prominence { return lhs.prominence > rhs.prominence }
        if lhs.band != rhs.band { return lhs.band > rhs.band }
        if lhs.importance != rhs.importance { return lhs.importance > rhs.importance }
        if lhs.at != rhs.at {
            return lhs.prominence == .passive ? (lhs.at < rhs.at) : (lhs.at > rhs.at)
        }
        return lhs.tieBreaker < rhs.tieBreaker
    }
}

struct RankedPassiveElement: Equatable {
    var element: PassiveElement
    var rankKey: RankKey
}

/// Static ElementBundlePolicy table (MenuBarAgent 0x1006d98f8, sub_1003d70e4, sub_10002d5cc).
func elementImportance(bundleID: String) -> ElementImportance {
    switch bundleID {
    case "com.apple.Sharing.AirDropUI",
         "com.apple.airplay.receiver",
         "com.apple.InCallService",
         "com.apple.screencaptureui":
        return .consequential
    case "com.apple.ClockAngel",
         "com.apple.MediaRemoteUIService",
         "com.apple.musicrecognition.mac",
         "com.apple.printcenter",
         "com.apple.chrono.WidgetRenderer-Activities":
        return .systemExperience
    default:
        return .ordinary
    }
}

func elementImportance(for element: PassiveElement, activities: [ClientActivity] = [], faceTimeID: String? = nil) -> ElementImportance {
    switch element {
    case .airDrop, .media(.screenRecording):
        return .consequential
    case .nowPlaying:
        return .systemExperience
    case .media(.av):
        return .ordinary
    case let .client(id):
        if id == faceTimeID { return .consequential }
        return activities.first(where: { $0.id == id }).map { elementImportance(bundleID: $0.bundleID) } ?? .ordinary
    }
}

/// AVModulePresence anchoring (MenuBarAgent sub_1000a5bfc / sub_1000d4468): clients whose bundle (or attached AV
/// bundles, e.g. InCallService -> FaceTime, audio recorder -> mic) matches an active camera/mic/sharing stream are
/// promoted to `band = .avModuleAnchored`.
func avModuleAnchoredClientIDs(activities: [ClientActivity], activeAVBundles: Set<String>) -> Set<String> {
    guard !activeAVBundles.isEmpty else { return [] }
    return Set(activities.compactMap { activity in
        guard !activity.bundleID.isEmpty else { return nil }
        return attachedAVBundles(for: activity.bundleID).contains(where: { activeAVBundles.contains($0) }) ? activity.id : nil
    })
}

func passiveTieBreaker(for element: PassiveElement) -> String {
    switch element {
    case .airDrop: return "airdrop"
    case .media(.screenRecording): return "media:screenRecording"
    case let .media(.av(icon)): return "media:av:\(icon)"
    case .nowPlaying: return "nowPlaying"
    case let .client(id): return "client:\(id)"
    }
}

func isStandaloneAV(_ element: PassiveElement) -> Bool {
    if case .media(.av) = element { return true }
    return false
}

/// Ranks all present passive/live elements by macOS 27.3 `RankKey` (MenuBarAgent sub_10046c1f4).
func rankPassiveCandidates(
    airDrop: Bool,
    airDropAt: Int = 0,
    airDropProminence: ElementProminence = .passive,
    media: [MediaActivity],
    screenRecordingAt: Int = 0,
    avAt: Int = 0,
    activities: [ClientActivity],
    clientAt: [String: Int] = [:],
    clientProminence: [String: ElementProminence] = [:],
    hasNowPlaying: Bool,
    nowPlayingAt: Int = 0,
    nowPlayingProminence: ElementProminence = .passive,
    activeAVBundles: Set<String> = [],
    faceTimeID: String? = nil,
    expandedElement: PassiveElement? = nil,
    expandedAt: Int? = nil
) -> [RankedPassiveElement] {
    let effectiveActivities = ClockAngelRelevance.unsuppressedActivities(from: activities)
    let anchoredClients = avModuleAnchoredClientIDs(activities: effectiveActivities, activeAVBundles: activeAVBundles)
    var candidates: [RankedPassiveElement] = []

    func prominence(for element: PassiveElement, base: ElementProminence) -> ElementProminence {
        if expandedElement == element { return max(base, .userExpanded) }
        return base
    }
    func eventAt(for element: PassiveElement, base: Int) -> Int {
        if expandedElement == element, let expandedAt { return expandedAt }
        return base
    }

    if airDrop {
        let el: PassiveElement = .airDrop
        candidates.append(RankedPassiveElement(
            element: el,
            rankKey: RankKey(
                prominence: prominence(for: el, base: airDropProminence),
                band: .default,
                importance: .consequential,
                at: eventAt(for: el, base: airDropAt),
                tieBreaker: passiveTieBreaker(for: el)
            )
        ))
    }

    for m in media {
        let el: PassiveElement = .media(m)
        let isAV = isStandaloneAV(el)
        candidates.append(RankedPassiveElement(
            element: el,
            rankKey: RankKey(
                prominence: prominence(for: el, base: .passive),
                band: isAV ? .avModuleAnchored : .default,
                importance: isAV ? .ordinary : .consequential,
                at: eventAt(for: el, base: isAV ? avAt : screenRecordingAt),
                tieBreaker: passiveTieBreaker(for: el)
            )
        ))
    }

    for activity in effectiveActivities {
        let el: PassiveElement = .client(activity.id)
        let baseProminence = max(clientProminence[activity.id] ?? .passive, activity.isAlerting ? .alerting : .passive)
        let importance: ElementImportance = (activity.id == faceTimeID)
            ? .consequential
            : elementImportance(bundleID: activity.bundleID)
        let band: ElementBand = anchoredClients.contains(activity.id) ? .avModuleAnchored : .default
        let tieBreaker: String
        if activity.bundleID == TimerActivityClient.bundleID {
            let kindPrefix = 2 - ClockAngelRelevance.kindRank(activity.kind)
            tieBreaker = "clock:\(kindPrefix):\(activity.id)"
        } else {
            tieBreaker = passiveTieBreaker(for: el)
        }
        candidates.append(RankedPassiveElement(
            element: el,
            rankKey: RankKey(
                prominence: prominence(for: el, base: baseProminence),
                band: band,
                importance: importance,
                at: eventAt(for: el, base: clientAt[activity.id] ?? activity.order),
                tieBreaker: tieBreaker
            )
        ))
    }

    if hasNowPlaying {
        let el: PassiveElement = .nowPlaying
        candidates.append(RankedPassiveElement(
            element: el,
            rankKey: RankKey(
                prominence: prominence(for: el, base: nowPlayingProminence),
                band: .default,
                importance: .systemExperience,
                at: eventAt(for: el, base: nowPlayingAt),
                tieBreaker: passiveTieBreaker(for: el)
            )
        ))
    }

    return candidates.sorted { RankKey.outranks($0.rankKey, $1.rankKey) }
}

/// Two-pass Adjunct selector (MenuBarAgent sub_1000d5f3c -> sub_1000d8e7c):
/// Pass 1 iterates `band == .avModuleAnchored`, Pass 2 iterates `band == .default`.
/// Beside a passive primary (`tightened == false`), any remaining candidate with `.minimal` qualifies.
/// Beside an expanded, alerting, or momentary HUD/banner primary (`tightened == true`), only `consequential`,
/// `avModuleAnchored`, and standalone `.media(.av)` qualify.
func selectAdjunct(
    beside primary: PassiveElement?,
    candidates: [RankedPassiveElement],
    tightened: Bool,
    hasMinimal: (PassiveElement) -> Bool = { _ in true }
) -> PassiveElement? {
    let remaining = candidates.filter { $0.element != primary && hasMinimal($0.element) }
    func admitted(_ candidate: RankedPassiveElement) -> Bool {
        if !tightened { return true }
        return candidate.rankKey.band == .avModuleAnchored
            || candidate.rankKey.importance == .consequential
            || candidate.rankKey.prominence >= .alerting
            || isStandaloneAV(candidate.element)
    }
    if let anchored = remaining.first(where: { $0.rankKey.band == .avModuleAnchored && admitted($0) }) {
        return anchored.element
    }
    if let standard = remaining.first(where: { $0.rankKey.band == .default && admitted($0) }) {
        return standard.element
    }
    return nil
}

/// RE 22.25 (3): while the primary is expanded only consequential elements (AirDropUI, screencaptureui, InCallService,
/// airplay.receiver in the static ElementBundlePolicy table 0x1006d98f8) and AV-anchored elements (avModuleAnchored,
/// 0x1000d9c88, plus standalone AV) stay beside it as the adjunct; the rest recombine into the body (footage 5c.1 vs 5c.3).
func adjunctBesideExpanded(
    _ e: PassiveElement,
    consequentialClientIDs: Set<String> = [],
    avModuleAnchoredClientIDs: Set<String> = []
) -> Bool {
    switch e {
    case .airDrop, .media(.screenRecording), .media(.av): return true
    case let .client(id): return consequentialClientIDs.contains(id) || avModuleAnchoredClientIDs.contains(id)
    case .nowPlaying: return false
    }
}

/// Two-pass adjunct beside an expanded/momentary primary: Pass 1 over `avModuleAnchored` (standalone AV + anchored clients),
/// Pass 2 over `default` consequential elements (MenuBarAgent sub_1000d5f3c).
func adjunctBesideExpanded(
    expanded: PassiveElement?,
    elements: [PassiveElement],
    consequentialClientIDs: Set<String> = [],
    avModuleAnchoredClientIDs: Set<String> = [],
    hasMinimal: (PassiveElement) -> Bool = { _ in true }
) -> PassiveElement? {
    let remaining = elements.filter {
        $0 != expanded
            && hasMinimal($0)
            && adjunctBesideExpanded($0, consequentialClientIDs: consequentialClientIDs,
                                     avModuleAnchoredClientIDs: avModuleAnchoredClientIDs)
    }
    func isAnchored(_ e: PassiveElement) -> Bool {
        if case .media(.av) = e { return true }
        if case let .client(id) = e { return avModuleAnchoredClientIDs.contains(id) }
        return false
    }
    if let anchored = remaining.first(where: isAnchored) { return anchored }
    return remaining.first { !isAnchored($0) }
}

func consequentialClientIDs(activities: [ClientActivity], faceTimeID: String?) -> Set<String> {
    var ids = Set(activities.filter { elementImportance(bundleID: $0.bundleID) == .consequential }.map(\.id))
    if let faceTimeID { ids.insert(faceTimeID) }
    return ids
}

/// A2: Client modes are hidden only under Campo cover or lock-screen hide, never during normal `throughInert` leg 1.
func shouldHideClientModes(isCampoCovered: Bool, lockMode: LockScreenMode) -> Bool {
    isCampoCovered || lockMode.shouldHideIsland
}

/// A4: Apply `Springs.expandedReplacementResponseScale` (0.6) ONLY when replacing one expanded primary element with a
/// DIFFERENT expanded primary element (MenuBarAgent sub_10018b568 / sub_100184924), not on same-client view swaps.
func passiveTransitionResponseScale(
    pendingScale: Double?,
    previousZone: SwipeZone,
    previousPrimary: PassiveElement?,
    nextIsExpanded: Bool,
    nextPrimary: PassiveElement?
) -> Double? {
    if let pendingScale { return pendingScale }
    guard previousZone == .expanded, nextIsExpanded,
          needsPassiveTransition(from: previousPrimary, to: nextPrimary) else { return nil }
    return Springs.expandedReplacementResponseScale
}

func isOSDLevelEvent(_ event: IslandEvent) -> Bool {
    switch event {
    case .level, .disabledLevel: return true
    default: return false
    }
}

func isOSDConsumedEvent(_ event: IslandEvent) -> Bool {
    switch event {
    case .level, .disabledLevel, .listeningMode, .smartRouting, .accessory: return true
    default: return false
    }
}

func isReverseRouteSelector(_ event: String) -> Bool {
    event == "showSmartRoutingReverseRoute:text:completion:"
        || event == "showSmartRoutingReverseRouteWithUserInfo:text:completion:"
}

/// Release-inside press state tracker for AirDrop expanded cancel rings, ReadyForOpen, and Ask Request buttons.
struct AirDropPressTracker {
    enum Target: Equatable {
        case ring(Int)
        case readyButton(AirDropReadyButton)
        case askButton(AirDropAskButton)
    }

    private(set) var activeTarget: Target?

    mutating func cancel(interaction: AirDropInteractionModel) {
        activeTarget = nil
        interaction.reset()
    }

    mutating func handleRing(
        phase: IslandPanel.DragPhase,
        hitIndex: Int?,
        allowsCancel: Bool,
        interaction: AirDropInteractionModel
    ) -> Int? {
        switch phase {
        case .began:
            if let hitIndex, allowsCancel {
                activeTarget = .ring(hitIndex)
                interaction.pressedRingIndex = hitIndex
            } else {
                cancel(interaction: interaction)
            }
            return nil
        case .changed:
            guard case let .ring(started) = activeTarget else { return nil }
            interaction.pressedRingIndex = (hitIndex == started && allowsCancel) ? started : nil
            return nil
        case .ended:
            defer { cancel(interaction: interaction) }
            guard case let .ring(started) = activeTarget else { return nil }
            return (hitIndex == started && allowsCancel) ? started : nil
        }
    }

    mutating func handleReadyButton(
        phase: IslandPanel.DragPhase,
        hitButton: AirDropReadyButton?,
        allowsOpen: Bool,
        interaction: AirDropInteractionModel
    ) -> AirDropReadyButton? {
        switch phase {
        case .began:
            if let hitButton, allowsOpen {
                activeTarget = .readyButton(hitButton)
                interaction.pressedReadyButton = hitButton
            } else {
                cancel(interaction: interaction)
            }
            return nil
        case .changed:
            guard case let .readyButton(started) = activeTarget else { return nil }
            interaction.pressedReadyButton = (hitButton == started && allowsOpen) ? started : nil
            return nil
        case .ended:
            defer { cancel(interaction: interaction) }
            guard case let .readyButton(started) = activeTarget else { return nil }
            return (hitButton == started && allowsOpen) ? started : nil
        }
    }

    mutating func handleAskButton(
        phase: IslandPanel.DragPhase,
        hitButton: AirDropAskButton?,
        allowsAnswer: Bool,
        interaction: AirDropInteractionModel
    ) -> AirDropAskButton? {
        switch phase {
        case .began:
            if let hitButton, allowsAnswer {
                activeTarget = .askButton(hitButton)
                interaction.pressedAskButton = hitButton
            } else {
                cancel(interaction: interaction)
            }
            return nil
        case .changed:
            guard case let .askButton(started) = activeTarget else { return nil }
            interaction.pressedAskButton = (hitButton == started && allowsAnswer) ? started : nil
            return nil
        case .ended:
            defer { cancel(interaction: interaction) }
            guard case let .askButton(started) = activeTarget else { return nil }
            return (hitButton == started && allowsAnswer) ? started : nil
        }
    }
}

func screenRecordingTipText(language: String = BannerMetrics.language) -> String {
    language.hasPrefix("vi") ? "Nhấn để dừng quay màn hình" : "Click to stop screen recording"
}

func shouldShowScreenRecordingTip(alreadyShown: Bool, isCompactScreenRecording: Bool) -> Bool {
    !alreadyShown && isCompactScreenRecording
}

func screenRecordingTipFrame(for size: CGSize, anchorFrame: CGRect) -> CGRect {
    CGRect(x: round(anchorFrame.midX - size.width / 2), y: round(anchorFrame.minY - 6 - size.height),
           width: size.width, height: size.height)
}

func screenRecordingTipAnchorFrame(panel: IslandPanel) -> CGRect {
    let displayed = panel.displayedShape.frame
    let target = panel.targetShape.frame
    // Anchor to the compact pill rect in screen coordinates (never the 480 pt panel.frame).
    return target.height > 0 && displayed.height > target.height + 1 ? target : displayed
}

struct ScreenRecordingProcessInfo: Equatable {
    let uid: uid_t
    let ppid: pid_t
}

enum ScreenRecordingStopOutcome: Equatable {
    case signaled([pid_t])
    case fallback

    var signaledPIDs: [pid_t] {
        if case let .signaled(pids) = self { return pids }
        return []
    }
}

/// Stops Control Center screen recording by sending SIGINT to any same-UID `/usr/sbin/screencapture`
/// spawned by same-UID `SystemUIServer` (matching SystemUIServer `0x1000203a8..0x1000203ac`),
/// falling back to the `Cmd+Ctrl+Esc` shortcut only when no matching process is found.
struct ScreenRecordingStopper {
    static let screencapturePath = "/usr/sbin/screencapture"
    static let systemUIServerPath = "/System/Library/CoreServices/SystemUIServer.app/Contents/MacOS/SystemUIServer"

    var currentUID: () -> uid_t = { getuid() }
    var listAllPIDs: () -> [pid_t] = ScreenRecordingStopper.darwinListAllPIDs
    var processInfo: (pid_t) -> ScreenRecordingProcessInfo? = ScreenRecordingStopper.darwinProcessInfo
    var processPath: (pid_t) -> String? = ScreenRecordingStopper.darwinProcessPath
    var sendSignal: (pid_t, Int32) -> Int32 = { pid, sig in kill(pid, sig) }
    var fallback: () -> Void = ScreenRecordingStopper.postStopShortcut

    func matchingPIDs() -> [pid_t] {
        let uid = currentUID()
        var matches: [pid_t] = []
        var seen: Set<pid_t> = []
        for pid in listAllPIDs() where pid > 0 && !seen.contains(pid) {
            seen.insert(pid)
            guard let info = processInfo(pid), info.uid == uid, info.ppid > 0 else { continue }
            guard processPath(pid) == Self.screencapturePath else { continue }
            guard let parentInfo = processInfo(info.ppid), parentInfo.uid == uid else { continue }
            guard processPath(info.ppid) == Self.systemUIServerPath else { continue }
            matches.append(pid)
        }
        return matches
    }

    @discardableResult
    func stop() -> ScreenRecordingStopOutcome {
        let targets = matchingPIDs()
        guard !targets.isEmpty else {
            fallback()
            return .fallback
        }
        for pid in targets {
            _ = sendSignal(pid, SIGINT)
        }
        return .signaled(targets)
    }

    static func darwinListAllPIDs() -> [pid_t] {
        let estimated = proc_listallpids(nil, 0)
        guard estimated > 0 else { return [] }
        var capacity = max(Int(estimated) + 64, Int(estimated) * 2)
        for _ in 0..<2 {
            var pids = [pid_t](repeating: 0, count: capacity)
            let count = pids.withUnsafeMutableBytes { buf in
                proc_listallpids(buf.baseAddress, Int32(buf.count))
            }
            guard count > 0 else { return [] }
            let actual = min(Int(count), pids.count)
            if actual < capacity {
                return Array(pids.prefix(actual)).filter { $0 > 0 }
            }
            capacity *= 2
        }
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = pids.withUnsafeMutableBytes { buf in
            proc_listallpids(buf.baseAddress, Int32(buf.count))
        }
        guard count > 0 else { return [] }
        return Array(pids.prefix(min(Int(count), pids.count))).filter { $0 > 0 }
    }

    static func darwinProcessInfo(_ pid: pid_t) -> ScreenRecordingProcessInfo? {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        guard info.pbi_ppid <= UInt32(Int32.max) else { return nil }
        return ScreenRecordingProcessInfo(uid: info.pbi_uid, ppid: pid_t(info.pbi_ppid))
    }

    static func darwinProcessPath(_ pid: pid_t) -> String? {
        guard pid > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        buffer[min(Int(length), buffer.count - 1)] = 0
        return String(cString: buffer)
    }

    /// screencaptureui 26.6 stops on its documented shortcut Command-Control-Esc (string " to stop screen recording", RE 22.10).
    static func postStopShortcut() {
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: 53, keyDown: down)   // kVK_Escape
            e?.flags = [.maskCommand, .maskControl]
            e?.post(tap: .cghidEventTap)
        }
    }
}

/// Reloads `com.apple.controls.screenshot` via `CHSControlService` (already linked in `ControlCenter.app`)
/// once signaled `/usr/sbin/screencapture` processes exit or screen recording transitions active -> inactive,
/// coalescing overlapping triggers after a short delay so `SystemUIServer` finishes `waitpid` + `setVideoCapturePID:0`.
final class ScreenRecordingControlReloader {
    static let serviceClassName = "CHSControlService"
    static let sharedInstanceSelectorName = "sharedInstance"
    static let reloadSelectorName = "reloadControlsForExtension:kind:reason:"
    static let extensionBundleID = "com.apple.controls.screenshot"
    static let reloadReason = "GGIslandScreenRecordingStopped"
    static let defaultReloadDelay: TimeInterval = 0.18
    static let defaultExitWatchTimeout: TimeInterval = 5.0

    typealias CancelHandle = () -> Void
    typealias ExitObserverFactory = (_ pid: pid_t, _ onExit: @escaping () -> Void) -> CancelHandle?
    typealias DelayedScheduler = (_ delay: TimeInterval, _ work: @escaping () -> Void) -> CancelHandle

    private let reloadDelay: TimeInterval
    private let exitWatchTimeout: TimeInterval
    private let reloadAction: () -> Bool
    private let isProcessExited: (pid_t) -> Bool
    private let watchProcessExit: ExitObserverFactory
    private let scheduleAfter: DelayedScheduler

    private var watchGeneration: UInt64 = 0
    private var reloadGeneration: UInt64 = 0
    private var pendingExitPIDs: Set<pid_t> = []
    private var exitCancelHandles: [pid_t: CancelHandle] = [:]
    private var exitTimeoutCancel: CancelHandle?
    private var pendingReloadCancel: CancelHandle?
    private var mediaEndedDuringWatch = false
    private var hasReloadedForCurrentRecording = false

    init(
        reloadDelay: TimeInterval = defaultReloadDelay,
        exitWatchTimeout: TimeInterval = defaultExitWatchTimeout,
        reloadAction: @escaping () -> Bool = { ScreenRecordingControlReloader.reloadScreenshotControls() },
        isProcessExited: @escaping (pid_t) -> Bool = ScreenRecordingControlReloader.darwinIsProcessExited,
        watchProcessExit: @escaping ExitObserverFactory = ScreenRecordingControlReloader.darwinWatchProcessExit,
        scheduleAfter: @escaping DelayedScheduler = ScreenRecordingControlReloader.mainQueueScheduleAfter
    ) {
        self.reloadDelay = reloadDelay
        self.exitWatchTimeout = exitWatchTimeout
        self.reloadAction = reloadAction
        self.isProcessExited = isProcessExited
        self.watchProcessExit = watchProcessExit
        self.scheduleAfter = scheduleAfter
    }

    deinit {
        cancelAll()
    }

    @discardableResult
    static func reloadScreenshotControls(classLookup: GGClassLookup = NSClassFromString) -> Bool {
        guard let cls = classLookup(serviceClassName) as? NSObject.Type else { return false }
        let sharedSel = NSSelectorFromString(sharedInstanceSelectorName)
        guard cls.responds(to: sharedSel),
              class_getClassMethod(cls, sharedSel) != nil,
              let service = cls.perform(sharedSel)?.takeUnretainedValue() as? NSObject else { return false }
        let reloadSel = NSSelectorFromString(reloadSelectorName)
        guard service.responds(to: reloadSel),
              let serviceClass: AnyClass = object_getClass(service),
              let method = class_getInstanceMethod(serviceClass, reloadSel) else { return false }
        typealias ReloadFn = @convention(c) (NSObject, Selector, NSString, NSString?, NSString) -> Void
        let fn = unsafeBitCast(method_getImplementation(method), to: ReloadFn.self)
        fn(service, reloadSel, extensionBundleID as NSString, nil, reloadReason as NSString)
        return true
    }

    static func darwinIsProcessExited(_ pid: pid_t) -> Bool {
        guard pid > 0 else { return true }
        return kill(pid, 0) != 0 && errno == ESRCH
    }

    static func darwinWatchProcessExit(pid: pid_t, onExit: @escaping () -> Void) -> CancelHandle? {
        guard pid > 0 else { return nil }
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        var cancelled = false
        source.setEventHandler {
            guard !cancelled else { return }
            cancelled = true
            source.cancel()
            onExit()
        }
        source.resume()
        return {
            guard !cancelled else { return }
            cancelled = true
            source.cancel()
        }
    }

    static func mainQueueScheduleAfter(delay: TimeInterval, work: @escaping () -> Void) -> CancelHandle {
        let item = DispatchWorkItem(block: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay), execute: item)
        return { item.cancel() }
    }

    func watchSignaledPIDs(_ pids: [pid_t]) {
        let unique = Array(Set(pids.filter { $0 > 0 })).sorted()
        guard !unique.isEmpty else { return }
        cancelExitWatch()
        cancelPendingReload()
        hasReloadedForCurrentRecording = false
        mediaEndedDuringWatch = false
        watchGeneration &+= 1
        let gen = watchGeneration
        pendingExitPIDs = Set(unique)

        var settingUp = true
        for pid in unique {
            if isProcessExited(pid) {
                pendingExitPIDs.remove(pid)
                continue
            }
            var exitedSynchronously = false
            let handle = watchProcessExit(pid) { [weak self] in
                if settingUp {
                    exitedSynchronously = true
                } else {
                    self?.handleObservedProcessExit(pid: pid, generation: gen)
                }
            }
            if exitedSynchronously {
                handle?()
                pendingExitPIDs.remove(pid)
            } else if let handle {
                if isProcessExited(pid) {
                    handle()
                    pendingExitPIDs.remove(pid)
                } else {
                    exitCancelHandles[pid] = handle
                }
            } else {
                pendingExitPIDs.remove(pid)
            }
        }
        settingUp = false

        if pendingExitPIDs.isEmpty {
            scheduleCoalescedReload()
            return
        }

        exitTimeoutCancel = scheduleAfter(exitWatchTimeout) { [weak self] in
            self?.handleExitWatchTimeout(generation: gen)
        }
    }

    func handleMediaChanged(wasRecording: Bool, activities: [MediaActivity]) {
        let isRecording = activities.contains(.screenRecording)
        if !wasRecording && isRecording {
            cancelAll()
            hasReloadedForCurrentRecording = false
        } else if wasRecording && !isRecording {
            if !pendingExitPIDs.isEmpty {
                mediaEndedDuringWatch = true
                return
            }
            guard !hasReloadedForCurrentRecording else { return }
            scheduleCoalescedReload()
        }
    }

    func cancelAll() {
        cancelExitWatch()
        cancelPendingReload()
    }

    private func handleObservedProcessExit(pid: pid_t, generation: UInt64) {
        guard generation == watchGeneration else { return }
        if let cancel = exitCancelHandles.removeValue(forKey: pid) {
            cancel()
        }
        guard pendingExitPIDs.remove(pid) != nil else { return }
        guard pendingExitPIDs.isEmpty else { return }
        exitTimeoutCancel?()
        exitTimeoutCancel = nil
        mediaEndedDuringWatch = false
        scheduleCoalescedReload()
    }

    private func handleExitWatchTimeout(generation: UInt64) {
        guard generation == watchGeneration else { return }
        let remaining = pendingExitPIDs
        let allExitedNow = !remaining.isEmpty && remaining.allSatisfy(isProcessExited)
        let shouldReload = allExitedNow || mediaEndedDuringWatch
        cancelExitWatch()
        if shouldReload {
            scheduleCoalescedReload()
        }
    }

    private func scheduleCoalescedReload() {
        guard pendingReloadCancel == nil else { return }
        reloadGeneration &+= 1
        let gen = reloadGeneration
        pendingReloadCancel = scheduleAfter(reloadDelay) { [weak self] in
            guard let self, self.reloadGeneration == gen else { return }
            self.pendingReloadCancel = nil
            self.hasReloadedForCurrentRecording = true
            _ = self.reloadAction()
        }
    }

    private func cancelExitWatch() {
        watchGeneration &+= 1
        let handles = exitCancelHandles.values
        exitCancelHandles.removeAll()
        for cancel in handles { cancel() }
        exitTimeoutCancel?()
        exitTimeoutCancel = nil
        pendingExitPIDs.removeAll()
        mediaEndedDuringWatch = false
    }

    private func cancelPendingReload() {
        reloadGeneration &+= 1
        pendingReloadCancel?()
        pendingReloadCancel = nil
    }
}

struct ScreenRecordingStopStepResult: Equatable {
    let stopPressed: Bool
    let shouldStop: Bool
}

/// Latches the stop button in its trimmed/spinning state for ~2 s after commit so `/usr/sbin/screencapture`
/// can flush the `.mov` and double-clicks do not spam repeated SIGINTs; cleared immediately when recording ends.
struct ScreenRecordingStoppingLatch {
    static let duration: TimeInterval = 2.0
    private var expiresAt: Double?
    private(set) var generation: UInt64 = 0

    func isActive(now: Double) -> Bool {
        guard let expiresAt else { return false }
        return now < expiresAt
    }

    /// Engages the latch for `duration` seconds if not already active at `now`.
    /// Returns true when the caller should dispatch the stop action.
    mutating func begin(now: Double, duration: TimeInterval = Self.duration) -> Bool {
        guard !isActive(now: now) else { return false }
        generation &+= 1
        expiresAt = now + duration
        return true
    }

    /// Clears the latch if its deadline has elapsed. Returns true if it transitioned to inactive.
    @discardableResult
    mutating func expireIfNeeded(now: Double) -> Bool {
        guard let expiresAt, now >= expiresAt else { return false }
        self.expiresAt = nil
        return true
    }

    /// Clears the latch when the scheduled timer for `target` generation fires.
    @discardableResult
    mutating func expire(generation target: UInt64) -> Bool {
        guard expiresAt != nil, generation == target else { return false }
        expiresAt = nil
        return true
    }

    /// Immediately clears the latch (for example, when `.screenRecording` ends).
    mutating func reset() {
        generation &+= 1
        expiresAt = nil
    }

    mutating func handlePress(
        _ phase: IslandPanel.DragPhase,
        start: Date?,
        inside: Bool,
        now: Double,
        press: inout RecordingStopPress
    ) -> ScreenRecordingStopStepResult {
        _ = expireIfNeeded(now: now)
        if isActive(now: now) {
            press.cancel()
            return ScreenRecordingStopStepResult(stopPressed: true, shouldStop: false)
        }
        let commit = press.handle(phase, start: start, inside: inside)
        if commit && begin(now: now) {
            return ScreenRecordingStopStepResult(stopPressed: true, shouldStop: true)
        }
        return ScreenRecordingStopStepResult(stopPressed: press.active && inside, shouldStop: false)
    }
}

enum ClientAutoExpandTrigger {
    case timer
    case alarm
    case shazam
    case expandRequest(ClientActivity)
}

/// Reveals a swipe-hidden client and promotes it to expanded when allowed by lock-screen policy.
@discardableResult
func applyClientAutoExpand(
    id: String,
    trigger: ClientAutoExpandTrigger,
    lockMode: LockScreenMode,
    hidden: inout HiddenLiveActivityStack<PassiveElement>,
    clientExpanded: inout String?
) -> Bool {
    let allowed: Bool
    switch trigger {
    case .timer, .alarm:
        allowed = !lockMode.shouldHideIsland
    case .shazam:
        allowed = lockMode == .unlocked
    case let .expandRequest(act):
        allowed = LockScreenPolicy.allowsUserExpansion(
            .client(id), bundleID: act.bundleID, mode: lockMode, activityKind: act.kind,
            showsOnLockScreen: act.showsOnLockScreen,
            allowsLockScreenExpansion: act.allowsLockScreenExpansion,
            isAlerting: act.isAlerting
        )
    }
    guard allowed else { return false }
    _ = hidden.revealLast { $0 == .client(id) }
    clientExpanded = id
    return true
}

struct SliderHoverUpdate: Equatable {
    let isCursorOverContent: Bool
    let inflated: Bool
    let didInflate: Bool
}

/// macOS 27.3 slider banner hover state:
/// - `didMoveMouse` anti-accidental-hover guard (SystemBannerUI 0x2b1aaf568..0x2b1aafa04):
///   ignores hover while `mouseLocation == lastCursorLocationBeforeShowingSlider`.
/// - One-way `isInflated` latch (SystemBannerUI 0x2b1ae4344, 0x2b1ae5d1c..0x2b1ae6298):
///   latches `true` on first qualifying hover and never deflates back to `false` until a fresh slider session starts.
struct SliderHoverState: Equatable {
    let lastCursorLocationBeforeShowingSlider: CGPoint
    private(set) var isCursorOverContent = false
    private(set) var inflated = false

    init(initialMouseLocation: CGPoint) {
        self.lastCursorLocationBeforeShowingSlider = initialMouseLocation
    }

    mutating func update(inside: Bool, mouseLocation: CGPoint) -> SliderHoverUpdate {
        let over = inside && (mouseLocation != lastCursorLocationBeforeShowingSlider)
        isCursorOverContent = over
        let didInflate: Bool
        if over && !inflated {
            inflated = true
            didInflate = true
        } else {
            didInflate = false
        }
        return SliderHoverUpdate(isCursorOverContent: over, inflated: inflated, didInflate: didInflate)
    }

    @discardableResult
    mutating func apply(
        inside: Bool,
        mouseLocation: CGPoint,
        model: SliderModel,
        controller: inout IslandController,
        now: Double
    ) -> SliderHoverUpdate {
        let step = update(inside: inside, mouseLocation: mouseLocation)
        controller.setHovering(step.isCursorOverContent, now: now)
        if step.didInflate {
            model.inflated = true
        }
        return step
    }
}

@discardableResult
func wirePanelRoleCallbacks(
    _ win: IslandPanel,
    displayID: CGDirectDisplayID,
    primaryDisplayID: CGDirectDisplayID,
    onHover: @escaping (Bool) -> Void,
    onPrimaryDirectDrag: @escaping (CGPoint, CGPoint?, IslandPanel.DragPhase, TimeInterval) -> Void,
    onPrimaryPointerMove: @escaping (CGPoint?) -> Void,
    onPrimaryScrollGesture: @escaping (CGPoint, CGPoint?, NSEvent.Phase, NSEvent.Phase, CGFloat, CGFloat, Bool, TimeInterval) -> Void,
    onSecondaryDirectDrag: @escaping (CGPoint, CGPoint?, IslandPanel.DragPhase, TimeInterval) -> Void,
    onSecondaryPointerMove: ((CGPoint?) -> Void)? = nil
) -> Bool {
    win.onHover = onHover
    if displayID == primaryDisplayID {
        win.onDirectDrag = onPrimaryDirectDrag
        win.onPointerMove = onPrimaryPointerMove
        win.onScrollGesture = onPrimaryScrollGesture
        return true
    } else {
        win.onDirectDrag = onSecondaryDirectDrag
        win.onPointerMove = onSecondaryPointerMove
        win.onScrollGesture = nil
        return false
    }
}

func reconcilePrimaryPanelRoleSwitch(
    previousPrimaryID: CGDirectDisplayID,
    previousPanel: IslandPanel,
    primaryDisplayID: CGDirectDisplayID,
    currentPanel: inout IslandPanel,
    panels: [CGDirectDisplayID: IslandPanel],
    wire: (IslandPanel, CGDirectDisplayID) -> Void
) {
    guard let activePrimary = panels[primaryDisplayID] else { return }
    let switchedRole = previousPanel !== activePrimary || previousPrimaryID != primaryDisplayID
    if currentPanel !== activePrimary {
        currentPanel = activePrimary
    }
    if switchedRole {
        wire(activePrimary, primaryDisplayID)
        if previousPrimaryID != primaryDisplayID,
           panels[previousPrimaryID] === previousPanel,
           previousPanel !== activePrimary {
            wire(previousPanel, previousPrimaryID)
        }
    }
}

/// Drops the attached AV indicator pill when a client explicitly suppresses it (27.3 hideAttachedAVModule).
func effectiveMediaActivities(_ media: [MediaActivity], clientBundles: [String],
                              hideAttachedAVModule: Bool = false) -> [MediaActivity] {
    media.filter { m in
        if hideAttachedAVModule, case .av = m { return false }
        if m == .screenRecording, clientBundles.contains("com.apple.screencaptureui") { return false }
        return true
    }
}

func attachedAVBundles(for clientBundleID: String) -> [String] {
    clientBundleID == "com.apple.InCallService"
        ? ["com.apple.InCallService", "com.apple.FaceTime"]
        : [clientBundleID]
}

func shouldHideAttachedAVModule(activities: [ClientActivity], hiddenClientIDs: Set<String>,
                                activeAVBundles: Set<String>) -> Bool {
    guard !activeAVBundles.isEmpty else { return false }
    let hidingBundles = Set(activities.filter {
        $0.hidesAttachedAVModule && !hiddenClientIDs.contains($0.id) && !$0.bundleID.isEmpty
    }.flatMap { attachedAVBundles(for: $0.bundleID) })
    return activeAVBundles.isSubset(of: hidingBundles)
}

func isCompactScreenRecordingActivity(_ activity: ClientActivity) -> Bool {
    activity.bundleID == "com.apple.screencaptureui" && (activity.surfaces[.compactTrailing]?.width ?? 0) <= 0
}

/// Clicking empty background inside an expanded client collapses the island; clicking a declared/discovered
/// interactive control keeps the expanded card open so the control handles the event.
func shouldCollapseExpandedClient(at point: CGPoint, interactiveRects: [CGRect]) -> Bool {
    !interactiveRects.contains { $0.contains(point) }
}

/// Passive elements in rank order: AirDrop > screen recording > high-priority clients > AV > standard/low clients > Now Playing.
func orderedPassiveElements(airDrop: Bool, media: [MediaActivity],
                            highClients: [String], standardClients: [String],
                            hasNowPlaying: Bool, clientOrder: [String: Int] = [:], playbackOrder: Int? = nil) -> [PassiveElement] {
    let primaryMedia = media.filter {
        if case .av = $0 { return false }
        return true
    }
    let avMedia = media.filter {
        if case .av = $0 { return true }
        return false
    }
    var ordinary = standardClients.map(PassiveElement.client)
    if hasNowPlaying {
        // A playback arrival records the next registry order, without re-ranking on metadata ticks.
        let position = playbackOrder.flatMap { order in
            standardClients.firstIndex { (clientOrder[$0] ?? order) < order }
        } ?? ordinary.count
        ordinary.insert(.nowPlaying, at: position)
    }
    return (airDrop ? [.airDrop] : [])
        + primaryMedia.map { .media($0) }
        + highClients.map { .client($0) }
        + avMedia.map { .media($0) }
        + ordinary
}

/// The element the user expanded, while it is still present; it outranks the split (RE 22.20).
func userExpandedElement(airDrop: Bool, airDropExpanded: Bool, media: [MediaActivity], mediaExpanded: MediaActivity?,
                         nowPlayingExpanded: Bool, clientIDs: [String] = [], clientExpanded: String? = nil) -> PassiveElement? {
    if airDrop && airDropExpanded { return .airDrop }
    if let m = mediaExpanded, media.contains(m) { return .media(m) }
    if let c = clientExpanded, clientIDs.contains(c) { return .client(c) }
    return nowPlayingExpanded ? .nowPlaying : nil
}

final class IslandHost {
    static var shared: IslandHost?

    func reloadSettings() {
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        for win in panels.values { win.refreshIdleVisibility() }
        let nextLyrics = showsSyncedLyrics()
        let nextBackdrop = showsLyricsBackdrop()
        let nextNotchMask = showsLyricsBackdropNotchMask()
        let backdropChanged = nextBackdrop != lyricsBackdropEnabled
        let notchMaskChanged = nextNotchMask != lyricsBackdropNotchMask
        if backdropChanged {
            lyricsBackdropEnabled = nextBackdrop
            nowPlaying.setLyricsBackdropEnabled(nextBackdrop)
        }
        if notchMaskChanged {
            lyricsBackdropNotchMask = nextNotchMask
            nowPlaying.setLyricsBackdropNotchMask(nextNotchMask)
        }
        if nextLyrics != lyricsEnabled {
            lyricsEnabled = nextLyrics
            nowPlaying.setLyricsEnabled(nextLyrics)
            if !nextLyrics {
                runOnMainActor { self.lyricsService.cancelCurrent() }
                lyricsLastRequestedKey = nil
                nowPlayingCompactLyricsHasContent = false
            } else {
                syncLyricsForCurrentTrack()
            }
            render()
        } else if backdropChanged || notchMaskChanged {
            render()
        }
    }

    /// What the panel currently shows: a momentary banner (volume/brightness/Focus) or Now Playing.
    private enum Shown: Equatable { case none, momentary(Presentation), nowPlaying(NowPlayingPresence.Mode), airDrop,
                                       airDropExpanded, airDropAsk, airDropReady, airDropCancelledFailed, media(MediaActivity),
                                       mediaExpanded(MediaActivity), client(String), clientMinimal(String),
                                       clientExpanded(String), split(Passive, Passive) }
    private typealias Passive = PassiveElement

    private(set) var panel: IslandPanel
    private(set) var panels: [CGDirectDisplayID: IslandPanel] = [:]
    private var primaryDisplayID: CGDirectDisplayID = 0
    private var builtInClientSensorHeight: CGFloat = 0
    private var renderedSensorHeight: CGFloat = 0
    private(set) lazy var activities: ActivityRegistry = {
        let initialSensor = panel.geometry.sensor
        return ActivityRegistry { [weak self] in
            let sensor = self?.panel.geometry.sensor ?? initialSensor
            let h = Double(sensor.height)
            return HostMetrics(compactMaxWidth: 112, compactHeight: h, minimalMaxWidth: 45, minimalHeight: h,
                               expandedMaxWidth: Double(IslandGeometry.maximumExpandedWidth), sensorWidth: Double(sensor.width))
        }
    }()
    private var activityServer: ActivityServer?
    private var spotlightCampoHost: SpotlightCampoHost?
    private var campoPullDown = SpotlightPullGestureTracker()
    private var campoPullUp = SpotlightPullGestureTracker()
    private var pullUpRequest: SpotlightVisibilityRequest?
    private var activeCampoPillFrames: [CGDirectDisplayID: CGRect] = [:]
    private var campoPullUpGlobalMonitor: Any?
    private var timerClient: TimerActivityClient?
    private var alarmClient: AlarmActivityClient?
    private var stopwatchClient: StopwatchActivityClient?
    private var faceTimeClient: FaceTimeActivityClient?
    private var musicRecognitionClient: MusicRecognitionActivityClient?
    private let lockScreenSpace = LockScreenSpace()
    private let centerHUDSpace = LockScreenSpace(target: .centerHUD)
    private let centerHUDHostingFailure = LockScreenSpace.compatibilityFailure(target: .centerHUD) ?? LockScreenSpace.compatibilityFailure()
    private var lockObserver: LockScreenObserver?
    private var missionControlObserver: MissionControlObserver?
    private var lockMode: LockScreenMode = .unlocked
    private var inExpose = false
    private var clientExpanded: String?
    private var lastHoveredClient: (id: String, variant: ActivityVariant)?
    private var clientViews: [String: [ActivityVariant: LayerHostView]] = [:]
    private var clientCompactViews: (leading: NSView, trailing: NSView?)?
    private var clientCompactSizes: (CGSize, CGSize?)?
    private var clientExpandedView: NSView?
    private var clientExpandedLayout: ActivityExpandedLayout?
    private var clientExpandedSize: CGSize?
    private var displayController = MultiDisplayController(disabled: false, emulate: true)
    private let routingLock = NSLock()
    private var lockedRoutingSnapshot: (activeIDs: [CGDirectDisplayID], mainID: CGDirectDisplayID?) = ([], nil)
    private var shown = Shown.none
    private var slider: SliderModel?
    private var sliderView: NSView?
    private var sliderHover: SliderHoverState?
    var mouseLocation: () -> CGPoint = { NSEvent.mouseLocation }
    private var renderBatchDepth = 0
    private var renderNeedsFlush = false
    private let focusControls = FocusControls()
    private var focusPointers: [CGDirectDisplayID: FocusPointerState] = [:]
    private var shownFocusExpansion: [CGDirectDisplayID: Bool] = [:]
    private var focusExpandedSizes: [CGDirectDisplayID: CGSize] = [:]
    private var bannerPointers: [CGDirectDisplayID: BannerPointerState] = [:]
    private var shownBannerExpansion: [CGDirectDisplayID: Bool] = [:]
    private var bannerExpandedSizes: [CGDirectDisplayID: CGSize] = [:]
    private var bannerCompactViews: [CGDirectDisplayID: (leading: NSView, trailing: NSView?)] = [:]
    private var secondaryShown: [CGDirectDisplayID: Shown] = [:]
    private var secondarySliders: [CGDirectDisplayID: SliderModel] = [:]
    private var secondarySliderHover: [CGDirectDisplayID: SliderHoverState] = [:]
    private enum PressHoldTarget: Equatable {
        case passive(Passive, throughInert: Bool)
        case focus(CGDirectDisplayID, FocusActivity, Bool, UInt64)
    }

    private var work: DispatchWorkItem?
    private var hovering = false
    private var pressHold = PressHoldState<PressHoldTarget>()
    private var pressHoldWork: DispatchWorkItem?
    private var pendingResponseScale: Double?
    private var outsideClickLocalMonitor: Any?
    private var outsideClickGlobalMonitor: Any?
    private lazy var screenRecordingTip = ScreenRecordingTipController()
    // M4 Now Playing (NowPlaying.swift / NowPlayingViews.swift): passive, shown when no momentary banner is up
    // (27.3 RankKey: alerting/system banners rank above passive elements).
    private let source = NowPlayingSource()
    private let nowPlaying = NowPlayingModel()
    private var presence = NowPlayingPresence()
    private let lyricsService = LyricsService()
    private var lyricsEnabled = showsSyncedLyrics()
    private var lyricsBackdropEnabled = showsLyricsBackdrop()
    private var lyricsBackdropNotchMask = showsLyricsBackdropNotchMask()
    private var lyricsLastRequestedKey: String?
    private var nowPlayingCompactLeadingView: NSView?
    private var nowPlayingCompactTrailingView: NSHostingView<NowPlayingCompactTrailingContainer>?
    private var nowPlayingLyricsExpandedView: NSView?
    private var shownNowPlayingCompactLyrics = false
    private var shownNowPlayingCompactTrailingWidth: CGFloat = 0
    private var shownNowPlayingExpandedLyrics = false
    private var nowPlayingCompactLyricsHasContent = false
    // AirDrop receive (AirDrop.swift / AirDropViews.swift): a Live Activity, ranked via macOS 27.3 RankKey.
    private let airDropMonitor = AirDropMonitor()
    private let airDropInteraction = AirDropInteractionModel()
    private var airDropPress = AirDropPressTracker()
    private var airDrop: AirDropProgress?
    private var airDropTrailing: NSHostingView<AirDropCompactTrailing>?
    private var airDropLeading: NSView?   // drag points arrive in this view's coordinates (first content view)
    private var airDropExpandedView: NSHostingView<AirDropExpandedProgress>?
    private var airDropExpandedObstruction = CGRect.zero
    private var airDropExpandedContentHeight: CGFloat?
    private var airDropExpandedSubtitle: String?
    private var airDropExpandedRowCount = 1
    private var airDropExpanded = false   // the user clicked the compact activity
    private var airDropCancelledView: NSHostingView<AirDropCancelledFailedView>?
    private var airDropCancelledKey: (AirDropTerminalState, String?, CGRect)?
    private var airDropReadyView: NSHostingView<AirDropExpandedReadyForOpen>?
    private var airDropReadySize = CGSize.zero
    private var airDropReadyKey: (String, String)?
    private var airDropReadyPreview: NSImage?
    private var airDropReadyLocked = false
    private var airDropAskView: NSHostingView<AirDropAskRequestView>?
    private var airDropAskSize = CGSize.zero
    private var airDropAskKey: AirDropAskRequest?
    private var airDropAskPreview: NSImage?
    private var airDropAskSenderIcon: NSImage?
    private var airDropClear: DispatchWorkItem?
    // Screen recording / camera-mic (MediaStatus.swift / SystemActivities.swift): passive, below AirDrop,
    // above Now Playing [I order].
    private let mediaMonitor = MediaStatusMonitor()
    private var media: [MediaActivity] = []
    private var recordingStart: Date?   // screen recording first seen [I: screencaptureui's own start time is not read]
    private var recordingExpandedView: NSHostingView<ScreenRecordingExpanded>?
    private var recordingPress = RecordingStopPress()
    private var recordingStoppingLatch = ScreenRecordingStoppingLatch()
    private var recordingStoppingClear: DispatchWorkItem?
    private let screenRecordingStopper = ScreenRecordingStopper()
    private let screenRecordingReloader = ScreenRecordingControlReloader(reloadAction: {
        let ok = ScreenRecordingControlReloader.reloadScreenshotControls()
        if ok {
            log.notice("reloaded com.apple.controls.screenshot via CHSControlService")
        } else {
            log.error("CHSControlService reload unavailable for com.apple.controls.screenshot")
        }
        return ok
    })
    private var recordingStopping: Bool { recordingStoppingLatch.isActive(now: now) }
    private var avExpandedView: NSHostingView<AVModuleExpanded>?
    private let nativeAV = NativeAVSource()
    private let avPanel = AVPanelModel()
    private var nativeAVTimer: Timer?
    private var avExpandedPresentation: AVPresentation?
    private var avExpandedEffect: AVControl?
    private var mediaExpanded: MediaActivity?   // clicked to expand, standalone or split
    private var lastPrimary: Passive?   // primary passive element last shown (throughInert)
    private var splitViews: (primary: NSView, adjunct: NSView)?
    private var shownExpandedAdjunct: Passive?
    private var shownExpandedAdjunctView: NSView?
    private var nowPlayingExpandedView: NSView?   // drag points arrive in primary's coordinates
    private var nowPlayingPointerStartedOnControl = false
    private var pendingThrough: Bool?       // throughInert for the next passive show, set by the transition that knows it
    private var swipe = SwipeInteractionState<Passive>()
    private var scrollPanStartY: CGFloat?
    private lazy var menuBarCoordinator: MenuBarCoordinator = {
        let failure = MenuBarCoordinator.compatibilityFailure()
        ggFeatureLog("menu-bar-suppression", failure)
        return MenuBarCoordinator(enabled: failure == nil)
    }()

    static func deliverOSD(event: String, args: [Any], handler: @escaping (String, [Any]) -> Void) {
        if Thread.isMainThread { handler(event, args) }
        else { DispatchQueue.main.async { handler(event, args) } }
    }

    static func descriptors(from screens: [NSScreen], mainDisplayID: CGDirectDisplayID = CGMainDisplayID(),
                            treatSingleAsMain: Bool = false) -> [DisplayDescriptor] {
        screens.map { s in
            let num = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            let id = CGDirectDisplayID(num != 0 ? num : mainDisplayID)
            let mm = num != 0 ? CGDisplayScreenSize(id) : .zero
            let isMain = treatSingleAsMain || id == mainDisplayID || CGDisplayIsMain(id) != 0
            let hasNotch = s.safeAreaInsets.top > 0 || s.auxiliaryTopLeftArea != nil
            var notchSensorFrame: CGRect?
            if hasNotch, let left = s.auxiliaryTopLeftArea, let right = s.auxiliaryTopRightArea, right.minX > left.maxX {
                let notchH = max(s.safeAreaInsets.top, left.height, right.height)
                if notchH > 0 {
                    notchSensorFrame = CGRect(x: left.maxX, y: s.frame.maxY - notchH,
                                              width: right.minX - left.maxX, height: notchH)
                }
            }
            return DisplayDescriptor(displayID: id, frame: s.frame, scale: s.backingScaleFactor, millimeters: mm,
                                     isMain: isMain, hasHardwareAperture: hasNotch,
                                     hardwareSensorFrame: notchSensorFrame)
        }
    }

    convenience init(screen: NSScreen) {
        self.init(screens: [screen], emulate: true, treatSingleAsMain: true)
    }

    init(screens: [NSScreen], emulate: Bool = true, treatSingleAsMain: Bool = false) {
        // Feature decisions are independent; checking metadata must not start the corresponding service.
        ggFeatureLog("media-status", MediaStatusMonitor.compatibilityFailure())
        ggFeatureLog("timers", MobileTimerBridge.compatibilityFailure())
        ggFeatureLog("now-playing", MediaRemote.compatibilityFailure())
        ggFeatureLog("now-playing-ca", PackageGlyph.compatibilityFailure())
        ggFeatureLog("now-playing-colormatrix", colorMatrixFailure())
        ggFeatureLog("private-symbols", privateSymbolFailure())
        ggFeatureLog("display-brightness", SystemControls.brightnessFailure())
        ggFeatureLog("keyboard-brightness", SystemControls.keyboardBrightnessFailure())
        ggFeatureLog("clock-alarm", MobileAlarmBridge.compatibilityFailure())
        ggFeatureLog("clock-stopwatch", MobileStopwatchBridge.compatibilityFailure())
        ggFeatureLog("facetime-call", FaceTimeBridge.compatibilityFailure())
        ggFeatureLog("focus-controls", FocusControls.compatibilityFailure())
        ggFeatureLog("energy-mode", energyModeFailure())
        ggFeatureLog("lock-screen", LockScreenSpace.compatibilityFailure())
        ggFeatureLog("centerhud-hosting", centerHUDHostingFailure)
        ggFeatureLog("keyline-backdrop", keylineBackdropFailure())
        ggFeatureLog("client-layer-host", LayerHostView.compatibilityFailure())
        displayController = MultiDisplayController(disabled: false, emulate: emulate)
        let descs = Self.descriptors(from: screens, treatSingleAsMain: treatSingleAsMain || screens.count == 1)
        let delta = displayController.updateDisplays(descs)
        let initialMetrics = delta.added
        let fallbackMetrics = initialMetrics.first ?? CenterHUDDisplayMetrics(
            style: .emulated, displayID: CGMainDisplayID(),
            displayFrame: screens.first?.frame ?? CGRect(x: 0, y: 0, width: 1920, height: 1080),
            availableFrame: screens.first?.frame ?? CGRect(x: 0, y: 0, width: 1920, height: 1080),
            dynamicSensorFrame: IslandGeometry(screen: screens.first?.frame ?? CGRect(x: 0, y: 0, width: 1920, height: 1080), scale: 1).sensor,
            physicalSensorFrame: IslandGeometry(screen: screens.first?.frame ?? CGRect(x: 0, y: 0, width: 1920, height: 1080), scale: 1).physicalSensor,
            defaultMaximumCornerRadius: 32, scale: screens.first?.backingScaleFactor ?? 1, millimeters: .zero)
        let primaryID = DisplayRouter.targetDisplay(requested: nil, activeDisplayIDs: displayController.activeDisplayIDs,
                                                  mainDisplayID: displayController.mainDisplayID) ?? fallbackMetrics.displayID
        primaryDisplayID = primaryID
        let primaryMetrics = displayController.metricsByDisplay[primaryID] ?? fallbackMetrics
        let p = IslandPanel(displayMetrics: primaryMetrics)
        panel = p
        panels[primaryMetrics.displayID] = p
        for m in initialMetrics where m.displayID != primaryID {
            panels[m.displayID] = IslandPanel(displayMetrics: m)
        }
        lockedRoutingSnapshot = (displayController.activeDisplayIDs, displayController.mainDisplayID)
        if Bundle.main.bundleIdentifier == "com.apple.controlcenter" {
            notify_register_check("com.goldengate.island.presented.v2", &replacementToken)
            if replacementToken != NOTIFY_TOKEN_INVALID { notify_set_state(replacementToken, 0) }
        }
        for (id, win) in panels {
            wirePanelCallbacks(win, displayID: id)
        }
        activities.onBatch = { [weak self] body in
            self?.batchRender(body)
        }
        activities.onChange = { [weak self] in
            guard let self else { return }
            if self.lockMode.isLocked { self.lockObserver?.reconcileIfNeeded() }
            self.render()
        }
        activities.onExpandRequest = { [weak self] id, expand in
            guard let self else { return }
            if expand {
                guard let act = self.activities.activities.first(where: { $0.id == id }),
                      applyClientAutoExpand(id: id, trigger: .expandRequest(act), lockMode: self.lockMode,
                                            hidden: &self.swipe.hidden, clientExpanded: &self.clientExpanded) else {
                    return
                }
            } else if self.clientExpanded == id {
                self.clientExpanded = nil
            }
            self.render()
        }
        // Built-in providers receive mode and input directly; they have no polling client.
        activities.isLocalActivity = { [weak self] id in self?.isLocalClient(id) == true }
        activityServer = ActivityServer(registry: activities, names: ActivityServer.defaultNames)
        if activityServer == nil { log.error("ActivityServer unavailable: client activities disabled") }
        spotlightCampoHost = SpotlightCampoHost(
            geometryProvider: { [weak self] requested in
                guard let self else { return nil }
                let id = requested == 0 ? self.primaryDisplayID : CGDirectDisplayID(requested)
                guard let win = self.panels[id] else { return nil }
                let m = self.displayController.metricsByDisplay[id]
                let displayFrame = m?.displayFrame ?? win.geometry.screen
                let sensorRect = m?.dynamicSensorFrame ?? win.geometry.sensor
                return SpotlightCampoHostGeometry(
                    displayID: UInt32(id),
                    sensorRect: sensorRect,
                    displayFrame: displayFrame,
                    showWhenIdle: showsIdlePill(),
                    inertRect: win.geometry.inert.frame,
                    hasActiveLiveActivity: win.hasCampoActivity
                )
            },
            onStateChange: { [weak self] displayID, state in
                guard let self else { return }
                let cgID = CGDirectDisplayID(displayID)
                switch state {
                case let .active(frame, _):
                    self.activeCampoPillFrames[cgID] = frame
                case .draggingOut:
                    break
                case .idle, .preCollapse, .dropPreview:
                    self.activeCampoPillFrames.removeValue(forKey: cgID)
                }
                self.syncCampoPullUpMonitor()
                guard let win = self.panels[cgID] else { return }
                let covered = win.isContentCovered
                let campoCovered = win.isCampoCovered
                win.setCampoState(state)
                if win.isCampoReady, case .active = state { win.onCampoReady?() }
                if covered != win.isContentCovered || campoCovered != win.isCampoCovered {
                    if win.isContentCovered && cgID == self.primaryDisplayID { self.cancelInteractions() }
                    self.syncPresentation()
                    self.syncOutsideClickMonitors()
                    self.syncScreenRecordingTip()
                }
            }
        )
        installBuiltInClients(sensorHeight: p.geometry.sensor.height, createMusicRecognition: true, refreshBridges: false)
        renderedSensorHeight = p.geometry.sensor.height
        // Session and sleep signals still govern input and fallback when lock-space hosting is unavailable.
        let lo = LockScreenObserver()
        lockMode = lo.mode
        lo.onChange = { [weak self] mode, isDebug in self?.lockModeChanged(mode, isDebug: isDebug) }
        lockObserver = lo
        missionControlObserver = MissionControlObserver { [weak self] active, failure in
            ggFeatureLog("mission-control-policy", failure)
            self?.updateMissionControl(active)
        }
        for win in panels.values {
            updateWindowHosting(win)
        }
        nowPlaying.setLyricsEnabled(lyricsEnabled)
        nowPlaying.setLyricsBackdropEnabled(lyricsBackdropEnabled)
        nowPlaying.setLyricsBackdropNotchMask(lyricsBackdropNotchMask)
        nowPlaying.setLyricsSensorHeight(panel.geometry.sensor.height)
        if source == nil { log.error("MediaRemote unavailable: Now Playing disabled") }
        source?.onChange = { [weak self] state in
            guard let self else { return }
            let newSource = self.presence.mode == nil || self.nowPlaying.bundleID != state.bundleID
            self.nowPlaying.update(state)
            self.presence.update(hasTrack: state.info != nil, isPlaying: state.isPlaying, now: self.now)
            if self.presence.mode == nil {
                self.nowPlayingArrivalOrder = nil
            } else if newSource || self.nowPlayingArrivalOrder == nil {
                self.nowPlayingArrivalOrder = self.nextArrival()
            }
            self.syncLyricsForCurrentTrack()
            self.updateCompactLyricsContentFlag()
            self.render()
        }
        source?.refresh()
        PowerSource.observe { [weak self] in self?.powerChanged() }
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.powerChanged()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.reconcileScreens()
        }
        powerChanged()   // first reading: baseline only, no banner
        airDropMonitor?.onChange = { [weak self] in self?.airDropChanged($0) }
        if mediaMonitor == nil { log.error("SystemStatus media domain unavailable: recording indicators disabled") }
        mediaMonitor?.onChange = { [weak self] activities, dots in
            guard let self else { return }
            self.latestPrivacyIndicators = dots
            for win in self.panels.values { win.setPrivacyIndicators(dots) }
            self.mediaChanged(activities)
            self.refreshNativeAV()
        }
        avPanel.onChange = { [weak self] in DispatchQueue.main.async { self?.render() } }
        avPanel.onRefresh = { [weak self] in self?.refreshNativeAV() }
        nativeAVTimer = Timer.scheduledTimer(withTimeInterval: 0.75, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.faceTimeClient?.refresh()
            self.syncMenuBar()
            guard self.media.contains(where: { if case .av = $0 { return true }; return false })
                || self.mediaMonitor?.screenBundles.isEmpty == false
                || self.mediaMonitor?.hasSharingActivity == true
                || AVScreenSharingControls.hasActiveSharing else { return }
            self.refreshNativeAV()
        }
        mediaMonitor?.refresh()   // publish capture already active before the callback was installed
        alarmClient?.refresh()
        stopwatchClient?.refresh()
        faceTimeClient?.refresh()
        DispatchQueue.main.async { [weak self] in self?.prewarm() }
    }

    private var primaryDisplayHasHardwareAperture: Bool {
        displayController.metricsByDisplay[primaryDisplayID]?.style == .hardware
    }

    private func endBuiltInClientActivity(_ activityID: String?) {
        guard let activityID,
              let slash = activityID.firstIndex(of: "/"),
              let token = UInt64(activityID[..<slash]) else { return }
        let rawID = String(activityID[activityID.index(after: slash)...])
        _ = activities.handle(ActivityMessage.end.rawValue,
                              encodeActivity(EndRequest(token: token, activityID: rawID, dismissAfter: 0)))
    }

    private func installBuiltInClients(sensorHeight: CGFloat, createMusicRecognition: Bool, refreshBridges: Bool) {
        if !createMusicRecognition {
            var oldIDs: [String?] = [timerClient?.activityID, stopwatchClient?.activityID, faceTimeClient?.activityID]
            oldIDs.append(contentsOf: (alarmClient?.activityIDs ?? []).map(Optional.some))
            for id in oldIDs {
                if let id, clientExpanded == id { clientExpanded = nil }
                endBuiltInClientActivity(id)
            }
            timerClient?.cancelPointer()
            stopwatchClient?.cancelPointer()
            alarmClient?.cancelPointer()
            faceTimeClient?.cancelPointer()
        }
        builtInClientSensorHeight = sensorHeight
        let tc = TimerActivityClient(registry: activities, sensorHeight: sensorHeight)
        tc.onAutoExpand = { [weak self] id in
            guard let self else { return }
            // A firing timer is a new alert, not a passive update of the hidden countdown.
            if applyClientAutoExpand(id: id, trigger: .timer, lockMode: self.lockMode,
                                     hidden: &self.swipe.hidden, clientExpanded: &self.clientExpanded) {
                self.render()
            }
        }
        timerClient = tc
        let stopwatch = StopwatchActivityClient(registry: activities, sensorHeight: sensorHeight)
        stopwatch.isLocked = { [weak self] in self?.lockMode != .unlocked }
        stopwatchClient = stopwatch
        let alarm = AlarmActivityClient(registry: activities, sensorHeight: sensorHeight)
        alarm.lockMode = { [weak self] in self?.lockMode ?? .headless }
        alarm.isLocked = { [weak self] in self?.lockMode != .unlocked }
        alarm.onAutoExpand = { [weak self] id in
            guard let self else { return }
            if applyClientAutoExpand(id: id, trigger: .alarm, lockMode: self.lockMode,
                                     hidden: &self.swipe.hidden, clientExpanded: &self.clientExpanded) {
                self.render()
            }
        }
        alarmClient = alarm
        let call = FaceTimeActivityClient(registry: activities, sensorHeight: sensorHeight)
        call.isLocked = { [weak self] in self?.lockMode != .unlocked }
        faceTimeClient = call
        if createMusicRecognition {
            let shazam = MusicRecognitionActivityClient(registry: activities, sensorHeight: sensorHeight)
            shazam.isLocked = { [weak self] in self?.lockMode != .unlocked }
            shazam.onAutoExpand = { [weak self] id in
                guard let self else { return }
                if applyClientAutoExpand(id: id, trigger: .shazam, lockMode: self.lockMode,
                                         hidden: &self.swipe.hidden, clientExpanded: &self.clientExpanded) {
                    self.render()
                }
            }
            musicRecognitionClient = shazam
        } else {
            musicRecognitionClient?.updateExpandedGeometry(panel.geometry, hasHardwareAperture: primaryDisplayHasHardwareAperture)
        }
        if refreshBridges {
            alarmClient?.refresh()
            stopwatchClient?.refresh()
            faceTimeClient?.refresh()
        }
    }

    private func syncDisplaySensorHeightIfNeeded() {
        let h = panel.geometry.sensor.height
        nowPlaying.setLyricsSensorHeight(h)
        guard abs(h - builtInClientSensorHeight) > 0.01 else { return }
        splitViews = nil
        airDropTrailing = nil
        airDropLeading = nil
        clientCompactViews = nil
        clientCompactSizes = nil
        installBuiltInClients(sensorHeight: h, createMusicRecognition: false, refreshBridges: true)
    }

    private func wirePanelCallbacks(_ win: IslandPanel, displayID: CGDirectDisplayID) {
        win.isCursorCaptureActive = { [weak self] in
            self?.latestPrivacyIndicators.contains(.screenRecording) == true || self?.mediaMonitor?.hasSharingActivity == true
        }
        win.onContentRevealed = { [weak self] in
            self?.syncPresentation()
            self?.syncOutsideClickMonitors()
            self?.syncScreenRecordingTip()
        }
        win.onCampoReady = { [weak self] in self?.spotlightCampoHost?.router.signalReady(displayID: displayID) }
        win.onObstructionChange = { [weak self] in
            guard let self else { return }
            self.clearFocusPresentation(displayID: displayID)
            self.clearBannerPresentation(displayID: displayID)
            self.render()
        }
        wirePanelRoleCallbacks(
            win,
            displayID: displayID,
            primaryDisplayID: primaryDisplayID,
            onHover: { [weak self] in self?.hover($0, displayID: displayID) },
            onPrimaryDirectDrag: { [weak self] wp, cp, phase, ts in
                self?.directDrag(windowPoint: wp, contentPoint: cp, phase: phase, timestamp: ts)
            },
            onPrimaryPointerMove: { [weak self] in self?.pointerMove($0) },
            onPrimaryScrollGesture: { [weak self] wp, cp, phase, mom, dx, dy, inverted, ts in
                self?.scrollGesture(windowPoint: wp, contentPoint: cp, phase: phase, momentumPhase: mom,
                                    dx: dx, dy: dy, inverted: inverted, timestamp: ts)
            },
            onSecondaryDirectDrag: { [weak self] wp, cp, phase, _ in
                guard let self else { return }
                if self.handleFocusDirectDrag(windowPoint: wp, contentPoint: cp, phase: phase, displayID: displayID) { return }
                if self.handleBannerDirectDrag(contentPoint: cp, phase: phase, displayID: displayID) { return }
                guard let cp else { return }
                self.dragSecondarySlider(cp, phase, displayID: displayID)
            },
            onSecondaryPointerMove: { [weak self] pt in
                guard let self, pt != nil else { return }
                _ = self.updateSliderHover(inside: true, displayID: displayID, mouseLocation: self.mouseLocation())
            }
        )
    }

    deinit {
        if replacementToken != NOTIFY_TOKEN_INVALID {
            notify_set_state(replacementToken, 0)
            notify_cancel(replacementToken)
        }
        AirDropReceiveCorrelation.clear()
        pressHoldWork?.cancel()
        recordingStoppingClear?.cancel()
        screenRecordingReloader.cancelAll()
        removeOutsideClickMonitors()
        removeCampoPullUpMonitor()
        for id in displayController.activeDisplayIDs {
            if case let .smartRouting(info)? = displayController.controller(for: id)?.presentation, info.completionToken != 0 {
                ggDiscardReverseRouteCompletion(info.completionToken)
            }
        }
        discardStaleReverseRouteCompletions()
    }

    private var latestPrivacyIndicators: Set<PrivacyIndicatorKind> = []

    private func reconcileScreens() {
        let previousPanel = panel
        let previousPrimaryID = primaryDisplayID
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }
        let descs = Self.descriptors(from: screens)
        let delta = displayController.updateDisplays(descs)
        for id in delta.removed {
            spotlightCampoHost?.router.removeDisplay(id)
            clearFocusPresentation(displayID: id)
            clearBannerPresentation(displayID: id)
            if let old = panels.removeValue(forKey: id) {
                lockScreenSpace.undelegate(windowNumber: old.windowNumber)
                centerHUDSpace.undelegate(windowNumber: old.windowNumber)
                old.retireDisplay()
            }
            secondaryShown.removeValue(forKey: id)
            secondarySliders.removeValue(forKey: id)
            secondarySliderHover.removeValue(forKey: id)
        }
        if let newPrimary = DisplayRouter.targetDisplay(requested: nil, activeDisplayIDs: displayController.activeDisplayIDs,
                                                        mainDisplayID: displayController.mainDisplayID) {
            primaryDisplayID = newPrimary
        }
        for m in delta.added {
            let win = IslandPanel(displayMetrics: m)
            panels[m.displayID] = win
            if m.displayID == primaryDisplayID { panel = win }
            win.setPrivacyIndicators(latestPrivacyIndicators)
            wirePanelCallbacks(win, displayID: m.displayID)
            updateWindowHosting(win)
        }
        for m in delta.updated {
            panels[m.displayID]?.updateDisplayMetrics(m)
            if m.displayID == primaryDisplayID, let p = panels[m.displayID] { panel = p }
        }
        reconcilePrimaryPanelRoleSwitch(
            previousPrimaryID: previousPrimaryID,
            previousPanel: previousPanel,
            primaryDisplayID: primaryDisplayID,
            currentPanel: &panel,
            panels: panels,
            wire: { [weak self] win, id in self?.wirePanelCallbacks(win, displayID: id) }
        )
        if panel !== previousPanel {
            cancelInteractions()
            clearSlider()
            shown = .none
            lastPrimary = nil
            pendingThrough = false
            splitViews = nil
            shownExpandedAdjunct = nil
            shownExpandedAdjunctView = nil
            clientViews.removeAll()
            clientCompactViews = nil
            clientCompactSizes = nil
            clientExpandedView = nil
        }
        syncDisplaySensorHeightIfNeeded()
        routingLock.withLock {
            lockedRoutingSnapshot = (displayController.activeDisplayIDs, displayController.mainDisplayID)
        }
        render()
    }

    private func powerChanged() {
        guard let r = PowerSource.read() else { return }
        displayController.updateAllControllers {
            _ = $0.handle(.power(level: r.level, isCharging: r.isCharging, lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled), now: now)
        }
        render()
    }

    private func cancelAirDropPress() {
        airDropPress.cancel(interaction: airDropInteraction)
    }

    /// BannerManager waitingForOpenResponse timeout is 7.0 s (AirDropUI 0x10009d4a0).
    private func airDropChanged(_ p: AirDropProgress?) {
        airDropClear?.cancel()
        if (airDrop == nil) != (p == nil) || p?.isFinished == true {
            log.notice("AirDrop \(p == nil ? "ended" : p!.isFinished ? "finished" : "started", privacy: .public)")
        }
        let hadAirDrop = airDrop != nil
        airDrop = p
        if p == nil {
            airDropArrivalOrder = nil
            airDropExpanded = false
            airDropExpandedSubtitle = nil
            airDropExpandedRowCount = 1
            airDropCancelledKey = nil
            airDropCancelledView = nil
            airDropReadyKey = nil
            airDropReadyPreview = nil
            airDropReadyView = nil
            airDropAskKey = nil
            airDropAskPreview = nil
            airDropAskSenderIcon = nil
            airDropAskView = nil
            airDropAskSize = .zero
            cancelAirDropPress()
            airDropMonitor?.clearSession()
        } else {
            if p?.askRequest == nil {
                airDropAskKey = nil
                airDropAskPreview = nil
                airDropAskSenderIcon = nil
                airDropAskView = nil
                airDropAskSize = .zero
            }
            if !hadAirDrop || airDropArrivalOrder == nil {
                airDropArrivalOrder = nextArrival()
            }
        }
        if let p, p.isFinished {
            let delay = airDropShouldShowReadyForOpen(p) ? AirDropMetrics.readyForOpenDuration : AirDropMetrics.sendCompletedDuration
            let c = DispatchWorkItem { [weak self] in self?.finishAirDropCard() }
            airDropClear = c
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: c)
        }
        render()
    }

    /// Compact AirDrop; progress updates go to the same trailing view (no re-presentation).
    /// RE s21.3: compact while transferring; finished incoming -> prominent expanded ReadyForOpen; single terminal
    /// failure/cancel/decline -> AirDropCancelledFailedView (234 pt); a click on the compact shows expanded ProgressView.
    private func clearSlider() {
        slider = nil
        sliderView = nil
        sliderHover = nil
    }

    private func renderAirDrop(_ a: AirDropProgress) {
        clearSlider()
        if let terminal = a.terminalState, a.transfers.count <= 1, !inExpose {
            cancelAirDropPress()
            let subtitle = a.statusDescription
            let obstruction = panel.geometry.clientObstruction
            let keyChanged = airDropCancelledKey?.0 != terminal
                || airDropCancelledKey?.1 != subtitle
                || airDropCancelledKey?.2 != obstruction
            guard shown != .airDropCancelledFailed || expandedAdjunctChanged(beside: .airDrop) || keyChanged else { return }
            let view = AirDropCancelledFailedView(
                terminalState: terminal,
                subtitle: subtitle,
                obstruction: obstruction,
                language: BannerMetrics.language
            )
            let size = MainActor.assumeIsolated {
                AirDropMetrics.cancelledFailedSize(
                    terminalState: terminal,
                    subtitle: subtitle,
                    obstruction: obstruction,
                    language: BannerMetrics.language
                )
            }
            airDropCancelledKey = (terminal, subtitle, obstruction)
            let v = (shown == .airDropCancelledFailed ? airDropCancelledView : nil) ?? NSHostingView(rootView: view)
            v.rootView = view
            v.frame = CGRect(origin: .zero, size: size)
            airDropCancelledView = v
            showPassive(.expanded(v, size: size, type: nil, shape: .liveActivity, adjunct: expandedAdjunctView(beside: .airDrop)), primary: .airDrop)
            shown = .airDropCancelledFailed
            return
        }
        if airDropShouldShowAskRequest(a), let req = a.askRequest,
           lockMode == .unlocked, !inExpose, airDropMonitor?.canAnswerAsk == true {
            if shown != .airDropAsk { cancelAirDropPress() }
            let preview = a.previewImage
            let senderIcon = a.senderIcon
            let keyChanged = airDropAskKey != req
                || airDropAskPreview !== preview
                || airDropAskSenderIcon !== senderIcon
            guard shown != .airDropAsk || expandedAdjunctChanged(beside: .airDrop) || keyChanged else { return }
            let view = AirDropAskRequestView(
                request: req,
                previewImage: preview,
                senderIcon: senderIcon,
                isLocked: false,
                language: BannerMetrics.language,
                interaction: airDropInteraction,
                onDecline: { [weak self] in self?.answerAirDropAsk(.decline) },
                onAccept: { [weak self] idx in self?.answerAirDropAsk(.accept(idx)) }
            )
            let size = MainActor.assumeIsolated {
                AirDropMetrics.askRequestSize(
                    request: req,
                    previewImage: preview,
                    senderIcon: senderIcon,
                    isLocked: false,
                    language: BannerMetrics.language
                )
            }
            airDropAskSize = size
            airDropAskKey = req
            airDropAskPreview = preview
            airDropAskSenderIcon = senderIcon
            let v = (shown == .airDropAsk ? airDropAskView : nil) ?? NSHostingView(rootView: view)
            v.rootView = view
            v.frame = CGRect(origin: .zero, size: size)
            airDropAskView = v
            showPassive(.expanded(v, size: size, type: nil, shape: .liveActivity, adjunct: expandedAdjunctView(beside: .airDrop)), primary: .airDrop)
            shown = .airDropAsk
            return
        }
        if airDropShouldShowReadyForOpen(a) && !inExpose {
            if shown != .airDropReady { cancelAirDropPress() }
            let isLocked = lockMode != .unlocked
            let preview = a.previewImage
            let text = airDropReadyText(for: a, fallbackSender: airDropMonitor?.lastSender, language: BannerMetrics.language)
            let key = (text.title, text.subtitle)
            let keyChanged = airDropReadyKey?.0 != key.0
                || airDropReadyKey?.1 != key.1
                || airDropReadyLocked != isLocked
                || airDropReadyPreview !== preview
            guard shown != .airDropReady || expandedAdjunctChanged(beside: .airDrop) || keyChanged else { return }
            let view = AirDropExpandedReadyForOpen(
                title: text.title,
                subtitle: text.subtitle,
                previewImage: preview,
                isLocked: isLocked,
                language: BannerMetrics.language,
                interaction: airDropInteraction,
                onShowInFinder: { [weak self] in self?.openAirDropFile(inFinder: true) },
                onOpen: { [weak self] in self?.openAirDropFile() }
            )
            let size = MainActor.assumeIsolated {
                AirDropMetrics.expandedReadyForOpenSize(
                    title: text.title,
                    subtitle: text.subtitle,
                    hasShowInFinder: true,
                    previewImage: preview,
                    isLocked: isLocked,
                    language: BannerMetrics.language
                )
            }
            airDropReadySize = size
            airDropReadyKey = key
            airDropReadyPreview = preview
            airDropReadyLocked = isLocked
            let v = (shown == .airDropReady ? airDropReadyView : nil) ?? NSHostingView(rootView: view)
            v.rootView = view
            v.frame = CGRect(origin: .zero, size: size)
            airDropReadyView = v
            showPassive(.expanded(v, size: size, type: nil, shape: .liveActivity, adjunct: expandedAdjunctView(beside: .airDrop)), primary: .airDrop)
            shown = .airDropReady
            return
        }
        if airDropExpanded && !inExpose {
            if shown != .airDropExpanded { cancelAirDropPress() }
            let subtitle = airDropProgressSubtitle(
                direction: a.direction,
                peerName: a.peerName ?? airDropMonitor?.lastSender,
                statusDescription: a.statusDescription,
                language: BannerMetrics.language
            )
            let rowCount = max(a.transfers.count, 1)
            let obstruction = panel.geometry.clientObstruction
            let makeProgressView = {
                AirDropExpandedProgress(
                    progress: a,
                    subtitle: subtitle,
                    obstruction: obstruction,
                    language: BannerMetrics.language,
                    interaction: self.airDropInteraction
                )
            }
            if shown == .airDropExpanded, !expandedAdjunctChanged(beside: .airDrop),
               airDropExpandedObstruction == obstruction, airDropExpandedRowCount == rowCount,
               let v = airDropExpandedView {
                if airDropExpandedSubtitle == subtitle {
                    v.rootView = makeProgressView()
                    return
                }
                let baseSize = MainActor.assumeIsolated {
                    AirDropMetrics.expandedProgressSize(progress: a, subtitle: subtitle, obstruction: .zero, language: BannerMetrics.language)
                }
                let size = MainActor.assumeIsolated {
                    AirDropMetrics.expandedProgressSize(progress: a, subtitle: subtitle, obstruction: obstruction, language: BannerMetrics.language)
                }
                airDropExpandedSubtitle = subtitle
                airDropExpandedContentHeight = baseSize.height
                if size == v.frame.size {
                    v.rootView = makeProgressView()
                    return
                }
            }
            let baseSize = MainActor.assumeIsolated {
                AirDropMetrics.expandedProgressSize(progress: a, subtitle: subtitle, obstruction: .zero, language: BannerMetrics.language)
            }
            let size = MainActor.assumeIsolated {
                AirDropMetrics.expandedProgressSize(progress: a, subtitle: subtitle, obstruction: obstruction, language: BannerMetrics.language)
            }   // main queue
            airDropExpandedObstruction = obstruction
            airDropExpandedContentHeight = baseSize.height
            airDropExpandedSubtitle = subtitle
            airDropExpandedRowCount = rowCount
            // Only the adjunct or obstruction changed: keep the same content view so the body stays steady.
            let v = (shown == .airDropExpanded ? airDropExpandedView : nil) ?? NSHostingView(rootView: makeProgressView())
            v.rootView = makeProgressView()
            v.frame = CGRect(origin: .zero, size: size)
            airDropExpandedView = v
            showPassive(.expanded(v, size: size, type: nil, shape: .liveActivity, adjunct: expandedAdjunctView(beside: .airDrop)), primary: .airDrop)
            shown = .airDropExpanded
            return
        }
        cancelAirDropPress()
        let h = panel.geometry.sensor.height
        if shown == .airDrop, abs(renderedSensorHeight - h) <= 0.01, let t = airDropTrailing {
            t.rootView = AirDropCompactTrailing(progress: a)
            return
        }
        let t = NSHostingView(rootView: AirDropCompactTrailing(progress: a))
        t.frame = CGRect(origin: .zero, size: AirDropMetrics.compactTrailingSize(sensorHeight: h))
        airDropTrailing = t
        let l = hosted(AirDropCompactLeading(), size: AirDropMetrics.compactLeadingSize(sensorHeight: h))
        airDropLeading = l
        showPassive(.compact(leading: l, trailing: t), primary: .airDrop)
        shown = .airDrop
    }

    /// Sends SIGINT to SystemUIServer-owned `/usr/sbin/screencapture`, falling back to Cmd+Ctrl+Esc if none is running.
    private func stopScreenRecording() {
        guard LockScreenPolicy.allowsAction(.stopScreenRecording, mode: lockMode) else { return }
        switch screenRecordingStopper.stop() {
        case let .signaled(pids):
            let list = pids.map(String.init).joined(separator: ",")
            log.notice("screen recording stop signaled SIGINT to screencapture pids=\(list, privacy: .public)")
            screenRecordingReloader.watchSignaledPIDs(pids)
        case .fallback:
            log.notice("screen recording stop fell back to Cmd+Ctrl+Esc")
        }
    }

    private func scheduleRecordingStoppingClear(generation: UInt64) {
        recordingStoppingClear?.cancel()
        let c = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.recordingStoppingClear = nil
            if self.recordingStoppingLatch.expire(generation: generation), !self.recordingPress.active {
                if self.recordingExpandedView?.rootView.stopPressed == true {
                    self.recordingExpandedView?.rootView.stopPressed = false
                }
            }
        }
        recordingStoppingClear = c
        DispatchQueue.main.asyncAfter(deadline: .now() + ScreenRecordingStoppingLatch.duration, execute: c)
    }

    private func clearRecordingStopping() {
        recordingStoppingClear?.cancel()
        recordingStoppingClear = nil
        recordingStoppingLatch.reset()
        if !recordingPress.active, recordingExpandedView?.rootView.stopPressed == true {
            recordingExpandedView?.rootView.stopPressed = false
        }
    }

    private func finishAirDropCard() {
        guard airDrop?.isFinished == true else { return }
        airDropChanged(airDropMonitor?.nextReceive())
    }

    private func openAirDropFile(inFinder: Bool = false) {
        guard LockScreenPolicy.allowsAction(.openFile, mode: lockMode), shown == .airDropReady,
              let current = airDrop, airDropShouldShowReadyForOpen(current),
              let url = current.receivedFile, url.isFileURL else { return }
        if inFinder { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        else { NSWorkspace.shared.open(url) }
        if airDrop == current { finishAirDropCard() }
    }

    private func answerAirDropAsk(_ button: AirDropAskButton) {
        guard lockMode == .unlocked, LockScreenPolicy.allowsAction(.openFile, mode: lockMode),
              shown == .airDropAsk, let current = airDrop, airDropShouldShowAskRequest(current),
              let req = current.askRequest, airDropMonitor?.canAnswerAsk == true else { return }
        switch button {
        case .decline:
            _ = airDropMonitor?.decline(transferID: req.transferID)
        case .accept(let index):
            _ = airDropMonitor?.accept(transferID: req.transferID, actionIndex: index)
        }
    }

    private func openApplication(bundleID: String?) {
        guard LockScreenPolicy.allowsAction(.openApp, mode: lockMode),
              let bundleID, !bundleID.isEmpty,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private func clientActivity(for element: Passive) -> ClientActivity? {
        guard case let .client(id) = element else { return nil }
        return activities.activities.first { $0.id == id }
    }

    private func clientBundleID(for element: Passive) -> String? {
        clientActivity(for: element)?.bundleID
    }

    private func cancelInteractions() {
        cancelPressHold()
        swipe.cancelDirect()
        swipe.cancelScroll()
        scrollPanStartY = nil
        panel.cancelPan()
        campoPullDown.reset()
        campoPullUp.reset()
        activities.cancelPointer()
        focusPointers.removeAll()
        bannerPointers.removeAll()
        nowPlaying.cancelScrub()
        nowPlaying.cancelPress()
        nowPlayingPointerStartedOnControl = false
        cancelAirDropPress()
        cancelRecordingPress()
        avPanel.cancelPointer()
        timerClient?.cancelPointer()
        faceTimeClient?.cancelPointer()
        alarmClient?.cancelPointer()
        stopwatchClient?.cancelPointer()
        musicRecognitionClient?.cancelPointer()
        let time = now
        displayController.updateAllControllers { $0.cancelInteraction(now: time) }
        schedule()
    }

    private func lockModeChanged(_ newMode: LockScreenMode, isDebug: Bool) {
        cancelInteractions()
        shownFocusExpansion.removeAll()
        focusExpandedSizes.removeAll()
        shownBannerExpansion.removeAll()
        bannerExpandedSizes.removeAll()
        bannerCompactViews.removeAll()
        if newMode != .unlocked { stopAVPreviews() }
        lockMode = newMode
        if !isDebug {
            for win in panels.values { updateWindowHosting(win) }
        }
        if airDropExpanded && LockScreenPolicy.shouldCollapseOnLock(expanded: .airDrop, bundleID: nil, mode: newMode) {
            airDropExpanded = false
        }
        if let m = mediaExpanded, LockScreenPolicy.shouldCollapseOnLock(expanded: .media(m), bundleID: nil, mode: newMode) {
            mediaExpanded = nil
        }
        if let cid = clientExpanded {
            let act = clientActivity(for: .client(cid))
            if LockScreenPolicy.shouldCollapseOnLock(expanded: .client(cid), bundleID: act?.bundleID, mode: newMode, activityKind: act?.kind,
                                                     showsOnLockScreen: act?.showsOnLockScreen ?? false,
                                                     allowsLockScreenExpansion: act?.allowsLockScreenExpansion ?? false,
                                                     isAlerting: act?.isAlerting ?? false) {
                clientExpanded = nil
            }
        }
        render()
    }

    private func updateMissionControl(_ active: Bool) {
        guard inExpose != active else { return }
        inExpose = active
        if active { cancelInteractions() }
        render()
    }

    private func updateWindowHosting(_ win: IslandPanel) {
        let wid = win.windowNumber
        if lockMode.shouldHideIsland {
            win.orderOut(nil)
            // Keep the ordered-out panel in centerHUDSpace when available so SkyLight never drops it
            // back into managed Space 1 during blackshield -> unlock (which exposes it to WindowManager's
            // ScaleScreenLock 0.9x transform and strands it if re-delegated mid-animation).
            if centerHUDHostingFailure == nil && centerHUDSpace.delegate(windowNumber: wid) {
                lockScreenSpace.forget(windowNumber: wid)
            } else {
                centerHUDSpace.undelegate(windowNumber: wid)
                lockScreenSpace.undelegate(windowNumber: wid)
            }
            _ = LockScreenSpace.clearWindowManagerTransform(windowNumber: wid)
        } else if lockMode.shouldDelegateToLockSpace {
            // Never leave the high-level desktop HUD target attached above an unverified lock shield.
            win.orderOut(nil)
            if lockScreenSpace.delegate(windowNumber: wid) {
                centerHUDSpace.forget(windowNumber: wid)
                _ = LockScreenSpace.clearWindowManagerTransform(windowNumber: wid)
                win.orderFrontRegardless()
            } else {
                centerHUDSpace.undelegate(windowNumber: wid)
            }
        } else {
            win.collectionBehavior.remove(.canJoinAllSpaces)
            if centerHUDHostingFailure == nil && centerHUDSpace.delegate(windowNumber: wid) {
                lockScreenSpace.forget(windowNumber: wid)
            } else {
                lockScreenSpace.undelegate(windowNumber: wid)
                win.collectionBehavior.insert(.canJoinAllSpaces)
                win.level = .statusBar
            }
            _ = LockScreenSpace.clearWindowManagerTransform(windowNumber: wid)
            win.orderFrontRegardless()
            // WindowManager's ScaleScreenLock unlock transition runs ~580 ms; clear any residual 0x30000000 transform.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self, weak win] in
                guard let self, let win, self.lockMode == .unlocked else { return }
                _ = LockScreenSpace.clearWindowManagerTransform(windowNumber: win.windowNumber)
            }
        }
    }

    /// Low battery banner button; the resulting NSProcessInfoPowerStateDidChange re-presents the banner.
    private func toggleLowPowerMode() {
        guard energyModeFailure() == nil else { return }
        if !PowerSource.setLowPowerMode(!ProcessInfo.processInfo.isLowPowerModeEnabled) { log.error("IOPMSetEnergyModePreference failed") }
    }

    /// The first NSHostingView/SwiftUI build blocks the main thread ~175 ms (measured by island-ui-exact with
    /// `IslandDemo arrival`), which delays the first presentation. Build and render each content view once off-screen
    /// at launch so real presentations start warm.
    private func prewarm() {
        let h = panel.geometry.sensor.height
        let views: [NSView] = [
            hosted(SliderView(model: SliderModel(kind: .volume, value: 0.5)), size: SliderMetrics.size(inflated: false, sensorHeight: h)),
            hosted(FocusLeading(activity: FocusActivity(identifier: "", name: "Focus", symbol: "moon.fill", colorName: "systemIndigoColor")),
                   size: CGSize(width: FocusMetrics.leadingWidth, height: h)),
            hosted(NowPlayingCompactLeading(model: nowPlaying, sensorHeight: h), size: NowPlayingMetrics.compactLeadingSize(sensorHeight: h)),
            hosted(NowPlayingExpanded(model: nowPlaying),
                   size: CGSize(width: NowPlayingMetrics.expandedWidth, height: NowPlayingMetrics.expandedHeight)),
        ]
        for v in views {
            v.layoutSubtreeIfNeeded()
            if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: rep) }
        }
    }

    private var now: Double { CACurrentMediaTime() }

    private var coveredDisplays: Set<CGDirectDisplayID> = []
    private var replacementMask: UInt64 = 0
    private var replacementToken: Int32 = NOTIFY_TOKEN_INVALID
    var hasLowBatteryReplacement: Bool { routingLock.withLock { replacementMask & 4 != 0 } }

    func shouldForwardOSD(_ event: String, _ args: [Any]) -> Bool {
        let (ids, mainID, covered) = routingLock.withLock { (lockedRoutingSnapshot.activeIDs, lockedRoutingSnapshot.mainID, coveredDisplays) }
        guard let parsed = parseTargetedOSD(event, args), isOSDConsumedEvent(parsed.event),
              let target = DisplayRouter.targetDisplay(requested: parsed.targetDisplayID, activeDisplayIDs: ids, mainDisplayID: mainID) else { return true }
        return covered.contains(target)
    }

    private func discardStaleReverseRouteCompletions() {
        for token in displayController.drainDiscardedCompletionTokens() {
            ggDiscardReverseRouteCompletion(token)
        }
    }

    func suppressesBanner() -> Bool {
        guard !lockMode.shouldHideIsland, panels.count == 1, panel.isVisible, !panel.isContentCovered,
              case .momentary(let banner) = shown, let controller = displayController.controller(for: primaryDisplayID),
              controller.presentation == banner else { return false }
        return controller.suppressesBanner(now: now)
    }

    // NotificationCenter must have affirmative evidence of a replacement before suppressing native UI.
    // The low bits match NotificationSuppression.m; no filenames, titles or IDs cross the process boundary.
    private func syncPresentation() {
        if recordingPress.active && shown != .mediaExpanded(.screenRecording) { cancelRecordingPress() }
        if airDropPress.activeTarget != nil && shown != .airDropExpanded && shown != .airDropReady && shown != .airDropAsk { cancelAirDropPress() }
        let time = now
        for (id, win) in panels {
            let ready = !win.isContentCovered && !win.awaitingArrival && LockScreenPolicy.allowsBannerDisplay(mode: lockMode)
            displayController.updateController(for: id) { $0.setPresented(ready, now: time) }
        }
        schedule()
        let visible = presentedElements
        var mask: UInt64 = 0
        let canAnswerAsk = airDropMonitor?.canAnswerAsk == true
        let rxIDs = airDropPresentedReceiveIDs(
            progress: airDrop,
            isUnlocked: lockMode == .unlocked,
            isPanelVisible: panel.isVisible,
            isPanelCovered: panel.isContentCovered,
            isPresentingAirDrop: visible.contains(.airDrop),
            isPresentingAskView: shown == .airDropAsk,
            canAnswerAsk: canAnswerAsk
        )
        if lockMode == .unlocked, !panel.isContentCovered, panel.isVisible {
            if let timer = timerClient, timer.isFiring, let id = timer.activityID, visible.contains(.client(id)) { mask |= 1 }
            if let alarm = alarmClient {
                for id in alarm.activityIDs where visible.contains(.client(id)) {
                    if let phase = alarm.phase(forActivityID: id) {
                        mask |= phase == .firing ? 2 : 16
                    }
                }
            }
            if case .momentary(.battery(let battery)) = shown, battery.isWarning { mask |= 4 }
            if visible.contains(.airDrop), let transfer = airDrop {
                if transfer.direction == .sending {
                    mask |= 8
                } else if airDropShouldShowAskRequest(transfer) {
                    if !rxIDs.isEmpty { mask |= 32 }
                } else if !airDropShouldShowReadyForOpen(transfer) || transfer.receivedFile != nil {
                    mask |= 32
                }
            }
        }
        let covered = Set(panels.compactMap { id, win in win.isContentCovered || lockMode.shouldHideIsland ? id : nil })
        routingLock.withLock {
            coveredDisplays = covered
            replacementMask = mask
        }
        let publishedRxIDs = (mask & 32) != 0 ? rxIDs : []
        if !publishedRxIDs.isEmpty { AirDropReceiveCorrelation.publishPresented(transferIDs: publishedRxIDs) }
        if replacementToken != NOTIFY_TOKEN_INVALID {
            notify_set_state(replacementToken, (UInt64(getpid()) << 32) | mask)
        }
        if publishedRxIDs.isEmpty { AirDropReceiveCorrelation.clear() }
        syncMenuBar()
        reportClientModes()
        if panel.isContentCovered { pauseAVPreviews() }
        else if lockMode == .unlocked, case .mediaExpanded(.av) = shown { resumeAVPreviews() }
    }

    func receive(_ event: String, _ args: [Any]) {
        if lockMode.isLocked { lockObserver?.reconcileIfNeeded() }
        if let parsed = parseOSD(event, args), case .focus = parsed {
            focusControls.observe(parsed)
            focusPointers.removeAll()
            shownFocusExpansion.removeAll()
            focusExpandedSizes.removeAll()
        }
        // A fresh slider banner session starts with `isCursorOverContent = false` (didMoveMouse guard);
        // clear any stale hover hold from a prior passive/non-matching banner before `handleOSD` sets the 1.0 s timeout.
        if let parsed = parseTargetedOSD(event, args) {
            let incomingLevelKind: LevelKind?
            switch parsed.event {
            case let .level(kind, _, _), let .disabledLevel(kind, _, _): incomingLevelKind = kind
            default: incomingLevelKind = nil
            }
            if let kind = incomingLevelKind,
               let targetID = DisplayRouter.targetDisplay(requested: parsed.targetDisplayID,
                                                          activeDisplayIDs: displayController.activeDisplayIDs,
                                                          mainDisplayID: displayController.mainDisplayID) {
                displayController.updateController(for: targetID) { controller in
                    if case .level(kind, _)? = controller.presentation { return }
                    controller.setHovering(false, now: now)
                }
            }
        }
        guard displayController.handleOSD(event, args, now: now) != nil else { return }
        discardStaleReverseRouteCompletions()
        render()
    }

    func receiveReverseRoute(_ event: String, _ args: [Any], completionToken: UInt64) {
        if lockMode.isLocked { lockObserver?.reconcileIfNeeded() }
        guard displayController.handleOSD(event, args, completionToken: completionToken, now: now) != nil else {
            ggDiscardReverseRouteCompletion(completionToken)
            return
        }
        discardStaleReverseRouteCompletions()
        render()
    }

    private var isMomentaryExpandedShown: Bool {
        switch shown {
        case .momentary(.level): return true
        case let .momentary(.battery(b)): return b.isWarning
        case .momentary(.focus): return shownFocusExpansion[primaryDisplayID] == true
        case .momentary(.listeningMode), .momentary(.smartRouting), .momentary(.accessory):
            return shownBannerExpansion[primaryDisplayID] == true
        default: return false
        }
    }

    private func momentaryExpandedAdjunctChanged(_ p: Presentation, displayID: CGDirectDisplayID) -> Bool {
        guard displayID == primaryDisplayID else { return false }
        switch p {
        case .level: return expandedAdjunctChanged(beside: nil)
        case let .battery(b): return b.isWarning && expandedAdjunctChanged(beside: nil)
        case .focus: return displayController.controller(for: displayID)?.focusExpanded == true && expandedAdjunctChanged(beside: nil)
        case .listeningMode, .smartRouting, .accessory:
            return displayController.controller(for: displayID)?.isBannerExpanded == true && expandedAdjunctChanged(beside: nil)
        }
    }

    private var presentedElements: Set<Passive> {
        guard !lockMode.shouldHideIsland, !panel.isContentCovered else { return [] }
        if case let .split(primary, adjunct) = shown { return [primary, adjunct] }
        let (zone, primary) = currentSwipeZoneAndPrimary
        var result: Set<Passive> = []
        if let primary { result.insert(primary) }
        if (zone == .expanded || isMomentaryExpandedShown),
           let adjunct = shownExpandedAdjunct, shownExpandedAdjunctView != nil {
            result.insert(adjunct)
        }
        return result
    }

    private func syncMenuBar() {
        let presented = presentedElements
        let visibleClients = activities.activities.filter { presented.contains(.client($0.id)) }
        let hasTimer = visibleClients.contains {
            $0.id == timerClient?.activityID || ($0.bundleID == "com.apple.ClockAngel" && $0.kind == "timer")
        }
        let hasFaceTime = visibleClients.contains { $0.id == faceTimeClient?.activityID }
        let hasMedia = presented.contains { if case .media = $0 { return true }; return false }
            || visibleClients.contains { $0.replacesMicrophoneActivity || $0.bundleID == "com.apple.screencaptureui" }
        let hasNowPlaying = presented.contains(.nowPlaying)
        let hasMusicRecognition = visibleClients.contains {
            $0.id == musicRecognitionClient?.activityID || $0.bundleID == MusicRecognitionActivityClient.bundleID
        }
        menuBarCoordinator.sync(suppressedNames: MenuBarCoordinator.suppressedAutosaveNames(
            hasTimer: hasTimer, hasFaceTime: hasFaceTime, hasMedia: hasMedia,
            hasNowPlaying: hasNowPlaying, hasMusicRecognition: hasMusicRecognition
        ))
    }

    private func batchRender(_ body: () -> Void) {
        renderBatchDepth += 1
        defer {
            renderBatchDepth -= 1
            if renderBatchDepth == 0 && renderNeedsFlush {
                renderNeedsFlush = false
                render()
            }
        }
        body()
    }

    private func render() {
        if renderBatchDepth > 0 {
            renderNeedsFlush = true
            return
        }
        defer {
            renderedSensorHeight = panel.geometry.sensor.height
            syncPresentation()
        }
        syncArrivalOrders()
        syncDisplaySensorHeightIfNeeded()
        timerClient?.updateExpandedGeometry(panel.geometry)
        alarmClient?.updateExpandedGeometry(panel.geometry)
        stopwatchClient?.updateExpandedGeometry(panel.geometry)
        musicRecognitionClient?.updateExpandedGeometry(panel.geometry, hasHardwareAperture: primaryDisplayHasHardwareAperture)
        for id in panels.keys {
            let pres = displayController.controller(for: id)?.presentation
            if case .focus? = pres {} else { clearFocusPresentation(displayID: id) }
            switch pres {
            case .listeningMode?, .smartRouting?, .accessory?: break
            default: clearBannerPresentation(displayID: id)
            }
        }
        discardStaleReverseRouteCompletions()
        defer {
            switch (lockMode, shown) {
            case (.unlocked, .mediaExpanded(.av)): break // syncPresentation accounts for takeover visibility.
            case (.unlocked, .momentary):
                if case .av? = mediaExpanded { pauseAVPreviews() } else { stopAVPreviews() }
            default: stopAVPreviews()
            }
            syncOutsideClickMonitors()
        }
        let liveClientIDs = Set(activities.activities.map(\.id))
        clientViews = clientViews.filter { liveClientIDs.contains($0.key) }
        if let ce = clientExpanded, !liveClientIDs.contains(ce) { clientExpanded = nil }
        mediaExpanded = mediaExpansionAfterUpdate(mediaExpanded, activities: effectiveMedia)
        swipe.hidden.prune(keeping: Set(rawPassiveElements))
        panel.hasHiddenActivity = !swipe.hidden.isEmpty
        if lockMode.shouldHideIsland { return }
        renderSecondaryDisplays()
        guard let p = displayController.controller(for: primaryDisplayID)?.presentation,
              LockScreenPolicy.allowsBannerDisplay(mode: lockMode) else {
            // A finished AirDrop takes the island as the prominent ReadyForOpen (RE s21.3), never split; single
            // failed/cancelled/declined AirDrop shows AirDropCancelledFailedView. An element the user expanded
            // outranks the split (RE 22.20).
            let visibleMedia = effectiveMedia.filter { !swipe.hidden.contains(.media($0)) }
            let visibleClients = ClockAngelRelevance.unsuppressedActivities(from: activities.activities)
                .map(\.id)
                .filter { !swipe.hidden.contains(.client($0)) }
            let allowAirDrop = airDrop != nil && !swipe.hidden.contains(.airDrop)
            let rawExpanded = userExpandedElement(airDrop: allowAirDrop, airDropExpanded: airDropExpanded, media: visibleMedia,
                                                  mediaExpanded: mediaExpanded,
                                                  nowPlayingExpanded: !swipe.hidden.contains(.nowPlaying) && presence.mode == .expanded,
                                                  clientIDs: visibleClients, clientExpanded: clientExpanded)
            let expanded = rawExpanded.flatMap { e -> Passive? in
                let act = clientActivity(for: e)
                return !inExpose && LockScreenPolicy.allowsUserExpansion(
                    e, bundleID: act?.bundleID, mode: lockMode, activityKind: act?.kind,
                    showsOnLockScreen: act?.showsOnLockScreen ?? false,
                    allowsLockScreenExpansion: act?.allowsLockScreenExpansion ?? false,
                    isAlerting: act?.isAlerting ?? false
                ) ? e : nil
            }
            let allowAirDropAsk = allowAirDrop && !inExpose && lockMode == .unlocked
                && airDrop.map(airDropShouldShowAskRequest) == true
                && (airDropMonitor?.canAnswerAsk == true)
            let allowAirDropReady = allowAirDrop && airDrop.map(airDropShouldShowReadyForOpen) == true
                && LockScreenPolicy.allowsDisplay(.airDrop, bundleID: nil, isAirDropFinished: true, mode: lockMode)
            let allowAirDropTerminal = allowAirDrop && !inExpose
                && airDrop.map { $0.terminalState != nil && $0.transfers.count <= 1 } == true
                && LockScreenPolicy.allowsDisplay(.airDrop, bundleID: nil, isAirDropFinished: false, mode: lockMode)
            let visibleRanked = rankedVisiblePassiveCandidates
            if expanded != .nowPlaying && (presence.mode != .expanded || swipe.hidden.contains(.nowPlaying)) {
                clearExpandedNowPlayingLyricsState()
            }
            if allowAirDrop, let a = airDrop, allowAirDropAsk || allowAirDropReady || allowAirDropTerminal || expanded == .airDrop {
                renderAirDrop(a)
            } else if case let .media(m)? = expanded {
                renderMedia(m)
            } else if case let .client(id)? = expanded, let c = activities.activities.first(where: { $0.id == id }) {
                renderClient(c)
            } else if expanded == .nowPlaying {
                renderNowPlaying()
            } else if let primary = visibleRanked.first,
                      elementHasMinimal(primary.element),
                      let adjunct = selectAdjunct(
                          beside: primary.element,
                          candidates: visibleRanked,
                          tightened: primary.rankKey.prominence != .passive,
                          hasMinimal: elementHasMinimal
                      ) {
                renderSplit(primary.element, adjunct)
            } else {
                // 2 -> 1 (an element ended): merge through the neutral pill [I: iOS 0qW-LOgZU44-178, no Mac footage].
                if case .split = shown { pendingThrough = true }
                if let first = visibleRanked.first?.element {
                    switch first {
                    case .airDrop: if let a = airDrop { renderAirDrop(a) }
                    case let .media(m): renderMedia(m)
                    case let .client(id): if let c = activities.activities.first(where: { $0.id == id }) { renderClient(c) }
                    case .nowPlaying: renderNowPlaying()
                    }
                } else {
                    clearSlider()
                    if shown != .none {
                        showPassive(.inert, primary: nil)
                        shown = .none
                    }
                }
            }
            syncScreenRecordingTip()
            return
        }
        if case let .level(kind, value) = p {
            let enabled = displayController.controller(for: primaryDisplayID)?.levelEnabled ?? true
            let h = panel.geometry.sensor.height
            let sameLevelShown: Bool = {
                if case .momentary(.level(kind, _)) = shown { return true }
                return false
            }()
            if sameLevelShown, let s = slider, s.kind == kind {
                s.value = value
                s.enabled = enabled
                if expandedAdjunctChanged(beside: nil) {
                    let size = SliderMetrics.size(inflated: s.inflated, sensorHeight: h)
                    let view = sliderView ?? hosted(SliderView(model: s), size: size)
                    sliderView = view
                    panel.show(.expanded(view, size: size, type: nil, adjunct: expandedAdjunctView(beside: nil)), momentary: true)
                }
            } else {
                let s = SliderModel(kind: kind, value: value, enabled: enabled)
                slider = s
                sliderHover = SliderHoverState(initialMouseLocation: mouseLocation())
                let size = SliderMetrics.size(inflated: false, sensorHeight: h)
                let view = hosted(SliderView(model: s), size: size)
                sliderView = view
                panel.show(.expanded(view, size: size, type: nil, adjunct: expandedAdjunctView(beside: nil)), momentary: true)
            }
        } else if shown != .momentary(p) || focusNeedsRender(p, displayID: primaryDisplayID) || bannerNeedsRender(p, displayID: primaryDisplayID) || momentaryExpandedAdjunctChanged(p, displayID: primaryDisplayID) {
            clearSlider()
            showMomentaryBanner(p, on: panel, displayID: primaryDisplayID)
        }
        shown = .momentary(p)
        syncScreenRecordingTip()
    }

    private func isCompactScreenRecordingShown() -> Bool {
        switch shown {
        case .media(.screenRecording): return true
        case let .client(id): return activities.activities.first { $0.id == id }.map(isCompactScreenRecordingActivity) ?? false
        default: return false
        }
    }

    private func syncScreenRecordingTip() {
        let active = isCompactScreenRecordingShown() && !lockMode.isLocked && panel.isVisible && !panel.isContentCovered
        screenRecordingTip.sync(isCompactScreenRecording: active, anchorFrame: screenRecordingTipAnchorFrame(panel: panel))
    }

    private func renderSecondaryDisplays() {
        for (id, win) in panels where id != primaryDisplayID {
            guard let p = displayController.controller(for: id)?.presentation,
                  LockScreenPolicy.allowsBannerDisplay(mode: lockMode) else {
                if secondaryShown[id] != nil {
                    secondarySliders.removeValue(forKey: id)
                    secondarySliderHover.removeValue(forKey: id)
                    win.show(.inert)
                    secondaryShown.removeValue(forKey: id)
                }
                continue
            }
            if case let .level(kind, value) = p, let s = secondarySliders[id], s.kind == kind {
                s.value = value
                s.enabled = displayController.controller(for: id)?.levelEnabled ?? true
            } else if secondaryShown[id] != .momentary(p) || focusNeedsRender(p, displayID: id) || bannerNeedsRender(p, displayID: id) {
                if case let .level(kind, value) = p {
                    let enabled = displayController.controller(for: id)?.levelEnabled ?? true
                    let s = SliderModel(kind: kind, value: value, enabled: enabled)
                    secondarySliders[id] = s
                    secondarySliderHover[id] = SliderHoverState(initialMouseLocation: mouseLocation())
                    let size = SliderMetrics.size(inflated: false, sensorHeight: win.geometry.sensor.height)
                    win.show(.expanded(hosted(SliderView(model: s), size: size), size: size, type: nil), momentary: true)
                } else {
                    secondarySliders.removeValue(forKey: id)
                    secondarySliderHover.removeValue(forKey: id)
                    showMomentaryBanner(p, on: win, displayID: id)
                }
            }
            secondaryShown[id] = .momentary(p)
        }
    }

    private func clearFocusPresentation(displayID: CGDirectDisplayID) {
        focusPointers.removeValue(forKey: displayID)
        shownFocusExpansion.removeValue(forKey: displayID)
        focusExpandedSizes.removeValue(forKey: displayID)
    }

    private func focusNeedsRender(_ p: Presentation, displayID: CGDirectDisplayID) -> Bool {
        guard case .focus = p else { return false }
        return shownFocusExpansion[displayID] != displayController.controller(for: displayID)?.focusExpanded
    }

    private func clearBannerPresentation(displayID: CGDirectDisplayID) {
        bannerPointers.removeValue(forKey: displayID)
        shownBannerExpansion.removeValue(forKey: displayID)
        bannerExpandedSizes.removeValue(forKey: displayID)
        bannerCompactViews.removeValue(forKey: displayID)
    }

    private func bannerNeedsRender(_ p: Presentation, displayID: CGDirectDisplayID) -> Bool {
        switch p {
        case .listeningMode, .smartRouting, .accessory:
            return shownBannerExpansion[displayID] != (displayController.controller(for: displayID)?.isBannerExpanded == true)
        default:
            return false
        }
    }

    private func showMomentaryBanner(_ p: Presentation, on targetPanel: IslandPanel, displayID: CGDirectDisplayID) {
        let h = targetPanel.geometry.sensor.height
        switch p {
        case .level: break
        case let .focus(a, isOn):
            let expanded = displayController.controller(for: displayID)?.focusExpanded == true
            shownFocusExpansion[displayID] = expanded
            let isRTL = NSApp.userInterfaceLayoutDirection == .rightToLeft
            if expanded {
                let revision = focusControls.revision
                // Local-host adaptation: enclose the existing sensor/privacy bounds symmetrically; never move the dot.
                let obstruction = targetPanel.geometry.clientObstruction
                let width = 2 * max(abs(obstruction.minX), abs(obstruction.maxX))
                let root = FocusExpanded(activity: a, isOn: isOn, obstruction: width, onToggle: { [weak self] in
                    guard let self, self.focusControls.revision == revision,
                          self.displayController.controller(for: displayID)?.presentation == .focus(a, isOn: isOn),
                          self.displayController.controller(for: displayID)?.focusExpanded == true else { return }
                    _ = self.focusControls.toggle(activity: a, isOn: isOn, mode: self.lockMode)
                }).environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight)
                let view = NSHostingView(rootView: root)
                let size = targetPanel.geometry.expanded(content: view.fittingSize, type: nil, preference: .systemBanner).shape.frame.size
                view.setFrameSize(size)
                focusExpandedSizes[displayID] = size
                let scale = pendingResponseScale
                pendingResponseScale = nil
                let adjunct = displayID == primaryDisplayID ? expandedAdjunctView(beside: nil) : nil
                targetPanel.show(.expanded(view, size: size, type: nil, adjunct: adjunct), momentary: true, responseScale: scale)
            } else {
                focusExpandedSizes.removeValue(forKey: displayID)
                if displayID == primaryDisplayID {
                    shownExpandedAdjunct = nil
                    shownExpandedAdjunctView = nil
                }
                targetPanel.show(.compact(
                    leading: hosted(FocusLeading(activity: a, isOn: isOn)
                        .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight),
                        size: CGSize(width: FocusMetrics.leadingWidth, height: h)),
                    trailing: hosted(FocusTrailing(activity: a, isOn: isOn)
                        .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight),
                        size: CGSize(width: FocusMetrics.trailingWidth(isOn: isOn), height: h))), momentary: true)
            }
        case let .battery(b):
            if b.isWarning {
                let size = BannerMetrics.batteryExpandedSize(hasBottomLine: true)
                let adjunct = displayID == primaryDisplayID ? expandedAdjunctView(beside: nil) : nil
                targetPanel.show(.expanded(hosted(BatteryWarningExpanded(state: b, onLowPowerMode: { [weak self] in self?.toggleLowPowerMode() }),
                                                  size: size), size: size, type: nil, adjunct: adjunct), momentary: true)
            } else {
                if displayID == primaryDisplayID {
                    shownExpandedAdjunct = nil
                    shownExpandedAdjunctView = nil
                }
                targetPanel.show(.compact(leading: hosted(BatteryCompactLeading(state: b), size: BannerMetrics.batteryCompactLeadingSize(b, sensorHeight: h)),
                                          trailing: hosted(BatteryCompactTrailing(state: b), size: BannerMetrics.batteryCompactTrailingSize(b, sensorHeight: h))),
                                 momentary: true)
            }
        case let .listeningMode(i):
            let expanded = displayController.controller(for: displayID)?.isBannerExpanded == true
            shownBannerExpansion[displayID] = expanded
            let isRTL = NSApp.userInterfaceLayoutDirection == .rightToLeft
            if expanded {
                bannerCompactViews.removeValue(forKey: displayID)
                let contentSize = BannerMetrics.listeningModeExpandedSize(i)
                let size = targetPanel.geometry.expanded(content: contentSize, type: nil, preference: .systemBanner).shape.frame.size
                bannerExpandedSizes[displayID] = size
                let view = hosted(ListeningModeExpanded(info: i, size: size)
                    .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight), size: size)
                let adjunct = displayID == primaryDisplayID ? expandedAdjunctView(beside: nil) : nil
                targetPanel.show(.expanded(view, size: size, type: nil, adjunct: adjunct), momentary: true)
            } else {
                bannerExpandedSizes.removeValue(forKey: displayID)
                if displayID == primaryDisplayID {
                    shownExpandedAdjunct = nil
                    shownExpandedAdjunctView = nil
                }
                let leadingView = hosted(ListeningModeCompactLeading(info: i)
                    .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight),
                    size: BannerMetrics.listeningModeCompactLeadingSize(sensorHeight: h))
                let trailingView = hosted(ListeningModeCompactTrailing(info: i)
                    .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight),
                    size: BannerMetrics.listeningModeCompactTrailingSize(sensorHeight: h))
                bannerCompactViews[displayID] = (leadingView, trailingView)
                targetPanel.show(.compact(leading: leadingView, trailing: trailingView), momentary: true)
            }
        case let .accessory(i):
            let expanded = displayController.controller(for: displayID)?.isBannerExpanded == true
            shownBannerExpansion[displayID] = expanded
            let isRTL = NSApp.userInterfaceLayoutDirection == .rightToLeft
            if expanded {
                bannerCompactViews.removeValue(forKey: displayID)
                let contentSize = BannerMetrics.accessoryExpandedSize(i)
                let size = targetPanel.geometry.expanded(content: contentSize, type: nil, preference: .systemBanner).shape.frame.size
                bannerExpandedSizes[displayID] = size
                let view = hosted(AccessoryExpanded(info: i, size: size)
                    .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight), size: size)
                let adjunct = displayID == primaryDisplayID ? expandedAdjunctView(beside: nil) : nil
                targetPanel.show(.expanded(view, size: size, type: nil, adjunct: adjunct), momentary: true)
            } else {
                bannerExpandedSizes.removeValue(forKey: displayID)
                if displayID == primaryDisplayID {
                    shownExpandedAdjunct = nil
                    shownExpandedAdjunctView = nil
                }
                let leadingView = hosted(AccessoryCompactLeading(info: i)
                    .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight),
                    size: BannerMetrics.accessoryCompactLeadingSize(sensorHeight: h))
                let t = BannerMetrics.accessoryCompactTrailingSize(batteryLevel: i.batteryLevel, sensorHeight: h)
                let trailingView = t.width > 0 ? hosted(AccessoryCompactTrailing(info: i)
                    .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight), size: t) : nil
                bannerCompactViews[displayID] = (leadingView, trailingView)
                targetPanel.show(.compact(leading: leadingView, trailing: trailingView), momentary: true)
            }
        case let .smartRouting(i):
            let expanded = displayController.controller(for: displayID)?.isBannerExpanded == true
            shownBannerExpansion[displayID] = expanded
            let isRTL = NSApp.userInterfaceLayoutDirection == .rightToLeft
            let triggerReverseRoute: () -> Void = { [weak self] in
                self?.triggerReverseRouteAction(displayID: displayID)
            }
            if expanded {
                bannerCompactViews.removeValue(forKey: displayID)
                let contentSize = BannerMetrics.smartRoutingExpandedSize(i)
                let size = targetPanel.geometry.expanded(content: contentSize, type: nil, preference: .systemBanner).shape.frame.size
                bannerExpandedSizes[displayID] = size
                let view = hosted(SmartRoutingExpanded(info: i, size: size, onReverseRoute: triggerReverseRoute)
                    .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight), size: size)
                let adjunct = displayID == primaryDisplayID ? expandedAdjunctView(beside: nil) : nil
                targetPanel.show(.expanded(view, size: size, type: nil, adjunct: adjunct), momentary: true)
            } else {
                bannerExpandedSizes.removeValue(forKey: displayID)
                if displayID == primaryDisplayID {
                    shownExpandedAdjunct = nil
                    shownExpandedAdjunctView = nil
                }
                let leadingView = hosted(SmartRoutingCompactLeading(info: i)
                    .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight),
                    size: BannerMetrics.smartRoutingCompactLeadingSize(sensorHeight: h))
                let t = BannerMetrics.smartRoutingCompactTrailingSize(i, sensorHeight: h)
                let trailingView = t.width > 0 ? hosted(SmartRoutingCompactTrailing(info: i, onReverseRoute: triggerReverseRoute)
                    .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight), size: t) : nil
                bannerCompactViews[displayID] = (leadingView, trailingView)
                targetPanel.show(.compact(leading: leadingView, trailing: trailingView), momentary: true)
            }
        }
    }

    private func mediaChanged(_ m: [MediaActivity]) {
        mediaExpanded = mediaExpansionAfterUpdate(mediaExpanded, activities: m)
        let wasRecording = recordingStart != nil
        if !m.contains(.screenRecording) {
            recordingStart = nil
            screenRecordingArrivalOrder = nil
            clearRecordingStopping()
        } else {
            if recordingStart == nil { recordingStart = Date() }
            if screenRecordingArrivalOrder == nil { screenRecordingArrivalOrder = nextArrival() }
        }
        screenRecordingReloader.handleMediaChanged(wasRecording: wasRecording, activities: m)
        let hasAV = m.contains { if case .av = $0 { return true }; return false }
        if !hasAV {
            avArrivalOrder = nil
        } else if avArrivalOrder == nil {
            avArrivalOrder = nextArrival()
        }
        media = m
        render()
    }

    private var rawActiveAVBundles: Set<String> {
        let camera = mediaMonitor?.cameraBundles ?? []
        let mic = mediaMonitor?.microphoneBundles ?? []
        let sharing = mediaMonitor?.sharingBundles ?? []
        return Set(camera).union(mic).union(sharing)
    }

    private var effectiveMedia: [MediaActivity] {
        let replacing = Set(activities.activities.filter {
            $0.replacesMicrophoneActivity && !swipe.hidden.contains(.client($0.id))
        }.map(\.bundleID))
        let camera = mediaMonitor?.cameraBundles ?? []
        let mic = mediaMonitor?.microphoneBundles ?? []
        let screen = mediaMonitor?.screenBundles ?? []
        let sharing = mediaMonitor?.sharingBundles ?? []
        let attributed = replacing.isEmpty ? media : mediaActivities(
            camera: camera, mic: mic, screen: screen,
            replacingMicrophoneBundles: replacing,
            sharing: mediaMonitor?.hasSharingActivity ?? false)
        let hiddenClientIDs = Set(swipe.hidden.items.compactMap { if case let .client(id) = $0 { return id }; return nil })
        let activeAVBundles = Set(camera).union(Set(mic).subtracting(replacing)).union(sharing)
        let hideAV = shouldHideAttachedAVModule(activities: activities.activities,
                                                hiddenClientIDs: hiddenClientIDs,
                                                activeAVBundles: activeAVBundles)
        return effectiveMediaActivities(attributed, clientBundles: activities.activities.map(\.bundleID),
                                        hideAttachedAVModule: hideAV)
    }

    private var nextArrivalOrder = 0
    private var airDropArrivalOrder: Int?
    private var screenRecordingArrivalOrder: Int?
    private var avArrivalOrder: Int?
    private var nowPlayingArrivalOrder: Int?
    private var clientArrivalOrder: [String: Int] = [:]

    private func nextArrival() -> Int {
        nextArrivalOrder += 1
        return nextArrivalOrder
    }

    private func syncArrivalOrders() {
        if airDrop == nil { airDropArrivalOrder = nil }
        else if airDropArrivalOrder == nil { airDropArrivalOrder = nextArrival() }
        if presence.mode == nil { nowPlayingArrivalOrder = nil }
        else if nowPlayingArrivalOrder == nil { nowPlayingArrivalOrder = nextArrival() }
        let liveIDs = Set(activities.activities.map(\.id))
        clientArrivalOrder = clientArrivalOrder.filter { liveIDs.contains($0.key) }
        for activity in activities.activities.sorted(by: { $0.order < $1.order }) where clientArrivalOrder[activity.id] == nil {
            clientArrivalOrder[activity.id] = nextArrival()
        }
    }

    private func elementHasMinimal(_ element: Passive) -> Bool {
        guard let activity = clientActivity(for: element) else { return true }
        guard let surface = activity.surfaces[.minimal] else { return false }
        return isLocalClient(activity.id) || surface.contextID != 0
    }

    private var rankedRawPassiveCandidates: [RankedPassiveElement] {
        var clientProminence: [String: ElementProminence] = [:]
        if let timer = timerClient, timer.isFiring, let id = timer.activityID {
            clientProminence[id] = .alerting
        }
        if let alarm = alarmClient {
            for id in alarm.activityIDs where alarm.isFiring(activityID: id) {
                clientProminence[id] = .alerting
            }
        }
        let airDropProminence: ElementProminence = {
            guard let a = airDrop else { return .passive }
            if airDropShouldShowAskRequest(a) || airDropShouldShowReadyForOpen(a) || (a.terminalState != nil && a.transfers.count <= 1) {
                return .alerting
            }
            return .passive
        }()
        return rankPassiveCandidates(
            airDrop: airDrop != nil,
            airDropAt: airDropArrivalOrder ?? 0,
            airDropProminence: airDropProminence,
            media: effectiveMedia,
            screenRecordingAt: screenRecordingArrivalOrder ?? 0,
            avAt: avArrivalOrder ?? 0,
            activities: activities.activities,
            clientAt: clientArrivalOrder,
            clientProminence: clientProminence,
            hasNowPlaying: presence.mode != nil,
            nowPlayingAt: nowPlayingArrivalOrder ?? 0,
            activeAVBundles: rawActiveAVBundles,
            faceTimeID: faceTimeClient?.activityID
        )
    }

    private var rawPassiveElements: [Passive] {
        rankedRawPassiveCandidates.map(\.element)
    }

    private var lockEligiblePassiveElements: [Passive] {
        rawPassiveElements.filter { e in
            let act = clientActivity(for: e)
            let airDropBlockedOnLock = airDrop.map { airDropShouldShowReadyForOpen($0) || airDropShouldShowAskRequest($0) } ?? false
            return LockScreenPolicy.allowsDisplay(e, bundleID: act?.bundleID,
                                                  isAirDropFinished: airDropBlockedOnLock,
                                                  mode: lockMode, activityKind: act?.kind,
                                                  showsOnLockScreen: act?.showsOnLockScreen ?? false,
                                                  isAlerting: act?.isAlerting ?? false)
        }
    }

    private var rankedVisiblePassiveCandidates: [RankedPassiveElement] {
        let lockEligible = Set(lockEligiblePassiveElements)
        return rankedRawPassiveCandidates.filter { candidate in
            let e = candidate.element
            guard lockEligible.contains(e), !swipe.hidden.contains(e) else { return false }
            if let activity = clientActivity(for: e) { return effectiveClientMode(activity) != .hidden }
            return true
        }
    }

    /// Passive elements in macOS 27.3 RankKey order, excluding lock-filtered, swipe-hidden, and hidden-mode clients.
    private var passiveElements: [Passive] {
        rankedVisiblePassiveCandidates.map(\.element)
    }

    private let remoteHostingAvailable = LayerHostView.compatibilityFailure() == nil

    private func effectiveClientMode(_ activity: ClientActivity) -> ActivityMode {
        guard remoteHostingAvailable || isLocalClient(activity.id) else { return .hidden }
        let allowed = LockScreenPolicy.allowsUserExpansion(.client(activity.id), bundleID: activity.bundleID, mode: lockMode, activityKind: activity.kind,
            showsOnLockScreen: activity.showsOnLockScreen, allowsLockScreenExpansion: activity.allowsLockScreenExpansion,
            isAlerting: activity.isAlerting)
        let requested: ActivityMode = clientExpanded == activity.id && allowed ? .expanded : .compact
        let surfaces = Set(activity.surfaces.filter { isLocalClient(activity.id) || $0.value.contextID != 0 }.map(\.key))
        return MissionControlPolicy.effectiveMode(requested: requested, surfaces: surfaces, inExpose: inExpose)
    }

    /// Shows a passive state; another primary element than last time goes through the inert pill (throughInert,
    /// RE 22.9) [I: when 27.3 picks it]. A4: applies `Springs.expandedReplacementResponseScale` (0.6) ONLY when
    /// replacing one expanded primary element with a DIFFERENT expanded primary element.
    private func showPassive(_ state: IslandState, primary: Passive?) {
        let (previousZone, previousPrimary) = currentSwipeZoneAndPrimary
        let nextIsExpanded: Bool = { if case .expanded = state { return true }; return false }()
        let through = pendingThrough ?? (panel.isThroughInertPending || needsPassiveTransition(from: lastPrimary, to: primary))
        pendingThrough = nil
        let scale = passiveTransitionResponseScale(
            pendingScale: pendingResponseScale,
            previousZone: previousZone,
            previousPrimary: previousPrimary,
            nextIsExpanded: nextIsExpanded,
            nextPrimary: primary
        )
        pendingResponseScale = nil
        if !nextIsExpanded {
            shownExpandedAdjunct = nil
            shownExpandedAdjunctView = nil
        }
        lastPrimary = primary
        panel.show(state, throughInert: through, responseScale: scale)
    }

    private func refreshNativeAV() {
        nativeAV.refresh { [weak self] apps in
            guard let self else { return }
            self.avPanel.update(apps)
            if self.nativeAV.failure == nil { self.mediaMonitor?.useNativeApplications(apps) }
        }
    }

    private func stopAVPreviews() {
        avPanel.cancelPointer()
        visitAVPreviews { cam, scr in cam?.stop(); scr?.stop() }
    }

    private func pauseAVPreviews() {
        avPanel.cancelPointer()
        visitAVPreviews { cam, scr in cam?.pause(); scr?.pause() }
    }

    private func resumeAVPreviews() {
        visitAVPreviews { cam, scr in cam?.resume(); scr?.resume() }
    }

    private func visitAVPreviews(_ body: (AVCameraPreview?, AVScreenPreview?) -> Void) {
        func walk(_ view: NSView) {
            if let preview = view as? AVCameraPreview { body(preview, nil) }
            if let preview = view as? AVScreenPreview { body(nil, preview) }
            view.subviews.forEach(walk)
        }
        if let view = avExpandedView { walk(view) }
    }

    private func renderMedia(_ m: MediaActivity) {
        clearSlider()
        let h = panel.geometry.sensor.height
        if !inExpose, mediaExpanded == m, case .av = m {
            let changed = avPanel.presentation != avExpandedPresentation || avPanel.expandedEffect != avExpandedEffect
                || avExpandedView?.rootView.obstructionHeight != h
            guard shown != .mediaExpanded(m) || changed || expandedAdjunctChanged(beside: .media(m)) else { return }
            let content = AVModuleExpanded(model: avPanel, obstructionHeight: h)
            let v = avExpandedView ?? NSHostingView(rootView: content)
            v.rootView = content
            avExpandedView = v
            avExpandedPresentation = avPanel.presentation
            avExpandedEffect = avPanel.expandedEffect
            let size = v.fittingSize
            avPanel.widthFloor = max(avPanel.widthFloor, size.width)
            v.frame.size = size
            showPassive(.expanded(v, size: size, type: nil, shape: .liveActivity, adjunct: expandedAdjunctView(beside: .media(m))), primary: .media(m))
            shown = .mediaExpanded(m)
            return
        }
        stopAVPreviews()
        avExpandedView = nil
        avExpandedPresentation = nil
        avExpandedEffect = nil
        avPanel.widthFloor = AVModuleMetrics.width
        if !inExpose, mediaExpanded == m, m == .screenRecording {
            let obstructionChanged = recordingExpandedView?.rootView.obstructionHeight != h
            guard shown != .mediaExpanded(m) || obstructionChanged || expandedAdjunctChanged(beside: .media(m)) else { return }
            let steady = shown == .mediaExpanded(m)   // keep the content view while updating obstruction / adjunct
            let size = ScreenRecordingMetrics.expandedSize(obstruction: h)
            let stopPressed = recordingStopping || (steady && recordingExpandedView?.rootView.stopPressed == true)
            let content = ScreenRecordingExpanded(startDate: recordingStart ?? Date(), obstructionHeight: h, stopPressed: stopPressed)
            let v = (steady ? recordingExpandedView : nil) ?? NSHostingView(rootView: content)
            v.rootView = content
            v.frame.size = size
            recordingExpandedView = v
            showPassive(.expanded(v, size: size, type: nil, shape: .liveActivity, adjunct: expandedAdjunctView(beside: .media(m))), primary: .media(m))
            shown = .mediaExpanded(m)
            return
        }
        recordingExpandedView = nil
        guard shown != .media(m) || abs(renderedSensorHeight - h) > 0.01 else { return }
        switch m {
        case .screenRecording:
            showPassive(.compact(leading: hosted(ScreenRecordingDot(), size: CGSize(width: ScreenRecordingMetrics.frameSize, height: h)),
                                 trailing: nil), primary: .media(m))
        case .av:
            showPassive(.minimal(minimalView(m), edge: .trailing), primary: .media(m))   // AV module on the trailing side (RE s22.7)
        }
        shown = .media(m)
    }

    /// Minimal content, frame = content size (split primary <= 45 wide, adjunct; RE 22.8); every passive element has one.
    private func minimalView(_ e: Passive) -> NSView? {
        let h = panel.geometry.sensor.height
        switch e {
        case .airDrop: return hosted(AirDropMinimal(), size: AirDropMetrics.minimalSize(sensorHeight: h))
        case let .media(m): return minimalView(m)
        case let .client(id):
            return activities.activities.first { $0.id == id }.flatMap { clientView(for: $0, variant: .minimal) }
        case .nowPlaying:   // obstruction a minimal scene receives is not read [?]: the sensor's, as compact
            return hosted(NowPlayingMinimal(model: nowPlaying, sensorHeight: h), size: NowPlayingMetrics.minimalSize(sensorHeight: h, obstructed: true))
        }
    }

    private func isLocalClient(_ id: String) -> Bool {
        id == timerClient?.activityID || alarmClient?.owns(activityID: id) == true
            || id == stopwatchClient?.activityID || id == faceTimeClient?.activityID
            || id == musicRecognitionClient?.activityID
    }

    private func clientView(for a: ClientActivity, variant: ActivityVariant) -> NSView? {
        if a.id == timerClient?.activityID { return timerClient?.view(for: variant) }
        if alarmClient?.owns(activityID: a.id) == true { return alarmClient?.view(forActivityID: a.id, variant: variant) }
        if a.id == stopwatchClient?.activityID { return stopwatchClient?.view(for: variant) }
        if a.id == faceTimeClient?.activityID { return faceTimeClient?.view(for: variant) }
        if a.id == musicRecognitionClient?.activityID { return musicRecognitionClient?.view(for: variant) }
        guard let s = a.surfaces[variant], s.contextID != 0, s.width > 0 else { return nil }
        let size = CGSize(width: s.width, height: s.height)
        if let existing = clientViews[a.id]?[variant], existing.contextID == s.contextID, existing.frame.size == size {
            return existing
        }
        let v = LayerHostView(contextID: s.contextID, size: size)
        clientViews[a.id, default: [:]][variant] = v
        return v
    }

    private func renderClient(_ a: ClientActivity) {
        clearSlider()
        let mode = effectiveClientMode(a)
        if mode == .expanded, let v = clientView(for: a, variant: .expanded) {
            let steady = shown == .clientExpanded(a.id) && clientExpandedView === v
            if steady && clientExpandedLayout == a.expandedLayout && clientExpandedSize == v.frame.size
                && !expandedAdjunctChanged(beside: .client(a.id)) { return }
            clientExpandedView = v
            clientExpandedLayout = a.expandedLayout
            clientExpandedSize = v.frame.size
            let expandedType: ExpandedType? = a.expandedLayout == .square ? .square : nil
            showPassive(.expanded(v, size: v.frame.size, type: expandedType, shape: .liveActivity,
                                  adjunct: expandedAdjunctView(beside: .client(a.id))), primary: .client(a.id))
            shown = .clientExpanded(a.id)
            return
        }
        clientExpandedView = nil
        clientExpandedLayout = nil
        clientExpandedSize = nil
        if mode == .minimal, let view = clientView(for: a, variant: .minimal) {
            if shown != .clientMinimal(a.id) || clientCompactViews?.leading !== view {
                clientCompactViews = (view, nil)
                showPassive(.minimal(view, edge: .leading), primary: .client(a.id))
                shown = .clientMinimal(a.id)
            }
            return
        }
        guard mode == .compact else { return }
        let h = panel.geometry.sensor.height
        let l: NSView = clientView(for: a, variant: .compactLeading) ?? NSView(frame: CGRect(x: 0, y: 0, width: 1, height: h))
        let t = clientView(for: a, variant: .compactTrailing)
        if shown == .client(a.id), clientCompactViews?.leading === l, clientCompactViews?.trailing === t,
           clientCompactSizes?.0 == l.frame.size, clientCompactSizes?.1 == t?.frame.size { return }
        clientCompactViews = (l, t)
        clientCompactSizes = (l.frame.size, t?.frame.size)
        showPassive(.compact(leading: l, trailing: t), primary: .client(a.id))
        shown = .client(a.id)
    }

    private func reportClientModes() {
        for a in activities.activities {
            let mode: ActivityMode
            let visible: Shown = shouldHideClientModes(isCampoCovered: panel.isCampoCovered, lockMode: lockMode) ? .none : shown
            switch visible {
            case .none: mode = .hidden
            case .client(a.id): mode = .compact
            case .clientMinimal(a.id): mode = .minimal
            case .clientExpanded(a.id): mode = .expanded
            case let .split(p, adj) where p == .client(a.id) || adj == .client(a.id): mode = .minimal
            default:
                let hasExpandedAdjunct = (currentSwipeZoneAndPrimary.0 == .expanded || isMomentaryExpandedShown)
                    && shownExpandedAdjunct == .client(a.id) && shownExpandedAdjunctView != nil
                mode = hasExpandedAdjunct ? .minimal : .hidden
            }
            if a.id == timerClient?.activityID { timerClient?.setMode(mode) }
            if alarmClient?.owns(activityID: a.id) == true { alarmClient?.setMode(mode, forActivityID: a.id) }
            if a.id == stopwatchClient?.activityID { stopwatchClient?.setMode(mode) }
            if a.id == faceTimeClient?.activityID { faceTimeClient?.setMode(mode) }
            if a.id == musicRecognitionClient?.activityID { musicRecognitionClient?.setMode(mode) }
            activities.report(mode: mode, activityID: a.id)
        }
    }

    /// Minimal of the element shown beside an expanded passive or momentary HUD/banner primary (5c.1, RE 22.25, sub_1000d5f3c).
    private func expandedAdjunctView(beside e: Passive?) -> NSView? {
        let element = selectAdjunct(
            beside: e,
            candidates: rankedVisiblePassiveCandidates,
            tightened: true,
            hasMinimal: elementHasMinimal
        )
        let view: NSView?
        if let element, case .client = element { view = minimalView(element) }
        else if let element, case .split(_, element) = shown { view = splitViews?.adjunct }
        else if element != nil, element == shownExpandedAdjunct { view = shownExpandedAdjunctView }
        else { view = element.flatMap(minimalView) }
        shownExpandedAdjunct = element
        shownExpandedAdjunctView = view
        return shownExpandedAdjunctView
    }

    /// An element arrived or left beside the expanded body: show it again so the adjunct splits off or recombines.
    private func expandedAdjunctChanged(beside e: Passive?) -> Bool {
        let next = selectAdjunct(
            beside: e,
            candidates: rankedVisiblePassiveCandidates,
            tightened: true,
            hasMinimal: elementHasMinimal
        )
        if next != shownExpandedAdjunct { return true }
        if let next, case .client = next { return minimalView(next) !== shownExpandedAdjunctView }
        return false
    }

    private func minimalView(_ m: MediaActivity) -> NSView {
        switch m {
        case .screenRecording:
            let s = ScreenRecordingMetrics.frameSize
            return hosted(ScreenRecordingDot(), size: CGSize(width: s, height: s))
        case let .av(icon):
            let v = NSHostingView(rootView: AVModuleMinimal(current: icon))
            v.frame.size = v.fittingSize
            return v
        }
    }

    private func renderSplit(_ p: Passive, _ a: Passive) {
        clearSlider()
        let steady = shown == .split(p, a)
        func resolve(_ element: Passive, cached: NSView?) -> NSView? {
            if case .client = element { return minimalView(element) }
            return cached ?? minimalView(element)
        }
        let cachedAdjunct = steady ? splitViews?.adjunct : (shownExpandedAdjunct == a ? shownExpandedAdjunctView : nil)
        guard let pv = resolve(p, cached: steady ? splitViews?.primary : nil),
              let av = resolve(a, cached: cachedAdjunct) else { return }
        if steady, splitViews?.primary === pv, splitViews?.adjunct === av { return }
        if !inExpose {
            airDropExpanded = false
            mediaExpanded = nil
            clientExpanded = nil
        }
        splitViews = (pv, av)
        switch shown {
        case .airDropExpanded, .mediaExpanded, .clientExpanded, .nowPlaying(.expanded):
            pendingThrough = needsPassiveTransition(from: lastPrimary, to: p)
        case .split: break
        default: pendingThrough = true   // 1 -> 2: the content clears, then the adjunct buds (5c.2)
        }
        showPassive(.split(primary: pv, adjunct: av), primary: p)
        shown = .split(p, a)
    }

    private func runOnMainActor(_ work: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { work() }
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated { work() } }
        }
    }

    private func syncLyricsForCurrentTrack() {
        guard lyricsEnabled else { return }
        guard presence.mode != nil, let info = nowPlaying.info else {
            lyricsLastRequestedKey = nil
            nowPlayingCompactLyricsHasContent = false
            runOnMainActor { self.lyricsService.cancelCurrent() }
            nowPlaying.setLyricsStatus(.idle)
            return
        }
        guard let key = LyricsTrackKey(info: info) else {
            lyricsLastRequestedKey = nil
            nowPlayingCompactLyricsHasContent = false
            runOnMainActor { self.lyricsService.cancelCurrent() }
            nowPlaying.setLyricsStatus(.unavailable)
            return
        }
        if key.normalizedKey == lyricsLastRequestedKey { return }
        lyricsLastRequestedKey = key.normalizedKey
        runOnMainActor { [weak self] in
            guard let self else { return }
            self.lyricsService.request(for: key) { [weak self] status in
                guard let self, self.lyricsEnabled else { return }
                self.nowPlaying.setLyricsStatus(status)
                self.updateCompactLyricsContentFlag()
                self.render()
            }
        }
    }

    private func updateCompactLyricsContentFlag() {
        guard lyricsEnabled, nowPlaying.isPlaying, let doc = nowPlaying.lyricsDocument,
              doc.kind == .word || doc.kind == .line else {
            nowPlayingCompactLyricsHasContent = false
            return
        }
        let elapsed = nowPlaying.info?.elapsed(at: Date()) ?? 0
        let state = LyricsEngine.activeState(in: doc, at: elapsed)
        let hasLine = state.activeLine.map { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
        nowPlayingCompactLyricsHasContent = hasLine || state.interlude != nil
    }

    private func clearExpandedNowPlayingLyricsState() {
        if nowPlaying.showingLyrics { nowPlaying.setShowingLyrics(false) }
        shownNowPlayingExpandedLyrics = false
        nowPlayingLyricsExpandedView = nil
    }

    private func renderNowPlaying() {
        clearSlider()
        let mode: NowPlayingPresence.Mode? = inExpose && presence.mode == .expanded ? .compact : presence.mode
        let want: Shown = mode.map { .nowPlaying($0) } ?? .none
        let h = panel.geometry.sensor.height
        nowPlaying.setLyricsSensorHeight(h)
        let compactHeightChanged = mode == .compact && abs(renderedSensorHeight - h) > 0.01
        if mode == .compact && shown != want {
            updateCompactLyricsContentFlag()
        }

        let leadingSize = NowPlayingMetrics.compactLeadingSize(sensorHeight: h)
        let isRTL = NSApp.userInterfaceLayoutDirection == .rightToLeft
        let maxLyricsTrailingW = panel.geometry.compactAsymmetricMaxTrailingWidth(leading: leadingSize.width, isRTL: isRTL)
        let candidateLyricsW = min(LyricsCompactMetrics.preferredTrailingWidth, maxLyricsTrailingW)
        let wantCompactLyrics = mode == .compact
            && lyricsEnabled
            && nowPlaying.isPlaying
            && nowPlaying.hasSyncedLyrics
            && !nowPlaying.compactLyricsSuppressedForTrack
            && nowPlayingCompactLyricsHasContent
            && candidateLyricsW >= LyricsCompactMetrics.minimumTrailingWidth
        let trailingSize = wantCompactLyrics
            ? CGSize(width: candidateLyricsW, height: h)
            : NowPlayingMetrics.compactTrailingSize(sensorHeight: h)
        let wantExpandedLyrics = mode == .expanded && lyricsEnabled && nowPlaying.showingLyrics

        let compactLyricsChanged = mode == .compact
            && (wantCompactLyrics != shownNowPlayingCompactLyrics
                || abs(trailingSize.width - shownNowPlayingCompactTrailingWidth) > 0.5)
        let expandedLyricsChanged = mode == .expanded && (wantExpandedLyrics != shownNowPlayingExpandedLyrics)

        guard want != shown || compactHeightChanged || compactLyricsChanged || expandedLyricsChanged
            || (mode == .expanded && expandedAdjunctChanged(beside: .nowPlaying)) else { return }

        if mode != .expanded {
            nowPlayingExpandedView = nil
            nowPlayingLyricsExpandedView = nil
            shownNowPlayingExpandedLyrics = false
            nowPlayingPointerStartedOnControl = false
            nowPlaying.cancelScrub()
            nowPlaying.cancelPress()
            if nowPlaying.showingLyrics { nowPlaying.setShowingLyrics(false) }
        }
        if mode != .compact {
            nowPlayingCompactLeadingView = nil
            nowPlayingCompactTrailingView = nil
            shownNowPlayingCompactLyrics = false
            shownNowPlayingCompactTrailingWidth = 0
        }

        switch mode {
        case nil:
            showPassive(.inert, primary: nil)
        case .compact?:
            let leadView: NSView
            if let cached = nowPlayingCompactLeadingView, !compactHeightChanged, shown == want {
                leadView = cached
            } else {
                leadView = hosted(NowPlayingCompactLeading(model: nowPlaying, sensorHeight: h), size: leadingSize)
                nowPlayingCompactLeadingView = leadView
            }

            let onDisplayableChange: (Bool) -> Void = { [weak self] hasContent in
                DispatchQueue.main.async {
                    guard let self, self.nowPlayingCompactLyricsHasContent != hasContent else { return }
                    self.nowPlayingCompactLyricsHasContent = hasContent
                    if case .nowPlaying(.compact) = self.shown {
                        self.render()
                    }
                }
            }
            let trailingRoot = NowPlayingCompactTrailingContainer(
                model: nowPlaying,
                sensorHeight: h,
                showsLyrics: wantCompactLyrics,
                trailingWidth: trailingSize.width,
                onDisplayableChange: onDisplayableChange
            )
            let trailView: NSHostingView<NowPlayingCompactTrailingContainer>
            if let cached = nowPlayingCompactTrailingView, shown == want {
                cached.rootView = trailingRoot
                cached.setFrameSize(trailingSize)
                trailView = cached
            } else {
                let hv = NSHostingView(rootView: trailingRoot)
                hv.frame = CGRect(origin: .zero, size: trailingSize)
                trailView = hv
                nowPlayingCompactTrailingView = hv
            }
            shownNowPlayingCompactLyrics = wantCompactLyrics
            shownNowPlayingCompactTrailingWidth = trailingSize.width
            showPassive(.compact(leading: leadView, trailing: trailView, asymmetric: wantCompactLyrics), primary: .nowPlaying)
        case .expanded?:
            if wantExpandedLyrics {
                let size = LyricsExpandedMetrics.size
                let v = (shown == want && shownNowPlayingExpandedLyrics ? nowPlayingLyricsExpandedView : nil)
                    ?? hosted(NowPlayingLyricsExpanded(model: nowPlaying), size: size)
                nowPlayingLyricsExpandedView = v
                nowPlayingExpandedView = nil
                shownNowPlayingExpandedLyrics = true
                showPassive(.expanded(v, size: size, type: NowPlayingMetrics.expandedType,
                                      adjunct: expandedAdjunctView(beside: .nowPlaying)), primary: .nowPlaying)
            } else {
                let size = CGSize(width: NowPlayingMetrics.expandedWidth, height: NowPlayingMetrics.expandedHeight)
                // Only the adjunct changed: keep the content view so the body stays steady (mitosis / recombination only).
                let v = (shown == want && !shownNowPlayingExpandedLyrics ? nowPlayingExpandedView : nil)
                    ?? hosted(NowPlayingExpanded(model: nowPlaying), size: size)
                nowPlayingExpandedView = v
                nowPlayingLyricsExpandedView = nil
                shownNowPlayingExpandedLyrics = false
                showPassive(.expanded(v, size: size, type: NowPlayingMetrics.expandedType,
                                      adjunct: expandedAdjunctView(beside: .nowPlaying)), primary: .nowPlaying)
            }
        }
        shown = want
    }

    private func schedule() {
        work?.cancel()
        guard let d = [displayController.nearestDeadline, presence.deadline].compactMap({ $0 }).min() else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.displayController.tickAll(now: self.now)
            self.discardStaleReverseRouteCompletions()
            self.presence.tick(now: self.now)
            self.render()
        }
        work = w
        DispatchQueue.main.asyncAfter(deadline: .now() + max(d - now, 0) + 0.01, execute: w)
    }

    @discardableResult
    private func updateSliderHover(inside: Bool, displayID: CGDirectDisplayID, mouseLocation loc: CGPoint) -> Bool {
        if displayID != primaryDisplayID {
            guard let s = secondarySliders[displayID], let win = panels[displayID] else { return false }
            var state = secondarySliderHover[displayID] ?? SliderHoverState(initialMouseLocation: loc)
            let wasOver = state.isCursorOverContent
            var step = SliderHoverUpdate(isCursorOverContent: false, inflated: s.inflated, didInflate: false)
            displayController.updateController(for: displayID) { controller in
                step = state.apply(inside: inside, mouseLocation: loc, model: s, controller: &controller, now: now)
            }
            secondarySliderHover[displayID] = state
            if step.didInflate {
                win.reshape(expanded: SliderMetrics.size(inflated: true, sensorHeight: win.geometry.sensor.height))
            }
            if step.didInflate || step.isCursorOverContent != wasOver {
                schedule()
            }
            return true
        }
        guard let s = slider else { return false }
        var state = sliderHover ?? SliderHoverState(initialMouseLocation: loc)
        let wasOver = state.isCursorOverContent
        var step = SliderHoverUpdate(isCursorOverContent: false, inflated: s.inflated, didInflate: false)
        displayController.updateController(for: primaryDisplayID) { controller in
            step = state.apply(inside: inside, mouseLocation: loc, model: s, controller: &controller, now: now)
        }
        sliderHover = state
        hovering = step.isCursorOverContent
        if step.didInflate {
            panel.reshape(expanded: SliderMetrics.size(inflated: true, sensorHeight: panel.geometry.sensor.height))
        }
        if step.didInflate || step.isCursorOverContent != wasOver {
            schedule()
        }
        return true
    }

    func hover(_ inside: Bool, displayID: CGDirectDisplayID? = nil) {
        let targetID = displayID ?? primaryDisplayID
        let loc = mouseLocation()
        if targetID != primaryDisplayID {
            if !inside, case .focus(targetID, _, _, _)? = pressHold.target { cancelPressHold() }
            if updateSliderHover(inside: inside, displayID: targetID, mouseLocation: loc) { return }
            displayController.updateController(for: targetID) { $0.setHovering(inside, now: now) }
            schedule()
            return
        }
        if !inside {
            cancelPressHold()
            if airDropPress.activeTarget == nil { airDropInteraction.reset() }
        }
        if updateSliderHover(inside: inside, displayID: targetID, mouseLocation: loc) { return }
        hovering = inside
        displayController.updateController(for: targetID) { $0.setHovering(inside, now: now) }
        schedule()
    }

    /// Now Playing pointer: compact click -> expanded. Expanded: artwork tap opens app, timeline scrubs (drag, seek on release),
    /// transport controls highlight on press and send on release, other background release collapses.
    /// Points are in the hosted content view (flipped, origin top-left).
    private func nowPlayingPointer(_ p: CGPoint, _ phase: IslandPanel.DragPhase) {
        switch (shown, phase) {
        case (.nowPlaying(.compact), .ended):
            let wasExpandedControl = nowPlayingPointerStartedOnControl
            nowPlayingPointerStartedOnControl = false
            nowPlaying.cancelScrub()
            nowPlaying.cancelPress()
            guard !wasExpandedControl, isPassiveExpandable(.nowPlaying) else { break }
            if shownNowPlayingCompactLyrics && lyricsEnabled {
                nowPlaying.setShowingLyrics(true)
            } else {
                nowPlaying.setShowingLyrics(false)
            }
            presence.toggleExpanded()
            render()
        case (.nowPlaying(.expanded), .began):
            if nowPlaying.showingLyrics && lyricsEnabled {
                if let btn = LyricsExpandedMetrics.headerButton(at: p) {
                    nowPlaying.setLyricsHeaderPressed(btn)
                    nowPlayingPointerStartedOnControl = true
                } else if let lineIdx = LyricsExpandedMetrics.lineIndex(at: p, lineFrames: nowPlaying.lyricsLineFrames) {
                    nowPlaying.setLyricsPressedLineIndex(lineIdx)
                    nowPlayingPointerStartedOnControl = true
                } else {
                    nowPlayingPointerStartedOnControl = false
                }
            } else if NowPlayingMetrics.timelineHit(p, duration: nowPlaying.info?.duration) {
                nowPlaying.beginScrub(x: p.x)
                nowPlayingPointerStartedOnControl = true
            } else if let cmd = NowPlayingMetrics.control(at: p, isPlaying: nowPlaying.isPlaying) {
                nowPlaying.press(cmd)
                nowPlayingPointerStartedOnControl = true
            } else if lyricsEnabled && LyricsExpandedMetrics.isLyricsToggleHit(p) {
                nowPlaying.setLyricsButtonPressed(true)
                nowPlayingPointerStartedOnControl = true
            } else {
                nowPlayingPointerStartedOnControl = false
            }
        case (.nowPlaying(.expanded), .changed):
            if nowPlaying.showingLyrics && lyricsEnabled {
                if let pressed = nowPlaying.lyricsHeaderPressed, LyricsExpandedMetrics.headerButton(at: p) != pressed {
                    nowPlaying.setLyricsHeaderPressed(nil)
                }
                if let pressedLine = nowPlaying.lyricsPressedLineIndex,
                   LyricsExpandedMetrics.lineIndex(at: p, lineFrames: nowPlaying.lyricsLineFrames) != pressedLine {
                    nowPlaying.setLyricsPressedLineIndex(nil)
                }
            } else if nowPlaying.scrub != nil {
                nowPlaying.moveScrub(x: p.x)
            } else if let pressed = nowPlaying.pressed,
                      NowPlayingMetrics.control(at: p, isPlaying: nowPlaying.isPlaying) != pressed {
                nowPlaying.cancelPress()
            } else if nowPlaying.lyricsButtonPressed && !LyricsExpandedMetrics.isLyricsToggleHit(p) {
                nowPlaying.setLyricsButtonPressed(false)
            }
        case (.nowPlaying(.expanded), .ended):
            let startedOnControl = nowPlayingPointerStartedOnControl
            nowPlayingPointerStartedOnControl = false
            if nowPlaying.showingLyrics && lyricsEnabled {
                if let pressed = nowPlaying.lyricsHeaderPressed {
                    nowPlaying.setLyricsHeaderPressed(nil)
                    if LyricsExpandedMetrics.headerButton(at: p) == pressed {
                        switch pressed {
                        case .playPause:
                            if LockScreenPolicy.allowsAction(.mediaTransport, mode: lockMode),
                               source?.send(.togglePlayPause) != true {
                                log.error("MRMediaRemoteSendCommand failed")
                            }
                        case .back:
                            nowPlaying.suppressCompactLyricsForCurrentTrack()
                            render()
                        case .pin:
                            nowPlaying.toggleLyricsPinned()
                        }
                    }
                    return
                }
                if let pressedLine = nowPlaying.lyricsPressedLineIndex {
                    nowPlaying.setLyricsPressedLineIndex(nil)
                    if LyricsExpandedMetrics.lineIndex(at: p, lineFrames: nowPlaying.lyricsLineFrames) == pressedLine,
                       let doc = nowPlaying.lyricsDocument, doc.kind != .plain,
                       pressedLine >= 0 && pressedLine < doc.lines.count,
                       LockScreenPolicy.allowsAction(.mediaTransport, mode: lockMode) {
                        let target = doc.lines[pressedLine].start
                        if source?.seek(to: target) == true {
                            nowPlaying.applyOptimisticSeek(to: target)
                            nowPlaying.markLyricsTapJump()
                        }
                    }
                    return
                }
                if !startedOnControl {
                    if LyricsExpandedMetrics.isArtworkHit(p) {
                        if LockScreenPolicy.allowsAction(.openApp, mode: lockMode) {
                            openApplication(bundleID: nowPlaying.bundleID)
                            if presence.mode == .expanded && !nowPlaying.lyricsPinned {
                                nowPlaying.setShowingLyrics(false)
                                presence.toggleExpanded()
                                render()
                            }
                        }
                    } else if presence.mode == .expanded {
                        nowPlaying.setShowingLyrics(false)
                        presence.toggleExpanded()
                        render()
                    }
                }
                return
            }
            if nowPlaying.lyricsButtonPressed {
                nowPlaying.setLyricsButtonPressed(false)
                if lyricsEnabled && LyricsExpandedMetrics.isLyricsToggleHit(p) {
                    nowPlaying.setShowingLyrics(true)
                    syncLyricsForCurrentTrack()
                    render()
                }
                return
            }
            if let pressed = nowPlaying.pressed,
               NowPlayingMetrics.control(at: p, isPlaying: nowPlaying.isPlaying) != pressed { nowPlaying.cancelPress() }
            if nowPlaying.scrub != nil {
                nowPlaying.moveScrub(x: p.x)
                guard LockScreenPolicy.allowsAction(.mediaTransport, mode: lockMode),
                      let duration = nowPlaying.info?.duration, let fraction = nowPlaying.scrubValue,
                      source?.seek(to: duration * fraction) == true else {
                    nowPlaying.cancelScrub()
                    return
                }
                _ = nowPlaying.endScrub()
            } else if let cmd = nowPlaying.release() {
                if LockScreenPolicy.allowsAction(.mediaTransport, mode: lockMode), source?.send(cmd) != true {
                    log.error("MRMediaRemoteSendCommand failed")
                }
            } else if !startedOnControl {
                switch NowPlayingMetrics.expandedTapAction(at: p, bundleID: nowPlaying.bundleID, lockMode: lockMode) {
                case let .openApp(bundleID):
                    openApplication(bundleID: bundleID)
                    if presence.mode == .expanded { presence.toggleExpanded(); render() }
                case .collapse:
                    if presence.mode == .expanded { presence.toggleExpanded(); render() }
                case .ignore:
                    break
                }
            }
        case (_, .ended):
            nowPlayingPointerStartedOnControl = false
            nowPlaying.cancelScrub()
            nowPlaying.cancelPress()
        default:
            break
        }
    }

    // MARK: Debug harness (development only; driven by the Darwin notification above)

    private static let debugDir = "/tmp/gg-island-debug"

    /// One command per line: `volume|brightness <0..1>`, `focus`, `np` (fake track playing), `np-pause`, `np-stop`,
    /// `hover 0|1`, `click <x> <y>` (content coordinates, top-left), `drag <x> <y> began|changed|ended`, `wait <s>`, `shot <name>`,
    /// `burst <name> <count> <interval s>`. Screenshots: top 300 pt x 800 pt around the island, whole desktop composited,
    /// written to /tmp/gg-island-debug/<name>.png.
    func runDebugScript() {
        guard let text = try? String(contentsOfFile: Self.debugDir + "/cmd", encoding: .utf8) else { return }
        runDebug(text.split(separator: "\n").map { $0.split(separator: " ").map(String.init) }.filter { !$0.isEmpty })
    }

    private func runDebug(_ lines: [[String]]) {
        guard let c = lines.first else { log.info("debug script done"); return }
        let rest = Array(lines.dropFirst()), arg = { (i: Int) in i < c.count ? c[i] : "" }
        var delay = 0.0
        switch c[0] {
        case "av-status":
            nativeAV.refresh { [weak self] apps in
                guard let self else { return }
                self.avPanel.update(apps)
                var previews: [String] = []
                func inspect(_ view: NSView) {
                    if let preview = view as? AVCameraPreview { previews.append(preview.diagnostic) }
                    if let preview = view as? AVScreenPreview { previews.append(preview.diagnostic) }
                    view.subviews.forEach(inspect)
                }
                if let view = self.avExpandedView { inspect(view) }
                let raw = AVScreenSharingControls.manager.flatMap { AVScreenSharingControls.object($0, "streams") }
                let status = "failure=\(self.nativeAV.failure ?? "none")\napps=\(String(reflecting: apps))\nframes=\(self.avPanel.controlFrames)\npreview=\(previews)\nraw=\(String(describing: raw))\n"
                try? status.write(toFile: "/tmp/gg-island-debug/av-status.txt", atomically: true, encoding: .utf8)
            }
        case "volume", "brightness":
            let v = Double(arg(1)) ?? 0.5
            receive("showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:",
                    [c[0] == "volume" ? 5 : 1, Int(primaryDisplayID), 500, 1000, Int(v * 10000), 10000, 0])
        case "focus":
            receive("activeActivityDidChangeForManager:", ["com.apple.focus.gaming", "Gaming", "rocket.fill", "systemBlueColor"])
        case "focus-off":
            receive("activeActivityDidChangeForManager:", [NSNull()])
        case "charge":   // charge <level> [lpm]: plug-in (not charging -> charging)
            let l = Double(arg(1)) ?? 0.42, lpm = arg(2) == "lpm"
            displayController.updateAllControllers {
                _ = $0.handle(.power(level: l, isCharging: false, lowPowerMode: lpm), now: now)
                _ = $0.handle(.power(level: l, isCharging: true, lowPowerMode: lpm), now: now)
            }
            render()
        case "lowbat": receive("showLowBattery:", [Double(arg(1)) ?? 0.1])
        case "accessory": receive("showAccessory:text:batteryLevel:", ["Magic Mouse", "Connected", Double(arg(1)) ?? 0.15])
        case "airpods": receive("showSmartRoutingConnected:batteryLevel:", ["AirPods Pro", Double(arg(1)) ?? 0.8])
        case "airdrop":   // airdrop <fraction> <count> | airdrop done <count> | airdrop stop
            airDropChanged(arg(1) == "stop" ? nil
                           : AirDropProgress(fraction: arg(1) == "done" ? 1 : Double(arg(1)) ?? 0.3, itemCount: Int(arg(2)) ?? 1, isFinished: arg(1) == "done"))
        case "media":   // media screen,camera,mic (any subset, in rank order) | media off
            let kinds: [String: MediaActivity] = ["screen": .screenRecording, "camera": .av(.camera), "mic": .av(.mic)]
            let list = arg(1).split(separator: ",").compactMap { kinds[String($0)] }
            let dots: [MediaActivity: PrivacyIndicatorKind] = [.screenRecording: .screenRecording,
                                                               .av(.camera): .camera, .av(.mic): .microphone]
            panel.setPrivacyIndicators(Set(list.compactMap { dots[$0] }))
            mediaChanged(list)
        case "np", "np-pause", "np-stop":
            let playing = c[0] == "np"
            let wasInactive = presence.mode == nil
            let info = c[0] == "np-stop" ? nil
                : NowPlayingInfo(title: "Midnight City", artist: "M83", duration: 243, elapsed: 61, rate: playing ? 1 : 0,
                                 timestamp: Date(), artwork: nil)
            nowPlaying.update(.init(info: info, isPlaying: playing, bundleID: "com.apple.Music"))
            presence.update(hasTrack: info != nil, isPlaying: playing, now: now)
            if presence.mode == nil { nowPlayingArrivalOrder = nil }
            else if wasInactive || nowPlayingArrivalOrder == nil { nowPlayingArrivalOrder = nextArrival() }
            syncLyricsForCurrentTrack()
            updateCompactLyricsContentFlag()
            render()
        case "np-art":   // np-art <n>: fake track playing with generated artwork n (a different n flips it)
            let wasInactive = presence.mode == nil
            let info = NowPlayingInfo(title: "Midnight City", artist: "M83", duration: 243, elapsed: 61, rate: 1, timestamp: Date(),
                                      artwork: Self.testArtwork(Int(arg(1)) ?? 1))
            nowPlaying.update(.init(info: info, isPlaying: true, bundleID: "com.apple.Music"))
            presence.update(hasTrack: true, isPlaying: true, now: now)
            if wasInactive || nowPlayingArrivalOrder == nil { nowPlayingArrivalOrder = nextArrival() }
            syncLyricsForCurrentTrack()
            updateCompactLyricsContentFlag()
            render()
        case "timer":   // timer <remaining_s> [duration_s] [running|paused|firing] [title]
            let rem = Double(arg(1)) ?? 300
            let dur = Double(arg(2)) ?? max(rem, 300)
            let phaseStr = arg(3)
            let phase: TimerPhase = phaseStr == "paused" ? .paused : (phaseStr == "firing" ? .firing : .running)
            let title = arg(4).isEmpty ? "Timer" : arg(4)
            timerClient?.setDebugTimer(duration: dur, remaining: rem, phase: phase, title: title)
        case "timer-stop":
            timerClient?.clearDebugTimer()
        case "stopwatch":   // stopwatch <elapsed_s> [running|paused] [lap1,lap2,...]
            let elapsed = Double(arg(1)) ?? 14.5
            let phase: StopwatchPhase = arg(2) == "paused" ? .paused : .running
            let laps = arg(3).isEmpty ? [] : arg(3).split(separator: ",").compactMap { Double($0) }
            stopwatchClient?.setDebugStopwatch(elapsed: elapsed, laps: laps, phase: phase)
        case "stopwatch-stop":
            stopwatchClient?.clearDebugStopwatch()
        case "lock":   // lock unlocked|locked|blackshield|screenoff|clear
            switch arg(1) {
            case "locked", "1": lockObserver?.setDebugOverride(.lockedLogin)
            case "blackshield": lockObserver?.setDebugOverride(.blackshield)
            case "screenoff": lockObserver?.setDebugOverride(.screenOff)
            case "unlocked", "0": lockObserver?.setDebugOverride(.unlocked)
            default: lockObserver?.setDebugOverride(nil)
            }
        case "expose":
            updateMissionControl(arg(1) == "1")
        case "hover": hover(arg(1) == "1")
        case "pointer":
            pointerMove(c.count >= 3 ? CGPoint(x: Double(arg(1)) ?? 0, y: Double(arg(2)) ?? 0) : nil)
        case "click":
            let pt = CGPoint(x: Double(arg(1)) ?? 0, y: Double(arg(2)) ?? 0)
            directDrag(windowPoint: pt, contentPoint: pt, phase: .began, timestamp: now)
            directDrag(windowPoint: pt, contentPoint: pt, phase: .ended, timestamp: now)
        case "drag":   // drag <x> <y> began|changed|ended
            let pt = CGPoint(x: Double(arg(1)) ?? 0, y: Double(arg(2)) ?? 0)
            let phase: IslandPanel.DragPhase = arg(3) == "began" ? .began : arg(3) == "ended" ? .ended : .changed
            directDrag(windowPoint: pt, contentPoint: pt, phase: phase, timestamp: now)
        case "wait": delay = Double(arg(1)) ?? 0.5
        case "shot": debugShot(arg(1), height: Double(arg(2)) ?? 300)
        case "burst":
            // Captured off the main thread so the main-thread animator keeps its frame rate; PNGs are written after the
            // burst, with capture times (ms from the first frame) in <name>-times.txt.
            let n = Int(arg(2)) ?? 10, dt = Double(arg(3)) ?? 0.033, name = arg(1), rect = debugRect()
            DispatchQueue.global(qos: .userInitiated).async {
                let t0 = CACurrentMediaTime()
                var frames: [(CGImage, Double)] = []
                for i in 0..<n {
                    if let img = Self.capture(rect) { frames.append((img, (CACurrentMediaTime() - t0) * 1000)) }
                    let next = t0 + Double(i + 1) * dt - CACurrentMediaTime()
                    if next > 0 { Thread.sleep(forTimeInterval: next) }
                }
                for (i, f) in frames.enumerated() { Self.write(f.0, String(format: "%@-%02d", name, i)) }
                try? frames.map { String(format: "%.0f", $0.1) }.joined(separator: " ")
                    .write(toFile: "\(Self.debugDir)/\(name)-times.txt", atomically: true, encoding: .utf8)
            }
            delay = Double(n) * dt + 0.05
        default: log.error("debug: unknown command \(c[0], privacy: .public)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self.runDebug(rest) }
    }

    private func debugRect() -> CGRect {
        let screen = panel.screen ?? NSScreen.main
        return CGRect(x: (screen?.frame.midX ?? 960) - 400, y: 0, width: 800, height: 300)   // global, origin top-left
    }

    /// Solid artwork with a white corner mark (shows the flip direction): odd n red, even n blue.
    private static func testArtwork(_ n: Int) -> Data? {
        let side: CGFloat = 300, img = NSImage(size: NSSize(width: side, height: side))
        img.lockFocus()
        (n % 2 == 1 ? NSColor.systemRed : NSColor.systemBlue).setFill()
        NSRect(x: 0, y: 0, width: side, height: side).fill()
        NSColor.white.setFill()
        NSRect(x: 20, y: 200, width: 80, height: 80).fill()
        img.unlockFocus()
        return img.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }
    }

    private func debugShot(_ name: String, height: Double = 300) {
        var rect = debugRect()
        rect.size.height = min(600, max(300, height))
        guard let img = Self.capture(rect) else { log.error("debug shot failed"); return }
        Self.write(img, name)
    }

    private static func capture(_ rect: CGRect) -> CGImage? {
        typealias Fn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        // CGWindowListCreateImage is hidden from the 26 SDK. Options: on-screen only (1), null window, best resolution (8).
        guard let fn = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage").map({ unsafeBitCast($0, to: Fn.self) })
        else { return nil }
        return fn(rect, 1, 0, 8)?.takeRetainedValue()
    }

    private static func write(_ img: CGImage, _ name: String) {
        let url = URL(fileURLWithPath: "\(debugDir)/\(name).png")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: url)
    }

    /// Converts a top-left-origin point in `src` into top-left-origin coordinates in `dst`, handling mixed flipped
    /// (NSHostingView) and unflipped (LayerHostView) views.
    private func convertTopLeft(_ p: CGPoint, from src: NSView, to dst: NSView) -> CGPoint {
        let srcPt = src.isFlipped ? p : CGPoint(x: p.x, y: src.bounds.height - p.y)
        let dstPt = dst.convert(srcPt, from: src)
        return dst.isFlipped ? dstPt : CGPoint(x: dstPt.x, y: dst.bounds.height - dstPt.y)
    }

    private func splitHit(at p: CGPoint) -> (onAdjunct: Bool, point: CGPoint)? {
        guard case .split = shown, let sv = splitViews else { return nil }
        let adjunctPoint = convertTopLeft(p, from: sv.primary, to: sv.adjunct)
        return panel.containsAdjunct(contentPoint: p) ? (true, adjunctPoint) : (false, p)
    }

    private func expandedAdjunct(at p: CGPoint?) -> Passive? {
        guard currentSwipeZoneAndPrimary.0 == .expanded, let p, panel.containsAdjunct(contentPoint: p) else { return nil }
        return shownExpandedAdjunct
    }

    private func clientTarget(at p: CGPoint) -> (id: String, variant: ActivityVariant, point: CGPoint)? {
        switch shown {
        case let .clientExpanded(id):
            return (id, .expanded, p)
        case let .clientMinimal(id):
            return (id, .minimal, p)
        case let .client(id):
            if let views = clientCompactViews, let t = views.trailing {
                let tp = convertTopLeft(p, from: views.leading, to: t)
                if t.bounds.contains(tp) { return (id, .compactTrailing, tp) }
            }
            return (id, .compactLeading, p)
        case let .split(primary, adjunct):
            let hit = splitHit(at: p)
            let onAdjunct = hit?.onAdjunct ?? false
            if onAdjunct, case let .client(id) = adjunct {
                return (id, .minimal, hit?.point ?? p)
            }
            if !onAdjunct, case let .client(id) = primary {
                return (id, .minimal, p)
            }
            return nil
        default:
            return nil
        }
    }

    private func pointerMove(_ p: CGPoint?) {
        if let p {
            _ = updateSliderHover(inside: true, displayID: primaryDisplayID, mouseLocation: mouseLocation())
            if case .mediaExpanded(.av) = shown {
                let hovered = avPanel.controlFrames[.details]?.contains(p) == true
                if avPanel.previewHovered != hovered { avPanel.previewHovered = hovered }
            }
        } else if case .mediaExpanded(.av) = shown, avPanel.previewHovered {
            avPanel.previewHovered = false
        }
        guard let p, let target = clientTarget(at: p) else {
            if let prev = lastHoveredClient {
                activities.reportPointer(activityID: prev.id, variant: prev.variant, phase: .hoverExit, point: .zero)
                lastHoveredClient = nil
            }
            return
        }
        if let prev = lastHoveredClient, prev.id != target.id || prev.variant != target.variant {
            activities.reportPointer(activityID: prev.id, variant: prev.variant, phase: .hoverExit, point: .zero)
        }
        lastHoveredClient = (target.id, target.variant)
        activities.reportPointer(activityID: target.id, variant: target.variant, phase: .hoverMove, point: target.point)
    }

    private func scroll(_ p: CGPoint, dx: CGFloat, dy: CGFloat) {
        if case .nowPlaying(.expanded) = shown, nowPlaying.showingLyrics, lyricsEnabled,
           LyricsExpandedMetrics.viewportFrame.contains(p) {
            nowPlaying.applyLyricsScroll(deltaY: dy)
            return
        }
        if case .mediaExpanded(.av) = shown, let view = avExpandedView {
            func scrollView(_ node: NSView) -> NSScrollView? {
                if let scroll = node as? NSScrollView { return scroll }
                return node.subviews.lazy.compactMap(scrollView).first
            }
            if let scroll = scrollView(view), let document = scroll.documentView {
                let maxX = max(0, document.bounds.width - scroll.contentView.bounds.width)
                let x = min(maxX, max(0, scroll.contentView.bounds.minX + (dx == 0 ? dy : dx)))
                scroll.contentView.scroll(to: CGPoint(x: x, y: 0))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            return
        }
        guard let target = clientTarget(at: p) else { return }
        activities.reportScroll(activityID: target.id, variant: target.variant, point: target.point,
                                deltaX: Double(dx), deltaY: Double(dy))
    }

    private var currentSwipeZoneAndPrimary: (SwipeZone, Passive?) {
        switch shown {
        case .none: return (.inert, nil)
        case .nowPlaying(.compact): return (.compact, .nowPlaying)
        case .airDrop: return (.compact, .airDrop)
        case .media(let m): return (.compact, .media(m))
        case .client(let id): return (.compact, .client(id))
        case .clientMinimal(let id): return (.compact, .client(id))
        case .split(let p, _): return (.split, p)
        case .nowPlaying(.expanded): return (.expanded, .nowPlaying)
        case .airDropExpanded, .airDropAsk, .airDropReady, .airDropCancelledFailed: return (.expanded, .airDrop)
        case .mediaExpanded(let m): return (.expanded, .media(m))
        case .clientExpanded(let id): return (.expanded, .client(id))
        case .momentary: return (.momentary, nil)
        }
    }

    private func airDropExpandedRingHit(at p: CGPoint) -> Int? {
        guard case .airDropExpanded = shown, let view = airDropExpandedView else { return nil }
        let rowCount = max(airDrop?.transfers.count ?? 1, 1)
        let isRTL = NSApp.userInterfaceLayoutDirection == .rightToLeft
        return AirDropMetrics.expandedRingIndex(
            at: p,
            in: view.frame.size,
            rowCount: rowCount,
            contentHeight: airDropExpandedContentHeight,
            isRTL: isRTL
        )
    }

    private func airDropCanCancel(at index: Int) -> Bool {
        guard LockScreenPolicy.allowsAction(.openFile, mode: lockMode), let a = airDrop else { return false }
        if a.transfers.count > 1 {
            guard index >= 0 && index < a.transfers.count else { return false }
            let row = a.transfers[index]
            return !row.isFinished && row.terminalState == nil
        }
        return !a.isFinished && a.terminalState == nil
    }

    private func airDropReadyButtonHit(at p: CGPoint) -> AirDropReadyButton? {
        guard case .airDropReady = shown else { return nil }
        let isRTL = NSApp.userInterfaceLayoutDirection == .rightToLeft
        let frames = AirDropMetrics.readyButtonFrames(
            in: airDropReadySize,
            hasShowInFinder: true,
            language: BannerMetrics.language,
            isRTL: isRTL
        )
        if frames.showInFinder?.contains(p) == true { return .showInFinder }
        if frames.open.contains(p) { return .open }
        return nil
    }

    private func airDropAskButtonHit(at p: CGPoint) -> AirDropAskButton? {
        guard case .airDropAsk = shown, let req = airDrop?.askRequest else { return nil }
        let isRTL = NSApp.userInterfaceLayoutDirection == .rightToLeft
        let declineText = req.declineAction.title.isEmpty ? AirDropMetrics.declineTitle(language: BannerMetrics.language) : req.declineAction.title
        let acceptTitles = req.acceptActions.map(\.title)
        return AirDropMetrics.askButton(
            at: p,
            in: airDropAskSize,
            declineTitle: declineText,
            acceptTitles: acceptTitles,
            language: BannerMetrics.language,
            isRTL: isRTL
        )
    }

    private func isInteractiveControlHit(at p: CGPoint?) -> Bool {
        if slider != nil { return true }
        guard let p else { return false }
        switch shown {
        case .airDropExpanded:
            return airDropExpandedRingHit(at: p) != nil
        case .airDropAsk:
            return airDropAskButtonHit(at: p) != nil
        case .airDropReady:
            return airDropReadyButtonHit(at: p) != nil
        case .mediaExpanded(.screenRecording):
            guard let view = recordingExpandedView else { return false }
            return ScreenRecordingMetrics.stopButtonFrame(in: view.frame.size).contains(p)
        case .mediaExpanded(.av): return avPanel.hit(p) != nil
        case .nowPlaying(.expanded):
            if nowPlaying.showingLyrics && lyricsEnabled {
                return LyricsExpandedMetrics.headerButton(at: p) != nil
                    || LyricsExpandedMetrics.isArtworkHit(p)
                    || LyricsExpandedMetrics.lineIndex(at: p, lineFrames: nowPlaying.lyricsLineFrames) != nil
            }
            return NowPlayingMetrics.timelineHit(p, duration: nowPlaying.info?.duration)
                || NowPlayingMetrics.control(at: p, isPlaying: nowPlaying.isPlaying) != nil
                || (lyricsEnabled && LyricsExpandedMetrics.isLyricsToggleHit(p))
        case .clientExpanded(let id):
            return clientActivity(for: .client(id))?.interactiveRects[.expanded].map {
                !shouldCollapseExpandedClient(at: p, interactiveRects: $0)
            } ?? false
        default:
            return false
        }
    }

    private var isPassiveExpandedShown: Bool {
        switch shown {
        case .nowPlaying(.expanded), .airDropExpanded, .mediaExpanded, .clientExpanded: return true
        default: return false
        }
    }

    private var anyFocusExpanded: Bool {
        panels.keys.contains { id in
            guard let c = displayController.controller(for: id), case .focus? = c.presentation else { return false }
            return c.focusExpanded
        }
    }

    private var anyBannerExpanded: Bool {
        panels.keys.contains { id in
            displayController.controller(for: id)?.isBannerExpanded == true
        }
    }

    private func isPassiveExpandable(_ element: Passive) -> Bool {
        let act = clientActivity(for: element)
        return passiveClickAction(element: element, activity: act, isLocal: act.map { isLocalClient($0.id) } ?? false,
                                  lockMode: lockMode) == .expand
    }

    private func swipeContext(at contentPoint: CGPoint?) -> SwipeContext<Passive> {
        let (zone, primary) = currentSwipeZoneAndPrimary
        let onAdjunct: Bool
        let target: Passive?
        if case let .split(p, a) = shown {
            onAdjunct = contentPoint.flatMap { splitHit(at: $0)?.onAdjunct } ?? false
            target = splitExpansionTarget(onAdjunct: onAdjunct, primary: p, adjunct: a)
        } else if let adjunct = expandedAdjunct(at: contentPoint) {
            onAdjunct = true
            target = adjunct
        } else {
            onAdjunct = false
            target = primary
        }
        return SwipeContext(zone: zone, primary: target, isInteractiveControlHit: isInteractiveControlHit(at: contentPoint),
                            eligibleRaw: Set(rawPassiveElements), lockEligible: Set(lockEligiblePassiveElements),
                            isRTL: NSApp.userInterfaceLayoutDirection == .rightToLeft,
                            isPointInsideTarget: contentPoint != nil,
                            isAdjunctTarget: onAdjunct)
    }

    private func pressHoldTarget(at p: CGPoint?) -> PressHoldTarget? {
        if let target = expandedAdjunct(at: p) {
            return isPassiveExpandable(target) ? .passive(target, throughInert: true) : nil
        }
        if isInteractiveControlHit(at: p) { return nil }
        switch shown {
        case .airDrop where airDrop?.isFinished == false:
            return isPassiveExpandable(.airDrop) ? .passive(.airDrop, throughInert: false) : nil
        case let .media(m):
            return isPassiveExpandable(.media(m)) ? .passive(.media(m), throughInert: false) : nil
        case .nowPlaying(.compact):
            return isPassiveExpandable(.nowPlaying) ? .passive(.nowPlaying, throughInert: false) : nil
        case let .client(id), let .clientMinimal(id):
            return isPassiveExpandable(.client(id)) ? .passive(.client(id), throughInert: false) : nil
        case let .split(primary, adjunct):
            let onAdjunct = p.flatMap { splitHit(at: $0)?.onAdjunct } ?? false
            guard let target = splitExpansionTarget(onAdjunct: onAdjunct, primary: primary, adjunct: adjunct),
                  isPassiveExpandable(target) else { return nil }
            return .passive(target, throughInert: onAdjunct)
        default:
            return nil
        }
    }

    private func cancelPressHoldTimerOnly() {
        pressHoldWork?.cancel()
        pressHoldWork = nil
    }

    private func cancelPressHold() {
        cancelPressHoldTimerOnly()
        pressHold.cancel()
    }

    private func armPressHold(_ target: PressHoldTarget?, at windowPoint: CGPoint) {
        cancelPressHoldTimerOnly()
        guard let generation = pressHold.begin(target: target, at: windowPoint) else { return }
        let workItem = DispatchWorkItem { [weak self] in
            self?.firePressHold(generation: generation)
        }
        pressHoldWork = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + Springs.longPressDuration, execute: workItem)
    }

    private func firePressHold(generation: UInt64) {
        pressHoldWork = nil
        guard let target = pressHold.fire(generation: generation) else { return }
        switch target {
        case let .focus(displayID, activity, isOn, revision):
            guard !lockMode.shouldHideIsland, focusControls.revision == revision,
                  let c = displayController.controller(for: displayID), !c.focusExpanded,
                  case let .focus(currentActivity, currentIsOn)? = c.presentation,
                  currentActivity == activity, currentIsOn == isOn else {
                pressHold.cancel()
                return
            }
            pendingResponseScale = Springs.longPressExpansionResponseScale
            focusPointers.removeValue(forKey: displayID)
            displayController.updateController(for: displayID) { _ = $0.toggleFocusExpansion(now: now) }
            render()
        case let .passive(element, throughInert):
            guard isPassiveExpandable(element) else { pressHold.cancel(); return }
            let stillMatches: Bool
            switch (shown, element) {
            case (.airDrop, .airDrop): stillMatches = airDrop?.isFinished == false
            case let (.media(m), .media(m2)): stillMatches = m == m2
            case (.nowPlaying(.compact), .nowPlaying): stillMatches = true
            case let (.client(id), .client(id2)), let (.clientMinimal(id), .client(id2)): stillMatches = id == id2
            case let (.split(p, a), e): stillMatches = e == (throughInert ? a : p)
            default: stillMatches = throughInert && currentSwipeZoneAndPrimary.0 == .expanded
                && shownExpandedAdjunct == element && shownExpandedAdjunctView != nil && !panel.isContentCovered
            }
            guard stillMatches else { pressHold.cancel(); return }
            swipe.cancelDirect()
            pendingResponseScale = Springs.longPressExpansionResponseScale
            expandPassive(element, throughInert: throughInert)
        }
    }

    private func expandPassive(_ element: Passive, throughInert: Bool) {
        if throughInert {
            airDropExpanded = false
            mediaExpanded = nil
            clientExpanded = nil
            if presence.mode == .expanded && element != .nowPlaying {
                clearExpandedNowPlayingLyricsState()
                presence.toggleExpanded()
            }
        }
        switch element {
        case .airDrop: airDropExpanded = true
        case let .media(m): mediaExpanded = m
        case let .client(id): clientExpanded = id
        case .nowPlaying:
            if presence.mode == .compact {
                if case .nowPlaying(.compact) = shown, shownNowPlayingCompactLyrics, lyricsEnabled {
                    nowPlaying.setShowingLyrics(true)
                } else {
                    nowPlaying.setShowingLyrics(false)
                }
                presence.toggleExpanded()
            }
        }
        if throughInert {
            pendingThrough = true
            lastPrimary = element
        }
        render()
    }

    private func removeCampoPullUpMonitor() {
        if let m = campoPullUpGlobalMonitor { NSEvent.removeMonitor(m); campoPullUpGlobalMonitor = nil }
        campoPullUp.reset()
    }

    private func syncCampoPullUpMonitor() {
        guard !activeCampoPillFrames.isEmpty else {
            removeCampoPullUpMonitor()
            return
        }
        guard campoPullUpGlobalMonitor == nil else { return }
        campoPullUpGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self else { return }
            let screenPt = NSEvent.mouseLocation
            switch event.type {
            case .leftMouseDown:
                if self.lockMode == .unlocked,
                   let display = self.activeCampoPillFrames.first(where: { $0.value.contains(screenPt) })?.key,
                   let request = self.spotlightCampoHost?.router.hideRequest(displayID: display) {
                    self.pullUpRequest = request
                    self.campoPullUp.begin(at: screenPt, mode: .hide, timestamp: event.timestamp)
                } else {
                    self.campoPullUp.reset()
                }
            case .leftMouseDragged:
                guard self.lockMode == .unlocked else { self.campoPullUp.reset(); return }
                if self.campoPullUp.update(to: screenPt, timestamp: event.timestamp) == .hide {
                    if let request = self.pullUpRequest {
                        self.spotlightCampoHost?.requestVisibility(request, pullSpeed: self.campoPullUp.pullSpeed)
                    }
                    self.campoPullUp.reset()
                }
            case .leftMouseUp:
                self.campoPullUp.reset()
            default:
                break
            }
        }
    }

    private func removeOutsideClickMonitors() {
        if let m = outsideClickLocalMonitor { NSEvent.removeMonitor(m); outsideClickLocalMonitor = nil }
        if let m = outsideClickGlobalMonitor { NSEvent.removeMonitor(m); outsideClickGlobalMonitor = nil }
    }

    private func syncOutsideClickMonitors() {
        let shouldArm = !lockMode.shouldHideIsland && !panel.isContentCovered && !inExpose
            && OutsideClickDismissal.shouldArm(isPassiveOrLiveExpanded: isPassiveExpandedShown,
                                               isFocusExpanded: anyFocusExpanded,
                                               isBannerExpanded: anyBannerExpanded)
        guard shouldArm else { removeOutsideClickMonitors(); return }
        guard outsideClickLocalMonitor == nil, outsideClickGlobalMonitor == nil else { return }
        outsideClickLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            if let win = event.window,
               self.panels.values.contains(where: { $0 === win && $0.containsHit(windowPoint: event.locationInWindow) }) {
                return event
            }
            self.collapseExpandedOnOutsideClick()
            return event
        }
        outsideClickGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self else { return }
            let screenPt = NSEvent.mouseLocation
            if self.panels.values.contains(where: { $0.containsHit(screenPoint: screenPt) }) { return }
            // AppKit delivers global monitors on main. Do not dismiss a replacement on a later turn.
            self.collapseExpandedOnOutsideClick()
        }
    }

    private func collapseExpandedOnOutsideClick() {
        cancelPressHold()
        swipe.cancelDirect()
        activities.cancelPointer()
        nowPlayingPointerStartedOnControl = false
        nowPlaying.cancelScrub()
        nowPlaying.cancelPress()
        cancelAirDropPress()
        var changed = false
        if airDropExpanded { airDropExpanded = false; changed = true }
        if mediaExpanded != nil { mediaExpanded = nil; changed = true }
        if clientExpanded != nil { clientExpanded = nil; changed = true }
        if presence.mode == .expanded {
            if !(nowPlaying.showingLyrics && nowPlaying.lyricsPinned && lyricsEnabled) {
                nowPlaying.setShowingLyrics(false)
                presence.toggleExpanded()
                changed = true
            }
        }
        for id in panels.keys {
            if let c = displayController.controller(for: id), c.focusExpanded, case .focus? = c.presentation {
                displayController.updateController(for: id) { _ = $0.toggleFocusExpansion(now: now) }
                focusPointers.removeValue(forKey: id)
                changed = true
            }
            if let c = displayController.controller(for: id), c.isBannerExpanded {
                displayController.updateController(for: id) { _ = $0.toggleBannerExpansion(now: now) }
                bannerPointers.removeValue(forKey: id)
                changed = true
            }
        }
        if changed { render() }
    }

    private func handleFocusDirectDrag(windowPoint: CGPoint, contentPoint: CGPoint?, phase: IslandPanel.DragPhase,
                                       displayID: CGDirectDisplayID) -> Bool {
        guard let controller = displayController.controller(for: displayID),
              case let .focus(activity, isOn)? = controller.presentation else {
            focusPointers.removeValue(forKey: displayID)
            return false
        }
        switch phase {
        case .began:
            if !controller.focusExpanded {
                armPressHold(.focus(displayID, activity, isOn, focusControls.revision), at: windowPoint)
            }
        case .changed:
            let inside = panels[displayID]?.containsHit(windowPoint: windowPoint) ?? false
            pressHold.updateMove(to: windowPoint, inside: inside)
            if pressHold.target == nil { cancelPressHoldTimerOnly() }
            if pressHold.hasFired { return true }
        case .ended:
            cancelPressHoldTimerOnly()
            if pressHold.end() {
                focusPointers.removeValue(forKey: displayID)
                return true
            }
        }
        return focusPointer(contentPoint, phase: phase, displayID: displayID)
    }

    private func focusPointer(_ point: CGPoint?, phase: IslandPanel.DragPhase, displayID: CGDirectDisplayID) -> Bool {
        guard let controller = displayController.controller(for: displayID),
              case let .focus(activity, isOn)? = controller.presentation else {
            focusPointers.removeValue(forKey: displayID)
            return false
        }
        guard !lockMode.shouldHideIsland, let point, panels[displayID] != nil,
              !controller.focusExpanded || focusExpandedSizes[displayID] != nil else {
            focusPointers.removeValue(forKey: displayID)
            return true
        }
        let size = focusExpandedSizes[displayID] ?? .zero
        let button = FocusExpandedMetrics.buttonFrame(in: size, isRTL: NSApp.userInterfaceLayoutDirection == .rightToLeft)
        let result = focusPointers[displayID, default: FocusPointerState()].handle(
            phase: phase, point: point, activity: activity, isOn: isOn, expanded: controller.focusExpanded,
            revision: focusControls.revision, buttonFrame: button)
        switch result {
        case .expand, .collapse:
            displayController.updateController(for: displayID) { _ = $0.toggleFocusExpansion(now: now) }
            render()
        case .toggle:
            _ = focusControls.toggle(activity: activity, isOn: isOn, mode: lockMode)
        case .none: break
        }
        return true
    }

    private func triggerReverseRouteAction(displayID: CGDirectDisplayID) {
        var token: UInt64?
        displayController.updateController(for: displayID) { token = $0.consumeReverseRouteCompletion() }
        guard let token else { return }
        clearBannerPresentation(displayID: displayID)
        render()
        if token != 0 { _ = ggInvokeReverseRouteCompletion(token) }
    }

    private func isReverseRouteButtonHit(at contentPoint: CGPoint, info: SmartRoutingInfo,
                                         expanded: Bool, displayID: CGDirectDisplayID) -> Bool {
        guard info.event == .reverseRoute else { return false }
        let isRTL = NSApp.userInterfaceLayoutDirection == .rightToLeft
        if expanded {
            guard let size = bannerExpandedSizes[displayID] else { return false }
            return BannerMetrics.reverseRouteExpandedButtonFrame(in: size, isRTL: isRTL).contains(contentPoint)
        }
        guard let views = bannerCompactViews[displayID], let trailing = views.trailing else { return false }
        let tp = convertTopLeft(contentPoint, from: views.leading, to: trailing)
        return BannerMetrics.reverseRouteCompactButtonFrame(in: trailing.bounds.size, isRTL: isRTL).contains(tp)
    }

    private func handleBannerDirectDrag(contentPoint: CGPoint?, phase: IslandPanel.DragPhase,
                                        displayID: CGDirectDisplayID) -> Bool {
        guard let controller = displayController.controller(for: displayID),
              let pres = controller.presentation else {
            bannerPointers.removeValue(forKey: displayID)
            return false
        }
        let smartRoutingInfo: SmartRoutingInfo?
        switch pres {
        case .listeningMode, .accessory:
            smartRoutingInfo = nil
        case let .smartRouting(info):
            smartRoutingInfo = info
        default:
            bannerPointers.removeValue(forKey: displayID)
            return false
        }
        guard !lockMode.shouldHideIsland, let point = contentPoint, panels[displayID] != nil else {
            bannerPointers.removeValue(forKey: displayID)
            return true
        }
        let expanded = controller.isBannerExpanded
        let onButton = smartRoutingInfo.map {
            isReverseRouteButtonHit(at: point, info: $0, expanded: expanded, displayID: displayID)
        } ?? false
        let outcome = bannerPointers[displayID, default: BannerPointerState()].handle(
            phase: phase, point: point, expanded: expanded, onReverseRouteButton: onButton
        )
        switch outcome {
        case .expand, .collapse:
            displayController.updateController(for: displayID) { _ = $0.toggleBannerExpansion(now: now) }
            render()
        case .reverseRoute:
            triggerReverseRouteAction(displayID: displayID)
        case .none:
            break
        }
        return true
    }

    private func directDrag(windowPoint: CGPoint, contentPoint: CGPoint?, phase: IslandPanel.DragPhase, timestamp: TimeInterval) {
        if handleFocusDirectDrag(windowPoint: windowPoint, contentPoint: contentPoint, phase: phase, displayID: primaryDisplayID) { return }
        if handleBannerDirectDrag(contentPoint: contentPoint, phase: phase, displayID: primaryDisplayID) { return }
        // macOS 27.3 WindowManager.CampoSystemGesture (.show) + CenterHUDPrimaryTakeover:
        // allow downward pull (>= 28 pt, vertically dominant) on Dynamic Island even when a Live Activity is active,
        // while keeping click and long-press on idle/inert Island as no-op and preserving interactive controls.
        let campoIdleOnPrimary = spotlightCampoHost?.router.state(for: UInt32(primaryDisplayID)) ?? .idle == .idle
        switch phase {
        case .began:
            if lockMode == .unlocked, campoIdleOnPrimary, !isInteractiveControlHit(at: contentPoint) {
                campoPullDown.begin(at: windowPoint, mode: .show, timestamp: timestamp)
            } else {
                campoPullDown.reset()
            }
        case .changed:
            if campoPullDown.triggered { return }
            if lockMode == .unlocked, !pressHold.hasFired, campoPullDown.update(to: windowPoint, timestamp: timestamp) == .show {
                cancelPressHold()
                swipe.cancelDirect()
                panel.cancelPan()
                if campoIdleOnPrimary, let request = SpotlightVisibilityRequest(displayID: primaryDisplayID) {
                    spotlightCampoHost?.requestVisibility(request, pullSpeed: campoPullDown.pullSpeed)
                }
                return
            }
        case .ended:
            if campoPullDown.end() {
                cancelPressHold()
                swipe.cancelDirect()
                return
            }
        }
        switch phase {
        case .began:
            armPressHold(pressHoldTarget(at: contentPoint), at: windowPoint)
        case .changed:
            pressHold.updateMove(to: windowPoint, inside: panel.containsHit(windowPoint: windowPoint))
            if pressHold.target == nil { cancelPressHoldTimerOnly() }
            if pressHold.hasFired {
                campoPullDown.reset()
                return
            }
        case .ended:
            cancelPressHoldTimerOnly()
            if pressHold.end() {
                swipe.cancelDirect()
                return
            }
        }
        let p: SwipeInteractionState<Passive>.Phase = phase == .began ? .began : (phase == .changed ? .changed : .ended)
        let outcome = swipe.handleDirect(phase: p, pointX: Double(windowPoint.x), pointY: Double(windowPoint.y),
                                         timestamp: timestamp, context: swipeContext(at: panel.containsHit(windowPoint: windowPoint) ? contentPoint : nil))
        switch outcome {
        case .interactive:
            campoPullDown.reset()
            if let cp = contentPoint {
                drag(cp, phase)
            } else if airDropPress.activeTarget != nil {
                if phase == .ended { cancelAirDropPress() }
                else { airDropInteraction.reset() }
            }
        case .tap:
            if let cp = contentPoint {
                let before = shown
                drag(cp, .began)
                if shown == before { drag(cp, .ended) }
            }
        case .panning(let t):
            campoPullDown.reset()
            panel.setPan(translation: t, onAdjunct: swipe.activePanOnAdjunct,
                         pointerY: swipe.activePanStartY.map { CGFloat($0) })
        case .cancelPan: panel.cancelPan()
        case .hide, .reveal: render()
        case .none: break
        }
    }

    private func scrollGesture(windowPoint: CGPoint, contentPoint: CGPoint?, phase: NSEvent.Phase,
                               momentumPhase: NSEvent.Phase, dx: CGFloat, dy: CGFloat, inverted: Bool,
                               timestamp: TimeInterval) {
        if momentumPhase == [] {
            let isBegan = phase == .began || phase == .mayBegin
            if phase == .cancelled {
                swipe.cancelScroll()
                scrollPanStartY = nil
                panel.cancelPan()
                return
            }
            let isEnded = phase == .ended
            let isChanged = phase == .changed
            if isBegan { scrollPanStartY = windowPoint.y }
            defer { if isEnded { scrollPanStartY = nil } }
            if isBegan || isChanged || isEnded {
                let outcome = swipe.handleScroll(isBegan: isBegan, isChanged: isChanged, isEnded: isEnded,
                                                 dx: Double(inverted ? dx : -dx),
                                                 dy: Double(inverted ? dy : -dy),
                                                 timestamp: timestamp, context: swipeContext(at: contentPoint))
                switch outcome {
                case .panning(let t): panel.setPan(translation: t, onAdjunct: swipe.activePanOnAdjunct, pointerY: scrollPanStartY); return
                case .cancelPan: panel.cancelPan(); return
                case .hide, .reveal: render(); return
                case .interactive, .tap, .none: break
                }
            }
        }
        if let cp = contentPoint { scroll(cp, dx: dx, dy: dy) }
    }

    private func cancelRecordingPress() {
        recordingPress.cancel()
        if recordingExpandedView?.rootView.stopPressed == true && !recordingStopping {
            recordingExpandedView?.rootView.stopPressed = false
        }
    }

    private func drag(_ p: CGPoint, _ phase: IslandPanel.DragPhase) {
        if phase == .began, let target = expandedAdjunct(at: p) {
            if isPassiveExpandable(target) { expandPassive(target, throughInert: true) }
            return
        }
        if case .mediaExpanded(.screenRecording) = shown, let view = recordingExpandedView {
            let inside = ScreenRecordingMetrics.stopButtonFrame(in: view.frame.size).contains(p)
            if recordingPress.active || (phase == .began && inside) || (recordingStopping && inside) {
                guard LockScreenPolicy.allowsAction(.stopScreenRecording, mode: lockMode), !panel.isContentCovered else {
                    cancelRecordingPress()
                    return
                }
                let step = recordingStoppingLatch.handlePress(
                    phase, start: recordingStart, inside: inside, now: now, press: &recordingPress
                )
                view.rootView.stopPressed = step.stopPressed
                if step.shouldStop {
                    scheduleRecordingStoppingClear(generation: recordingStoppingLatch.generation)
                    stopScreenRecording()
                }
                return
            }
        }
        if case let .clientExpanded(id) = shown, id == timerClient?.activityID,
           timerClient?.handlePointer(at: p, phase: phase) == true { return }
        if case let .clientExpanded(id) = shown, id == faceTimeClient?.activityID,
           faceTimeClient?.handlePointer(at: p, phase: phase) == true { return }
        if case let .clientExpanded(id) = shown, alarmClient?.owns(activityID: id) == true,
           alarmClient?.handlePointer(activityID: id, at: p, phase: phase) == true { return }
        if case let .clientExpanded(id) = shown, id == stopwatchClient?.activityID,
           stopwatchClient?.handlePointer(at: p, phase: phase) == true { return }
        if case let .clientExpanded(id) = shown, id == musicRecognitionClient?.activityID,
           musicRecognitionClient?.handlePointer(at: p, phase: phase) == true { return }
        if phase != .began, avPanel.dragPointer(to: p, ended: phase == .ended) { return }
        if phase != .began, let target = activities.pointerTarget {
            activities.reportPointer(activityID: target.id, variant: target.variant,
                                     phase: phase == .changed ? .drag : .up, point: p)
            return
        }
        if case .airDropExpanded = shown {
            let hitIndex = airDropExpandedRingHit(at: p)
            let allowsCancel = hitIndex.map(airDropCanCancel(at:)) ?? false
            if airDropPress.activeTarget != nil || (phase == .began && hitIndex != nil) {
                if let commitIndex = airDropPress.handleRing(
                    phase: phase,
                    hitIndex: hitIndex,
                    allowsCancel: allowsCancel,
                    interaction: airDropInteraction
                ) {
                    if airDropCanCancel(at: commitIndex) {
                        if airDropMonitor?.cancel(at: commitIndex) != true {
                            airDropMonitor?.cancel()
                        }
                    }
                }
                return
            }
            if phase == .ended {
                airDropExpanded = false
                render()
            }
            return
        }
        if case .airDropAsk = shown {
            let hitButton = airDropAskButtonHit(at: p)
            let allowsAnswer = lockMode == .unlocked
                && LockScreenPolicy.allowsAction(.openFile, mode: lockMode)
                && airDropMonitor?.canAnswerAsk == true
            if airDropPress.activeTarget != nil || (phase == .began && hitButton != nil) {
                if let commitButton = airDropPress.handleAskButton(
                    phase: phase,
                    hitButton: hitButton,
                    allowsAnswer: allowsAnswer,
                    interaction: airDropInteraction
                ) {
                    answerAirDropAsk(commitButton)
                }
                return
            }
            return
        }
        if case .airDropReady = shown {
            let hitButton = airDropReadyButtonHit(at: p)
            let allowsOpen = LockScreenPolicy.allowsAction(.openFile, mode: lockMode)
            if airDropPress.activeTarget != nil || (phase == .began && hitButton != nil) {
                if let commitButton = airDropPress.handleReadyButton(
                    phase: phase,
                    hitButton: hitButton,
                    allowsOpen: allowsOpen,
                    interaction: airDropInteraction
                ) {
                    openAirDropFile(inFinder: commitButton == .showInFinder)
                }
                return
            }
            return
        }
        // Hosted SwiftUI does not take the mouse: AirDrop compact and the low battery button are hit-tested here.
        if phase == .began {
            switch shown {
            case .airDrop:   // compact expands (0x1000a0164 has no Button)
                if airDropClickAction(
                    expanded: false,
                    onExpandedRing: false,
                    allowsExpansion: LockScreenPolicy.allowsUserExpansion(.airDrop, bundleID: nil, mode: lockMode),
                    allowsCancel: false
                ) == .expand {
                    airDropExpanded = true
                    render()
                }
                return
            case let .media(m):   // click opens expanded (RE 22.10)
                guard LockScreenPolicy.allowsUserExpansion(.media(m), bundleID: nil, mode: lockMode) else { return }
                mediaExpanded = m
                render()
                return
            case let .client(id):
                let act = clientActivity(for: .client(id))
                if let views = clientCompactViews {
                    if let t = views.trailing {
                        let tp = convertTopLeft(p, from: views.leading, to: t)
                        if t.bounds.contains(tp) {
                            activities.reportTap(activityID: id, variant: .compactTrailing, point: tp)
                        } else {
                            activities.reportTap(activityID: id, variant: .compactLeading, point: p)
                        }
                    } else {
                        activities.reportTap(activityID: id, variant: .compactLeading, point: p)
                    }
                }
                switch passiveClickAction(element: .client(id), activity: act, isLocal: isLocalClient(id), lockMode: lockMode) {
                case .expand: expandPassive(.client(id), throughInert: false)
                case let .openApp(bundleID): openApplication(bundleID: bundleID)
                case .none: break
                }
                return
            case let .clientMinimal(id):
                activities.reportTap(activityID: id, variant: .minimal, point: p)
                let act = clientActivity(for: .client(id))
                switch passiveClickAction(element: .client(id), activity: act, isLocal: isLocalClient(id), lockMode: lockMode) {
                case .expand: expandPassive(.client(id), throughInert: false)
                case let .openApp(bundleID): openApplication(bundleID: bundleID)
                case .none: break
                }
                return
            case let .clientExpanded(id):
                let act = clientActivity(for: .client(id))
                let hitInteractive = act?.interactiveRects[.expanded].map {
                    !shouldCollapseExpandedClient(at: p, interactiveRects: $0)
                } ?? false
                activities.reportTap(activityID: id, variant: .expanded, point: p)
                if hitInteractive {
                    activities.reportPointer(activityID: id, variant: .expanded, phase: .down, point: p)
                    return
                }
                clientExpanded = nil
                render()
                return
            case let .split(primary, adjunct):   // RE 22.20: the clicked container expands in place (or launches app if non-expandable)
                let hit = splitHit(at: p)
                let onAdjunct = hit?.onAdjunct ?? false
                guard let e = splitExpansionTarget(onAdjunct: onAdjunct, primary: primary, adjunct: adjunct) else { return }
                let act = clientActivity(for: e)
                if case let .client(id) = e {
                    activities.reportTap(activityID: id, variant: .minimal, point: hit?.point ?? p)
                }
                switch passiveClickAction(element: e, activity: act, isLocal: act.map { isLocalClient($0.id) } ?? false,
                                          lockMode: lockMode) {
                case .expand:
                    // 5c: a click on the adjunct merges both into a neutral pill first, a click on the primary expands in
                    // place. The other element then stays beside the body only if it qualifies (RE 22.25), else it is swallowed.
                    expandPassive(e, throughInert: onAdjunct)
                case let .openApp(bundleID):
                    openApplication(bundleID: bundleID)
                case .none:
                    break
                }
                return
            case .mediaExpanded(.av):
                if avPanel.beginPointer(at: p) { return }
                // Preview and labels are content, not a collapse target.
                if let view = avExpandedView, p.y > panel.geometry.sensor.height, view.bounds.contains(p) { return }
                mediaExpanded = nil
                render()
                return
            case .mediaExpanded(.screenRecording):
                mediaExpanded = nil
                render()
                return
            default: break
            }
        }
        if case .momentary(.battery(let b)) = shown, b.isWarning {
            if phase == .began, BannerMetrics.lowPowerButtonFrame(in: BannerMetrics.batteryExpandedSize(hasBottomLine: true)).contains(p) {
                toggleLowPowerMode()
            }
            return
        }
        guard let s = slider else {
            nowPlayingPointer(p, phase)
            return
        }
        applySliderDrag(p, phase, model: s, displayID: primaryDisplayID)
    }

    private func dragSecondarySlider(_ p: CGPoint, _ phase: IslandPanel.DragPhase, displayID: CGDirectDisplayID) {
        guard let s = secondarySliders[displayID] else { return }
        applySliderDrag(p, phase, model: s, displayID: displayID)
    }

    private func applySliderDrag(_ p: CGPoint, _ phase: IslandPanel.DragPhase, model s: SliderModel, displayID: CGDirectDisplayID) {
        guard s.enabled else { return }
        let sensorHeight = panels[displayID]?.geometry.sensor.height ?? panel.geometry.sensor.height
        let v = SliderMetrics.value(atX: p.x, inflated: s.inflated, sensorHeight: sensorHeight)
        var accepted = false
        displayController.updateController(for: displayID) { controller in
            guard case .level(s.kind, _)? = controller.presentation else { return }
            if phase == .began { controller.setDragging(true, now: now) }
            accepted = controller.dragged(to: v)
            if accepted && phase == .ended { controller.setDragging(false, now: now) }
        }
        guard accepted else { return }
        s.value = v
        switch s.kind {
        case .volume: SystemControls.setVolume(v)
        case .displayBrightness:
            if !SystemControls.setBrightness(v, display: displayID) { log.error("DisplayServicesSetBrightness failed") }
        case .keyboardBrightness:
            if !SystemControls.setKeyboardBrightness(v) { log.error("Keyboard brightness unavailable") }
        }
        schedule()
    }
}

/// One-time tip below the compact screen recording island (12 pt secondary label, 8v/12h padding,
/// 0.4 s delay, MaxDisplayCount 1).
private final class ScreenRecordingTipController {
    private static let defaultsKey = "GGScreenRecordingTipShown"
    private var tipPanel: NSPanel?
    private var showWork: DispatchWorkItem?
    private var hideWork: DispatchWorkItem?
    private var latestAnchorFrame: CGRect = .zero

    func sync(isCompactScreenRecording: Bool, anchorFrame: CGRect) {
        let alreadyShown = UserDefaults.standard.bool(forKey: Self.defaultsKey)
        guard shouldShowScreenRecordingTip(alreadyShown: alreadyShown, isCompactScreenRecording: isCompactScreenRecording) else {
            cancel()
            return
        }
        latestAnchorFrame = anchorFrame
        guard showWork == nil else {
            reposition(anchorFrame: anchorFrame)
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.present(anchorFrame: self.latestAnchorFrame)
        }
        showWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func present(anchorFrame: CGRect) {
        showWork = nil
        guard !UserDefaults.standard.bool(forKey: Self.defaultsKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.defaultsKey)

        let label = NSTextField(labelWithString: screenRecordingTipText())
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        label.sizeToFit()
        let contentSize = CGSize(width: ceil(label.fittingSize.width) + 24, height: ceil(label.fittingSize.height) + 16)

        let p = tipPanel ?? {
            let panel = NSPanel(contentRect: CGRect(origin: .zero, size: contentSize),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = .statusBar
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.ignoresMouseEvents = true
            panel.appearance = NSAppearance(named: .darkAqua)
            tipPanel = panel
            return panel
        }()
        let box = NSView(frame: CGRect(origin: .zero, size: contentSize))
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.94).cgColor
        box.layer?.borderColor = NSColor(white: 1, alpha: 0.14).cgColor
        box.layer?.borderWidth = 1
        box.layer?.cornerRadius = 10
        label.frame = CGRect(x: 12, y: 8, width: label.fittingSize.width, height: label.fittingSize.height)
        box.addSubview(label)
        p.contentView = box
        p.setFrame(frame(for: contentSize, anchorFrame: anchorFrame), display: true)
        p.orderFrontRegardless()

        hideWork?.cancel()
        let hide = DispatchWorkItem { [weak self] in self?.tipPanel?.orderOut(nil) }
        hideWork = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: hide)
    }

    private func reposition(anchorFrame: CGRect) {
        guard let p = tipPanel, p.isVisible else { return }
        p.setFrame(frame(for: p.frame.size, anchorFrame: anchorFrame), display: false)
    }

    private func frame(for size: CGSize, anchorFrame: CGRect) -> CGRect {
        screenRecordingTipFrame(for: size, anchorFrame: anchorFrame)
    }

    private func cancel() {
        showWork?.cancel()
        showWork = nil
        hideWork?.cancel()
        hideWork = nil
        tipPanel?.orderOut(nil)
    }
}
