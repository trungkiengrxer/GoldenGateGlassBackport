// FaceTime call activity, not a replacement for the generic camera/microphone AV panel.
// Evidence and unresolved native behavior: docs/ISLAND-ALARM-FACETIME-2026-12-04.md.
import AppKit
import Foundation
import SwiftUI

enum FaceTimePhase: Equatable { case ringing, connecting, connected, held }
enum FaceTimeAction: Equatable { case answer, decline, toggleVideo, mute, holdOrSwap, openFaceTime, end }

struct FaceTimeCapabilities: Equatable {
    var canAnswer: Bool
    var canHoldAndAnswer: Bool
    var canHold: Bool
    var canUnhold: Bool
    var canSwap: Bool
    var canReadSendingVideo: Bool
    var canToggleVideo: Bool
    var canReadSharingScreen: Bool
    var canReadCallerNameFromNetwork: Bool
    var canReadAudioAndVideoCalls: Bool
    var canObserveConversations: Bool
    var canLeaveConversation: Bool

    static let all = FaceTimeCapabilities(
        canAnswer: true, canHoldAndAnswer: true, canHold: true, canUnhold: true, canSwap: true,
        canReadSendingVideo: true, canToggleVideo: true, canReadSharingScreen: true, canReadCallerNameFromNetwork: true,
        canReadAudioAndVideoCalls: true, canObserveConversations: true, canLeaveConversation: true
    )

    static let minimal = FaceTimeCapabilities(
        canAnswer: false, canHoldAndAnswer: false, canHold: false, canUnhold: false, canSwap: false,
        canReadSendingVideo: false, canToggleVideo: false, canReadSharingScreen: false, canReadCallerNameFromNetwork: false,
        canReadAudioAndVideoCalls: false, canObserveConversations: false, canLeaveConversation: false
    )

    static let conversationMethods = [
        ("UUID", "@16@0:8"), ("groupUUID", "@16@0:8"), ("hasJoined", "c16@0:8"),
        ("hostedOnCurrentDevice", "c16@0:8"), ("endpointOnCurrentDevice", "c16@0:8"),
        ("isVideo", "c16@0:8"), ("isVideoEnabled", "c16@0:8"), ("isVideoPaused", "c16@0:8"),
        ("isAudioEnabled", "c16@0:8"), ("isScreenEnabled", "c16@0:8"),
        ("avMode", "Q16@0:8"), ("provider", "@16@0:8"),
        ("displayName", "@16@0:8"), ("inCallDisplayName", "@16@0:8"),
        ("activeRemoteParticipants", "@16@0:8")
    ]

    static func probe(classes: GGClassLookup = NSClassFromString) -> FaceTimeCapabilities {
        let center: AnyClass? = classes("TUCallCenter")
        let call: AnyClass? = classes("TUCall")
        let cm: AnyClass? = classes("TUConversationManager")
        let conv: AnyClass? = classes("TUConversation")
        let canObserveConv = ggMethodFailure(center, "conversationManager", "@16@0:8") == nil
            && ggMethodsFailure(cm, [
                ("activeConversations", "@16@0:8"),
                ("addDelegate:queue:", "v32@0:8@16@24"),
                ("removeDelegate:", "v24@0:8@16")
            ]) == nil
            && ggMethodsFailure(conv, conversationMethods) == nil
        return FaceTimeCapabilities(
            canAnswer: ggMethodFailure(center, "answerCall:", "v24@0:8@16") == nil,
            canHoldAndAnswer: ggMethodFailure(center, "holdActiveAndAnswerCall:", "v24@0:8@16") == nil,
            canHold: ggMethodFailure(center, "holdCall:", "v24@0:8@16") == nil,
            canUnhold: ggMethodFailure(center, "unholdCall:", "v24@0:8@16") == nil,
            canSwap: ggMethodFailure(center, "swapCalls", "v16@0:8") == nil,
            canReadSendingVideo: ggMethodFailure(call, "isSendingVideo", "c16@0:8") == nil,
            canToggleVideo: ggMethodFailure(call, "setIsSendingVideo:", "v20@0:8c16") == nil
                || ggMethodFailure(call, "setIsSendingVideo:", "c20@0:8c16") == nil,
            canReadSharingScreen: ggMethodFailure(call, "isSharingScreen", "c16@0:8") == nil,
            canReadCallerNameFromNetwork: ggMethodFailure(call, "callerNameFromNetwork", "@16@0:8") == nil,
            canReadAudioAndVideoCalls: ggMethodFailure(center, "currentAudioAndVideoCalls", "@16@0:8") == nil,
            canObserveConversations: canObserveConv,
            canLeaveConversation: ggMethodFailure(cm, "leaveConversationWithUUID:", "v24@0:8@16") == nil
        )
    }
}

struct FaceTimeSnapshot: Equatable {
    var id: String
    var name: String
    var phase: FaceTimePhase
    var video: Bool
    var sendingVideo: Bool = true
    var muted: Bool
    var sharingScreen: Bool = false
    var canAnswer: Bool = false
    var hasOtherCalls: Bool = false
    var connectedAt: Date?
    var waitingForOthers: Bool = false
    var isConversationOnly: Bool = false
    func elapsed(at now: Date) -> TimeInterval { max(0, connectedAt.map { now.timeIntervalSince($0) } ?? 0) }
}

enum FaceTimeConversationMapper {
    static func map(uuid: UUID, isFaceTimeProvider: Bool, hasJoined: Bool,
                    onCurrentDevice: Bool, video: Bool, videoEnabled: Bool,
                    videoPaused: Bool, audioEnabled: Bool, screenEnabled: Bool,
                    remoteParticipantCount: Int, timebase: Date?,
                    name: String?) -> FaceTimeSnapshot? {
        guard isFaceTimeProvider, hasJoined, onCurrentDevice else { return nil }
        let waiting = remoteParticipantCount == 0
        let cleaned = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let validTimebase = (!waiting && timebase?.timeIntervalSinceReferenceDate.isFinite == true) ? timebase : nil
        return FaceTimeSnapshot(
            id: "conv:\(uuid.uuidString)",
            name: cleaned.isEmpty ? "FaceTime" : cleaned,
            phase: .connected,
            video: video,
            sendingVideo: video && videoEnabled && !videoPaused,
            muted: !audioEnabled,
            sharingScreen: screenEnabled,
            canAnswer: false,
            hasOtherCalls: false,
            connectedAt: validTimebase,
            waitingForOthers: waiting,
            isConversationOnly: true
        )
    }
}

