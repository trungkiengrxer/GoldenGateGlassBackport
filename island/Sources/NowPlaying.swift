// Now Playing data for the island (M4): MediaRemote on 26.6 (loaded with dlsym, event-driven) and when the island
// shows it. 27.3 behaviour and layout: docs/RE-27-NOWPLAYING.md. [I] = inferred, [?] = placeholder.
import AppKit

/// One MediaRemote now-playing snapshot. Elapsed time is interpolated from (elapsed, rate, timestamp), never polled.
struct NowPlayingInfo: Equatable {
    var title: String?
    var artist: String?
    var album: String?
    var duration: Double?
    var elapsed: Double
    var rate: Double
    var timestamp: Date
    var artwork: Data?
    var shuffleMode: Int?
    var repeatMode: Int?
    fileprivate var contentID: String?
    fileprivate var uniqueID: UInt64?

    func matchesItem(_ other: NowPlayingInfo) -> Bool {
        if let contentID, let next = other.contentID, contentID != next { return false }
        if let uniqueID, let next = other.uniqueID, uniqueID != next { return false }
        return title == other.title && artist == other.artist && (title != nil || artist != nil)
    }

    /// kMRMediaRemoteNowPlayingInfo* keys (the CFString values equal the symbol names). nil without title and artist.
    init?(mediaRemote d: [String: Any], now: Date = Date()) {
        func value<T>(_ k: String) -> T? { d["kMRMediaRemoteNowPlayingInfo" + k] as? T }
        let title: String? = value("Title"), artist: String? = value("Artist")
        guard title != nil || artist != nil else { return nil }
        self.init(title: title, artist: artist, duration: value("Duration"), elapsed: value("ElapsedTime") ?? 0,
                  rate: value("PlaybackRate") ?? 0, timestamp: value("Timestamp") ?? now, artwork: value("ArtworkData"),
                  album: value("Album"))
        shuffleMode = value("ShuffleMode")
        repeatMode = value("RepeatMode")
        if let id: String = value("ContentItemIdentifier"), !id.isEmpty { contentID = id }
        if let id: NSNumber = value("UniqueIdentifier"), CFGetTypeID(id) != CFBooleanGetTypeID(),
           let number = UInt64(id.stringValue), number != 0 { uniqueID = number }
    }

    init(title: String?, artist: String?, duration: Double?, elapsed: Double, rate: Double, timestamp: Date, artwork: Data?,
         album: String? = nil) {
        self.title = title; self.artist = artist; self.album = album; self.duration = duration
        self.elapsed = elapsed; self.rate = rate; self.timestamp = timestamp; self.artwork = artwork
    }

    func elapsed(at date: Date) -> Double {
        guard elapsed.isFinite else { return 0 }
        let r = rate.isFinite ? rate : 0
        let dt = max(date.timeIntervalSince(timestamp), 0)
        let e = max(elapsed + r * dt, 0)
        guard let d = duration, d.isFinite, d > 0 else { return e }
        return min(e, d)
    }

    func progress(at date: Date) -> Double {
        guard let d = duration, d.isFinite, d > 0 else { return 0 }
        return min(max(elapsed(at: date) / d, 0), 1)
    }

    /// AVTimeFormatter style used by the 27.3 timeline labels: m:ss, h:mm:ss, U+2212 for remaining time (the dash is
    /// 5.6 pt wide at caption2 in drlYGnbWurM 775.9 s; a hyphen is about 3).
    static func label(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00" }
        let clamped = min(abs(seconds), 999 * 3600)
        let s = Int(clamped.rounded(.down)), sign = seconds < 0 ? "\u{2212}" : ""
        return s >= 3600 ? String(format: "%@%d:%02d:%02d", sign, s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%@%d:%02d", sign, s / 60, s % 60)
    }
}

/// When the island shows Now Playing: compact while playing, expanded on click, hidden a while after pausing.
struct NowPlayingPresence {
    enum Mode: Equatable { case compact, expanded }

    // User setting (2026-11-26): keep a paused track 10 minutes. 27.3 _delayedHideTask duration not read [?]; the
    // MenuBarAgent standard timeout (4 s) was used before.
    static let pausedHideDelay = 600.0

    private(set) var mode: Mode?
    private var pausedAt: Double?

    /// Time at which tick() hides the island, if any (expanded never auto-hides).
    var deadline: Double? { mode == .compact ? pausedAt.map { $0 + Self.pausedHideDelay } : nil }

