// AirDrop receive and Share Sheet send progress for the island (RE-27-BEHAVIOR s21).
// Subscribes to sharingd's modern `com.apple.sharing.airdrop.service` (`SFAirDropInvocationTransfersMonitor`)
// over NSXPCConnection + JSON for real sender/receiver names, multi-session counts, outgoing Share Sheet sends,
// and transfer cancellation. Falls back cleanly to `Progress.addSubscriber(forFileURL: ~/Downloads)` for incoming
// files whenever the private XPC contract is unavailable.
import AppKit
import Darwin
import Foundation
import ImageIO
import ObjectiveC
import UniformTypeIdentifiers
import notify

enum AirDropDirection: Equatable {
    case receiving
    case sending
}

enum AirDropTerminalState: Equatable {
    case cancelled
    case failed
    case declined
}

struct AirDropAskAction: Equatable {
    var id: String
    var title: String
    var systemSymbolName: String? = nil
    var operationUUID: UUID
    var parametersData: Data
    var isProminent: Bool = false
    var groupTitle: String? = nil
}

struct AirDropAskRequest: Equatable {
    var transferID: String
    var requestID: String? = nil
    var title: String
    var prompt: String
    var acceptActions: [AirDropAskAction]
    var declineAction: AirDropAskAction
    var isComposite: Bool = false
}

struct AirDropTransferRow: Equatable, Identifiable {
    var id: String
    var direction: AirDropDirection
    var fraction: Double
    var isFinished: Bool = false
    var isSaving: Bool = false
    var isWaitingForAsk: Bool = false
    var peerName: String? = nil
    var statusDescription: String? = nil
    var terminalState: AirDropTerminalState? = nil
}

struct AirDropProgress: Equatable {
    var fraction: Double
    var itemCount: Int
    var isFinished: Bool
    var direction: AirDropDirection = .receiving
    var peerName: String? = nil
    var statusDescription: String? = nil
    // Never resolve an action from another transfer's most recent URL.
    var receivedFile: URL? = nil
    var previewImage: NSImage? = nil
    var senderIcon: NSImage? = nil
    var askRequest: AirDropAskRequest? = nil
    var terminalState: AirDropTerminalState? = nil
    var isSaving: Bool = false
    var transfers: [AirDropTransferRow] = []
    var senderIsMe: Bool = false
    var receivedItemCount: Int = 1
    var itemsDescription: String? = nil

    var isTerminalFailure: Bool { terminalState != nil }
    var isWaitingForAsk: Bool { askRequest != nil && terminalState == nil && !isFinished }
    var receiveTransferIDs: [String] {
        var ids: [String] = []
        if let askID = askRequest?.transferID, !askID.isEmpty {
            ids.append(askID)
        }
        for row in transfers where row.direction == .receiving {
            if !ids.contains(row.id) { ids.append(row.id) }
        }
        return ids
    }
}

// MARK: - Per-Transfer Receive Correlation (ControlCenter -> NotificationCenter)

/// Publishes hashed 64-bit UUID tags for currently presented incoming AirDrop transfers over
/// sandbox-safe Darwin notification state slots (`com.goldengate.island.airdrop.rx.{meta,0..3}`).
/// Zero PII or filenames cross process boundaries, and unchanged states skip `notify_set_state`.
enum AirDropReceiveCorrelation {
    static let defaultPrefix = "com.goldengate.island.airdrop.rx"
    static let slotCount = 4
    static let overflowFlag: UInt64 = 0x10000

    private final class ChannelState {
        var metaToken: Int32 = NOTIFY_TOKEN_INVALID
        var slotTokens: [Int32] = Array(repeating: NOTIFY_TOKEN_INVALID, count: slotCount)
        var lastMeta: UInt64? = nil
        var lastSlots: [UInt64?] = Array(repeating: nil, count: slotCount)

        init(prefix: String) {
            _ = "\(prefix).meta".withCString { notify_register_check($0, &metaToken) }
            for i in 0..<slotCount {
                var tok: Int32 = NOTIFY_TOKEN_INVALID
                _ = "\(prefix).\(i)".withCString { notify_register_check($0, &tok) }
                slotTokens[i] = tok
            }
        }
    }

    private static let lock = NSLock()
    private static var channels: [String: ChannelState] = [:]

    private static func channelLocked(prefix: String) -> ChannelState {
        if let existing = channels[prefix] { return existing }
        let created = ChannelState(prefix: prefix)
        channels[prefix] = created
        return created
    }

    /// Deterministic FNV-1a 64-bit hash of trimmed, uppercased transfer UUID string.
    /// Returns 0 for empty/whitespace-only input; maps a zero hash to 1 so valid tags are always non-zero.
    /// Must stay byte-for-byte identical to `ggAirDropTransferTag()` in `ggapp/Legibility/NotificationSuppression.m`.
    static func tag(for transferID: String) -> UInt64 {
        let normalized = transferID.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalized.isEmpty else { return 0 }
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in normalized.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x00000100000001B3
        }
        return hash == 0 ? 1 : hash
    }

    /// Encodes `(pid, count, overflow)` into `rx.meta`: `(uint64_t)pid << 32 | (count & 0xFFFF) | (overflow ? 0x10000 : 0)`.
    static func encodeMeta(pid: pid_t, count: Int, overflow: Bool) -> UInt64 {
        guard pid > 0 else { return 0 }
        let pidBits = UInt64(UInt32(bitPattern: pid)) << 32
        let countBits = UInt64(max(0, min(count, 0xFFFF))) & 0xFFFF
        return pidBits | countBits | (overflow ? overflowFlag : 0)
    }

    /// Publishes currently presented incoming AirDrop transfer IDs for `pid`.
    /// Only invokes `notify_set_state` when slot or meta values actually change (zero IPC churn).
    @discardableResult
    static func publishPresented(
        transferIDs: [String],
        pid: pid_t = getpid(),
        prefix: String = defaultPrefix
    ) -> Int {
        guard pid > 0 else {
            return clear(pid: pid, prefix: prefix)
        }
        var uniqueTags: [UInt64] = []
        var seen: Set<UInt64> = []
        for id in transferIDs {
            let t = tag(for: id)
            guard t != 0, seen.insert(t).inserted else { continue }
            uniqueTags.append(t)
        }

        let overflow = uniqueTags.count > slotCount
        let publishedCount = overflow ? 0 : uniqueTags.count
        var desiredSlots = [UInt64](repeating: 0, count: slotCount)
        if !overflow {
            for i in 0..<publishedCount {
                desiredSlots[i] = uniqueTags[i]
            }
        }
        let desiredMeta = encodeMeta(pid: pid, count: publishedCount, overflow: overflow)

        lock.lock()
        defer { lock.unlock() }
        let ch = channelLocked(prefix: prefix)
        var writes = 0

        let prevCount = Int((ch.lastMeta ?? 0) & 0xFFFF)
        let writeMetaFirst = overflow || publishedCount < prevCount

        func writeMetaIfNeeded() {
            guard ch.lastMeta != desiredMeta else { return }
            if ch.metaToken != NOTIFY_TOKEN_INVALID {
                _ = notify_set_state(ch.metaToken, desiredMeta)
                writes += 1
            }
            ch.lastMeta = desiredMeta
        }

        func writeSlotsIfNeeded() {
            for i in 0..<slotCount {
                guard ch.lastSlots[i] != desiredSlots[i] else { continue }
                if ch.slotTokens[i] != NOTIFY_TOKEN_INVALID {
                    _ = notify_set_state(ch.slotTokens[i], desiredSlots[i])
                    writes += 1
                }
                ch.lastSlots[i] = desiredSlots[i]
            }
        }

        if writeMetaFirst {
            writeMetaIfNeeded()
            writeSlotsIfNeeded()
        } else {
            writeSlotsIfNeeded()
            writeMetaIfNeeded()
        }
        return writes
    }

    /// Writes 0 to meta and all slots; skips unchanged writes so repeated calls incur zero IPC churn.
    @discardableResult
    static func clear(pid: pid_t = getpid(), prefix: String = defaultPrefix) -> Int {
        _ = pid
        lock.lock()
        defer { lock.unlock() }
        let ch = channelLocked(prefix: prefix)
        var writes = 0
        if ch.lastMeta != 0 {
            if ch.metaToken != NOTIFY_TOKEN_INVALID {
                _ = notify_set_state(ch.metaToken, 0)
                writes += 1
            }
            ch.lastMeta = 0
        }
        for i in 0..<slotCount {
            if ch.lastSlots[i] != 0 {
                if ch.slotTokens[i] != NOTIFY_TOKEN_INVALID {
                    _ = notify_set_state(ch.slotTokens[i], 0)
                    writes += 1
                }
                ch.lastSlots[i] = 0
            }
        }
        return writes
    }
}

typealias AirDropState = AirDropProgress

/// Combined fraction of the files in flight, by bytes. itemCount is transfer sessions in 27.3 (0x10000cb9c), not files;
/// fallback NSProgress publishes per file with no session id, so concurrent files count as one session.
func airDropProgress(_ items: [(completed: Int64, total: Int64)]) -> AirDropProgress? {
    guard !items.isEmpty else { return nil }
    // Counters can arrive out of order. Bound each file before adding, without overflowing Int64.
    var total = 0.0, done = 0.0
    for item in items where item.total > 0 {
        total += Double(item.total)
        done += Double(min(max(item.completed, 0), item.total))
    }
    return AirDropProgress(fraction: total > 0 ? done / total : 0, itemCount: 1, isFinished: false)
}