enum FaceTimeStateMapper {
    static func map(id: String, isFaceTime: Bool, active: Bool, connected: Bool, onHold: Bool,
                    outgoing: Bool, ended: Bool, video: Bool, muted: Bool,
                    connectedAt: Date?, name: String?,
                    sendingVideo: Bool = true, sharingScreen: Bool = false,
                    canAnswer: Bool? = nil, hasOtherCalls: Bool = false) -> FaceTimeSnapshot? {
        guard !id.isEmpty, isFaceTime, active, !ended else { return nil }
        let cleaned = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let phase: FaceTimePhase = onHold ? .held : (connected ? .connected : (outgoing ? .connecting : .ringing))
        return FaceTimeSnapshot(
            id: id,
            name: cleaned.isEmpty ? "FaceTime" : cleaned,
            phase: phase,
            video: video,
            sendingVideo: video && sendingVideo,
            muted: muted,
            sharingScreen: sharingScreen,
            canAnswer: canAnswer ?? (phase == .ringing),
            hasOtherCalls: hasOtherCalls,
            connectedAt: connectedAt?.timeIntervalSinceReferenceDate.isFinite == true ? connectedAt : nil
        )
    }
}

enum FaceTimeSelection {
    static func active(from calls: [FaceTimeSnapshot]) -> FaceTimeSnapshot? {
        guard Set(calls.map(\.id)).count == calls.count else { return nil }
        guard var selected = calls.sorted(by: {
            let a = rank($0.phase), b = rank($1.phase)
            return a == b ? $0.id < $1.id : a > b
        }).first else { return nil }
        if calls.count > 1 && !selected.isConversationOnly { selected.hasOtherCalls = true }
        return selected
    }
    private static func rank(_ phase: FaceTimePhase) -> Int {
        switch phase { case .ringing: return 3; case .connected: return 2; case .connecting: return 1; case .held: return 0 }
    }
}

enum FaceTimeActionPolicy {
    static func allows(_ action: FaceTimeAction, expected: FaceTimeSnapshot, current: FaceTimeSnapshot,
                       locked: Bool, capabilities: FaceTimeCapabilities = .all) -> Bool {
        guard !locked,
              expected.id == current.id,
              expected.connectedAt == current.connectedAt,
              expected.phase == current.phase,
              expected.hasOtherCalls == current.hasOtherCalls,
              expected.isConversationOnly == current.isConversationOnly else { return false }
        if current.isConversationOnly {
            switch action {
            case .openFaceTime: return true
            case .end: return capabilities.canLeaveConversation
            case .answer, .decline, .toggleVideo, .mute, .holdOrSwap: return false
            }
        }
        switch action {
        case .answer:
            guard current.phase == .ringing,
                  expected.canAnswer == current.canAnswer,
                  current.canAnswer else { return false }
            return current.hasOtherCalls ? capabilities.canHoldAndAnswer : capabilities.canAnswer
        case .decline:
            return current.phase == .ringing
        case .toggleVideo:
            return current.phase == .connected
                && current.video
                && expected.video == current.video
                && expected.sendingVideo == current.sendingVideo
                && capabilities.canToggleVideo
        case .mute:
            return current.phase == .connected && expected.muted == current.muted
        case .holdOrSwap:
            if current.hasOtherCalls && capabilities.canSwap {
                return current.phase == .connected || current.phase == .held
            }
            if current.phase == .connected { return capabilities.canHold }
            if current.phase == .held { return capabilities.canUnhold }
            return false
        case .openFaceTime:
            return true
        case .end:
            return current.phase != .ringing
        }
    }
}

private final class FaceTimeConversationDelegate: NSObject {
    weak var bridge: FaceTimeBridge?

    private func notifyRefresh() {
        if Thread.isMainThread {
            bridge?.refresh()
        } else {
            DispatchQueue.main.async { [weak bridge] in bridge?.refresh() }
        }
    }

    @objc(conversationsChangedForConversationManager:)
    func conversationsChanged(_ manager: AnyObject) { notifyRefresh() }

    @objc(conversationManager:addedActiveConversation:)
    func addedActiveConversation(_ manager: AnyObject, conversation: AnyObject) { notifyRefresh() }

    @objc(conversationManager:removedActiveConversation:)
    func removedActiveConversation(_ manager: AnyObject, conversation: AnyObject) { notifyRefresh() }

    @objc(conversationManager:stateChangedForConversation:)
    func stateChanged(_ manager: AnyObject, conversation: AnyObject) { notifyRefresh() }

    @objc(conversationManager:avModeChangedForConversation:)
    func avModeChanged(_ manager: AnyObject, conversation: AnyObject) { notifyRefresh() }

    @objc(conversationManager:localVideoToggledForConversation:)
    func localVideoToggled(_ manager: AnyObject, conversation: AnyObject) { notifyRefresh() }

    @objc(conversationManager:activeRemoteParticipantsChangedForConversation:)
    func activeRemoteParticipantsChanged(_ manager: AnyObject, conversation: AnyObject) { notifyRefresh() }

    @objc(conversationManager:linkChangedForConversation:)
    func linkChanged(_ manager: AnyObject, conversation: AnyObject) { notifyRefresh() }

    @objc(serverDisconnectedForConversationManager:)
    func serverDisconnected(_ manager: AnyObject) { notifyRefresh() }
}

/// Native call metadata and actions only. No dial/capture session or contact-store request.
final class FaceTimeBridge {
    private enum Target {
        case call(NSObject)
        case conversation(UUID)
    }

    private static let handle = dlopen("/System/Library/PrivateFrameworks/TelephonyUtilities.framework/TelephonyUtilities", RTLD_LAZY)
    static func compatibilityFailure(classes: GGClassLookup = NSClassFromString, symbols: GGSymbolLookup = ggLookupSymbol) -> String? {
        guard handle != nil else { return "TelephonyUtilities unavailable" }
        if let failure = ggMethodFailure(classes("TUCallCenter"), "sharedInstance", "@16@0:8", classMethod: true) { return failure }
        if let failure = ggMethodsFailure(classes("TUCallCenter"), [("currentCalls", "@16@0:8"), ("disconnectCall:", "v24@0:8@16")]) { return failure }
        if let failure = ggMethodsFailure(classes("TUCall"), callMethods) { return failure }
        if let failure = ggMethodFailure(classes("TUCallProvider"), "isFaceTimeProvider", "c16@0:8") { return failure }
        return ggStringConstantFailure(handle, ["TUCallCenterCallStatusChangedNotification", "TUCallCenterVideoCallStatusChangedNotification"], symbols: symbols)
    }
    // Intel 26.6: setMuted: returns signed char (c20@0:8c16); setIsSendingVideo: is void (v20@0:8c16).
    private static let callMethods = [
        ("uniqueProxyIdentifier", "@16@0:8"), ("provider", "@16@0:8"), ("displayName", "@16@0:8"),
        ("dateConnected", "@16@0:8"), ("dateEnded", "@16@0:8"), ("isActive", "c16@0:8"),
        ("isConnected", "c16@0:8"), ("isConnecting", "c16@0:8"), ("canAnswerCall", "c16@0:8"),
        ("isOnHold", "c16@0:8"), ("isOutgoing", "c16@0:8"), ("isVideo", "c16@0:8"),
        ("isMuted", "c16@0:8"), ("setMuted:", "c20@0:8c16")
    ]
    let capabilities: FaceTimeCapabilities
    private let center: NSObject
    private var conversationManager: NSObject?
    private var conversationDelegate: FaceTimeConversationDelegate?
    private var observers: [NSObjectProtocol] = []
    var onChange: (([FaceTimeSnapshot]) -> Void)?
    var isLocked: () -> Bool = { true }