    mutating func update(hasTrack: Bool, isPlaying: Bool, now: Double) {
        guard hasTrack else { mode = nil; pausedAt = nil; return }
        if isPlaying {
            pausedAt = nil
            if mode == nil { mode = .compact }
        } else if mode != nil, pausedAt == nil {
            pausedAt = now
        }
    }

    mutating func tick(now: Double) {
        guard let d = deadline, now >= d else { return }
        mode = nil
        pausedAt = nil
    }

    mutating func toggleExpanded() {
        guard let m = mode else { return }
        mode = m == .compact ? .expanded : .compact
    }
}

enum NowPlayingCommand: UInt32 {
    case play = 0, pause = 1, togglePlayPause = 2, nextTrack = 4, previousTrack = 5
    case advanceShuffle = 26, advanceRepeat = 25
    case skipForward = 17, skipBackward = 18

    // MediaRemote: off = 1, one/album = 2, all/songs = 3.
    func nextMode(_ current: Int?) -> Int {
        if self == .advanceRepeat && current == 3 { return 2 }
        return (current ?? 0) > 1 ? 1 : 3
    }

    var skipAction: Self? {
        switch self {
        case .previousTrack: return .skipBackward
        case .nextTrack: return .skipForward
        default: return nil
        }
    }
}

/// MediaRemote.framework entry points, resolved once. nil when the framework or a symbol is missing.
final class MediaRemote {
    static func compatibilityFailure(symbols: GGSymbolLookup = ggLookupSymbol) -> String? {
        let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY)
        // island.tsv I08 exported C functions rows 120-124; optional SetElapsedTime row 125 stays independent.
        if let failure = ggSymbolsFailure(handle, [
            "MRMediaRemoteRegisterForNowPlayingNotifications", "MRMediaRemoteGetNowPlayingInfo",
            "MRMediaRemoteGetNowPlayingApplicationIsPlaying", "MRMediaRemoteGetNowPlayingApplicationPID", "MRMediaRemoteSendCommand"
        ], symbols: symbols) { return failure }
        // island.tsv I09 exact global -> CFString -> literal chains, rows 132-141.
        return ggStringConstantFailure(handle, [
            "kMRMediaRemoteNowPlayingInfoDidChangeNotification", "kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
            "kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification", "kMRMediaRemoteNowPlayingInfoArtist",
            "kMRMediaRemoteNowPlayingInfoArtworkData", "kMRMediaRemoteNowPlayingInfoDuration", "kMRMediaRemoteNowPlayingInfoElapsedTime",
            "kMRMediaRemoteNowPlayingInfoPlaybackRate", "kMRMediaRemoteNowPlayingInfoTimestamp", "kMRMediaRemoteNowPlayingInfoTitle"
        ], symbols: symbols)
    }
    static let shared = MediaRemote()

    typealias Register = @convention(c) (DispatchQueue) -> Void
    typealias GetInfo = @convention(c) (DispatchQueue, @escaping @convention(block) (CFDictionary?) -> Void) -> Void
    typealias GetPlaying = @convention(c) (DispatchQueue, @escaping @convention(block) (DarwinBoolean) -> Void) -> Void
    typealias GetPID = @convention(c) (DispatchQueue, @escaping @convention(block) (Int32) -> Void) -> Void
    typealias Send = @convention(c) (UInt32, CFDictionary?) -> DarwinBoolean
    typealias SetElapsed = @convention(c) (Double) -> Void

    let register: Register, getInfo: GetInfo, getPlaying: GetPlaying, getPID: GetPID, send: Send
    let setElapsedTime: SetElapsed?   // optional: Now Playing still works without seeking
    typealias GetCommands = @convention(c) (DispatchQueue, @escaping @convention(block) (CFArray?) -> Void) -> Void
    typealias CommandID = @convention(c) (AnyObject) -> UInt32
    typealias Enabled = @convention(c) (AnyObject) -> DarwinBoolean
    typealias CopyOptions = @convention(c) (AnyObject) -> Unmanaged<CFDictionary>?
    let getCommands: GetCommands?
    let commandID: CommandID?
    let enabled: Enabled?
    let copyOptions: CopyOptions?
    let preferredKey: String?, intervalKey: String?, skipOption: String?
    let notifications: [Notification.Name]