/// State after the last item is unpublished: finished, or nothing when the transfer was cancelled.
func airDropEnd(cancelled: Bool) -> AirDropProgress? {
    cancelled ? nil : AirDropProgress(fraction: 1, itemCount: 1, isFinished: true)
}

/// ReadyForOpen (Show in Finder + Open) applies only to completed incoming receives, never outgoing sends or failures.
func airDropShouldShowReadyForOpen(_ progress: AirDropProgress) -> Bool {
    progress.direction == .receiving && progress.isFinished && progress.terminalState == nil && progress.askRequest == nil
}

/// Ask Request (Decline / Accept) applies only to live incoming requests awaiting user response.
func airDropShouldShowAskRequest(_ progress: AirDropProgress) -> Bool {
    progress.direction == .receiving && progress.askRequest != nil && !progress.isFinished && progress.terminalState == nil
}

/// Computes the exact incoming transfer IDs that Island may publish to `AirDropReceiveCorrelation`.
/// Fail-open for Ask: an Ask transferID is published ONLY when Island is unlocked, visible, uncovered,
/// actively presenting the Ask view, and backed by a valid XPC `blockContainer`.
func airDropPresentedReceiveIDs(
    progress: AirDropProgress?,
    isUnlocked: Bool,
    isPanelVisible: Bool,
    isPanelCovered: Bool,
    isPresentingAirDrop: Bool,
    isPresentingAskView: Bool,
    canAnswerAsk: Bool
) -> [String] {
    guard isUnlocked, isPanelVisible, !isPanelCovered, isPresentingAirDrop, let progress else { return [] }
    if airDropShouldShowAskRequest(progress) {
        if isPresentingAskView && canAnswerAsk {
            return progress.receiveTransferIDs
        }
        return progress.transfers.filter { $0.direction == .receiving && !$0.isWaitingForAsk }.map(\.id)
    }
    if airDropShouldShowReadyForOpen(progress) && progress.receivedFile == nil {
        return []
    }
    return progress.receiveTransferIDs
}

private func trimmedNonEmpty(_ s: String?) -> String? {
    let trimmed = s?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return trimmed.isEmpty ? nil : trimmed
}

/// Downsamples raw encoded image data with ImageIO so the main thread never decodes full-resolution images.
func airDropDownsampledImage(from data: Data, maxPixelSize: Int = 210) -> NSImage? {
    guard !data.isEmpty else { return nil }
    let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
    guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else { return nil }
    let thumbOptions: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary),
          cg.width > 0, cg.height > 0 else { return nil }
    return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
}

private func airDropThumbnailImage(from url: URL, maxPixelSize: Int = 210) -> NSImage? {
    let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
    guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else { return nil }
    let thumbOptions: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary),
          cg.width > 0, cg.height > 0 else { return nil }
    return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
}