    init?() {
        guard Self.compatibilityFailure() == nil,
              let cls = NSClassFromString("TUCallCenter") as? NSObject.Type,
              let center = cls.perform(NSSelectorFromString("sharedInstance"))?.takeUnretainedValue() as? NSObject else { return nil }
        self.center = center
        self.capabilities = FaceTimeCapabilities.probe()
        for name in [
            "TUCallCenterCallStatusChangedNotification",
            "TUCallCenterVideoCallStatusChangedNotification",
            "TUCallCenterCallConnectedNotification",
            "TUCallIsUplinkMutedChangedNotification",
            "TUCallIsSendingVideoChangedNotification",
            "TUCallIsSharingScreenChangedNotification",
            "TUCallDisplayContextChangedNotification",
        ] {
            // Only use actual exported CFString notification constants, never guessed spellings.
            guard let symbol = dlsym(Self.handle, name) else { continue }
            let cfValue = symbol.assumingMemoryBound(to: CFString.self).pointee
            guard CFGetTypeID(cfValue) == CFStringGetTypeID() else { continue }
            let value = cfValue as String
            observers.append(NotificationCenter.default.addObserver(forName: Notification.Name(value), object: nil, queue: .main) { [weak self] _ in
                self?.refresh()
            })
        }
        if capabilities.canObserveConversations,
           ggMethodFailure(type(of: center), "conversationManager", "@16@0:8") == nil,
           let cm = center.value(forKey: "conversationManager") as? NSObject,
           ggMethodsFailure(type(of: cm), [("addDelegate:queue:", "v32@0:8@16@24"), ("removeDelegate:", "v24@0:8@16")]) == nil,
           let addMethod = class_getInstanceMethod(type(of: cm), NSSelectorFromString("addDelegate:queue:")) {
            let delegate = FaceTimeConversationDelegate()
            delegate.bridge = self
            typealias AddDelegate = @convention(c) (AnyObject, Selector, AnyObject, AnyObject) -> Void
            unsafeBitCast(method_getImplementation(addMethod), to: AddDelegate.self)(
                cm, NSSelectorFromString("addDelegate:queue:"), delegate, DispatchQueue.main
            )
            self.conversationManager = cm
            self.conversationDelegate = delegate
        }
    }
    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        if let cm = conversationManager, let delegate = conversationDelegate,
           ggMethodFailure(type(of: cm), "removeDelegate:", "v24@0:8@16") == nil,
           let removeMethod = class_getInstanceMethod(type(of: cm), NSSelectorFromString("removeDelegate:")) {
            typealias RemoveDelegate = @convention(c) (AnyObject, Selector, AnyObject) -> Void
            unsafeBitCast(method_getImplementation(removeMethod), to: RemoveDelegate.self)(
                cm, NSSelectorFromString("removeDelegate:"), delegate
            )
        }
    }

    private func boolFlag(_ obj: NSObject, _ selector: String) -> Bool {
        (obj.value(forKey: selector) as? NSNumber)?.boolValue ?? false
    }

    private func mapCall(_ call: NSObject) -> (Target, FaceTimeSnapshot)? {
        let callCls: AnyClass = type(of: call)
        guard ggMethodsFailure(callCls, Self.callMethods) == nil,
              let provider = call.value(forKey: "provider") as? NSObject,
              ggMethodFailure(type(of: provider), "isFaceTimeProvider", "c16@0:8") == nil,
              let id = call.value(forKey: "uniqueProxyIdentifier") as? String else { return nil }
        let video = boolFlag(call, "isVideo")
        let sendingVideo = capabilities.canReadSendingVideo && ggMethodFailure(callCls, "isSendingVideo", "c16@0:8") == nil
            ? boolFlag(call, "isSendingVideo") : video
        let sharingScreen = capabilities.canReadSharingScreen && ggMethodFailure(callCls, "isSharingScreen", "c16@0:8") == nil
            ? boolFlag(call, "isSharingScreen") : false
        let displayName = call.value(forKey: "displayName") as? String
        let cleanedDisplay = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedName: String?
        if !cleanedDisplay.isEmpty {
            resolvedName = cleanedDisplay
        } else if capabilities.canReadCallerNameFromNetwork,
                  ggMethodFailure(callCls, "callerNameFromNetwork", "@16@0:8") == nil {
            resolvedName = call.value(forKey: "callerNameFromNetwork") as? String
        } else {
            resolvedName = nil
        }
        let snapshot = FaceTimeStateMapper.map(
            id: id,
            isFaceTime: (provider.value(forKey: "isFaceTimeProvider") as? NSNumber)?.boolValue == true,
            active: boolFlag(call, "isActive") || boolFlag(call, "isConnecting") || boolFlag(call, "canAnswerCall") || boolFlag(call, "isOnHold"),
            connected: boolFlag(call, "isConnected"),
            onHold: boolFlag(call, "isOnHold"),
            outgoing: boolFlag(call, "isOutgoing"),
            ended: call.value(forKey: "dateEnded") is Date,
            video: video,
            muted: boolFlag(call, "isMuted"),
            connectedAt: call.value(forKey: "dateConnected") as? Date,
            name: resolvedName,
            sendingVideo: sendingVideo,
            sharingScreen: sharingScreen,
            canAnswer: boolFlag(call, "canAnswerCall")
        )
        return snapshot.map { (.call(call), $0) }
    }

    private func currentEntries() -> [(Target, FaceTimeSnapshot)] {
        var rawCalls: [NSObject] = []
        var seenCallIDs: Set<String> = []
        func appendRawCall(_ call: NSObject) {
            guard ggMethodFailure(type(of: call), "uniqueProxyIdentifier", "@16@0:8") == nil,
                  let id = call.value(forKey: "uniqueProxyIdentifier") as? String,
                  seenCallIDs.insert(id).inserted else { return }
            rawCalls.append(call)
        }
        if capabilities.canReadAudioAndVideoCalls,
           ggMethodFailure(type(of: center), "currentAudioAndVideoCalls", "@16@0:8") == nil,
           let avCalls = center.value(forKey: "currentAudioAndVideoCalls") as? [NSObject] {
            avCalls.forEach(appendRawCall)
        }
        if let calls = center.value(forKey: "currentCalls") as? [NSObject] {
            calls.forEach(appendRawCall)
        }

        var rawConversations: [NSObject] = []
        if let cm = conversationManager,
           ggMethodFailure(type(of: cm), "activeConversations", "@16@0:8") == nil {
            let obj = cm.value(forKey: "activeConversations")
            rawConversations = (obj as? NSSet)?.allObjects as? [NSObject] ?? (obj as? [NSObject]) ?? []
        }

        if ggMethodFailure(type(of: center), "callForConversationWithGroupUUID:", "@24@0:8@16") == nil {
            let convCallLookupSel = NSSelectorFromString("callForConversationWithGroupUUID:")
            for conv in rawConversations {
                let convCls: AnyClass = type(of: conv)
                guard ggMethodsFailure(convCls, [
                    ("groupUUID", "@16@0:8"), ("hasJoined", "c16@0:8"),
                    ("hostedOnCurrentDevice", "c16@0:8"), ("endpointOnCurrentDevice", "c16@0:8")
                ]) == nil else { continue }
                let hasJoined = boolFlag(conv, "hasJoined")
                let onCurrentDevice = boolFlag(conv, "hostedOnCurrentDevice") || boolFlag(conv, "endpointOnCurrentDevice")
                guard hasJoined, onCurrentDevice,
                      let groupUUID = conv.value(forKey: "groupUUID") as? UUID,
                      let convCall = center.perform(convCallLookupSel, with: groupUUID as NSUUID)?.takeUnretainedValue() as? NSObject else { continue }
                appendRawCall(convCall)
            }
        }

        var entries: [(Target, FaceTimeSnapshot)] = []
        var coveredGroupUUIDs: Set<UUID> = []
        for call in rawCalls {
            guard let entry = mapCall(call) else { continue }
            entries.append(entry)
            let callCls: AnyClass = type(of: call)
            if ggMethodFailure(callCls, "conversationGroupUUID", "@16@0:8") == nil,
               let groupUUID = call.value(forKey: "conversationGroupUUID") as? UUID {
                coveredGroupUUIDs.insert(groupUUID)
            }
            if ggMethodFailure(callCls, "callGroupUUID", "@16@0:8") == nil,
               let groupUUID = call.value(forKey: "callGroupUUID") as? UUID {
                coveredGroupUUIDs.insert(groupUUID)
            }
        }

        var seenConversationIDs: Set<UUID> = []
        for conv in rawConversations {
            let convCls: AnyClass = type(of: conv)
            guard ggMethodsFailure(convCls, FaceTimeCapabilities.conversationMethods) == nil,
                  let uuid = conv.value(forKey: "UUID") as? UUID,
                  let groupUUID = conv.value(forKey: "groupUUID") as? UUID,
                  !coveredGroupUUIDs.contains(groupUUID),
                  seenConversationIDs.insert(uuid).inserted,
                  let provider = conv.value(forKey: "provider") as? NSObject else { continue }

            let provCls: AnyClass = type(of: provider)
            let isDefault = ggMethodFailure(provCls, "isDefaultProvider", "c16@0:8") == nil
                && boolFlag(provider, "isDefaultProvider")
            let isFTBundle = ggMethodFailure(provCls, "bundleIdentifier", "@16@0:8") == nil
                && (provider.value(forKey: "bundleIdentifier") as? String) == "com.apple.FaceTime"
            let avMode = (conv.value(forKey: "avMode") as? NSNumber)?.uintValue ?? 0
            let video = boolFlag(conv, "isVideo") || avMode == 2
            let remoteRaw = conv.value(forKey: "activeRemoteParticipants")
            let remoteCount = (remoteRaw as? NSSet)?.count ?? (remoteRaw as? NSArray)?.count ?? 0

            var timebase: Date?
            if ggMethodFailure(convCls, "report", "@16@0:8") == nil,
               let report = conv.value(forKey: "report") as? NSObject,
               ggMethodFailure(type(of: report), "timebase", "@16@0:8") == nil {
                timebase = report.value(forKey: "timebase") as? Date
            }

            func trimmed(_ text: Any?) -> String? {
                guard let s = (text as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
                return s
            }
            var resolvedName = trimmed(conv.value(forKey: "inCallDisplayName")) ?? trimmed(conv.value(forKey: "displayName"))
            if resolvedName == nil,
               ggMethodFailure(convCls, "link", "@16@0:8") == nil,
               let link = conv.value(forKey: "link") as? NSObject {
                let linkCls: AnyClass = type(of: link)
                if ggMethodFailure(linkCls, "linkName", "@16@0:8") == nil {
                    resolvedName = trimmed(link.value(forKey: "linkName"))
                }
                if resolvedName == nil, ggMethodFailure(linkCls, "displayName", "@16@0:8") == nil {
                    resolvedName = trimmed(link.value(forKey: "displayName"))
                }
            }

            if let snapshot = FaceTimeConversationMapper.map(
                uuid: uuid,
                isFaceTimeProvider: isDefault || isFTBundle,
                hasJoined: boolFlag(conv, "hasJoined"),
                onCurrentDevice: boolFlag(conv, "hostedOnCurrentDevice") || boolFlag(conv, "endpointOnCurrentDevice"),
                video: video,
                videoEnabled: boolFlag(conv, "isVideoEnabled"),
                videoPaused: boolFlag(conv, "isVideoPaused"),
                audioEnabled: boolFlag(conv, "isAudioEnabled"),
                screenEnabled: boolFlag(conv, "isScreenEnabled"),
                remoteParticipantCount: remoteCount,
                timebase: timebase,
                name: resolvedName
            ) {
                entries.append((.conversation(uuid), snapshot))
            }
        }
        return entries
    }

    func refresh() { onChange?(currentEntries().map(\.1)) }

    func perform(_ action: FaceTimeAction, expected: FaceTimeSnapshot) -> Bool {
        // Re-resolve identity and occurrence at click time; never retain a stale TUCall/TUConversation across notifications.
        let all = currentEntries()
        let matches = all.filter { $0.1.id == expected.id }
        guard matches.count == 1, let (target, initialSnapshot) = matches.first else { return false }
        var snapshot = initialSnapshot
        if all.count > 1 && !snapshot.isConversationOnly { snapshot.hasOtherCalls = true }
        guard FaceTimeActionPolicy.allows(action, expected: expected, current: snapshot,
                                          locked: isLocked(), capabilities: capabilities) else { return false }
        let ok: Bool
        switch target {
        case .call(let call):
            ok = Self.execute(action, snapshot: snapshot, call: call, center: center, capabilities: capabilities)
        case .conversation(let uuid):
            guard let cm = conversationManager else { return false }
            ok = Self.executeConversation(action, uuid: uuid, conversationManager: cm)
        }
        if ok { refresh() }
        return ok
    }

    static func executeConversation(_ action: FaceTimeAction, uuid: UUID, conversationManager: NSObject) -> Bool {
        guard action == .end else { return false }
        let selName = "leaveConversationWithUUID:"
        guard ggMethodFailure(type(of: conversationManager), selName, "v24@0:8@16") == nil else { return false }
        let sel = NSSelectorFromString(selName)
        guard let method = class_getInstanceMethod(type(of: conversationManager), sel) else { return false }
        typealias LeaveConversation = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        unsafeBitCast(method_getImplementation(method), to: LeaveConversation.self)(conversationManager, sel, uuid as NSUUID)
        return true
    }

    static func execute(_ action: FaceTimeAction, snapshot: FaceTimeSnapshot, call: NSObject,
                        center: NSObject, capabilities: FaceTimeCapabilities = .all) -> Bool {
        switch action {
        case .answer:
            let selName = snapshot.hasOtherCalls ? "holdActiveAndAnswerCall:" : "answerCall:"
            return invokeCenterCallAction(selName, call: call, center: center)
        case .decline, .end:
            return invokeCenterCallAction("disconnectCall:", call: call, center: center)
        case .holdOrSwap:
            if snapshot.hasOtherCalls && capabilities.canSwap {
                let selName = "swapCalls"
                guard ggMethodFailure(type(of: center), selName, "v16@0:8") == nil else { return false }
                let sel = NSSelectorFromString(selName)
                guard let method = class_getInstanceMethod(type(of: center), sel) else { return false }
                typealias Swap = @convention(c) (AnyObject, Selector) -> Void
                unsafeBitCast(method_getImplementation(method), to: Swap.self)(center, sel)
                return true
            }
            let selName = snapshot.phase == .held ? "unholdCall:" : "holdCall:"
            return invokeCenterCallAction(selName, call: call, center: center)
        case .mute:
            return invokeCallBoolSetter("setMuted:", value: !snapshot.muted, call: call)
        case .toggleVideo:
            let selName = "setIsSendingVideo:"
            if ggMethodFailure(type(of: call), selName, "v20@0:8c16") == nil {
                let sel = NSSelectorFromString(selName)
                guard let method = class_getInstanceMethod(type(of: call), sel) else { return false }
                typealias VoidBoolSetter = @convention(c) (AnyObject, Selector, CChar) -> Void
                unsafeBitCast(method_getImplementation(method), to: VoidBoolSetter.self)(call, sel, snapshot.sendingVideo ? 0 : 1)
                return true
            }
            return invokeCallBoolSetter(selName, value: !snapshot.sendingVideo, call: call)
        case .openFaceTime:
            return false
        }
    }

    private static func invokeCenterCallAction(_ selectorName: String, call: NSObject, center: NSObject) -> Bool {
        guard ggMethodFailure(type(of: center), selectorName, "v24@0:8@16") == nil else { return false }
        let sel = NSSelectorFromString(selectorName)
        guard let method = class_getInstanceMethod(type(of: center), sel) else { return false }
        typealias CallAction = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        unsafeBitCast(method_getImplementation(method), to: CallAction.self)(center, sel, call)
        return true
    }

    private static func invokeCallBoolSetter(_ selectorName: String, value: Bool, call: NSObject) -> Bool {
        guard ggMethodFailure(type(of: call), selectorName, "c20@0:8c16") == nil else { return false }
        let sel = NSSelectorFromString(selectorName)
        guard let method = class_getInstanceMethod(type(of: call), sel) else { return false }
        typealias BoolSetter = @convention(c) (AnyObject, Selector, CChar) -> CChar
        return unsafeBitCast(method_getImplementation(method), to: BoolSetter.self)(call, sel, value ? 1 : 0) != 0
    }
}