    private init?() {
        guard Self.compatibilityFailure() == nil,
              let h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY) else { return nil }
        func fn<T>(_ n: String, _: T.Type) -> T? { dlsym(h, n).map { unsafeBitCast($0, to: T.self) } }
        func name(_ n: String) -> Notification.Name? {
            dlsym(h, n).map { Notification.Name($0.assumingMemoryBound(to: CFString.self).pointee as String) }
        }
        guard let r = fn("MRMediaRemoteRegisterForNowPlayingNotifications", Register.self),
              let i = fn("MRMediaRemoteGetNowPlayingInfo", GetInfo.self),
              let p = fn("MRMediaRemoteGetNowPlayingApplicationIsPlaying", GetPlaying.self),
              let d = fn("MRMediaRemoteGetNowPlayingApplicationPID", GetPID.self),
              let s = fn("MRMediaRemoteSendCommand", Send.self),
              let n1 = name("kMRMediaRemoteNowPlayingInfoDidChangeNotification"),
              let n2 = name("kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification"),
              let n3 = name("kMRMediaRemoteNowPlayingApplicationDidChangeNotification") else { return nil }
        register = r; getInfo = i; getPlaying = p; getPID = d; send = s
        setElapsedTime = fn("MRMediaRemoteSetElapsedTime", SetElapsed.self)
        getCommands = fn("MRMediaRemoteGetSupportedCommands", GetCommands.self)
        commandID = fn("MRMediaRemoteCommandInfoGetCommand", CommandID.self)
        enabled = fn("MRMediaRemoteCommandInfoGetEnabled", Enabled.self)
        copyOptions = fn("MRMediaRemoteCommandInfoCopyOptions", CopyOptions.self)
        preferredKey = name("kMRMediaRemoteCommandInfoPreferredIntervalsKey")?.rawValue
        intervalKey = name("kMRMediaRemoteCommandInfoSkipInterval")?.rawValue
        skipOption = name("kMRMediaRemoteOptionSkipInterval")?.rawValue
        notifications = [n1, n2, n3, name("kMRMediaRemoteSupportedCommandsDidChangeNotification"),
                         Notification.Name("com.apple.MRMediaRemote.repeatModeDidChange"),
                         Notification.Name("com.apple.MRMediaRemote.shuffleModeDidChange")].compactMap { $0 }
    }

    func playbackModes(_ commands: CFArray?) -> (shuffleMode: Int?, repeatMode: Int?) {
        var shuffle: Int?, repeatMode: Int?
        guard let commandID, let copyOptions, let type = NSClassFromString("MRCommandInfo"),
              let items = commands as? [NSObject] else { return (nil, nil) }
        for item in items where item.isKind(of: type) {
            let id = commandID(item)
            guard id == 25 || id == 26 || id == 6 || id == 7,
                  let options = copyOptions(item)?.takeRetainedValue() as? [String: Any] else { continue }
            if let mode = options["kMRMediaRemoteCommandInfoShuffleMode"] as? Int, (1...3).contains(mode) { shuffle = mode }
            if let mode = options["kMRMediaRemoteCommandInfoRepeatMode"] as? Int, (1...3).contains(mode) { repeatMode = mode }
        }
        return (shuffle, repeatMode)
    }

    // 27.3 NowPlayingUI 0x2a165e510/5d8 reads each direction's preferred interval separately.
    func skipIntervals(_ commands: CFArray?) -> [NowPlayingCommand: Double] {
        guard let commandID, let enabled, let copyOptions, skipOption != nil,
              let type = NSClassFromString("MRCommandInfo"), let items = commands as? [NSObject] else { return [:] }
        var result: [NowPlayingCommand: Double] = [:]
        for item in items where item.isKind(of: type) {
            guard let command = NowPlayingCommand(rawValue: commandID(item)),
                  command == .skipBackward || command == .skipForward, enabled(item).boolValue,
                  let options = copyOptions(item)?.takeRetainedValue() as? [String: Any] else { continue }
            let preferred = preferredKey.flatMap { options[$0] as? [Any] } ?? []
            let fallback = intervalKey.flatMap { options[$0] }
            for case let value as NSNumber in preferred + [fallback].compactMap({ $0 }) {
                guard CFGetTypeID(value) != CFBooleanGetTypeID(), value.doubleValue.isFinite, value.doubleValue > 0 else { continue }
                result[command] = value.doubleValue
                break
            }
        }
        return result
    }
}

/// Event-driven Now Playing state from MediaRemote: refreshes on its notifications only. Main queue.
final class NowPlayingSource {
    struct State: Equatable {
        var info: NowPlayingInfo?
        var isPlaying = false
        var bundleID: String?
        var skipIntervals: [NowPlayingCommand: Double] = [:]
        var playerPID: Int32 = 0
    }