/// Resolves a preview thumbnail for ReadyForOpen / Ask: ImageIO-downsampled transfer metadata image first,
/// then received image file thumbnail or macOS file/UTType icon fallback.
func airDropPreviewImage(previewData: Data?, receivedFile: URL?, maxPixelSize: Int = 210) -> NSImage? {
    if let data = previewData, !data.isEmpty {
        if let downsampled = airDropDownsampledImage(from: data, maxPixelSize: maxPixelSize) {
            return downsampled
        }
        if let img = NSImage(data: data), img.size.width > 0, img.size.height > 0 {
            return img
        }
    }
    guard let url = receivedFile, url.isFileURL else { return nil }
    let ext = url.pathExtension.lowercased()
    let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "gif", "tiff", "tif", "webp", "bmp"]
    if FileManager.default.fileExists(atPath: url.path) {
        if imageExtensions.contains(ext), let img = airDropThumbnailImage(from: url, maxPixelSize: maxPixelSize) {
            return img
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
    if !ext.isEmpty, let utType = UTType(filenameExtension: ext) {
        return NSWorkspace.shared.icon(for: utType)
    }
    return nil
}

/// ReadyForOpen lines. 27.3 sharingd (0x10026a934) switches between AIRDROP_RECEIVED_COMPLETED_TEXT
/// ("Received %1$@") when `senderIsMe == true` and AIRDROP_RECEIVED_FROM_COMPLETED_TEXT
/// ("Received %1$@ from %2$@") when `senderIsMe == false`, plus multi-item counts ("%d Items") and
/// MODERN_TRANSFER_* item descriptions. Leaving `senderIsMe == nil` preserves the compact 2-line form
/// ("Received “<file>”" / "From <sender>").
func airDropReadyText(
    fileName: String?,
    sender: String?,
    language: String,
    senderIsMe: Bool? = nil,
    itemCount: Int = 1,
    itemsDescription: String? = nil
) -> (title: String, subtitle: String) {
    let vi = language.hasPrefix("vi")
    let item: String
    if let desc = trimmedNonEmpty(itemsDescription) {
        item = desc
    } else if itemCount > 1 {
        item = vi ? "\(itemCount) mục" : "\(itemCount) Items"
    } else if let name = trimmedNonEmpty(fileName) {
        item = "“\(name)”"
    } else {
        item = "AirDrop"
    }
    let trimmedSender = trimmedNonEmpty(sender)
    let who = trimmedSender ?? (vi ? "Không xác định" : "Unknown")
    let subtitle = vi ? "Từ \(who)" : "From \(who)"
    if let isMe = senderIsMe {
        if !isMe, let knownSender = trimmedSender {
            let title = vi ? "Đã nhận \(item) từ \(knownSender)" : "Received \(item) from \(knownSender)"
            return (title, subtitle)
        }
        let title = vi ? "Đã nhận \(item)" : "Received \(item)"
        return (title, subtitle)
    }
    return (vi ? "Đã nhận \(item)" : "Received \(item)", subtitle)
}

func airDropReadyText(
    for state: AirDropState,
    fallbackSender: String? = nil,
    language: String = BannerMetrics.language
) -> (title: String, subtitle: String) {
    airDropReadyText(
        fileName: state.receivedFile?.lastPathComponent,
        sender: state.peerName ?? fallbackSender,
        language: language,
        senderIsMe: state.senderIsMe,
        itemCount: state.receivedItemCount,
        itemsDescription: state.itemsDescription
    )
}

/// Subtitle for expanded AirDropProgressView (27.3 AirDropUI 0x100037600..0x100037bd8):
/// shows `statusDescription` when non-empty (e.g. transferring bytes text); otherwise "To <name>" / "Đến <name>"
/// for outgoing sends and "From <name>" / "Từ <name>" for incoming receives.
func airDropProgressSubtitle(direction: AirDropDirection, peerName: String?, statusDescription: String?, language: String) -> String {
    if let desc = trimmedNonEmpty(statusDescription) { return desc }
    let vi = language.hasPrefix("vi")
    let who = trimmedNonEmpty(peerName) ?? (vi ? "Không xác định" : "Unknown")
    switch direction {
    case .sending: return vi ? "Đến \(who)" : "To \(who)"
    case .receiving: return vi ? "Từ \(who)" : "From \(who)"
    }
}

/// Picks the best non-empty sender display name from SFAirDropReceive.AskRequest / SFAirDropTransferMetaData.
func airDropSenderName(composite: String?, computer: String?, first: String?) -> String? {
    for candidate in [composite, computer, first] {
        if let trimmed = trimmedNonEmpty(candidate) { return trimmed }
    }
    return nil
}

// MARK: - Wire Snapshot Parsing & State Aggregation (Pure / Testable)

struct AirDropTransferRecord: Equatable {
    enum Phase: Equatable { case waitingForAsk, active, finished, failed }
    var id: String
    var direction: AirDropDirection
    var phase: Phase
    var fraction: Double
    var completedBytes: Int64
    var totalBytes: Int64
    var peerName: String?
    var statusDescription: String?
    var completedURLs: [URL]
    var isSaving: Bool = false
    var terminalState: AirDropTerminalState? = nil
    var senderIsMe: Bool = false
    var itemCount: Int = 1
    var itemsDescription: String? = nil
    var previewImageData: Data? = nil
    var senderIconData: Data? = nil
    var askRequest: AirDropAskRequest? = nil

    func asTransferRow() -> AirDropTransferRow {
        AirDropTransferRow(
            id: id,
            direction: direction,
            fraction: fraction,
            isFinished: phase == .finished,
            isSaving: isSaving,
            isWaitingForAsk: phase == .waitingForAsk,
            peerName: peerName,
            statusDescription: statusDescription,
            terminalState: terminalState
        )
    }
}

struct AirDropTransfersSnapshot: Equatable {
    var records: [AirDropTransferRecord]
}

private func parseTransferID(_ raw: Any?) -> String? {
    if let s = raw as? String { return trimmedNonEmpty(s) }
    if let d = raw as? [String: Any], let s = d["id"] as? String { return trimmedNonEmpty(s) }
    return nil
}

private func parseWireURL(_ raw: Any?) -> URL? {
    if let s = raw as? String { return URL(string: s) }
    if let d = raw as? [String: Any], let rel = d["relative"] as? String {
        let base = (d["base"] as? String).flatMap(URL.init(string:))
        return URL(string: rel, relativeTo: base)?.absoluteURL
    }
    return nil
}

private func parseWireURLs(_ raw: Any?) -> [URL] {
    guard let arr = raw as? [Any] else { return [] }
    return arr.compactMap(parseWireURL)
}

private func parseWireInt64(_ raw: Any?) -> Int64? {
    if let n = raw as? NSNumber { return n.int64Value }
    return nil
}

private func parseWireInt(_ raw: Any?) -> Int? {
    if let n = raw as? NSNumber { return n.intValue }
    return nil
}

private func parseWireDouble(_ raw: Any?) -> Double? {
    if let n = raw as? NSNumber { return n.doubleValue }
    return nil
}

private func parseWireData(_ raw: Any?) -> Data? {
    if let d = raw as? Data { return d.isEmpty ? nil : d }
    if let s = raw as? String, let d = Data(base64Encoded: s), !d.isEmpty { return d }
    if let dict = raw as? [String: Any], let inner = dict["data"] { return parseWireData(inner) }
    return nil
}

private func parseTerminalStateFromReason(_ raw: Any?) -> AirDropTerminalState? {
    if let s = raw as? String {
        let lower = s.lowercased()
        if lower.contains("declin") { return .declined }
        if lower.contains("cancel") { return .cancelled }
        return nil
    }
    if let dict = raw as? [String: Any] {
        for (k, v) in dict {
            let lower = k.lowercased()
            if lower.contains("declin") { return .declined }
            if lower.contains("cancel") { return .cancelled }
            if let nested = parseTerminalStateFromReason(v) { return nested }
        }
    }
    return nil
}

private func parseTerminalState(from state: [String: Any]) -> AirDropTerminalState? {
    if state["declined"] != nil || state["askDeclined"] != nil || state["userDeclined"] != nil {
        return .declined
    }
    if state["cancelled"] != nil || state["canceled"] != nil
        || state["userCancelled"] != nil || state["userCanceled"] != nil {
        return .cancelled
    }
    if let fail = state["transferFailed"] {
        if let dict = fail as? [String: Any] {
            for key in ["reason", "failureReason", "cancelReason", "error"] {
                if let resolved = parseTerminalStateFromReason(dict[key]) { return resolved }
            }
            if let resolved = parseTerminalStateFromReason(dict) { return resolved }
        }
        return .failed
    }
    return nil
}

/// Swift Codable encodes `[TransferIdentifier: Transfer]` as an alternating JSON array `[k0, v0, k1, v1, ...]`.
/// Also accepts a JSON object `{"uuid": v}` for flexibility.
private func extractTransferPairs(_ raw: Any?) -> [(keyID: String?, value: [String: Any])] {
    if let arr = raw as? [Any] {
        var result: [(String?, [String: Any])] = []
        var i = 0
        while i + 1 < arr.count {
            if let val = arr[i + 1] as? [String: Any] {
                result.append((parseTransferID(arr[i]), val))
            }
            i += 2
        }
        return result
    }
    if let dict = raw as? [String: Any] {
        return dict.sorted { $0.key < $1.key }.compactMap { k, v in
            guard let val = v as? [String: Any] else { return nil }
            return (trimmedNonEmpty(k), val)
        }
    }
    return []
}

private func parseAirDropProgressField(_ raw: Any?) -> (fraction: Double, completedBytes: Int64, totalBytes: Int64, urls: [URL]) {
    guard let dict = raw as? [String: Any] else { return (0, 0, 0, []) }
    if let t = dict["transferring"] as? [String: Any] {
        let copied = max(parseWireInt64(t["bytesCopied"]) ?? 0, 0)
        let total = max(parseWireInt64(t["totalBytes"]) ?? 0, 0)
        let frac = total > 0 ? min(max(Double(copied) / Double(total), 0), 1) : 0
        return (frac, copied, total, [])
    }
    if let c = dict["completed"] as? [String: Any] {
        return (1, 0, 0, parseWireURLs(c["urls"]))
    }
    return (0, 0, 0, [])
}

private func isFinderWindowPresenter(_ presenter: Any?) -> Bool {
    guard let dict = presenter as? [String: Any] else { return false }
    return dict["finderWindow"] != nil
}

private func isOnlyExchangeRequest(_ sendRequest: Any?) -> Bool {
    guard let req = sendRequest as? [String: Any],
          let typeDict = req["type"] as? [String: Any] else { return false }
    return typeDict["exchange"] != nil
}

private func parseButtonConfiguration(_ raw: Any?) -> (title: String?, symbolName: String?) {
    guard let dict = raw as? [String: Any] else { return (nil, nil) }
    if let text = dict["text"] as? [String: Any] {
        return (trimmedNonEmpty((text["localizedTitle"] as? String) ?? (text["_0"] as? String)), nil)
    }
    if let symText = dict["symbolText"] as? [String: Any] {
        return (
            trimmedNonEmpty(symText["localizedTitle"] as? String),
            trimmedNonEmpty(symText["systemName"] as? String)
        )
    }
    if let sym = dict["symbol"] as? [String: Any] {
        return (nil, trimmedNonEmpty((sym["systemName"] as? String) ?? (sym["_0"] as? String)))
    }
    return (
        trimmedNonEmpty(dict["localizedTitle"] as? String),
        trimmedNonEmpty(dict["systemName"] as? String)
    )
}

private func parseOperationUUID(_ raw: Any?) -> UUID? {
    if let s = raw as? String { return UUID(uuidString: s) }
    if let dict = raw as? [String: Any], let s = dict["uuid"] as? String { return UUID(uuidString: s) }
    return nil
}

private func encodeWireParametersData(_ raw: Any?) -> Data {
    guard let raw, !(raw is NSNull) else { return Data("{}".utf8) }
    if JSONSerialization.isValidJSONObject(raw),
       let data = try? JSONSerialization.data(withJSONObject: raw, options: [.sortedKeys]) {
        return data
    }
    return Data("{}".utf8)
}

private func parseSingleAcceptAction(_ dict: [String: Any], groupTitle: String? = nil) -> AirDropAskAction? {
    if (dict["hidden"] as? Bool) == true { return nil }
    guard let opUUID = parseOperationUUID(dict["operation"]) else { return nil }
    let btn = parseButtonConfiguration(dict["buttonConfiguration"])
    let fallbackTitle = trimmedNonEmpty(groupTitle) ?? "Accept"
    let title = btn.title ?? fallbackTitle
    let id = trimmedNonEmpty(dict["id"] as? String) ?? opUUID.uuidString
    let params = encodeWireParametersData(dict["defaultAnswer"])
    let prominent = (dict["prominent"] as? Bool) ?? false
    return AirDropAskAction(
        id: id,
        title: title,
        systemSymbolName: btn.symbolName,
        operationUUID: opUUID,
        parametersData: params,
        isProminent: prominent,
        groupTitle: groupTitle
    )
}

private func parseAcceptActionEntry(_ raw: Any) -> (actions: [AirDropAskAction], isComposite: Bool) {
    guard let dict = raw as? [String: Any] else { return ([], false) }
    if let singleWrap = dict["single"] as? [String: Any] {
        let singleDict = (singleWrap["_0"] as? [String: Any]) ?? singleWrap
        if let action = parseSingleAcceptAction(singleDict) { return ([action], false) }
        return ([], false)
    }
    if let compWrap = dict["composite"] as? [String: Any] {
        let compDict = (compWrap["_0"] as? [String: Any]) ?? compWrap
        let groupTitle = parseButtonConfiguration(compDict["buttonConfiguration"]).title
        guard let rawActions = compDict["actions"] as? [Any] else { return ([], true) }
        var parsed: [AirDropAskAction] = []
        for entry in rawActions {
            guard let item = entry as? [String: Any] else { continue }
            let singleDict: [String: Any]
            if let wrapped = item["single"] as? [String: Any] {
                singleDict = (wrapped["_0"] as? [String: Any]) ?? wrapped
            } else {
                singleDict = item
            }
            if let action = parseSingleAcceptAction(singleDict, groupTitle: groupTitle) {
                parsed.append(action)
            }
        }
        return (parsed, !parsed.isEmpty)
    }
    if dict["operation"] != nil, let action = parseSingleAcceptAction(dict) {
        return ([action], false)
    }
    return ([], false)
}

private func parseDeclineAction(_ raw: Any?) -> AirDropAskAction? {
    guard let dict = raw as? [String: Any] else { return nil }
    if (dict["hidden"] as? Bool) == true { return nil }
    guard let opUUID = parseOperationUUID(dict["operation"]) else { return nil }
    let btn = parseButtonConfiguration(dict["buttonConfiguration"])
    let id = trimmedNonEmpty(dict["id"] as? String) ?? opUUID.uuidString
    return AirDropAskAction(
        id: id,
        title: btn.title ?? "Decline",
        systemSymbolName: btn.symbolName,
        operationUUID: opUUID,
        parametersData: Data("{}".utf8),
        isProminent: false
    )
}

private func parseAskRequest(
    transferID: String,
    state: [String: Any],
    sender: String?,
    itemsDescription: String?
) -> AirDropAskRequest? {
    guard let waiting = state["waitingForAskResponse"] as? [String: Any],
          let request = waiting["request"] as? [String: Any] else { return nil }
    if (request["isAnswered"] as? Bool) == true { return nil }
    guard let style = request["style"] as? [String: Any],
          let body = (style["inline"] as? [String: Any]) ?? (style["alert"] as? [String: Any]) else {
        return nil
    }
    guard let declineAction = parseDeclineAction(body["declineAction"]),
          let rawAccepts = body["acceptActions"] as? [Any] else {
        return nil
    }
    var acceptActions: [AirDropAskAction] = []
    var isComposite = false
    for entry in rawAccepts {
        let parsed = parseAcceptActionEntry(entry)
        if parsed.isComposite { isComposite = true }
        acceptActions.append(contentsOf: parsed.actions)
    }
    guard !acceptActions.isEmpty else { return nil }
    let title = trimmedNonEmpty(body["title"] as? String) ?? sender ?? "AirDrop"
    let prompt = trimmedNonEmpty(body["prompt"] as? String) ?? itemsDescription ?? ""
    let requestID = trimmedNonEmpty(request["id"] as? String)
    return AirDropAskRequest(
        transferID: transferID,
        requestID: requestID,
        title: title,
        prompt: prompt,
        acceptActions: acceptActions,
        declineAction: declineAction,
        isComposite: isComposite || acceptActions.count > 1
    )
}

private func parseReceiveTransfer(keyID: String?, dict: [String: Any]) -> AirDropTransferRecord? {
    let ask = dict["askRequest"] as? [String: Any]
    // sharingd sets NSUserNotification.identifier (XPC req["iden"]) and resolves SFAirDropInvocations.Cancel
    // using Transfer.id.id (askRequest.id.id == map keyID), whereas dict["receiveID"] is a separate random UUID.
    guard let id = parseTransferID(keyID) ?? parseTransferID(ask?["id"]) ?? parseTransferID(dict["id"]) ?? parseTransferID(dict["receiveID"]),
          let state = dict["state"] as? [String: Any] else { return nil }
    let sender = airDropSenderName(
        composite: ask?["senderCompositeName"] as? String,
        computer: ask?["senderComputerName"] as? String,
        first: ask?["senderFirstName"] as? String
    )
    let senderIsMe = (ask?["senderIsMe"] as? Bool) ?? (dict["senderIsMe"] as? Bool) ?? false
    let itemsDescription = trimmedNonEmpty((ask?["itemsDescription"] as? String) ?? (dict["itemsDescription"] as? String))
    let previewData = parseWireData(
        ask?["smallPreviewImage"] ?? ask?["_smallPreviewImage"]
            ?? ask?["previewImage"] ?? ask?["_previewImage"]
            ?? dict["smallPreviewImage"] ?? dict["previewImage"]
    )
    let senderIconData = parseWireData(
        ask?["senderIcon"] ?? ask?["_senderIcon"] ?? dict["senderIcon"]
    )
    let fileInfo = dict["fileInfo"] as? [String: Any]
    let placeholderURLs = parseWireURLs(fileInfo?["placeholderURLs"])
    let declaredCount = parseWireInt(ask?["itemCount"] ?? fileInfo?["itemCount"]) ?? 1

    if let askRequest = parseAskRequest(transferID: id, state: state, sender: sender, itemsDescription: itemsDescription) {
        return AirDropTransferRecord(
            id: id, direction: .receiving, phase: .waitingForAsk,
            fraction: 0, completedBytes: 0, totalBytes: 0,
            peerName: sender, statusDescription: askRequest.prompt,
            completedURLs: placeholderURLs, senderIsMe: senderIsMe,
            itemCount: max(placeholderURLs.count, declaredCount),
            itemsDescription: itemsDescription,
            previewImageData: previewData,
            senderIconData: senderIconData,
            askRequest: askRequest
        )
    }
    if let t = state["transferring"] as? [String: Any] {
        let p = parseAirDropProgressField(t["progress"])
        let urls = p.urls.isEmpty ? placeholderURLs : p.urls
        return AirDropTransferRecord(
            id: id, direction: .receiving, phase: .active,
            fraction: p.fraction, completedBytes: p.completedBytes, totalBytes: p.totalBytes,
            peerName: sender, statusDescription: trimmedNonEmpty(t["transferDescription"] as? String),
            completedURLs: urls, senderIsMe: senderIsMe,
            itemCount: max(urls.count, declaredCount), itemsDescription: itemsDescription,
            previewImageData: previewData, senderIconData: senderIconData
        )
    }
    if state["autoAccepted"] != nil {
        return AirDropTransferRecord(
            id: id, direction: .receiving, phase: .active,
            fraction: 0, completedBytes: 0, totalBytes: 0,
            peerName: sender, statusDescription: nil, completedURLs: placeholderURLs,
            senderIsMe: senderIsMe, itemCount: max(placeholderURLs.count, declaredCount),
            itemsDescription: itemsDescription, previewImageData: previewData, senderIconData: senderIconData
        )
    }
    if let a = state["analyzingFullContent"] as? [String: Any] {
        let frac = min(max(parseWireDouble(a["progress"]) ?? 0, 0), 1)
        let urls = parseWireURLs(a["transferredURLs"])
        let resolvedURLs = urls.isEmpty ? placeholderURLs : urls
        return AirDropTransferRecord(
            id: id, direction: .receiving, phase: .active,
            fraction: frac, completedBytes: 0, totalBytes: 0,
            peerName: sender, statusDescription: nil, completedURLs: resolvedURLs,
            senderIsMe: senderIsMe, itemCount: max(resolvedURLs.count, declaredCount),
            itemsDescription: itemsDescription, previewImageData: previewData, senderIconData: senderIconData
        )
    }
    if let imp = (state["importing"] as? [String: Any]) ?? (state["saving"] as? [String: Any]) {
        let frac = min(max(parseWireDouble(imp["progress"]) ?? 0, 0), 1)
        let urls = parseWireURLs(imp["transferredURLs"])
        let resolvedURLs = urls.isEmpty ? placeholderURLs : urls
        return AirDropTransferRecord(
            id: id, direction: .receiving, phase: .active,
            fraction: frac, completedBytes: 0, totalBytes: 0,
            peerName: sender, statusDescription: nil, completedURLs: resolvedURLs,
            isSaving: true, senderIsMe: senderIsMe, itemCount: max(resolvedURLs.count, declaredCount),
            itemsDescription: itemsDescription, previewImageData: previewData, senderIconData: senderIconData
        )
    }
    for finishedKey in ["waitingForOpenResponse", "waitingForOpenDestinationResponse", "opening", "completedSuccessfully"] {
        if let fin = state[finishedKey] as? [String: Any] {
            let urls = [
                parseWireURLs(fin["openedURLs"]),
                parseWireURLs(fin["importedURLs"]),
                parseWireURLs(fin["transferredURLs"]),
                placeholderURLs,
            ].first(where: { !$0.isEmpty }) ?? []
            return AirDropTransferRecord(
                id: id, direction: .receiving, phase: .finished,
                fraction: 1, completedBytes: 0, totalBytes: 0,
                peerName: sender, statusDescription: nil, completedURLs: urls,
                senderIsMe: senderIsMe, itemCount: max(urls.count, declaredCount),
                itemsDescription: itemsDescription, previewImageData: previewData, senderIconData: senderIconData
            )
        }
    }
    if let terminal = parseTerminalState(from: state) {
        return AirDropTransferRecord(
            id: id, direction: .receiving, phase: .failed,
            fraction: 0, completedBytes: 0, totalBytes: 0,
            peerName: sender, statusDescription: nil, completedURLs: [],
            terminalState: terminal, senderIsMe: senderIsMe,
            itemCount: max(placeholderURLs.count, declaredCount),
            itemsDescription: itemsDescription, previewImageData: previewData, senderIconData: senderIconData
        )
    }
    // Other pre-accept states (created, analyizingPreview, etc.) stay off the island.
    return nil
}

private func parseSendTransfer(keyID: String?, dict: [String: Any]) -> AirDropTransferRecord? {
    // 27.3 AirDropTransferSessionsController excludes Finder AirDrop window sends (rendered inline in Finder)
    // and contact-only exchanges (.exchange).
    if isFinderWindowPresenter(dict["presenter"]) || isOnlyExchangeRequest(dict["sendRequest"]) {
        return nil
    }
    guard let id = parseTransferID(dict["id"]) ?? keyID,
          let state = dict["state"] as? [String: Any] else { return nil }
    let receiver = trimmedNonEmpty(dict["receiverName"] as? String)

    if let t = state["transferring"] as? [String: Any] {
        let p = parseAirDropProgressField(t["progress"])
        return AirDropTransferRecord(
            id: id, direction: .sending, phase: .active,
            fraction: p.fraction, completedBytes: p.completedBytes, totalBytes: p.totalBytes,
            peerName: receiver, statusDescription: trimmedNonEmpty(t["transferDescription"] as? String),
            completedURLs: []
        )
    }
    if let a = state["analyzingFullContent"] as? [String: Any] {
        let frac = min(max(parseWireDouble(a["progress"]) ?? 0, 0), 1)
        return AirDropTransferRecord(
            id: id, direction: .sending, phase: .active,
            fraction: frac, completedBytes: 0, totalBytes: 0,
            peerName: receiver, statusDescription: nil, completedURLs: []
        )
    }
    if let imp = (state["importing"] as? [String: Any]) ?? (state["saving"] as? [String: Any]) {
        let frac = min(max(parseWireDouble(imp["progress"]) ?? 0, 0), 1)
        return AirDropTransferRecord(
            id: id, direction: .sending, phase: .active,
            fraction: frac, completedBytes: 0, totalBytes: 0,
            peerName: receiver, statusDescription: nil, completedURLs: [],
            isSaving: true
        )
    }
    if state["created"] != nil || state["waitingForAskResponse"] != nil
        || state["waitingForPin"] != nil || state["pinFailure"] != nil {
        return AirDropTransferRecord(
            id: id, direction: .sending, phase: .active,
            fraction: 0, completedBytes: 0, totalBytes: 0,
            peerName: receiver, statusDescription: nil, completedURLs: []
        )
    }
    if state["completedSuccessfully"] != nil {
        return AirDropTransferRecord(
            id: id, direction: .sending, phase: .finished,
            fraction: 1, completedBytes: 0, totalBytes: 0,
            peerName: receiver, statusDescription: nil, completedURLs: []
        )
    }
    if let terminal = parseTerminalState(from: state) {
        return AirDropTransferRecord(
            id: id, direction: .sending, phase: .failed,
            fraction: 0, completedBytes: 0, totalBytes: 0,
            peerName: receiver, statusDescription: nil, completedURLs: [],
            terminalState: terminal
        )
    }
    return nil
}

/// Parses raw JSON bytes from `SFAirDropInvocationTransfersMonitor` (`SFAirDrop.Transfers`).
func parseAirDropTransfersSnapshot(_ data: Data) -> AirDropTransfersSnapshot? {
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    var records: [AirDropTransferRecord] = []
    for pair in extractTransferPairs(root["receiveTransfers"]) {
        if let r = parseReceiveTransfer(keyID: pair.keyID, dict: pair.value) { records.append(r) }
    }
    for pair in extractTransferPairs(root["sendTransfers"]) {
        if let r = parseSendTransfer(keyID: pair.keyID, dict: pair.value) { records.append(r) }
    }
    return AirDropTransfersSnapshot(records: records)
}

/// Stateful transition reducer for streamed `SFAirDrop.Transfers` snapshots.
/// Deduplicates already-seen terminal transfers (including pre-existing ones on initial subscribe) so ReadyForOpen
/// fires exactly once per completed receive and cancelled/failed transfers clear the island cleanly.
struct AirDropSnapshotTracker {
    struct Output: Equatable {
        var progress: AirDropProgress?
        var lastFile: URL?
        var lastSender: String?
        var activeTransferIDs: [String]
        var activeAskRequests: [String: AirDropAskRequest] = [:]
        var emittedReceiveFinish: Bool
        var sawReceiveFailure: Bool
        var shouldEmit: Bool
    }

    private var initialized = false
    private var seenTerminalIDs: Set<String> = []
    private var activeIDs: Set<String> = []
    private var hadVisibleAsk = false
    private var pendingReceives: [AirDropTransferRecord] = []
    private var cachedAskImages: (id: String, preview: NSImage?, senderIcon: NSImage?)?

    mutating func reset() { self = Self() }

    mutating func nextReceive() -> AirDropProgress? {
        guard activeIDs.isEmpty, !hadVisibleAsk, !pendingReceives.isEmpty else { return nil }
        let receive = pendingReceives.removeFirst()
        let file = receive.completedURLs.last(where: { $0.isFileURL })
        let preview = airDropPreviewImage(previewData: receive.previewImageData, receivedFile: file)
        return AirDropProgress(
            fraction: 1,
            itemCount: 1,
            isFinished: true,
            direction: .receiving,
            peerName: receive.peerName,
            receivedFile: file,
            previewImage: preview,
            transfers: [receive.asTransferRow()],
            senderIsMe: receive.senderIsMe,
            receivedItemCount: max(receive.completedURLs.count, receive.itemCount, 1),
            itemsDescription: receive.itemsDescription
        )
    }

    private mutating func resolvedAskImages(for record: AirDropTransferRecord) -> (preview: NSImage?, senderIcon: NSImage?) {
        if let cached = cachedAskImages, cached.id == record.id {
            return (cached.preview, cached.senderIcon)
        }
        let preview = record.previewImageData.flatMap { airDropDownsampledImage(from: $0, maxPixelSize: 210) }
        let senderIcon = record.senderIconData.flatMap { airDropDownsampledImage(from: $0, maxPixelSize: 120) }
        cachedAskImages = (record.id, preview, senderIcon)
        return (preview, senderIcon)
    }

    mutating func apply(
        _ snapshot: AirDropTransfersSnapshot,
        allowAskRequests: Bool = false,
        answeredAskIDs: Set<String> = []
    ) -> Output {
        let presentIDs = Set(snapshot.records.map(\.id))
        seenTerminalIDs = seenTerminalIDs.intersection(presentIDs)

        let askRecords = allowAskRequests
            ? snapshot.records.filter { $0.phase == .waitingForAsk && $0.askRequest != nil && !answeredAskIDs.contains($0.id) }
            : []
        let active = snapshot.records.filter { $0.phase == .active }
        var newlyFinished = snapshot.records.filter { $0.phase == .finished && !seenTerminalIDs.contains($0.id) }
        var newlyFailed = snapshot.records.filter { $0.phase == .failed && !seenTerminalIDs.contains($0.id) }

        if !initialized {
            initialized = true
            newlyFinished = []
            newlyFailed = []
        }
        for r in snapshot.records where r.phase == .finished || r.phase == .failed {
            seenTerminalIDs.insert(r.id)
        }

        let sawReceiveFail = newlyFailed.contains { $0.direction == .receiving }
        for record in newlyFinished where record.direction == .receiving {
            if !pendingReceives.contains(where: { $0.id == record.id }) { pendingReceives.append(record) }
        }
        let hadActive = !activeIDs.isEmpty
        let wasShowingAsk = hadVisibleAsk
        activeIDs = Set(active.map(\.id))

        if let primaryAsk = askRecords.first, let askReq = primaryAsk.askRequest {
            hadVisibleAsk = true
            var askMap: [String: AirDropAskRequest] = [:]
            for r in askRecords {
                if let req = r.askRequest { askMap[r.id] = req }
            }
            let images = resolvedAskImages(for: primaryAsk)
            let rows = [primaryAsk.asTransferRow()] + active.map { $0.asTransferRow() }
            return Output(
                progress: AirDropProgress(
                    fraction: 0,
                    itemCount: max(1, askRecords.count + active.count),
                    isFinished: false,
                    direction: .receiving,
                    peerName: primaryAsk.peerName,
                    statusDescription: askReq.prompt,
                    previewImage: images.preview,
                    senderIcon: images.senderIcon,
                    askRequest: askReq,
                    transfers: rows,
                    senderIsMe: primaryAsk.senderIsMe,
                    receivedItemCount: max(primaryAsk.itemCount, 1),
                    itemsDescription: primaryAsk.itemsDescription
                ),
                lastFile: nil,
                lastSender: primaryAsk.peerName,
                activeTransferIDs: active.map(\.id),
                activeAskRequests: askMap,
                emittedReceiveFinish: false,
                sawReceiveFailure: sawReceiveFail,
                shouldEmit: true
            )
        }

        hadVisibleAsk = false
        cachedAskImages = nil

        if !active.isEmpty {
            let allHaveBytes = active.allSatisfy { $0.totalBytes > 0 }
            let fraction: Double
            if allHaveBytes {
                fraction = airDropProgress(active.map { ($0.completedBytes, $0.totalBytes) })?.fraction ?? 0
            } else {
                let sum = active.reduce(0.0) { $0 + min(max($1.fraction, 0), 1) }
                fraction = min(max(sum / Double(active.count), 0), 1)
            }
            let primary = active.first(where: { $0.direction == .receiving }) ?? active[0]
            let receiveRecords = active.filter { $0.direction == .receiving }
            let sender = receiveRecords.compactMap(\.peerName).first
            let file = receiveRecords.flatMap(\.completedURLs).last
            let allSaving = active.allSatisfy(\.isSaving)
            return Output(
                progress: AirDropProgress(
                    fraction: fraction,
                    itemCount: active.count,
                    isFinished: false,
                    direction: primary.direction,
                    peerName: primary.peerName,
                    statusDescription: primary.statusDescription,
                    isSaving: allSaving,
                    transfers: active.map { $0.asTransferRow() }
                ),
                lastFile: file,
                lastSender: sender,
                activeTransferIDs: active.map(\.id),
                activeAskRequests: [:],
                emittedReceiveFinish: false,
                sawReceiveFailure: sawReceiveFail,
                shouldEmit: true
            )
        }

        // Duplicate idle snapshots must not advance the queue behind a visible Ready card.
        if hadActive || wasShowingAsk || !newlyFinished.isEmpty, let receive = nextReceive() {
            return Output(progress: receive, lastFile: receive.receivedFile, lastSender: receive.peerName,
                          activeTransferIDs: [], activeAskRequests: [:],
                          emittedReceiveFinish: true, sawReceiveFailure: sawReceiveFail, shouldEmit: true)
        }
        if let sent = newlyFinished.first(where: { $0.direction == .sending }) {
            let progress = AirDropProgress(fraction: 1, itemCount: 1, isFinished: true, direction: .sending, peerName: sent.peerName)
            return Output(progress: progress, lastFile: nil, lastSender: nil, activeTransferIDs: [],
                          activeAskRequests: [:],
                          emittedReceiveFinish: false, sawReceiveFailure: sawReceiveFail, shouldEmit: true)
        }

        if let failed = newlyFailed.first {
            let terminal = failed.terminalState ?? .failed
            let progress = AirDropProgress(
                fraction: 0,
                itemCount: newlyFailed.count,
                isFinished: false,
                direction: failed.direction,
                peerName: failed.peerName,
                statusDescription: failed.statusDescription,
                terminalState: terminal,
                transfers: newlyFailed.map { $0.asTransferRow() }
            )
            return Output(
                progress: progress,
                lastFile: nil,
                lastSender: failed.peerName,
                activeTransferIDs: [],
                activeAskRequests: [:],
                emittedReceiveFinish: false,
                sawReceiveFailure: sawReceiveFail,
                shouldEmit: true
            )
        }

        if hadActive || wasShowingAsk {
            return Output(
                progress: nil,
                lastFile: nil,
                lastSender: nil,
                activeTransferIDs: [],
                activeAskRequests: [:],
                emittedReceiveFinish: false,
                sawReceiveFailure: sawReceiveFail,
                shouldEmit: true
            )
        }

        return Output(
            progress: nil,
            lastFile: nil,
            lastSender: nil,
            activeTransferIDs: [],
            activeAskRequests: [:],
            emittedReceiveFinish: false,
            sawReceiveFailure: false,
            shouldEmit: false
        )
    }
}

// MARK: - Live XPC Client (`com.apple.sharing.airdrop.service`)

@objc(SFXPCInvocationProtocol)
private protocol AirDropXPCInvocationProtocol {
    func invoke(
        _ invocation: AnyObject,
        parametersData: Data,
        parametersAsyncSequenceContainer: AnyObject?,
        parametersBlocksContainer: AnyObject?,
        sync: Bool,
        completion: @escaping (Data?, AnyObject?, AnyObject?, AnyObject?) -> Void
    )
}

@objc private protocol AirDropXPCSeqContainerProxy {
    @objc(xpcMakeAsyncIteratorFor:completion:)
    func xpcMakeAsyncIterator(for uuid: UUID, completion: @escaping (AnyObject?, AnyObject?, AnyObject?) -> Void)
}

@objc private protocol AirDropXPCIteratorProxy {
    @objc(xpcCancel)
    func xpcCancel()
    @objc(xpcNextWithCompletion:)
    func xpcNext(completion: @escaping (Data?, AnyObject?) -> Void)
}

@objc(_SFXPCBlockContainerProtocol)
private protocol AirDropXPCBlockContainerProxy {
    @objc(invoke:parametersData:parametersAsyncSequenceContainer:parametersBlocksContainer:sync:completion:)
    func invoke(
        _ uuid: UUID,
        parametersData: Data,
        parametersAsyncSequenceContainer: AnyObject?,
        parametersBlocksContainer: AnyObject?,
        sync: Bool,
        completion: @escaping (Data?, AnyObject?, AnyObject?, AnyObject?) -> Void
    )
}

/// Fail-closed NSXPCConnection client for sharingd's `com.apple.sharing.airdrop.service`.
/// Streams `SFAirDropInvocationTransfersMonitor` JSON snapshots and supports `SFAirDropInvocations.Cancel`
/// plus `_SFXPCBlockContainerProtocol` invocation for Ask Accept/Decline.
final class AirDropTransfersXPCClient: @unchecked Sendable {
    private static let serviceName = "com.apple.sharing.airdrop.service"
    private static let sharingPath = "/System/Library/PrivateFrameworks/Sharing.framework/Sharing"
    static let blockInvokeSelectorName = "invoke:parametersData:parametersAsyncSequenceContainer:parametersBlocksContainer:sync:completion:"
    static let expectedBlockInvokeEncoding = "v60@0:8@16@24@32@40c48@?52"

    private let queue = DispatchQueue(label: "com.goldengate.island.airdrop.xpc")
    private let blockLock = NSLock()
    // One owner on the XPC queue. An old snapshot may still be waiting for main when the iterator is replaced.
    final class Subscription: Sendable {
        func deliver(_ body: @escaping () -> Void) {
            DispatchQueue.main.async { [weak self] in
                guard self != nil else { return }
                body()
            }
        }
    }
    private var subscription: Subscription?
    private var connection: NSXPCConnection?
    private var iteratorObject: AnyObject?
    private var blockContainerObject: AnyObject?
    private var invokedBlockUUIDs: Set<UUID> = []
    private var stopped = false
    private var reconnectAttempt = 0
    private var reconnectWork: DispatchWorkItem?
    private var cancelClass: NSObject.Type?
    private var monitorClass: NSObject.Type?
    var onSnapshotData: ((Data) -> Void)?
    var onBlockContainerAvailabilityChanged: ((Bool) -> Void)?

    /// Verifies exact `_SFXPCBlockContainerProtocol` selector and ObjC type encoding at runtime.
    static func blockContainerEncodingValid() -> Bool {
        guard dlopen(sharingPath, RTLD_LAZY) != nil,
              let proto = objc_getProtocol("_SFXPCBlockContainerProtocol") else { return false }
        let desc = protocol_getMethodDescription(proto, NSSelectorFromString(blockInvokeSelectorName), true, true)
        guard desc.name != nil, let types = desc.types else { return false }
        return String(cString: types) == expectedBlockInvokeEncoding
    }

    static func validateBlockContainer(_ obj: AnyObject?) -> Bool {
        guard let obj, blockContainerEncodingValid() else { return false }
        return obj.responds(to: NSSelectorFromString(blockInvokeSelectorName))
    }

    var hasValidBlockContainer: Bool {
        blockLock.lock()
        defer { blockLock.unlock() }
        return !stopped && blockContainerObject != nil
    }

    /// Runtime ABI & ObjC protocol/class check; returns nil when all required contracts are present.
    static func compatibilityFailure() -> String? {
        guard dlopen(sharingPath, RTLD_LAZY) != nil else { return "Sharing.framework unavailable" }
        let requiredProtocols: [(String, [String])] = [
            ("SFXPCInvocationProtocol", ["invoke:parametersData:parametersAsyncSequenceContainer:parametersBlocksContainer:sync:completion:"]),
            ("Sharing._SFXPCAsyncSequenceContainerProtocol", ["xpcMakeAsyncIteratorFor:completion:"]),
            ("Sharing._SFXPCAsyncIteratorProtocol", ["xpcNextWithCompletion:", "xpcCancel"]),
            ("_SFXPCBlockContainerProtocol", [blockInvokeSelectorName]),
        ]
        for (protoName, selectors) in requiredProtocols {
            guard let proto = objc_getProtocol(protoName) else { return "missing protocol \(protoName)" }
            for selName in selectors {
                let desc = protocol_getMethodDescription(proto, NSSelectorFromString(selName), true, true)
                if desc.name == nil { return "missing protocol method \(protoName).\(selName)" }
            }
        }
        guard NSClassFromString("SFXPCInvocation") != nil else { return "missing class SFXPCInvocation" }
        guard NSClassFromString("_SFXPCError") != nil else { return "missing class _SFXPCError" }
        let tmCls: AnyClass? = NSClassFromString("SFAirDropInvocationTransfersMonitor")
        if let methodFailure = ggMethodFailure(tmCls, "init", "@16@0:8") { return methodFailure }
        guard tmCls is NSObject.Type else { return "wrong class SFAirDropInvocationTransfersMonitor" }
        return nil
    }

    func start() -> Bool {
        guard Self.compatibilityFailure() == nil else { return false }
        queue.async { [weak self] in
            guard let self, !self.stopped else { return }
            self.connectLocked()
        }
        return true
    }

    func stop() {
        blockLock.lock()
        stopped = true
        let hadBlock = blockContainerObject != nil
        blockContainerObject = nil
        invokedBlockUUIDs.removeAll()
        blockLock.unlock()
        if hadBlock {
            DispatchQueue.main.async { [weak self] in
                self?.onBlockContainerAvailabilityChanged?(false)
            }
        }
        // The monitor drops its last reference immediately after requesting stop.
        queue.async {
            self.reconnectWork?.cancel()
            self.reconnectWork = nil
            self.teardownLocked()
        }
    }

    /// Invokes a block UUID on the retained `_SFXPCBlockContainerProtocol` proxy with double-invocation guard.
    /// Returns false (fail-open) if disconnected, missing/invalid blockContainer, or already invoked.
    @discardableResult
    func invokeBlock(uuid: UUID, parametersData: Data, completion: ((Bool) -> Void)? = nil) -> Bool {
        blockLock.lock()
        guard !stopped,
              let blockObj = blockContainerObject,
              Self.validateBlockContainer(blockObj),
              !invokedBlockUUIDs.contains(uuid) else {
            blockLock.unlock()
            return false
        }
        if invokedBlockUUIDs.count >= 256 { invokedBlockUUIDs.removeAll() }
        invokedBlockUUIDs.insert(uuid)
        blockLock.unlock()

        queue.async { [weak self] in
            guard let self else { return }
            self.blockLock.lock()
            let stillStopped = self.stopped
            self.blockLock.unlock()
            guard !stillStopped else {
                completion?(false)
                return
            }
            let proxy = unsafeBitCast(blockObj, to: AirDropXPCBlockContainerProxy.self)
            proxy.invoke(
                uuid,
                parametersData: parametersData,
                parametersAsyncSequenceContainer: nil,
                parametersBlocksContainer: nil,
                sync: false
            ) { _, _, _, err in
                completion?(err == nil)
            }
        }
        return true
    }

    /// Test helper to inject a mock `_SFXPCBlockContainerProtocol` object without live sharingd XPC.
    func installBlockContainerForTesting(_ obj: AnyObject?) {
        let valid = Self.validateBlockContainer(obj)
        blockLock.lock()
        blockContainerObject = valid ? obj : nil
        invokedBlockUUIDs.removeAll()
        blockLock.unlock()
        onBlockContainerAvailabilityChanged?(valid)
    }

    func cancelTransfer(id: String) {
        guard let payload = try? JSONSerialization.data(withJSONObject: ["id": id]) else { return }
        queue.async { [weak self] in
            guard let self, !self.stopped,
                  let cancelCls = self.cancelClass,
                  let conn = self.connection,
                  let proxy = conn.remoteObjectProxyWithErrorHandler({ _ in }) as? AirDropXPCInvocationProtocol else {
                return
            }
            proxy.invoke(cancelCls.init(), parametersData: payload, parametersAsyncSequenceContainer: nil,
                         parametersBlocksContainer: nil, sync: false) { _, _, _, _ in }
        }
    }

    private func buildInterface() -> (NSXPCInterface, NSObject.Type, NSObject.Type?)? {
        guard let invProto = objc_getProtocol("SFXPCInvocationProtocol"),
              let seqProto = objc_getProtocol("Sharing._SFXPCAsyncSequenceContainerProtocol"),
              let iterProto = objc_getProtocol("Sharing._SFXPCAsyncIteratorProtocol"),
              let blkProto = objc_getProtocol("_SFXPCBlockContainerProtocol"),
              let invBaseCls: AnyClass = NSClassFromString("SFXPCInvocation"),
              let tmCls = NSClassFromString("SFAirDropInvocationTransfersMonitor") as? NSObject.Type,
              let errCls: AnyClass = NSClassFromString("_SFXPCError") else {
            return nil
        }
        let cancelCls: NSObject.Type? = {
            let c: AnyClass? = NSClassFromString("_TtCO7Sharing20SFAirDropInvocations6Cancel")
            guard ggMethodFailure(c, "init", "@16@0:8") == nil else { return nil }
            return c as? NSObject.Type
        }()

        let invIface = NSXPCInterface(with: invProto)
        let seqIface = NSXPCInterface(with: seqProto)
        let iterIface = NSXPCInterface(with: iterProto)
        let blkIface = NSXPCInterface(with: blkProto)

        let invokeSel = NSSelectorFromString(Self.blockInvokeSelectorName)
        var invClasses: [AnyClass] = [invBaseCls, tmCls]
        if let cancelCls { invClasses.append(cancelCls) }
        if let set = NSSet(array: invClasses) as? Set<AnyHashable> {
            invIface.setClasses(set, for: invokeSel, argumentIndex: 0, ofReply: false)
        }
        invIface.setInterface(seqIface, for: invokeSel, argumentIndex: 2, ofReply: false)
        invIface.setInterface(blkIface, for: invokeSel, argumentIndex: 3, ofReply: false)
        invIface.setInterface(seqIface, for: invokeSel, argumentIndex: 1, ofReply: true)
        invIface.setInterface(blkIface, for: invokeSel, argumentIndex: 2, ofReply: true)
        if let errSet = NSSet(object: errCls) as? Set<AnyHashable> {
            invIface.setClasses(errSet, for: invokeSel, argumentIndex: 3, ofReply: true)
        }

        blkIface.setInterface(seqIface, for: invokeSel, argumentIndex: 2, ofReply: false)
        blkIface.setInterface(blkIface, for: invokeSel, argumentIndex: 3, ofReply: false)
        blkIface.setInterface(seqIface, for: invokeSel, argumentIndex: 1, ofReply: true)
        blkIface.setInterface(blkIface, for: invokeSel, argumentIndex: 2, ofReply: true)
        if let errSet = NSSet(object: errCls) as? Set<AnyHashable> {
            blkIface.setClasses(errSet, for: invokeSel, argumentIndex: 3, ofReply: true)
        }

        let makeIterSel = NSSelectorFromString("xpcMakeAsyncIteratorFor:completion:")
        seqIface.setInterface(iterIface, for: makeIterSel, argumentIndex: 0, ofReply: true)
        seqIface.setInterface(seqIface, for: makeIterSel, argumentIndex: 1, ofReply: true)
        seqIface.setInterface(blkIface, for: makeIterSel, argumentIndex: 2, ofReply: true)

        let nextSel = NSSelectorFromString("xpcNextWithCompletion:")
        if let errSet = NSSet(object: errCls) as? Set<AnyHashable> {
            iterIface.setClasses(errSet, for: nextSel, argumentIndex: 1, ofReply: true)
        }

        return (invIface, tmCls, cancelCls)
    }

    private func connectLocked() {
        teardownLocked()
        guard let (invIface, tmCls, cancelCls) = buildInterface() else { return }
        monitorClass = tmCls
        cancelClass = cancelCls

        let conn = NSXPCConnection(machServiceName: Self.serviceName, options: [])
        conn.remoteObjectInterface = invIface
        let channel = Subscription()
        subscription = channel
        let reconnect: @Sendable () -> Void = { [weak self, weak channel] in
            self?.queue.async { [weak self, weak channel] in
                guard let self, let channel, self.subscription === channel else { return }
                self.scheduleReconnectLocked()
            }
        }
        conn.interruptionHandler = reconnect
        conn.invalidationHandler = reconnect
        conn.resume()
        connection = conn

        guard let proxy = conn.remoteObjectProxyWithErrorHandler({ _ in reconnect() }) as? AirDropXPCInvocationProtocol else {
            scheduleReconnectLocked()
            return
        }

        proxy.invoke(tmCls.init(), parametersData: Data("{}".utf8),
                     parametersAsyncSequenceContainer: nil, parametersBlocksContainer: nil, sync: false) { [weak self] respData, respSeq, _, err in
            self?.queue.async {
                guard let self, !self.stopped, self.connection === conn else { return }
                guard err == nil,
                      let respData,
                      let obj = try? JSONSerialization.jsonObject(with: respData) as? [String: Any],
                      let uuidStr = obj["uuid"] as? String,
                      let uuid = UUID(uuidString: uuidStr),
                      let respSeq else {
                    self.scheduleReconnectLocked()
                    return
                }
                let seqProxy = unsafeBitCast(respSeq, to: AirDropXPCSeqContainerProxy.self)
                seqProxy.xpcMakeAsyncIterator(for: uuid) { [weak self] iterObj, _, blockObj in
                    self?.queue.async {
                        guard let self, !self.stopped, self.connection === conn else { return }
                        guard let iterObj else {
                            self.scheduleReconnectLocked()
                            return
                        }
                        self.reconnectAttempt = 0
                        self.iteratorObject = iterObj
                        let blockValid = Self.validateBlockContainer(blockObj)
                        self.blockLock.lock()
                        self.blockContainerObject = blockValid ? blockObj : nil
                        self.invokedBlockUUIDs.removeAll()
                        self.blockLock.unlock()
                        self.subscription?.deliver { [weak self] in
                            self?.onBlockContainerAvailabilityChanged?(blockValid)
                        }
                        self.pumpNextLocked(conn: conn, iterObj: iterObj)
                    }
                }
            }
        }
    }

    private func pumpNextLocked(conn: NSXPCConnection, iterObj: AnyObject) {
        let iter = unsafeBitCast(iterObj, to: AirDropXPCIteratorProxy.self)
        iter.xpcNext { [weak self] data, err in
            self?.queue.async {
                guard let self, !self.stopped, self.connection === conn, self.iteratorObject === iterObj else { return }
                guard err == nil, let data else {
                    self.scheduleReconnectLocked()
                    return
                }
                self.subscription?.deliver { [weak self] in
                    self?.onSnapshotData?(data)
                }
                self.pumpNextLocked(conn: conn, iterObj: iterObj)
            }
        }
    }

    private func teardownLocked() {
        subscription = nil
        blockLock.lock()
        let hadBlock = blockContainerObject != nil
        blockContainerObject = nil
        invokedBlockUUIDs.removeAll()
        blockLock.unlock()
        if hadBlock {
            DispatchQueue.main.async { [weak self] in
                self?.onBlockContainerAvailabilityChanged?(false)
            }
        }
        if let iterObj = iteratorObject {
            unsafeBitCast(iterObj, to: AirDropXPCIteratorProxy.self).xpcCancel()
            iteratorObject = nil
        }
        if let conn = connection {
            conn.interruptionHandler = nil
            conn.invalidationHandler = nil
            conn.invalidate()
            connection = nil
        }
    }

    private func scheduleReconnectLocked() {
        guard !stopped else { return }
        teardownLocked()
        reconnectWork?.cancel()
        reconnectAttempt = min(reconnectAttempt + 1, 5)
        let delay = min(Double(1 << reconnectAttempt), 30.0)
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.stopped else { return }
            self.connectLocked()
        }
        reconnectWork = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

/// Reports combined receive and Share Sheet send progress on the main queue; nil when idle.
/// Primary source: live `com.apple.sharing.airdrop.service` (`SFAirDropInvocationTransfersMonitor`).
/// Fallback/supplement: `Progress.addSubscriber(forFileURL: ~/Downloads)` (receiving files only).
final class AirDropMonitor: @unchecked Sendable {   // state touched on the main queue only
    var onChange: ((AirDropProgress?) -> Void)?
    /// Optional hook for tests to observe per-ID cancellations without live sharingd side effects.
    var onCancelTransferID: ((String) -> Void)?
    /// Optional hook for tests to observe/intercept Ask Accept/Decline block invocations without live sharingd.
    var onInvokeAskBlock: ((UUID, Data) -> Bool)?
    /// Retention window for terminal .cancelled / .failed / .declined state before clearing to nil [I].
    var terminalRetentionDuration: TimeInterval = 2.5
    /// Last incoming sender display name resolved from `SFAirDropReceive.AskRequest`.
    private(set) var lastSender: String?
    private var items: [ObjectIdentifier: (Progress, NSKeyValueObservation)] = [:]
    private var subscriber: Any?
    private var xpcClient: AirDropTransfersXPCClient?
    private var tracker = AirDropSnapshotTracker()
    private var xpcActiveIDs: [String] = []
    private var activeAskRequests: [String: AirDropAskRequest] = [:]
    private var answeredAskIDs: Set<String> = []
    private var lastSnapshot: AirDropTransfersSnapshot?
    private var xpcHasBlockContainer = false
    private var testBlockContainerAvailable: Bool? = nil
    private var xpcReceiveEnded = false
    private var terminalDismissWork: DispatchWorkItem?

    /// True ONLY when a valid `_SFXPCBlockContainerProtocol` proxy (or test invoker) is available to answer Ask prompts.
    var canAnswerAsk: Bool {
        if let override = testBlockContainerAvailable { return override }
        return onInvokeAskBlock != nil || xpcHasBlockContainer
    }

    init?(observeSystem: Bool = true) {
        guard observeSystem else { return }
        guard let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return nil }
        subscriber = Progress.addSubscriber(forFileURL: downloads) { [weak self] p in
            guard Self.receivedFile(p.userInfo) != nil else { return nil }
            DispatchQueue.main.async { self?.add(p) }
            return { DispatchQueue.main.async { self?.remove(p) } }
        }
        startTransfersMonitor()
    }

    /// The received file, or nil for anything else. Measured on 26.6 (AirDrop of sunset.PNG): at publish the proxy's
    /// fileOperationKind and fileURL are still nil; only userInfo holds NSProgressFileOperationKindReceiving and the URL.
    static func receivedFile(_ info: [ProgressUserInfoKey: Any]) -> URL? {
        let kind = (info[.fileOperationKindKey] as? Progress.FileOperationKind)?.rawValue ?? info[.fileOperationKindKey] as? String
        guard kind == Progress.FileOperationKind.receiving.rawValue else { return nil }
        return info[.fileURLKey] as? URL
    }

    deinit {
        terminalDismissWork?.cancel()
        subscriber.map(Progress.removeSubscriber)
        xpcClient?.stop()
    }

    func setBlockContainerAvailableForTesting(_ available: Bool?) {
        testBlockContainerAvailable = available
        if !canAnswerAsk && !activeAskRequests.isEmpty {
            activeAskRequests.removeAll()
            reapplyLastSnapshot()
        } else if canAnswerAsk, let lastSnapshot {
            receive(lastSnapshot)
        }
    }

    func clearSession() {
        // UI dismissal can be synchronous inside onChange. Only the proxy lifecycle
        // may consume the XPC terminal markers, not dismissal of the visible card.
        terminalDismissWork?.cancel()
        terminalDismissWork = nil
        lastSender = nil
    }

    func nextReceive() -> AirDropProgress? { tracker.nextReceive() }

    /// Answers a live AirDrop Ask request with Accept (single or composite choice at `actionIndex`).
    /// Validates `canAnswerAsk`, transfer liveness, action bounds, and double-invocation guard.
    @discardableResult
    func accept(transferID: String, actionIndex: Int = 0) -> Bool {
        guard canAnswerAsk,
              !answeredAskIDs.contains(transferID),
              let req = activeAskRequests[transferID],
              actionIndex >= 0, actionIndex < req.acceptActions.count else {
            return false
        }
        let action = req.acceptActions[actionIndex]
        let invoked: Bool
        if let hook = onInvokeAskBlock {
            invoked = hook(action.operationUUID, action.parametersData)
        } else {
            invoked = xpcClient?.invokeBlock(uuid: action.operationUUID, parametersData: action.parametersData) ?? false
        }
        guard invoked else { return false }
        answeredAskIDs.insert(transferID)
        activeAskRequests.removeValue(forKey: transferID)
        reapplyLastSnapshot()
        return true
    }

    /// Declines a live AirDrop Ask request with liveness and double-invocation guards.
    @discardableResult
    func decline(transferID: String) -> Bool {
        guard canAnswerAsk,
              !answeredAskIDs.contains(transferID),
              let req = activeAskRequests[transferID] else {
            return false
        }
        let action = req.declineAction
        let invoked: Bool
        if let hook = onInvokeAskBlock {
            invoked = hook(action.operationUUID, action.parametersData)
        } else {
            invoked = xpcClient?.invokeBlock(uuid: action.operationUUID, parametersData: action.parametersData) ?? false
        }
        guard invoked else { return false }
        answeredAskIDs.insert(transferID)
        activeAskRequests.removeValue(forKey: transferID)
        reapplyLastSnapshot()
        return true
    }

    /// The ring's cancel button (27.3 Button(action: cancel), RE s21.4): cancels both active XPC transfers
    /// (incoming or outgoing) and any subscribed NSProgress proxies.
    func cancel() {
        items.values.forEach { $0.0.cancel() }
        for id in xpcActiveIDs {
            cancel(transferID: id)
        }
    }

    /// Cancels a single active transfer by expanded row index (keeping concurrent transfers alive).
    @discardableResult
    func cancel(at index: Int) -> Bool {
        if index >= 0 && index < xpcActiveIDs.count {
            cancel(transferID: xpcActiveIDs[index])
            return true
        }
        if xpcActiveIDs.isEmpty && index == 0 && !items.isEmpty {
            items.values.forEach { $0.0.cancel() }
            return true
        }
        return false
    }

    func cancel(transferID id: String) {
        onCancelTransferID?(id)
        xpcClient?.cancelTransfer(id: id)
    }

    private func handleBlockContainerAvailabilityChanged(_ available: Bool) {
        guard xpcHasBlockContainer != available else { return }
        xpcHasBlockContainer = available
        if !canAnswerAsk && !activeAskRequests.isEmpty {
            activeAskRequests.removeAll()
            reapplyLastSnapshot()
        } else if canAnswerAsk, let lastSnapshot {
            receive(lastSnapshot)
        }
    }

    private func reapplyLastSnapshot() {
        let snap = lastSnapshot ?? AirDropTransfersSnapshot(records: [])
        receive(snap)
    }

    private func emitTerminalFailure(_ state: AirDropProgress) {
        terminalDismissWork?.cancel()
        onChange?(state)
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.terminalDismissWork = nil
            self.lastSender = nil
            self.onChange?(nil)
        }
        terminalDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(terminalRetentionDuration, 0), execute: work)
    }

    private func startTransfersMonitor() {
        let failure = AirDropTransfersXPCClient.compatibilityFailure()
        ggFeatureLog("airdrop-transfers", failure)
        guard failure == nil else { return }
        let client = AirDropTransfersXPCClient()
        client.onBlockContainerAvailabilityChanged = { [weak self] available in
            self?.handleBlockContainerAvailabilityChanged(available)
        }
        client.onSnapshotData = { [weak self] data in
            if let snapshot = parseAirDropTransfersSnapshot(data) { self?.receive(snapshot) }
        }
        if client.start() {
            xpcClient = client
        }
    }

    func receive(_ snapshot: AirDropTransfersSnapshot) {
        lastSnapshot = snapshot
        let liveWaitingIDs = Set(snapshot.records.filter { $0.phase == .waitingForAsk }.map(\.id))
        answeredAskIDs = answeredAskIDs.intersection(liveWaitingIDs)
        let out = tracker.apply(snapshot, allowAskRequests: canAnswerAsk, answeredAskIDs: answeredAskIDs)
        xpcActiveIDs = out.activeTransferIDs
        activeAskRequests = out.activeAskRequests
        if out.shouldEmit { lastSender = out.lastSender }
        if out.emittedReceiveFinish || out.sawReceiveFailure { xpcReceiveEnded = true }
        guard out.shouldEmit else { return }
        if let progress = out.progress, progress.terminalState != nil {
            emitTerminalFailure(progress)
            return
        }
        terminalDismissWork?.cancel()
        terminalDismissWork = nil
        onChange?(out.progress)
    }

    func add(_ p: Progress) {
        let id = ObjectIdentifier(p)
        let o = p.observe(\.completedUnitCount) { [weak self] p, _ in
            DispatchQueue.main.async { [weak self, weak p] in
                guard let self, let p, self.items[id]?.0 === p else { return }
                self.reportNSProgress()
            }
        }
        items[id] = (p, o)
        if items.count == 1 { xpcReceiveEnded = false }
        reportNSProgress()
    }

    func remove(_ p: Progress) {
        guard items.removeValue(forKey: ObjectIdentifier(p)) != nil, shouldReportProxy else { return }
        if items.isEmpty {   // the last item is in (or was cancelled)
            if var end = airDropEnd(cancelled: p.isCancelled) {
                terminalDismissWork?.cancel()
                terminalDismissWork = nil
                let file = Self.receivedFile(p.userInfo)
                end.receivedFile = file
                end.previewImage = airDropPreviewImage(previewData: nil, receivedFile: file)
                end.peerName = lastSender
                onChange?(end)
            } else {
                let cancelled = AirDropProgress(
                    fraction: 0,
                    itemCount: 1,
                    isFinished: false,
                    direction: .receiving,
                    peerName: lastSender,
                    terminalState: .cancelled
                )
                emitTerminalFailure(cancelled)
            }
        } else {
            reportNSProgress()
        }
    }

    private var shouldReportProxy: Bool {
        xpcActiveIDs.isEmpty && activeAskRequests.isEmpty && !xpcReceiveEnded
    }

    private func reportNSProgress() {
        guard shouldReportProxy,
              var progress = airDropProgress(items.values.map { (completed: $0.0.completedUnitCount, total: $0.0.totalUnitCount) }) else { return }
        terminalDismissWork?.cancel()
        terminalDismissWork = nil
        progress.peerName = lastSender
        onChange?(progress)
    }
}