// Native CallNotificationView has an avatar/status header and a separate HUD control row [V].
// Geometry below adds top obstruction clearance (max(sensorHeight - padding, 0)) so header and
// controls never sit under the sensor notch or privacy dot.
enum FaceTimeMetrics {
    static let defaultSensorHeight: CGFloat = 34
    static let baseExpandedSize = CGSize(width: 285, height: 124)
    static let expandedSize = expandedSize(sensorHeight: defaultSensorHeight)
    static let padding: CGFloat = 14
    static let avatarSize: CGFloat = 38
    static let buttonSize: CGFloat = 38
    static let ringingButtonSpacing: CGFloat = 12
    static let titleFont: CGFloat = 14
    static let subtitleFont: CGFloat = 11
    static let buttonGray: Double = TimerMetrics.whiteBackgroundGray

    static func topClearance(sensorHeight: CGFloat = defaultSensorHeight) -> CGFloat {
        max(sensorHeight - padding, 0)
    }

    static func expandedSize(sensorHeight: CGFloat = defaultSensorHeight) -> CGSize {
        CGSize(width: baseExpandedSize.width, height: baseExpandedSize.height + topClearance(sensorHeight: sensorHeight))
    }

    static func headerFrame(sensorHeight: CGFloat = defaultSensorHeight) -> CGRect {
        let size = expandedSize(sensorHeight: sensorHeight)
        return CGRect(
            x: padding,
            y: padding + topClearance(sensorHeight: sensorHeight),
            width: size.width - 2 * padding,
            height: avatarSize
        )
    }