    private(set) var state = State()
    var onChange: ((State) -> Void)?
    private let mr: MediaRemote
    private var observers: [NSObjectProtocol] = []
    private var generation: UInt64 = 0

    init?() {
        guard let mr = MediaRemote.shared else { return nil }
        self.mr = mr
        mr.register(.main)
        observers = mr.notifications.map {
            NotificationCenter.default.addObserver(forName: $0, object: nil, queue: .main) { [weak self] _ in self?.refresh() }
        }
        refresh()
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    /// Keep artwork and transport choices only while refreshing the same item.
    static func resolveState(info: NowPlayingInfo?, isPlaying: Bool, bundleID: String?, previous: State) -> State {
        var resolved = State(info: info, isPlaying: isPlaying, bundleID: bundleID)
        if let cur = info, let old = previous.info, bundleID == previous.bundleID, cur.matchesItem(old) {
            resolved.info?.contentID = cur.contentID ?? old.contentID
            resolved.info?.uniqueID = cur.uniqueID ?? old.uniqueID
            if cur.artwork == nil { resolved.info?.artwork = old.artwork }
            if cur.album == nil { resolved.info?.album = old.album }
            resolved.info?.shuffleMode = cur.shuffleMode ?? old.shuffleMode
            resolved.info?.repeatMode = cur.repeatMode ?? old.repeatMode
            resolved.skipIntervals = previous.skipIntervals
        }
        return resolved
    }

    func refresh() {
        generation &+= 1
        let gen = generation
        mr.getInfo(.main) { [weak self] d in
            guard let self, self.generation == gen else { return }
            let info = (d as? [String: Any]).flatMap { NowPlayingInfo(mediaRemote: $0) }
            self.mr.getPlaying(.main) { [weak self] playing in
                guard let self, self.generation == gen else { return }
                self.mr.getPID(.main) { [weak self] pid in
                    guard let self, self.generation == gen else { return }
                    let bundle = pid > 0 ? NSRunningApplication(processIdentifier: pid)?.bundleIdentifier : nil
                    let previous = pid > 0 && pid == self.state.playerPID ? self.state : State()
                    var s = Self.resolveState(info: info, isPlaying: playing.boolValue, bundleID: bundle, previous: previous)
                    s.playerPID = pid
                    if s != self.state {
                        self.state = s
                        self.onChange?(s)
                    }
                    guard self.generation == gen, info != nil, pid > 0 else { return }
                    self.mr.getCommands?(.main) { [weak self] commands in
                        guard let self, self.generation == gen else { return }
                        let modes = self.mr.playbackModes(commands)
                        var updated = self.state
                        updated.skipIntervals = self.mr.skipIntervals(commands)
                        if let shuffle = modes.shuffleMode { updated.info?.shuffleMode = shuffle }
                        if let repeatMode = modes.repeatMode { updated.info?.repeatMode = repeatMode }
                        guard updated != self.state else { return }
                        self.state = updated
                        self.onChange?(self.state)
                    }
                }
            }
        }
    }

    @discardableResult
    func send(_ c: NowPlayingCommand) -> Bool {
        if c == .skipForward || c == .skipBackward {
            guard let key = mr.skipOption, let seconds = state.skipIntervals[c], seconds.isFinite, seconds > 0 else { return false }
            return mr.send(c.rawValue, [key: seconds] as CFDictionary).boolValue
        }
        if c == .advanceShuffle || c == .advanceRepeat {
            guard var info = state.info else { return false }
            let shuffle = c == .advanceShuffle
            let key = shuffle ? "kMRMediaRemoteOptionShuffleMode" : "kMRMediaRemoteOptionRepeatMode"
            let mode = c.nextMode(shuffle ? info.shuffleMode : info.repeatMode)
            guard mr.send(c.rawValue, [key: mode] as CFDictionary).boolValue else { return false }
            if shuffle { info.shuffleMode = mode } else { info.repeatMode = mode }
            state.info = info
            onChange?(state)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.refresh() }
            return true
        }
        return mr.send(c.rawValue, nil).boolValue
    }

    /// MRMediaRemoteSetElapsedTime (27.3 TimelineControlAction.seek(to:)). False when the symbol is missing.
    @discardableResult
    func seek(to seconds: Double) -> Bool {
        guard let set = mr.setElapsedTime else { return false }
        set(seconds)
        return true
    }
}