    static func buttonFrame(_ index: Int, isRTL: Bool = false, sensorHeight: CGFloat = defaultSensorHeight) -> CGRect {
        let size = expandedSize(sensorHeight: sensorHeight)
        let gap = (size.width - 2 * padding - 5 * buttonSize) / 4
        return CGRect(
            x: padding + CGFloat(isRTL ? 4 - index : index) * (buttonSize + gap),
            y: size.height - padding - buttonSize,
            width: buttonSize,
            height: buttonSize
        )
    }

    static func ringingButtonFrame(_ index: Int, isRTL: Bool = false, sensorHeight: CGFloat = defaultSensorHeight) -> CGRect {
        let size = expandedSize(sensorHeight: sensorHeight)
        let w = (size.width - 2 * padding - ringingButtonSpacing) / 2
        let slot = isRTL ? 1 - index : index
        return CGRect(
            x: padding + CGFloat(slot) * (w + ringingButtonSpacing),
            y: size.height - padding - buttonSize,
            width: w,
            height: buttonSize
        )
    }

    static func compactTrailingSize(for snapshot: FaceTimeSnapshot, sensorHeight: CGFloat) -> CGSize {
        switch snapshot.phase {
        case .ringing:
            return CGSize(width: 24, height: sensorHeight)
        case .held:
            return CGSize(width: 20, height: sensorHeight)
        case .connected where snapshot.sharingScreen:
            return CGSize(width: 22, height: sensorHeight)
        case .connecting, .connected:
            return CGSize(width: 0, height: sensorHeight)
        }
    }

    static func action(at point: CGPoint, snapshot: FaceTimeSnapshot, isRTL: Bool = false,
                       sensorHeight: CGFloat = defaultSensorHeight,
                       capabilities: FaceTimeCapabilities = .all) -> FaceTimeAction? {
        if snapshot.phase == .ringing {
            if ringingButtonFrame(0, isRTL: isRTL, sensorHeight: sensorHeight).contains(point) {
                return .decline
            }
            if ringingButtonFrame(1, isRTL: isRTL, sensorHeight: sensorHeight).contains(point),
               FaceTimeActionPolicy.allows(.answer, expected: snapshot, current: snapshot,
                                           locked: false, capabilities: capabilities) {
                return .answer
            }
            if headerFrame(sensorHeight: sensorHeight).contains(point) {
                return .openFaceTime
            }
            return nil
        }
        let slots: [(Int, FaceTimeAction)] = [
            (0, .toggleVideo), (1, .mute), (2, .holdOrSwap), (3, .openFaceTime), (4, .end)
        ]
        for (idx, act) in slots where buttonFrame(idx, isRTL: isRTL, sensorHeight: sensorHeight).contains(point) {
            return FaceTimeActionPolicy.allows(act, expected: snapshot, current: snapshot,
                                               locked: false, capabilities: capabilities) ? act : nil
        }
        if headerFrame(sensorHeight: sensorHeight).contains(point) {
            return .openFaceTime
        }
        return nil
    }

    static func interactiveRects(for snapshot: FaceTimeSnapshot, isRTL: Bool = false,
                                 sensorHeight: CGFloat = defaultSensorHeight,
                                 capabilities: FaceTimeCapabilities = .all) -> [CGRect] {
        var rects: [CGRect] = [headerFrame(sensorHeight: sensorHeight)]
        if snapshot.phase == .ringing {
            rects.append(ringingButtonFrame(0, isRTL: isRTL, sensorHeight: sensorHeight))
            if FaceTimeActionPolicy.allows(.answer, expected: snapshot, current: snapshot,
                                           locked: false, capabilities: capabilities) {
                rects.append(ringingButtonFrame(1, isRTL: isRTL, sensorHeight: sensorHeight))
            }
            return rects
        }
        let slots: [(Int, FaceTimeAction)] = [
            (0, .toggleVideo), (1, .mute), (2, .holdOrSwap), (3, .openFaceTime), (4, .end)
        ]
        for (idx, act) in slots where FaceTimeActionPolicy.allows(act, expected: snapshot, current: snapshot,
                                                                   locked: false, capabilities: capabilities) {
            rects.append(buttonFrame(idx, isRTL: isRTL, sensorHeight: sensorHeight))
        }
        return rects
    }

    static func initials(for name: String) -> String? {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.caseInsensitiveCompare("FaceTime") != .orderedSame else { return nil }
        let letters = cleaned.split(whereSeparator: \.isWhitespace).compactMap { raw -> Character? in
            let stripped = raw.trimmingCharacters(in: .punctuationCharacters)
            guard let first = stripped.first, first.isLetter else { return nil }
            return first
        }
        guard let first = letters.first else { return nil }
        if letters.count == 1 { return String(first).uppercased() }
        return (String(first) + String(letters.last!)).uppercased()
    }

    static func subtitle(_ snapshot: FaceTimeSnapshot, now: Date) -> String {
        switch snapshot.phase {
        case .ringing: return snapshot.video ? "Incoming FaceTime Video" : "Incoming FaceTime Audio"
        case .connecting: return "Connecting…"
        case .held: return "On Hold"
        case .connected:
            if snapshot.waitingForOthers { return "Waiting for Others" }
            let service = snapshot.video ? "FaceTime Video" : "FaceTime Audio"
            guard snapshot.connectedAt != nil else { return service }
            let elapsed = snapshot.elapsed(at: now)
            guard elapsed.isFinite, elapsed < Double(Int.max) / 2 else { return service }
            return service + " - " + TimerMetrics.formatCountdown(elapsed.rounded(.down))
        }
    }
}

final class FaceTimeViewModel: ObservableObject {
    @Published var snapshot: FaceTimeSnapshot
    @Published var now = Date()
    @Published var capabilities: FaceTimeCapabilities
    @Published var pressedAction: FaceTimeAction?
    @Published var pressedHeader = false
    @Published var isExpanded = true
    init(_ snapshot: FaceTimeSnapshot, capabilities: FaceTimeCapabilities = .all) {
        self.snapshot = snapshot
        self.capabilities = capabilities
    }
}

struct FaceTimeAvatar: View {
    // No contact-store access: initials monogram on solid neutral dark-gray circle, person.fill fallback.
    var name: String = "FaceTime"
    var size: CGFloat
    var body: some View {
        ZStack {
            Circle()
                .fill(Color(.sRGB, white: FaceTimeMetrics.buttonGray, opacity: 1))
            if let initials = FaceTimeMetrics.initials(for: name) {
                Text(initials)
                    .font(.system(size: round(size * 0.42), weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
            } else {
                Image(systemName: "person.fill")
                    .font(.system(size: round(size * 0.48), weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("FaceTime caller")
    }
}

private struct FaceTimeCompactAvatar: View {
    @ObservedObject var model: FaceTimeViewModel
    var size: CGFloat
    var body: some View { FaceTimeAvatar(name: model.snapshot.name, size: size) }
}

struct FaceTimeCompactTrailing: View {
    @ObservedObject var model: FaceTimeViewModel
    var sensorHeight: CGFloat
    var body: some View {
        let size = FaceTimeMetrics.compactTrailingSize(for: model.snapshot, sensorHeight: sensorHeight)
        if size.width > 0 {
            let spec: (symbol: String, color: Color) = {
                switch model.snapshot.phase {
                case .ringing:
                    return (model.snapshot.video ? "video.fill" : "phone.fill", .green)
                case .held:
                    return ("pause.fill", .secondary)
                case .connected where model.snapshot.sharingScreen:
                    return ("rectangle.on.rectangle", .green)
                case .connecting, .connected:
                    return ("", .clear)
                }
            }()
            Image(systemName: spec.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(spec.color)
                .frame(width: size.width, height: size.height)
        }
    }
}

struct FaceTimeExpanded: View {
    @ObservedObject var model: FaceTimeViewModel
    var sensorHeight: CGFloat = FaceTimeMetrics.defaultSensorHeight

    var body: some View {
        let size = FaceTimeMetrics.expandedSize(sensorHeight: sensorHeight)
        let clearance = FaceTimeMetrics.topClearance(sensorHeight: sensorHeight)
        VStack(spacing: 0) {
            header
            Spacer(minLength: 0)
            if model.snapshot.phase == .ringing {
                ringingControls
            } else {
                activeControls
            }
        }
        .padding(.top, FaceTimeMetrics.padding + clearance)
        .padding(.horizontal, FaceTimeMetrics.padding)
        .padding(.bottom, FaceTimeMetrics.padding)
        .frame(width: size.width, height: size.height)
        .foregroundStyle(.white)
    }

    private var header: some View {
        let headerPressed = model.pressedAction == .openFaceTime && model.pressedHeader
        return HStack(spacing: 8) {
            FaceTimeAvatar(name: model.snapshot.name, size: FaceTimeMetrics.avatarSize)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.snapshot.name)
                    .font(.system(size: FaceTimeMetrics.titleFont, weight: .medium))
                    .lineLimit(1)
                if model.isExpanded, model.snapshot.phase == .connected, !model.snapshot.waitingForOthers, model.snapshot.connectedAt != nil {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        subtitleText(FaceTimeMetrics.subtitle(model.snapshot, now: max(context.date, model.now)))
                    }
                } else {
                    subtitleText(FaceTimeMetrics.subtitle(model.snapshot, now: model.now))
                }
            }
            Spacer(minLength: 0)
        }
        .frame(height: FaceTimeMetrics.avatarSize)
        .contentShape(Rectangle())
        .scaleEffect(headerPressed ? 0.96 : 1.0)
        .opacity(headerPressed ? 0.75 : 1.0)
        .animation(.easeOut(duration: 0.12), value: headerPressed)
    }

    private func subtitleText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: FaceTimeMetrics.subtitleFont))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    private var ringingControls: some View {
        let canAnswer = FaceTimeActionPolicy.allows(
            .answer, expected: model.snapshot, current: model.snapshot,
            locked: false, capabilities: model.capabilities
        )
        return HStack(spacing: FaceTimeMetrics.ringingButtonSpacing) {
            ringingButton(
                "phone.down.fill",
                color: .red,
                enabled: true,
                action: .decline,
                label: "Decline"
            )
            ringingButton(
                model.snapshot.video ? "video.fill" : "phone.fill",
                color: .green,
                enabled: canAnswer,
                action: .answer,
                label: model.snapshot.hasOtherCalls ? "Hold and Answer" : "Answer"
            )
        }
        .frame(height: FaceTimeMetrics.buttonSize)
    }

    private var activeControls: some View {
        let s = model.snapshot
        let caps = model.capabilities
        let videoEnabled = FaceTimeActionPolicy.allows(.toggleVideo, expected: s, current: s, locked: false, capabilities: caps)
        let videoOff = s.video && s.phase == .connected && !s.sendingVideo
        let muteEnabled = FaceTimeActionPolicy.allows(.mute, expected: s, current: s, locked: false, capabilities: caps)
        let holdEnabled = FaceTimeActionPolicy.allows(.holdOrSwap, expected: s, current: s, locked: false, capabilities: caps)
        let isSwap = s.hasOtherCalls && caps.canSwap
        let holdSymbol = isSwap ? "arrow.left.arrow.right" : (s.phase == .held ? "play.fill" : "pause.fill")
        let holdLabel = isSwap ? "Swap calls" : (s.phase == .held ? "Resume call" : "Hold call")

        return HStack(spacing: 0) {
            control(
                videoOff ? "video.slash.fill" : "video.fill",
                enabled: videoEnabled,
                inverted: videoOff,
                destructive: false,
                action: .toggleVideo,
                label: s.sendingVideo ? "Turn camera off" : "Turn camera on"
            )
            Spacer(minLength: 0)
            control(
                s.muted ? "mic.slash.fill" : "mic.fill",
                enabled: muteEnabled,
                inverted: s.phase == .connected && s.muted,
                destructive: false,
                action: .mute,
                label: s.muted ? "Unmute" : "Mute"
            )
            Spacer(minLength: 0)
            control(
                holdSymbol,
                enabled: holdEnabled,
                inverted: s.phase == .held,
                destructive: false,
                action: .holdOrSwap,
                label: holdLabel
            )
            Spacer(minLength: 0)
            control(
                "arrow.up.forward.app.fill",
                enabled: true,
                inverted: false,
                destructive: false,
                action: .openFaceTime,
                label: "Open FaceTime"
            )
            Spacer(minLength: 0)
            control(
                "phone.down.fill",
                enabled: true,
                inverted: false,
                destructive: true,
                action: .end,
                label: "End call"
            )
        }
        .frame(height: FaceTimeMetrics.buttonSize)
    }

    private func control(_ symbol: String, enabled: Bool, inverted: Bool, destructive: Bool,
                         action: FaceTimeAction, label: String) -> some View {
        let isPressed = model.pressedAction == action && !(action == .openFaceTime && model.pressedHeader)
        let bg: Color = destructive ? .red : (inverted ? .white : Color(.sRGB, white: FaceTimeMetrics.buttonGray, opacity: 1))
        let fg: Color = (inverted && !destructive) ? .black : .white
        return Image(systemName: symbol)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(fg)
            .frame(width: FaceTimeMetrics.buttonSize, height: FaceTimeMetrics.buttonSize)
            .background(bg, in: Circle())
            .scaleEffect(isPressed ? 0.9 : 1.0)
            .opacity(isPressed ? 0.75 : (enabled ? 1.0 : 0.35))
            .animation(.easeOut(duration: 0.12), value: isPressed)
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(enabled ? "" : "Unavailable")
    }

    private func ringingButton(_ symbol: String, color: Color, enabled: Bool,
                               action: FaceTimeAction, label: String) -> some View {
        let isPressed = model.pressedAction == action
        return Image(systemName: symbol)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: FaceTimeMetrics.buttonSize)
            .background(color, in: Capsule())
            .scaleEffect(isPressed ? 0.9 : 1.0)
            .opacity(isPressed ? 0.75 : (enabled ? 1.0 : 0.35))
            .animation(.easeOut(duration: 0.12), value: isPressed)
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(enabled ? "" : "Unavailable")
    }
}

/// Local call surfaces for incoming (.ringing) and active/held FaceTime calls.
/// Lock Screen stays fail-closed (showsOnLockScreen: false, allowsLockScreenExpansion: false, no synthetic ringtone).
final class FaceTimeActivityClient {
    static let bundleID = "com.apple.InCallService"
    private static let rawID = "facetime-call"
    private let registry: ActivityRegistry
    private let bridge: FaceTimeBridge?
    private let sensorHeight: CGFloat
    private var token: UInt64 = 0
    private var active = false
    private var mode: ActivityMode = .hidden
    private var lastSnapshot: FaceTimeSnapshot?
    private var lastCapabilities: FaceTimeCapabilities
    private let model: FaceTimeViewModel
    private let leading: NSHostingView<FaceTimeCompactAvatar>
    private let trailing: NSHostingView<FaceTimeCompactTrailing>
    private let minimal: NSHostingView<FaceTimeCompactAvatar>
    private let expanded: NSHostingView<FaceTimeExpanded>
    private var workspaceObserver: NSObjectProtocol?
    var isLocked: () -> Bool = { true }
    var frontmostBundleID: () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
    var openFaceTimeHandler: () -> Bool = { FaceTimeActivityClient.openFaceTimeApp() }
    var activityID: String? { active ? "\(token)/\(Self.rawID)" : nil }
    var capabilities: FaceTimeCapabilities {
        get { model.capabilities }
        set {
            guard model.capabilities != newValue else { return }
            model.capabilities = newValue
            if let lastSnapshot { apply(lastSnapshot, appIsFrontmost: Self.isFaceTimeBundle(frontmostBundleID())) }
        }
    }
    private var pressed: (action: FaceTimeAction, expected: FaceTimeSnapshot, fromHeader: Bool)?

    static func isFaceTimeBundle(_ bundleID: String?) -> Bool {
        bundleID == "com.apple.FaceTime" || bundleID == "com.apple.InCallService"
    }

    static func openFaceTimeApp() -> Bool {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.FaceTime") else {
            return false
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config)
        return true
    }

    init(registry: ActivityRegistry, sensorHeight: CGFloat, connectBridge: Bool = true) {
        self.registry = registry
        self.sensorHeight = sensorHeight
        let initial = FaceTimeSnapshot(id: "", name: "FaceTime", phase: .connecting, video: false, muted: false, connectedAt: nil)
        let model = FaceTimeViewModel(initial)
        self.model = model
        leading = NSHostingView(rootView: FaceTimeCompactAvatar(model: model, size: 22))
        leading.frame.size = CGSize(width: 27, height: sensorHeight)
        trailing = NSHostingView(rootView: FaceTimeCompactTrailing(model: model, sensorHeight: sensorHeight))
        trailing.frame.size = CGSize(width: 0, height: sensorHeight)
        minimal = NSHostingView(rootView: FaceTimeCompactAvatar(model: model, size: 22))
        minimal.frame.size = CGSize(width: 30, height: 22)
        expanded = NSHostingView(rootView: FaceTimeExpanded(model: model, sensorHeight: sensorHeight))
        expanded.frame.size = FaceTimeMetrics.expandedSize(sensorHeight: sensorHeight)
        bridge = connectBridge ? FaceTimeBridge() : nil
        if let bridge { model.capabilities = bridge.capabilities }
        lastCapabilities = model.capabilities
        if let reply = registry.handle(ActivityMessage.hello.rawValue,
            encodeActivity(HelloRequest(version: activityProtocolVersion, pid: getpid(), bundleID: Self.bundleID))),
           let hello = decodeActivity(HelloReply.self, reply) { token = hello.token }
        bridge?.isLocked = { [weak self] in self?.isLocked() ?? true }
        bridge?.onChange = { [weak self] calls in
            guard let self else { return }
            self.apply(FaceTimeSelection.active(from: calls),
                       appIsFrontmost: Self.isFaceTimeBundle(self.frontmostBundleID()))
        }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: nil
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleID = app?.bundleIdentifier
            if Thread.isMainThread {
                self?.handleWorkspaceActivation(bundleID: bundleID)
            } else {
                DispatchQueue.main.async { [weak self] in
                    self?.handleWorkspaceActivation(bundleID: bundleID)
                }
            }
        }
    }

    deinit {
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
        }
    }

    private func handleWorkspaceActivation(bundleID: String?) {
        let effectiveBundle = bundleID ?? frontmostBundleID()
        apply(lastSnapshot, appIsFrontmost: Self.isFaceTimeBundle(effectiveBundle))
    }

    func refresh() { bridge?.refresh() }
    func setMode(_ mode: ActivityMode) {
        self.mode = mode
        model.isExpanded = (mode == .expanded)
        if mode == .expanded { model.now = Date() }
    }
    func view(for variant: ActivityVariant) -> NSView? {
        guard active else { return nil }
        if variant == .compactTrailing, trailing.frame.width <= 0 { return nil }
        return surface(variant)
    }

    func apply(_ snapshot: FaceTimeSnapshot?, appIsFrontmost: Bool = false) {
        guard token > 0 else { return }
        lastSnapshot = snapshot
        guard let snapshot, !appIsFrontmost else {
            cancelPointer()
            if active {
                active = false
                _ = registry.handle(ActivityMessage.end.rawValue,
                    encodeActivity(EndRequest(token: token, activityID: Self.rawID, dismissAfter: 0)))
            }
            return
        }
        let trailingSize = FaceTimeMetrics.compactTrailingSize(for: snapshot, sensorHeight: sensorHeight)
        let trailingChanged = trailing.frame.size != trailingSize
        let becameRinging = snapshot.phase == .ringing && (!active || model.snapshot.phase != .ringing || model.snapshot.id != snapshot.id)
        let changed = !active || model.snapshot != snapshot || trailingChanged || lastCapabilities != model.capabilities
        if model.snapshot != snapshot { model.snapshot = snapshot }
        if trailingChanged { trailing.frame.size = trailingSize }
        if changed || mode == .expanded { model.now = Date() }
        guard changed else { return }
        lastCapabilities = model.capabilities
        cancelPointer()
        let surfaces = Dictionary(uniqueKeysWithValues: [ActivityVariant.compactLeading, .compactTrailing, .minimal, .expanded].map {
            let view = surface($0)
            return ($0.rawValue, ActivitySurface(contextID: 0, width: view.frame.width, height: view.frame.height))
        })
        let isRTL = expanded.userInterfaceLayoutDirection == .rightToLeft
        let rects = FaceTimeMetrics.interactiveRects(
            for: snapshot, isRTL: isRTL, sensorHeight: sensorHeight, capabilities: model.capabilities
        ).map { ActivityRect(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height) }
        active = true
        _ = registry.handle(ActivityMessage.start.rawValue, encodeActivity(StartRequest(
            token: token,
            activityID: Self.rawID,
            kind: "facetime-call",
            priority: .high,
            surfaces: surfaces,
            showsOnLockScreen: false,
            allowsLockScreenExpansion: false,
            preferredMode: (becameRinging && !isLocked()) ? .expanded : nil,
            hidesAttachedAVModule: snapshot.phase != .ringing,
            interactiveRects: [ActivityVariant.expanded.rawValue: rects]
        )))
    }

    func cancelPointer() {
        pressed = nil
        model.pressedAction = nil
        model.pressedHeader = false
    }

    func handlePointer(at point: CGPoint, phase: IslandPanel.DragPhase) -> Bool {
        let isRTL = expanded.userInterfaceLayoutDirection == .rightToLeft
        func hitAction() -> FaceTimeAction? {
            FaceTimeMetrics.action(
                at: point, snapshot: model.snapshot, isRTL: isRTL,
                sensorHeight: sensorHeight, capabilities: model.capabilities
            )
        }
        switch phase {
        case .began:
            guard active, let action = hitAction() else { return false }
            guard !isLocked() else {
                cancelPointer()
                return true
            }
            let fromHeader = action == .openFaceTime
                && !FaceTimeMetrics.buttonFrame(3, isRTL: isRTL, sensorHeight: sensorHeight).contains(point)
                && FaceTimeMetrics.headerFrame(sensorHeight: sensorHeight).contains(point)
            pressed = (action, model.snapshot, fromHeader)
            model.pressedAction = action
            model.pressedHeader = fromHeader
            return true
        case .changed:
            guard let (action, _, fromHeader) = pressed else { return false }
            guard !isLocked() else {
                cancelPointer()
                return true
            }
            let inside = hitAction() == action
            model.pressedAction = inside ? action : nil
            model.pressedHeader = inside && fromHeader
            return true
        case .ended:
            guard let (action, expected, _) = pressed else { return false }
            cancelPointer()
            if !isLocked(), hitAction() == action {
                _ = performAction(action, expected: expected)
            }
            return true
        }
    }

    private func performAction(_ action: FaceTimeAction, expected: FaceTimeSnapshot) -> Bool {
        guard FaceTimeActionPolicy.allows(action, expected: expected, current: model.snapshot,
                                          locked: isLocked(), capabilities: model.capabilities) else {
            return false
        }
        if action == .openFaceTime {
            return openFaceTimeHandler()
        }
        return bridge?.perform(action, expected: expected) ?? false
    }

    private func surface(_ variant: ActivityVariant) -> NSView {
        switch variant {
        case .compactLeading: return leading
        case .compactTrailing: return trailing
        case .minimal: return minimal
        case .expanded: return expanded
        }
    }
}
