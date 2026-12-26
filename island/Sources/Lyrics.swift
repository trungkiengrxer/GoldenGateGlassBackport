// Time-synced lyrics data model, TTML/YRC/LRC parsers, Apple LyricsX sync & interlude engine,
// provider waterfall (boidu.dev -> NetEase -> LRCLIB), and bounded memory/disk cache.
// Verified contracts: docs/RE-27-LYRICS.md.
import CommonCrypto
import Foundation

// MARK: - Preference

let syncedLyricsPrefKey = "GGIsland.syncedLyrics"
let lyricsBackdropPrefKey = "GGIsland.lyricsBackdrop"
let lyricsBackdropNotchMaskPrefKey = "GGIsland.lyricsBackdropNotchMask"

func showsSyncedLyrics(_ d: UserDefaults = .standard) -> Bool {
    d.bool(forKey: syncedLyricsPrefKey)
}

func showsLyricsBackdrop(_ d: UserDefaults = .standard) -> Bool {
    d.bool(forKey: lyricsBackdropPrefKey)
}

func showsLyricsBackdropNotchMask(_ d: UserDefaults = .standard) -> Bool {
    d.object(forKey: lyricsBackdropNotchMaskPrefKey) == nil || d.bool(forKey: lyricsBackdropNotchMaskPrefKey)
}

// MARK: - Data Model

struct LyricWord: Equatable, Codable, Sendable {
    var text: String
    var start: Double
    var end: Double
    var trailingSpace: Bool

    init(text: String, start: Double, end: Double, trailingSpace: Bool = true) {
        self.text = text
        self.start = start
        self.end = end
        self.trailingSpace = trailingSpace
    }

    /// Apple Music LyricsX verified rule (0x1001c3094): eligible iff duration > 1.0 s and trimmed length <= 7.
    var isEmphasisEligible: Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && (end - start) > 1.0 && trimmed.count <= 7
    }

    /// Linear ramp from 0.0 at 1.0 s to 1.0 at >= 2.0 s (`min(end - start, 2.0) - 1.0`, clamped 0...1).
    var emphasisFactor: Double {
        guard isEmphasisEligible else { return 0 }
        return min(max(min(end - start, 2.0) - 1.0, 0), 1)
    }
}

/// Grouped multi-syllable word matching Apple Music `LyricsX` (`0x1001c3094..0x1001c4360` [V]):
/// consecutive non-CJK syllables with `trailingSpace == false` (e.g. "for"+"ev"+"er") are grouped into one Word
/// for held-word emphasis eligibility (`wordDuration > 1.0 && utf16Count <= 7`).
struct LyricWordGroup: Equatable, Sendable {
    let syllables: [LyricWord]
    let startIndex: Int

    var text: String { syllables.map(\.text).joined() }
    var start: Double { syllables.first?.start ?? 0 }
    var end: Double { syllables.last?.end ?? start }
    var duration: Double { max(end - start, 0) }
    var trailingSpace: Bool { syllables.last?.trailingSpace ?? false }

    var isEmphasisEligible: Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && duration > 1.0 && trimmed.utf16.count <= 7
    }

    var emphasisFactor: Double {
        guard isEmphasisEligible else { return 0 }
        return min(max(min(duration, 2.0) - 1.0, 0), 1)
    }

    /// Splits consecutive `LyricWord` tokens into Apple `LyricsX` word groups, breaking on `trailingSpace`
    /// or CJK ideograph / Japanese kana boundaries (`chineseJapaneseCharactersAnalysis`, `0x1001c3418` [V]).
    static func group(_ words: [LyricWord]) -> [LyricWordGroup] {
        guard !words.isEmpty else { return [] }
        var groups: [LyricWordGroup] = []
        var pending: [LyricWord] = []
        var pendingStart = 0

        func flushPending() {
            guard !pending.isEmpty else { return }
            groups.append(LyricWordGroup(syllables: pending, startIndex: pendingStart))
            pending.removeAll(keepingCapacity: true)
        }

        for (index, word) in words.enumerated() {
            if containsCJKBoundaryScalar(word.text) {
                flushPending()
                groups.append(LyricWordGroup(syllables: [word], startIndex: index))
                continue
            }
            if pending.isEmpty {
                pendingStart = index
            }
            pending.append(word)
            if word.trailingSpace {
                flushPending()
            }
        }
        flushPending()
        return groups
    }

    private static func containsCJKBoundaryScalar(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3040...0x309F, // Hiragana
                 0x30A0...0x30FF, // Katakana
                 0x31F0...0x31FF, // Katakana Phonetic Extensions
                 0x3400...0x4DBF, // CJK Unified Ideographs Extension A
                 0x4E00...0x9FFF, // CJK Unified Ideographs
                 0xF900...0xFAFF, // CJK Compatibility Ideographs
                 0xFF66...0xFF9F, // Halfwidth Katakana
                 0x20000...0x2EBEF: // CJK Unified Ideographs Extensions B-F
                return true
            default:
                return false
            }
        }
    }
}

struct LyricLine: Equatable, Codable, Sendable {
    var id: Int
    var start: Double
    var end: Double?
    var text: String
    var words: [LyricWord]
    var backgroundText: String?
    var backgroundWords: [LyricWord]
    var isOppositeAgent: Bool
    var isInstrumental: Bool

    init(
        id: Int,
        start: Double,
        end: Double? = nil,
        text: String,
        words: [LyricWord] = [],
        backgroundText: String? = nil,
        backgroundWords: [LyricWord] = [],
        isOppositeAgent: Bool = false,
        isInstrumental: Bool = false
    ) {
        self.id = id
        self.start = start
        self.end = end
        self.text = text
        self.words = words
        self.backgroundText = backgroundText
        self.backgroundWords = backgroundWords
        self.isOppositeAgent = isOppositeAgent
        self.isInstrumental = isInstrumental
    }
}

enum LyricSyncKind: String, Equatable, Codable, Sendable {
    case word
    case line
    case plain
}

struct LyricsDocument: Equatable, Codable, Sendable {
    var kind: LyricSyncKind
    var provider: String
    var lines: [LyricLine]
}

enum LyricsStatus: Equatable, Sendable {
    case idle
    case loading
    case loaded(LyricsDocument)
    case unavailable
}

// MARK: - Track Key & Normalization

struct LyricsTrackKey: Hashable, Equatable, Sendable {
    /// Trimmed, whitespace-collapsed original title (preserves arrangement/version qualifiers).
    let rawTitle: String
    /// Trimmed, whitespace-collapsed original artist (preserves collaborations like "Martin Garrix & Ed Sheeran").
    let rawArtist: String
    /// Title with only non-timing metadata stripped (remaster/mono/stereo/feat/deluxe/explicit/clean),
    /// preserving timing-altering arrangement/version qualifiers (2015 Version, Acoustic, Remix, Live, etc.).
    let title: String
    /// Primary artist (split on collaborations) used only as secondary query fallback.
    let primaryArtist: String
    /// Original artist alias preserved for caller compatibility.
    var artist: String { rawArtist }
    let album: String?
    let duration: Double?
    /// Timing-altering version/arrangement qualifier tokens extracted from parenthetical/bracket/dash segments.
    let versionTokens: Set<String>

    /// 3-second duration bucket so tiny player rounding (e.g. 191.0 vs 191.7) shares cache
    /// while distinct arrangements (e.g. 191 s vs 209 s) never collide.
    var durationBucket: String {
        guard let d = duration, d.isFinite, d > 0 else { return "nodur" }
        return String(Int((d / 3.0).rounded()) * 3)
    }

    /// Version + full-artist + duration-bucketed v2 cache key (auto-invalidates stale v1 files).
    var normalizedKey: String {
        let canonicalTitle = Self.canonicalTitleWithVersion(title)
        let canonicalArtist = Self.canonicalArtistKey(rawArtist)
        return "v2::\(canonicalTitle)::\(canonicalArtist)::\(durationBucket)"
    }

    var cacheFilename: String {
        Self.sha256Hex(normalizedKey)
    }

    init?(title: String?, artist: String?, album: String? = nil, duration: Double? = nil) {
        let collapsedTitle = Self.collapseWhitespace(title ?? "")
        guard !collapsedTitle.isEmpty else { return nil }
        let collapsedArtist = Self.collapseWhitespace(artist ?? "")
        let stripped = Self.normalizeTitle(collapsedTitle)
        let primary = Self.normalizeArtist(collapsedArtist)
        let cleanAlbum = album?.trimmingCharacters(in: .whitespacesAndNewlines)

        self.rawTitle = collapsedTitle
        self.rawArtist = collapsedArtist
        self.title = stripped.isEmpty ? collapsedTitle : stripped
        self.primaryArtist = primary
        self.album = (cleanAlbum?.isEmpty == false) ? cleanAlbum : nil
        if let d = duration, d.isFinite, d > 0 {
            self.duration = d
        } else {
            self.duration = nil
        }
        self.versionTokens = Self.extractVersionTokens(collapsedTitle)
    }

    init?(info: NowPlayingInfo) {
        self.init(title: info.title, artist: info.artist, album: info.album, duration: info.duration)
    }

    private static let multiSpaceRegex = try! NSRegularExpression(pattern: #"\s+"#)
    private static let bracketGroupRegex = try! NSRegularExpression(pattern: #"\s*[\(\[]([^\)\]]+)[\)\]]"#)
    private static let dashSuffixRegex = try! NSRegularExpression(pattern: #"\s+-\s+(.+)$"#)
    private static let nonTimingTagRegex = try! NSRegularExpression(
        pattern: #"\b(?:remaster(?:ed)?|mono|stereo|feat\.?|ft\.?|featuring|with|deluxe|bonus(?:\s+track)?|explicit|clean|official\s+(?:audio|video|music\s+video)|lyric\s+video)\b"#,
        options: [.caseInsensitive]
    )
    private static let yearVersionRegex = try! NSRegularExpression(
        pattern: #"\b(?:(19\d{2}|20\d{2})\s+(?:version|edit|demo|re-?recording|mix)|version\s+(19\d{2}|20\d{2}))\b"#,
        options: [.caseInsensitive]
    )
    private static let minuteVersionRegex = try! NSRegularExpression(
        pattern: #"\b(\d+)\s*minute(?:\s+version)?\b"#,
        options: [.caseInsensitive]
    )
    private static let versionKeywordRules: [(NSRegularExpression, String)] = [
        (try! NSRegularExpression(pattern: #"\bacoustic\b"#, options: [.caseInsensitive]), "acoustic"),
        (try! NSRegularExpression(pattern: #"\bremix(?:ed)?\b"#, options: [.caseInsensitive]), "remix"),
        (try! NSRegularExpression(pattern: #"\blive\b"#, options: [.caseInsensitive]), "live"),
        (try! NSRegularExpression(pattern: #"\b(?:radio\s+)?edit\b"#, options: [.caseInsensitive]), "edit"),
        (try! NSRegularExpression(pattern: #"\bextended\b"#, options: [.caseInsensitive]), "extended"),
        (try! NSRegularExpression(pattern: #"\bsingle(?:\s+version)?\b"#, options: [.caseInsensitive]), "single"),
        (try! NSRegularExpression(pattern: #"\binstrumental\b"#, options: [.caseInsensitive]), "instrumental"),
        (try! NSRegularExpression(pattern: #"\bdemo\b"#, options: [.caseInsensitive]), "demo"),
        (try! NSRegularExpression(pattern: #"\bunplugged\b"#, options: [.caseInsensitive]), "unplugged"),
        (try! NSRegularExpression(pattern: #"\bpiano\b"#, options: [.caseInsensitive]), "piano"),
        (try! NSRegularExpression(pattern: #"\borchestral\b"#, options: [.caseInsensitive]), "orchestral"),
        (try! NSRegularExpression(pattern: #"\bsped\s*up\b"#, options: [.caseInsensitive]), "sped up"),
        (try! NSRegularExpression(pattern: #"\bslowed\b"#, options: [.caseInsensitive]), "slowed"),
        (try! NSRegularExpression(pattern: #"\bvip\b"#, options: [.caseInsensitive]), "vip"),
        (try! NSRegularExpression(pattern: #"\bdub\b"#, options: [.caseInsensitive]), "dub"),
        (try! NSRegularExpression(pattern: #"\bclub(?:\s+mix)?\b"#, options: [.caseInsensitive]), "club"),
        (try! NSRegularExpression(pattern: #"\brework\b"#, options: [.caseInsensitive]), "rework"),
        (try! NSRegularExpression(pattern: #"\bstripped\b"#, options: [.caseInsensitive]), "stripped"),
        (try! NSRegularExpression(pattern: #"\bkaraoke\b"#, options: [.caseInsensitive]), "karaoke"),
        (try! NSRegularExpression(pattern: #"\bnightcore\b"#, options: [.caseInsensitive]), "nightcore"),
        (try! NSRegularExpression(pattern: #"\ba\s*cap+el+a\b"#, options: [.caseInsensitive]), "acapella"),
        (try! NSRegularExpression(pattern: #"\btaylor['’]?s\s+version\b"#, options: [.caseInsensitive]), "taylors version"),
    ]
    private static let artistSplitRegex = try! NSRegularExpression(
        pattern: #"(?:\s*(?:•|,|&|/|;)\s*|\s+(?:feat\.?|ft\.?|featuring|x)\s+)"#,
        options: [.caseInsensitive]
    )

    private static func collapseWhitespace(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return multiSpaceRegex.stringByReplacingMatches(
            in: trimmed,
            range: NSRange(trimmed.startIndex..., in: trimmed),
            withTemplate: " "
        )
    }

    private static func extractVersionTokensFromSegment(_ segment: String) -> Set<String> {
        let cleaned = segment.replacingOccurrences(of: "\u{2019}", with: "'")
        let range = NSRange(cleaned.startIndex..., in: cleaned)
        var tokens: Set<String> = []

        for match in yearVersionRegex.matches(in: cleaned, range: range) {
            if let r1 = Range(match.range(at: 1), in: cleaned) {
                tokens.insert("version:\(cleaned[r1])")
            } else if let r2 = Range(match.range(at: 2), in: cleaned) {
                tokens.insert("version:\(cleaned[r2])")
            }
        }
        for match in minuteVersionRegex.matches(in: cleaned, range: range) {
            if let r = Range(match.range(at: 1), in: cleaned) {
                tokens.insert("\(cleaned[r]) minute")
            }
        }
        for (regex, token) in versionKeywordRules {
            if regex.firstMatch(in: cleaned, range: range) != nil {
                tokens.insert(token)
            }
        }
        return tokens
    }

    /// Extracts timing-altering arrangement/version qualifiers from `(...)`, `[...]`, and trailing ` - ...` segments.
    static func extractVersionTokens(_ raw: String) -> Set<String> {
        let s = collapseWhitespace(raw)
        guard !s.isEmpty else { return [] }
        var tokens: Set<String> = []
        let fullRange = NSRange(s.startIndex..., in: s)

        for match in bracketGroupRegex.matches(in: s, range: fullRange) {
            if let r = Range(match.range(at: 1), in: s) {
                tokens.formUnion(extractVersionTokensFromSegment(String(s[r])))
            }
        }
        if let dashMatch = dashSuffixRegex.firstMatch(in: s, range: fullRange),
           let r = Range(dashMatch.range(at: 1), in: s) {
            tokens.formUnion(extractVersionTokensFromSegment(String(s[r])))
        }
        return tokens
    }

    /// Strips ONLY non-timing metadata tags (`remaster`, `mono`, `stereo`, `feat.`, `deluxe`, `explicit`, `clean`),
    /// preserving all arrangement/version qualifiers (`2015 Version`, `Acoustic`, `Remix`, `Live`, `Radio Edit`, etc.).
    static func normalizeTitle(_ raw: String) -> String {
        let trimmed = collapseWhitespace(raw)
        guard !trimmed.isEmpty else { return "" }
        var s = trimmed

        // Remove bracketed/parenthetical segments that ONLY contain non-timing metadata (no version tokens).
        let matches = bracketGroupRegex.matches(in: s, range: NSRange(s.startIndex..., in: s))
        for match in matches.reversed() {
            guard let innerRange = Range(match.range(at: 1), in: s),
                  let fullRange = Range(match.range, in: s) else { continue }
            let inner = String(s[innerRange])
            let innerNS = NSRange(inner.startIndex..., in: inner)
            let isNonTiming = nonTimingTagRegex.firstMatch(in: inner, range: innerNS) != nil
            let hasVersion = !extractVersionTokensFromSegment(inner).isEmpty
            if isNonTiming && !hasVersion {
                s.removeSubrange(fullRange)
            }
        }

        // Remove trailing " - ..." suffix only when it is non-timing metadata and carries no version tokens.
        if let dashMatch = dashSuffixRegex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
           let suffixRange = Range(dashMatch.range(at: 1), in: s),
           let fullRange = Range(dashMatch.range, in: s) {
            let suffix = String(s[suffixRange])
            let suffixNS = NSRange(suffix.startIndex..., in: suffix)
            let isNonTiming = nonTimingTagRegex.firstMatch(in: suffix, range: suffixNS) != nil
            let hasVersion = !extractVersionTokensFromSegment(suffix).isEmpty
            if isNonTiming && !hasVersion {
                s.removeSubrange(fullRange)
            }
        }

        s = collapseWhitespace(s)
        return s.isEmpty ? trimmed : s
    }

    /// Strips both non-timing tags AND recognized version-qualifier segments to recover the base song title
    /// for canonical keying and strict core-title comparison.
    static func coreTitle(_ raw: String) -> String {
        var s = normalizeTitle(raw)
        guard !s.isEmpty else { return "" }

        let matches = bracketGroupRegex.matches(in: s, range: NSRange(s.startIndex..., in: s))
        for match in matches.reversed() {
            guard let innerRange = Range(match.range(at: 1), in: s),
                  let fullRange = Range(match.range, in: s) else { continue }
            let inner = String(s[innerRange])
            if !extractVersionTokensFromSegment(inner).isEmpty {
                s.removeSubrange(fullRange)
            }
        }

        if let dashMatch = dashSuffixRegex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
           let suffixRange = Range(dashMatch.range(at: 1), in: s),
           let fullRange = Range(dashMatch.range, in: s) {
            let suffix = String(s[suffixRange])
            if !extractVersionTokensFromSegment(suffix).isEmpty {
                s.removeSubrange(fullRange)
            }
        }

        let cleaned = collapseWhitespace(s)
        return cleaned.isEmpty ? normalizeTitle(raw) : cleaned
    }

    static func canonicalTitleWithVersion(_ raw: String) -> String {
        let core = coreTitle(raw).lowercased()
        let versions = extractVersionTokens(raw).sorted()
        if versions.isEmpty { return core }
        return "\(core)|\(versions.joined(separator: ","))"
    }

    private static func canonicalArtistKey(_ raw: String) -> String {
        collapseWhitespace(raw).lowercased()
    }

    static func normalizeArtist(_ raw: String) -> String {
        let trimmed = collapseWhitespace(raw)
        guard !trimmed.isEmpty else { return "" }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        if let match = artistSplitRegex.firstMatch(in: trimmed, range: range),
           let swiftRange = Range(match.range, in: trimmed) {
            let primary = trimmed[..<swiftRange.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            if !primary.isEmpty { return primary }
        }
        return trimmed
    }

    static func artistParts(_ raw: String) -> [String] {
        let trimmed = collapseWhitespace(raw)
        guard !trimmed.isEmpty else { return [] }
        let ns = trimmed as NSString
        let matches = artistSplitRegex.matches(in: trimmed, range: NSRange(location: 0, length: ns.length))
        var parts: [String] = []
        var loc = 0
        for match in matches {
            let seg = ns.substring(with: NSRange(location: loc, length: match.range.location - loc))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !seg.isEmpty { parts.append(seg) }
            loc = match.range.location + match.range.length
        }
        let tail = ns.substring(from: loc).trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { parts.append(tail) }
        return parts
    }

    static func sha256Hex(_ string: String) -> String {
        let bytes = Array(string.utf8)
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        _ = bytes.withUnsafeBytes { ptr in
            CC_SHA256(ptr.baseAddress, CC_LONG(bytes.count), &digest)
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Shared Parser Helpers

private func joinLyricWords(_ words: [LyricWord]) -> String {
    var result = ""
    for (idx, word) in words.enumerated() {
        result += word.text
        if word.trailingSpace && idx < words.count - 1 {
            result += " "
        }
    }
    return result.trimmingCharacters(in: .whitespacesAndNewlines)
}

private let creditPrefixes: [String] = [
    "作词", "作曲", "编曲", "制作人", "词", "曲", "混音", "母带", "录音",
    "吉他", "贝斯", "鼓", "和声", "监制", "出品", "统筹", "策划", "发行",
    "歌词", "演唱", "人声", "合声", "弦乐", "钢琴", "贝司", "录音室", "混音室",
    "lyricist", "composer", "producer", "arranged by", "arrangement", "mixed by", "mastered by"
]

private func isLeadingCreditLine(_ text: String, start: Double) -> Bool {
    guard start <= 2.0 else { return false }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }
    let lower = trimmed.lowercased()
    for prefix in creditPrefixes {
        guard lower.hasPrefix(prefix) else { continue }
        let rest = lower.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        if rest.hasPrefix(":") || rest.hasPrefix("：") || rest.hasPrefix("/") {
            return true
        }
    }
    return false
}

// MARK: - TTML Parser

/// Parses TTML timestamps: `SS.mmm`, `SS.mmms`, `MM:SS.mmm`, or `HH:MM:SS.mmm`.
func parseTTMLTime(_ raw: String) -> Double? {
    var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !s.isEmpty else { return nil }
    if !s.contains(":"), s.hasSuffix("s") {
        s.removeLast()
    }
    let parts = s.split(separator: ":", omittingEmptySubsequences: false)
    let value: Double?
    switch parts.count {
    case 1:
        value = Double(parts[0])
    case 2:
        if let m = Double(parts[0]), let sec = Double(parts[1]) {
            value = m * 60.0 + sec
        } else {
            value = nil
        }
    case 3:
        if let h = Double(parts[0]), let m = Double(parts[1]), let sec = Double(parts[2]) {
            value = h * 3600.0 + m * 60.0 + sec
        } else {
            value = nil
        }
    default:
        value = nil
    }
    guard let v = value, v.isFinite, v >= 0 else { return nil }
    return v
}

private final class TTMLParserDelegate: NSObject, XMLParserDelegate {
    private struct SpanFrame {
        let isBackground: Bool
        let isIgnored: Bool
        let begin: Double?
        let end: Double?
        var text: String = ""
        var hasChildTimedSpan: Bool = false
    }

    var lines: [LyricLine] = []
    private var primaryAgent: String?

    private var inParagraph = false
    private var pStart: Double = 0
    private var pEnd: Double?
    private var pAgent: String?
    private var mainWords: [LyricWord] = []
    private var mainRawText = ""
    private var bgWords: [LyricWord] = []
    private var bgRawText = ""
    private var spanStack: [SpanFrame] = []

    private var inIgnoredDepth: Int {
        spanStack.reduce(0) { $0 + ($1.isIgnored ? 1 : 0) }
    }

    private var inBackgroundDepth: Int {
        spanStack.reduce(0) { $0 + ($1.isBackground ? 1 : 0) }
    }

    private static func localName(_ elementName: String) -> String {
        if let colon = elementName.lastIndex(of: ":") {
            return String(elementName[elementName.index(after: colon)...]).lowercased()
        }
        return elementName.lowercased()
    }

    private static func attr(_ attributes: [String: String], _ keys: String...) -> String? {
        for k in keys {
            if let v = attributes[k] { return v }
        }
        return nil
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let name = Self.localName(elementName)
        if name == "p" {
            guard let beginStr = Self.attr(attributeDict, "begin"),
                  let start = parseTTMLTime(beginStr) else {
                inParagraph = false
                return
            }
            inParagraph = true
            pStart = start
            pEnd = Self.attr(attributeDict, "end").flatMap(parseTTMLTime)
            pAgent = Self.attr(attributeDict, "ttm:agent", "agent")
            mainWords = []
            mainRawText = ""
            bgWords = []
            bgRawText = ""
            spanStack = []
        } else if name == "span", inParagraph {
            let role = Self.attr(attributeDict, "ttm:role", "role")?.lowercased() ?? ""
            let isBg = role == "x-bg"
            let isIgnored = role == "x-translation" || role == "x-roman"
            let begin = Self.attr(attributeDict, "begin").flatMap(parseTTMLTime)
            let end = Self.attr(attributeDict, "end").flatMap(parseTTMLTime)
            if begin != nil, !spanStack.isEmpty {
                spanStack[spanStack.count - 1].hasChildTimedSpan = true
            }
            spanStack.append(SpanFrame(isBackground: isBg, isIgnored: isIgnored, begin: begin, end: end))
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inParagraph, inIgnoredDepth == 0 else { return }
        if !spanStack.isEmpty {
            let topIndex = spanStack.count - 1
            if spanStack[topIndex].begin != nil && !spanStack[topIndex].hasChildTimedSpan {
                spanStack[topIndex].text += string
                return
            }
            // Untimed container span (such as <span ttm:role="x-bg"> around timed child spans).
            if inBackgroundDepth > 0 {
                if !bgWords.isEmpty && string.contains(where: { $0.isWhitespace }) {
                    bgWords[bgWords.count - 1].trailingSpace = true
                }
                bgRawText += string
            } else {
                if !mainWords.isEmpty && string.contains(where: { $0.isWhitespace }) {
                    mainWords[mainWords.count - 1].trailingSpace = true
                }
                mainRawText += string
            }
            return
        }

        // Direct child text of <p> (either line-synced text or inter-span whitespace).
        if !mainWords.isEmpty && string.contains(where: { $0.isWhitespace }) {
            mainWords[mainWords.count - 1].trailingSpace = true
        }
        mainRawText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = Self.localName(elementName)
        if name == "span", inParagraph, !spanStack.isEmpty {
            let isBgBeforePop = inBackgroundDepth > 0
            let isIgnoredBeforePop = inIgnoredDepth > 0
            let frame = spanStack.removeLast()
            guard !isIgnoredBeforePop, !frame.isIgnored else { return }

            if let wStart = frame.begin, !frame.hasChildTimedSpan {
                let raw = frame.text
                let hasLeadingWS = raw.first?.isWhitespace == true
                let hasTrailingWS = raw.last?.isWhitespace == true
                let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                let wEnd = max(wStart, frame.end ?? pEnd ?? wStart)
                if !cleaned.isEmpty {
                    if isBgBeforePop {
                        if hasLeadingWS, !bgWords.isEmpty {
                            bgWords[bgWords.count - 1].trailingSpace = true
                        }
                        bgWords.append(LyricWord(text: cleaned, start: wStart, end: wEnd, trailingSpace: hasTrailingWS))
                    } else {
                        if hasLeadingWS, !mainWords.isEmpty {
                            mainWords[mainWords.count - 1].trailingSpace = true
                        }
                        mainWords.append(LyricWord(text: cleaned, start: wStart, end: wEnd, trailingSpace: hasTrailingWS))
                    }
                } else if raw.contains(where: { $0.isWhitespace }) {
                    if isBgBeforePop, !bgWords.isEmpty {
                        bgWords[bgWords.count - 1].trailingSpace = true
                    } else if !isBgBeforePop, !mainWords.isEmpty {
                        mainWords[mainWords.count - 1].trailingSpace = true
                    }
                }
            } else if frame.isBackground && !frame.hasChildTimedSpan && !frame.text.isEmpty {
                bgRawText += frame.text
            } else if !frame.isBackground && frame.begin == nil && !frame.text.isEmpty {
                if !mainWords.isEmpty && frame.text.contains(where: { $0.isWhitespace }) {
                    mainWords[mainWords.count - 1].trailingSpace = true
                }
                mainRawText += frame.text
            }
        } else if name == "p", inParagraph {
            defer { inParagraph = false }
            if !mainWords.isEmpty {
                mainWords[mainWords.count - 1].trailingSpace = false
                for i in 0..<(mainWords.count - 1) where mainWords[i].end <= mainWords[i].start {
                    mainWords[i].end = max(mainWords[i].start, mainWords[i + 1].start)
                }
            }
            if !bgWords.isEmpty {
                bgWords[bgWords.count - 1].trailingSpace = false
                for i in 0..<(bgWords.count - 1) where bgWords[i].end <= bgWords[i].start {
                    bgWords[i].end = max(bgWords[i].start, bgWords[i + 1].start)
                }
            }

            let mainText: String
            if !mainWords.isEmpty {
                mainText = joinLyricWords(mainWords)
            } else {
                mainText = mainRawText
                    .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }

            let bgText: String?
            if !bgWords.isEmpty {
                let joined = joinLyricWords(bgWords)
                bgText = joined.isEmpty ? nil : joined
            } else {
                let cleaned = bgRawText
                    .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                bgText = cleaned.isEmpty ? nil : cleaned
            }

            guard !mainText.isEmpty || bgText != nil else { return }

            let isOpposite: Bool
            if let agent = pAgent, !agent.isEmpty {
                if primaryAgent == nil {
                    primaryAgent = (agent == "v2") ? "v1" : agent
                }
                isOpposite = (agent != primaryAgent)
            } else {
                isOpposite = false
            }

            let resolvedEnd = pEnd.map { max(pStart, $0) }
            lines.append(LyricLine(
                id: lines.count,
                start: pStart,
                end: resolvedEnd,
                text: mainText,
                words: mainWords,
                backgroundText: bgText,
                backgroundWords: bgWords,
                isOppositeAgent: isOpposite,
                isInstrumental: false
            ))
        }
    }
}

func parseTTML(_ xml: String, provider: String = "boidu") -> LyricsDocument? {
    guard !xml.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    let parser = XMLParser(data: Data(xml.utf8))
    let delegate = TTMLParserDelegate()
    parser.delegate = delegate
    guard parser.parse() || !delegate.lines.isEmpty else { return nil }
    guard !delegate.lines.isEmpty else { return nil }

    // Stable ascending sort by start time.
    var sorted = delegate.lines.enumerated()
        .sorted { a, b in
            if a.element.start != b.element.start { return a.element.start < b.element.start }
            return a.offset < b.offset
        }
        .map(\.element)
    for i in sorted.indices {
        sorted[i].id = i
    }
    let kind: LyricSyncKind = sorted.contains(where: { !$0.words.isEmpty }) ? .word : .line
    return LyricsDocument(kind: kind, provider: provider, lines: sorted)
}

// MARK: - NetEase YRC Parser

private func parseSignedInt(_ s: Substring) -> Int? {
    Int(s.trimmingCharacters(in: .whitespaces))
}

private func parseYRCTokenHeader(in str: String, from startIdx: String.Index) -> (startMs: Int, durMs: Int, afterClose: String.Index)? {
    guard startIdx < str.endIndex, str[startIdx] == "(" else { return nil }
    var cursor = str.index(after: startIdx)
    guard let closeIdx = str[cursor...].firstIndex(of: ")") else { return nil }
    let inner = str[cursor..<closeIdx]
    let fields = inner.split(separator: ",", omittingEmptySubsequences: false)
    guard fields.count == 2 || fields.count == 3 else { return nil }
    guard let startMs = parseSignedInt(fields[0]),
          let durMs = parseSignedInt(fields[1]),
          durMs >= 0 else { return nil }
    if fields.count == 3, parseSignedInt(fields[2]) == nil { return nil }
    cursor = str.index(after: closeIdx)
    return (startMs, durMs, cursor)
}

func parseYRC(_ raw: String, provider: String = "netease") -> LyricsDocument? {
    var parsed: [LyricLine] = []
    let rawLines = raw.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)

    for sub in rawLines {
        let lineStr = String(sub).trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))
        let trimmed = lineStr.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { continue }
        // Strip NetEase JSON metadata lines (`{"t":0,"c":[...]}`).
        if trimmed.hasPrefix("{") && trimmed.hasSuffix("}") { continue }

        // Parse `[startMs,durationMs]` header.
        guard lineStr.hasPrefix("["),
              let closeBracket = lineStr.firstIndex(of: "]") else { continue }
        let headerInner = lineStr[lineStr.index(after: lineStr.startIndex)..<closeBracket]
        let headerParts = headerInner.split(separator: ",", omittingEmptySubsequences: false)
        guard headerParts.count == 2,
              let lineStartMs = parseSignedInt(headerParts[0]),
              let lineDurMs = parseSignedInt(headerParts[1]),
              lineStartMs >= 0, lineDurMs >= 0 else { continue }

        let lineStart = Double(lineStartMs) / 1000.0
        let lineEnd = Double(lineStartMs + lineDurMs) / 1000.0
        let body = String(lineStr[lineStr.index(after: closeBracket)...])

        // Locate all `(startMs,durMs,0)` token headers in `body`.
        var headers: [(tokenStart: String.Index, startMs: Int, durMs: Int, textStart: String.Index)] = []
        var idx = body.startIndex
        while idx < body.endIndex {
            if body[idx] == "(", let hdr = parseYRCTokenHeader(in: body, from: idx) {
                headers.append((idx, hdr.startMs, hdr.durMs, hdr.afterClose))
                idx = hdr.afterClose
            } else {
                idx = body.index(after: idx)
            }
        }
        guard !headers.isEmpty else { continue }

        var words: [LyricWord] = []
        for i in headers.indices {
            let hdr = headers[i]
            let textEnd = (i + 1 < headers.count) ? headers[i + 1].tokenStart : body.endIndex
            let tokenRaw = String(body[hdr.textStart..<textEnd])
            let hasLeadingWS = tokenRaw.first?.isWhitespace == true
            let hasTrailingWS = tokenRaw.last?.isWhitespace == true
            let cleaned = tokenRaw.trimmingCharacters(in: .whitespaces)
            if cleaned.isEmpty {
                if tokenRaw.contains(where: { $0.isWhitespace }), !words.isEmpty {
                    words[words.count - 1].trailingSpace = true
                }
                continue
            }
            if hasLeadingWS, !words.isEmpty {
                words[words.count - 1].trailingSpace = true
            }
            let wStart = max(0, Double(hdr.startMs) / 1000.0)
            let wEnd = max(wStart, Double(hdr.startMs + hdr.durMs) / 1000.0)
            words.append(LyricWord(text: cleaned, start: wStart, end: wEnd, trailingSpace: hasTrailingWS))
        }

        guard !words.isEmpty else { continue }
        words[words.count - 1].trailingSpace = false
        let text = joinLyricWords(words)
        guard !text.isEmpty, !isLeadingCreditLine(text, start: lineStart) else { continue }

        parsed.append(LyricLine(
            id: parsed.count,
            start: lineStart,
            end: max(lineStart, lineEnd),
            text: text,
            words: words
        ))
    }

    guard !parsed.isEmpty else { return nil }
    var sorted = parsed.enumerated()
        .sorted { a, b in
            if a.element.start != b.element.start { return a.element.start < b.element.start }
            return a.offset < b.offset
        }
        .map(\.element)
    for i in sorted.indices { sorted[i].id = i }
    return LyricsDocument(kind: .word, provider: provider, lines: sorted)
}

// MARK: - LRC & Enhanced LRC Parser

private func parseLRCTimestampInner(_ inner: Substring) -> Double? {
    // Matches `mm:ss`, `mm:ss.x`, `mm:ss.xx`, `mm:ss.xxx`, `mm:ss:xx`.
    guard let firstColon = inner.firstIndex(of: ":") else { return nil }
    let minStr = inner[..<firstColon]
    guard !minStr.isEmpty, minStr.allSatisfy(\.isNumber), let mins = Double(minStr) else { return nil }
    let rest = inner[inner.index(after: firstColon)...]

    let secStr: Substring
    let fracStr: Substring?
    if let sep = rest.firstIndex(where: { $0 == "." || $0 == ":" }) {
        secStr = rest[..<sep]
        fracStr = rest[rest.index(after: sep)...]
    } else {
        secStr = rest
        fracStr = nil
    }
    guard secStr.count == 2, secStr.allSatisfy(\.isNumber), let secs = Double(secStr) else { return nil }

    var fracSeconds = 0.0
    if let f = fracStr {
        guard (1...3).contains(f.count), f.allSatisfy(\.isNumber) else { return nil }
        let padded = String(f).padding(toLength: 3, withPad: "0", startingAt: 0)
        guard let ms = Double(padded) else { return nil }
        fracSeconds = ms / 1000.0
    }
    return mins * 60.0 + secs + fracSeconds
}

private func parseEnhancedLRCWords(_ body: String, lineStart: Double, offsetSeconds: Double) -> (words: [LyricWord], explicitEnd: Double?)? {
    // Find `<mm:ss.xx>` tags in `body`.
    var tags: [(tagStart: String.Index, time: Double, textStart: String.Index)] = []
    var idx = body.startIndex
    while idx < body.endIndex {
        if body[idx] == "<", let close = body[body.index(after: idx)...].firstIndex(of: ">") {
            let inner = body[body.index(after: idx)..<close]
            if let t = parseLRCTimestampInner(inner) {
                let adjusted = max(0, t - offsetSeconds)
                tags.append((idx, adjusted, body.index(after: close)))
                idx = body.index(after: close)
                continue
            }
        }
        idx = body.index(after: idx)
    }
    guard !tags.isEmpty else { return nil }

    var words: [LyricWord] = []
    var explicitEnd: Double?

    // Handle optional prefix text before the first `<tag>`.
    let prefix = String(body[..<tags[0].tagStart])
    let prefixClean = prefix.trimmingCharacters(in: .whitespaces)
    if !prefixClean.isEmpty {
        let end = max(lineStart, tags[0].time)
        words.append(LyricWord(text: prefixClean, start: lineStart, end: end, trailingSpace: prefix.last?.isWhitespace == true))
    }

    for i in tags.indices {
        let tag = tags[i]
        let textEnd = (i + 1 < tags.count) ? tags[i + 1].tagStart : body.endIndex
        let chunk = String(body[tag.textStart..<textEnd])
        let hasLeadingWS = chunk.first?.isWhitespace == true
        let hasTrailingWS = chunk.last?.isWhitespace == true
        let cleaned = chunk.trimmingCharacters(in: .whitespaces)
        if cleaned.isEmpty {
            // Trailing `<mm:ss.xx>` tag with no text marks the end of the previous word/line.
            if i == tags.count - 1 {
                explicitEnd = tag.time
            } else if chunk.contains(where: { $0.isWhitespace }), !words.isEmpty {
                words[words.count - 1].trailingSpace = true
            }
            continue
        }
        if hasLeadingWS, !words.isEmpty {
            words[words.count - 1].trailingSpace = true
        }
        let nextTime = (i + 1 < tags.count) ? max(tag.time, tags[i + 1].time) : tag.time
        words.append(LyricWord(text: cleaned, start: tag.time, end: nextTime, trailingSpace: hasTrailingWS))
    }

    guard !words.isEmpty else { return nil }
    words[words.count - 1].trailingSpace = false
    return (words, explicitEnd)
}

func parseLRC(_ raw: String, provider: String = "lrclib") -> LyricsDocument? {
    let rawLines = raw.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
    var offsetSeconds = 0.0

    // Pass 1: extract `[offset:ms]` if present (LRC spec: positive offset shifts lyrics earlier -> subtract).
    for sub in rawLines {
        let trimmed = sub.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("["), let close = trimmed.firstIndex(of: "]") else { continue }
        let inner = trimmed[trimmed.index(after: trimmed.startIndex)..<close]
        let lower = inner.lowercased()
        if lower.hasPrefix("offset:") {
            let valStr = inner.dropFirst("offset:".count).trimmingCharacters(in: .whitespaces)
            if let ms = Double(valStr), ms.isFinite {
                offsetSeconds = ms / 1000.0
            }
        }
    }

    struct RawEntry {
        let start: Double
        let explicitEnd: Double?
        let text: String
        let words: [LyricWord]
        let order: Int
    }

    var entries: [RawEntry] = []
    var order = 0

    for sub in rawLines {
        let lineStr = String(sub).trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))
        let trimmed = lineStr.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { continue }
        // Strip NetEase JSON lines.
        if trimmed.hasPrefix("{") && trimmed.hasSuffix("}") { continue }

        // Extract all `[mm:ss...]` timestamps on this line.
        var timestamps: [Double] = []
        var bodyParts = ""
        var cursor = lineStr.startIndex
        while cursor < lineStr.endIndex {
            if lineStr[cursor] == "[", let close = lineStr[lineStr.index(after: cursor)...].firstIndex(of: "]") {
                let inner = lineStr[lineStr.index(after: cursor)..<close]
                if let t = parseLRCTimestampInner(inner) {
                    timestamps.append(max(0, t - offsetSeconds))
                    cursor = lineStr.index(after: close)
                    continue
                }
            }
            bodyParts.append(lineStr[cursor])
            cursor = lineStr.index(after: cursor)
        }
        guard !timestamps.isEmpty else { continue }

        let bodyTrimmed = bodyParts.trimmingCharacters(in: .whitespaces)
        for ts in timestamps {
            if let enhanced = parseEnhancedLRCWords(bodyTrimmed, lineStart: ts, offsetSeconds: offsetSeconds) {
                let joined = joinLyricWords(enhanced.words)
                guard !isLeadingCreditLine(joined, start: ts) else { continue }
                entries.append(RawEntry(start: ts, explicitEnd: enhanced.explicitEnd, text: joined, words: enhanced.words, order: order))
            } else {
                guard !isLeadingCreditLine(bodyTrimmed, start: ts) else { continue }
                entries.append(RawEntry(start: ts, explicitEnd: nil, text: bodyTrimmed, words: [], order: order))
            }
            order += 1
        }
    }

    guard !entries.isEmpty else { return nil }
    entries.sort { a, b in
        if a.start != b.start { return a.start < b.start }
        return a.order < b.order
    }

    // Compute implicit `end` using the next timestamped entry (including blank markers that end a phrase),
    // then drop empty marker lines.
    var lines: [LyricLine] = []
    for i in entries.indices {
        let entry = entries[i]
        guard !entry.text.isEmpty else { continue }
        let nextStart: Double? = (i + 1 < entries.count) ? entries[i + 1].start : nil
        let resolvedEnd = entry.explicitEnd ?? nextStart

        var words = entry.words
        if !words.isEmpty {
            let lastIdx = words.count - 1
            if words[lastIdx].end <= words[lastIdx].start {
                if let end = resolvedEnd, end > words[lastIdx].start {
                    words[lastIdx].end = end
                } else {
                    words[lastIdx].end = words[lastIdx].start + 0.5
                }
            }
        }

        lines.append(LyricLine(
            id: lines.count,
            start: entry.start,
            end: resolvedEnd,
            text: entry.text,
            words: words
        ))
    }

    guard !lines.isEmpty else { return nil }
    let kind: LyricSyncKind = lines.contains(where: { !$0.words.isEmpty }) ? .word : .line
    return LyricsDocument(kind: kind, provider: provider, lines: lines)
}

func parsePlainLyrics(_ raw: String, provider: String = "lrclib") -> LyricsDocument? {
    let lines = raw.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
        .enumerated()
        .map { LyricLine(id: $0.offset, start: 0, end: nil, text: $0.element) }
    guard !lines.isEmpty else { return nil }
    return LyricsDocument(kind: .plain, provider: provider, lines: lines)
}

// MARK: - Time-Sync & Apple LyricsX Interlude Engine

struct InstrumentalInterlude: Equatable, Sendable {
    let start: Double
    let end: Double
    let progress: Double
}

struct ActiveLyricState: Equatable, Sendable {
    let activeIndex: Int?
    let activeLine: LyricLine?
    let activeIndices: Range<Int>
    let interlude: InstrumentalInterlude?

    static let empty = ActiveLyricState(activeIndex: nil, activeLine: nil, activeIndices: 0..<0, interlude: nil)
}

enum LyricsEngine {
    static let defaultHeadstart: Double = 0.1
    static let maxSelectedLines: Int = 2
    static let minInterludeDuration: Double = 5.0

    static func activeState(
        in doc: LyricsDocument,
        at time: Double,
        headstart: Double = defaultHeadstart
    ) -> ActiveLyricState {
        guard doc.kind != .plain, !doc.lines.isEmpty, time.isFinite else { return .empty }
        let lines = doc.lines
        let t = time + headstart

        // Before the first line begins.
        if t < lines[0].start {
            let firstStart = lines[0].start
            if firstStart >= minInterludeDuration && time >= 0 && time < firstStart {
                let prog = min(max(time / firstStart, 0), 1)
                return ActiveLyricState(
                    activeIndex: nil,
                    activeLine: nil,
                    activeIndices: 0..<0,
                    interlude: InstrumentalInterlude(start: 0, end: firstStart, progress: prog)
                )
            }
            return .empty
        }

        // Binary search for the last line with start <= t.
        var lo = 0
        var hi = lines.count - 1
        var idx = 0
        while lo <= hi {
            let mid = lo + (hi - lo) / 2
            if lines[mid].start <= t {
                idx = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }

        let current = lines[idx]

        // Explicit instrumental marker line.
        if current.isInstrumental, let end = current.end, end > current.start, t < end {
            let prog = min(max((time - current.start) / (end - current.start), 0), 1)
            return ActiveLyricState(
                activeIndex: nil,
                activeLine: nil,
                activeIndices: 0..<0,
                interlude: InstrumentalInterlude(start: current.start, end: end, progress: prog)
            )
        }

        // Check for >= 5.0 s instrumental interlude gap between current.end and next.start.
        if let end = current.end, t >= end, idx + 1 < lines.count {
            let nextStart = lines[idx + 1].start
            let gap = nextStart - end
            if gap >= minInterludeDuration {
                // Make sure no earlier overlapping line is still active before declaring an interlude.
                let earlierStillActive = idx > 0 && (lines[idx - 1].end.map { $0 > t } ?? false)
                if !earlierStillActive {
                    let prog = min(max((time - end) / gap, 0), 1)
                    return ActiveLyricState(
                        activeIndex: nil,
                        activeLine: nil,
                        activeIndices: 0..<0,
                        interlude: InstrumentalInterlude(start: end, end: nextStart, progress: prog)
                    )
                }
            }
        }

        // Overlapping lines (up to maxSelectedLines = 2) when previous line has end > t.
        var firstActive = idx
        if idx > 0, !lines[idx - 1].isInstrumental, let prevEnd = lines[idx - 1].end, prevEnd > t {
            firstActive = idx - 1
        }
        let range = firstActive..<(idx + 1)
        return ActiveLyricState(
            activeIndex: idx,
            activeLine: current,
            activeIndices: range,
            interlude: nil
        )
    }

    static func wordProgress(_ word: LyricWord, at time: Double) -> Double {
        guard time.isFinite, word.start.isFinite, word.end.isFinite else { return 0 }
        let dur = word.end - word.start
        if dur <= 0 { return time >= word.start ? 1 : 0 }
        return min(max((time - word.start) / dur, 0), 1)
    }

    static func lineProgress(_ line: LyricLine, nextStart: Double?, at time: Double) -> Double {
        guard time.isFinite, line.start.isFinite else { return 0 }
        let effectiveEnd: Double
        if let e = line.end, e.isFinite, e > line.start {
            effectiveEnd = e
        } else if let n = nextStart, n.isFinite, n > line.start {
            effectiveEnd = n
        } else {
            return time >= line.start ? 1 : 0
        }
        return min(max((time - line.start) / (effectiveEnd - line.start), 0), 1)
    }
}

// MARK: - Bounded Memory + Disk Cache

final class LyricsCache: @unchecked Sendable {
    static let maxDiskFiles = 300
    static let maxDiskBytes = 4 * 1024 * 1024
    static let maxMemoryEntries = 128
    static let negativeCacheTTL: TimeInterval = 24 * 3600

    private let memoryLock = NSLock()
    private let diskLock = NSLock()
    private let customDirectory: URL?
    private let now: @Sendable () -> Date

    private var memoryPositive: [String: LyricsDocument] = [:]
    private var memoryOrder: [String] = []
    private var memoryNegative: [String: Date] = [:]

    init(directory: URL? = nil, now: @escaping @Sendable () -> Date = { Date() }) {
        self.customDirectory = directory
        self.now = now
    }

    var directoryURL: URL {
        if let customDirectory { return customDirectory }
        let home = ProcessInfo.processInfo.environment["GG_HOME"] ?? NSHomeDirectory()
        return URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Caches/GoldenGate/lyrics", isDirectory: true)
    }

    func lookupMemory(for key: LyricsTrackKey) -> LyricsStatus? {
        let k = key.normalizedKey
        memoryLock.lock()
        defer { memoryLock.unlock() }
        if let doc = memoryPositive[k] {
            touchMemoryOrderLocked(k)
            return .loaded(doc)
        }
        if let missedAt = memoryNegative[k] {
            if now().timeIntervalSince(missedAt) < Self.negativeCacheTTL {
                return .unavailable
            }
            memoryNegative.removeValue(forKey: k)
        }
        return nil
    }

    func lookupDisk(for key: LyricsTrackKey) -> LyricsDocument? {
        let fileURL = directoryURL.appendingPathComponent("\(key.cacheFilename).json")
        diskLock.lock()
        let data = try? Data(contentsOf: fileURL)
        if data != nil {
            try? FileManager.default.setAttributes([.modificationDate: now()], ofItemAtPath: fileURL.path)
        }
        diskLock.unlock()
        guard let data, let doc = try? JSONDecoder().decode(LyricsDocument.self, from: data) else {
            return nil
        }
        storeMemory(doc, for: key)
        return doc
    }

    func store(_ doc: LyricsDocument, for key: LyricsTrackKey) {
        storeMemory(doc, for: key)
        guard let data = try? JSONEncoder().encode(doc) else { return }
        let dir = directoryURL
        let fileURL = dir.appendingPathComponent("\(key.cacheFilename).json")
        diskLock.lock()
        defer { diskLock.unlock() }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.modificationDate: now()], ofItemAtPath: fileURL.path)
            pruneDiskLocked(dir: dir)
        } catch {
            // Disk cache is best-effort; memory cache remains valid.
        }
    }

    func storeNegativeMiss(for key: LyricsTrackKey) {
        let k = key.normalizedKey
        memoryLock.lock()
        memoryPositive.removeValue(forKey: k)
        memoryOrder.removeAll { $0 == k }
        memoryNegative[k] = now()
        memoryLock.unlock()
    }

    func clearMemory() {
        memoryLock.lock()
        memoryPositive.removeAll()
        memoryOrder.removeAll()
        memoryNegative.removeAll()
        memoryLock.unlock()
    }

    private func storeMemory(_ doc: LyricsDocument, for key: LyricsTrackKey) {
        let k = key.normalizedKey
        memoryLock.lock()
        memoryNegative.removeValue(forKey: k)
        memoryPositive[k] = doc
        touchMemoryOrderLocked(k)
        while memoryOrder.count > Self.maxMemoryEntries {
            let evicted = memoryOrder.removeFirst()
            memoryPositive.removeValue(forKey: evicted)
        }
        memoryLock.unlock()
    }

    private func touchMemoryOrderLocked(_ key: String) {
        if let idx = memoryOrder.firstIndex(of: key) {
            memoryOrder.remove(at: idx)
        }
        memoryOrder.append(key)
    }

    private func pruneDiskLocked(dir: URL) {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        guard let urls = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            return
        }
        struct Entry {
            let url: URL
            let mtime: Date
            let size: Int
        }
        var entries: [Entry] = []
        var totalBytes = 0
        for url in urls where url.pathExtension == "json" {
            guard let vals = try? url.resourceValues(forKeys: Set(keys)),
                  vals.isRegularFile == true else { continue }
            let size = vals.fileSize ?? 0
            let mtime = vals.contentModificationDate ?? .distantPast
            entries.append(Entry(url: url, mtime: mtime, size: size))
            totalBytes += size
        }
        guard entries.count > Self.maxDiskFiles || totalBytes > Self.maxDiskBytes else { return }
        entries.sort { $0.mtime < $1.mtime }
        var remainingCount = entries.count
        for entry in entries {
            guard remainingCount > Self.maxDiskFiles || totalBytes > Self.maxDiskBytes else { break }
            try? fm.removeItem(at: entry.url)
            remainingCount -= 1
            totalBytes -= entry.size
        }
    }
}

// MARK: - Provider Waterfall Service

typealias LyricsHTTPFetch = @Sendable (URLRequest) async throws -> (Data, Int)

final class LyricsService: @unchecked Sendable {
    static let userAgent = "GoldenGateGlass/1.0"
    static let boiduTimeout: TimeInterval = 3.5
    static let defaultRequestTimeout: TimeInterval = 4.5
    static let defaultResourceTimeout: TimeInterval = 10.0
    static let durationTolerance: Double = 4.0

    private struct QueryVariant: Equatable {
        let title: String
        let artist: String
    }

    /// Pass 1 (exact raw title + raw artist) -> Pass 2 (stripped non-timing title + primary artist, if different).
    private static func queryVariants(for key: LyricsTrackKey) -> [QueryVariant] {
        let exact = QueryVariant(title: key.rawTitle, artist: key.rawArtist)
        let relaxed = QueryVariant(title: key.title, artist: key.primaryArtist)
        if relaxed == exact { return [exact] }
        return [exact, relaxed]
    }

    /// Post-parse timeline sanity check applied to every provider (boidu, NetEase, LRCLIB).
    static func passesTimelineSanity(_ doc: LyricsDocument, trackDuration: Double?) -> Bool {
        guard doc.kind != .plain,
              let trackDur = trackDuration, trackDur.isFinite, trackDur > 0,
              let lastLine = doc.lines.last else {
            return true
        }
        if lastLine.start > trackDur + 10.0 {
            return false
        }
        if trackDur >= 90.0 && lastLine.start < trackDur * 0.45 && doc.lines.count < 8 {
            return false
        }
        return true
    }

    let cache: LyricsCache
    private let fetchData: LyricsHTTPFetch
    private let session: URLSession?

    @MainActor private var currentTask: Task<Void, Never>?
    @MainActor private var currentKey: LyricsTrackKey?
    @MainActor private var generation: UInt64 = 0

    init(
        cacheDirectory: URL? = nil,
        now: @escaping @Sendable () -> Date = { Date() },
        fetchData: LyricsHTTPFetch? = nil
    ) {
        self.cache = LyricsCache(directory: cacheDirectory, now: now)
        if let fetchData {
            self.session = nil
            self.fetchData = fetchData
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = Self.defaultRequestTimeout
            config.timeoutIntervalForResource = Self.defaultResourceTimeout
            config.httpAdditionalHeaders = ["User-Agent": Self.userAgent]
            let s = URLSession(configuration: config)
            self.session = s
            self.fetchData = { request in
                let (data, response) = try await s.data(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                return (data, code)
            }
        }
    }

    deinit {
        session?.invalidateAndCancel()
    }

    /// Cancels any previous track request and fetches lyrics for `info` with generation-guarded main-actor delivery.
    @MainActor
    func request(for info: NowPlayingInfo?, onChange: @escaping @MainActor (LyricsStatus) -> Void) {
        let key = info.flatMap(LyricsTrackKey.init(info:))
        request(for: key, onChange: onChange)
    }

    @MainActor
    func request(for key: LyricsTrackKey?, onChange: @escaping @MainActor (LyricsStatus) -> Void) {
        guard let key else {
            cancelCurrent()
            onChange(.idle)
            return
        }
        if key.normalizedKey == currentKey?.normalizedKey { return }
        currentTask?.cancel()
        generation &+= 1
        let gen = generation
        currentKey = key

        if let memHit = cache.lookupMemory(for: key) {
            onChange(memHit)
            return
        }

        onChange(.loading)
        currentTask = Task { [weak self] in
            guard let self else { return }
            let status = await self.fetch(for: key)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard self.generation == gen else { return }
                onChange(status)
            }
        }
    }

    @MainActor
    func cancelCurrent() {
        currentTask?.cancel()
        currentTask = nil
        currentKey = nil
        generation &+= 1
    }

    /// Runs the full cache + provider waterfall (`boidu.dev` -> NetEase -> LRCLIB).
    func fetch(for key: LyricsTrackKey) async -> LyricsStatus {
        if let memHit = cache.lookupMemory(for: key) {
            return memHit
        }
        if let diskDoc = cache.lookupDisk(for: key) {
            return .loaded(diskDoc)
        }

        var boiduLineFallback: LyricsDocument?
        var neteaseLineFallback: LyricsDocument?
        var lrclibPlainFallback: LyricsDocument?
        var hadNetworkError = false

        // 1. boidu.dev (cached Apple Music TTML: word or line)
        do {
            try Task.checkCancellation()
            switch try await fetchBoidu(for: key) {
            case .document(let doc):
                if doc.kind == .word {
                    cache.store(doc, for: key)
                    return .loaded(doc)
                }
                boiduLineFallback = doc
            case .miss:
                break
            case .serverError:
                hadNetworkError = true
            }
        } catch is CancellationError {
            return .idle
        } catch {
            hadNetworkError = true
        }

        // 2. NetEase Cloud Music (zero-auth word-synced YRC + line LRC)
        do {
            try Task.checkCancellation()
            switch try await fetchNetEase(for: key) {
            case .word(let doc):
                cache.store(doc, for: key)
                return .loaded(doc)
            case .lineFallback(let doc):
                neteaseLineFallback = doc
            case .miss:
                break
            case .serverError:
                hadNetworkError = true
            }
        } catch is CancellationError {
            return .idle
        } catch {
            hadNetworkError = true
        }

        // If boidu already provided line-synced TTML (with exact end times for interludes), prefer it now.
        if let boiduLineFallback {
            cache.store(boiduLineFallback, for: key)
            return .loaded(boiduLineFallback)
        }

        // 3. LRCLIB (/api/get with album -> /api/get without album -> /api/search)
        do {
            try Task.checkCancellation()
            switch try await fetchLRCLIB(for: key) {
            case .synced(let doc):
                cache.store(doc, for: key)
                return .loaded(doc)
            case .plain(let doc):
                lrclibPlainFallback = doc
            case .miss:
                break
            case .serverError:
                hadNetworkError = true
            }
        } catch is CancellationError {
            return .idle
        } catch {
            hadNetworkError = true
        }

        // Final fallback priority: NetEase LRC -> LRCLIB plain -> unavailable.
        if let neteaseLineFallback {
            cache.store(neteaseLineFallback, for: key)
            return .loaded(neteaseLineFallback)
        }
        if let lrclibPlainFallback {
            cache.store(lrclibPlainFallback, for: key)
            return .loaded(lrclibPlainFallback)
        }

        if !hadNetworkError {
            cache.storeNegativeMiss(for: key)
        }
        return .unavailable
    }

    // MARK: - Provider 1: boidu.dev

    private enum BoiduResult {
        case document(LyricsDocument)
        case miss
        case serverError
    }

    private struct BoiduResponse: Decodable {
        let ttml: String?
    }

    private func fetchBoidu(for key: LyricsTrackKey) async throws -> BoiduResult {
        var hadServerError = false
        for variant in Self.queryVariants(for: key) {
            try Task.checkCancellation()
            var comps = URLComponents(string: "https://lyrics-api.boidu.dev/getLyrics")!
            var items = [
                URLQueryItem(name: "s", value: variant.title),
                URLQueryItem(name: "a", value: variant.artist),
            ]
            if let d = key.duration {
                items.append(URLQueryItem(name: "d", value: String(Int(d.rounded()))))
            }
            comps.queryItems = items
            guard let url = comps.url else { continue }

            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.timeoutInterval = Self.boiduTimeout
            req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")

            let (data, status) = try await fetchData(req)
            if status == 200 {
                if let decoded = try? JSONDecoder().decode(BoiduResponse.self, from: data),
                   let ttml = decoded.ttml,
                   let doc = parseTTML(ttml, provider: "boidu"),
                   Self.passesTimelineSanity(doc, trackDuration: key.duration) {
                    return .document(doc)
                }
                continue
            }
            if status == 401 || status == 404 || status == 429 {
                continue
            }
            if status >= 500 || status == 0 {
                hadServerError = true
            }
        }
        return hadServerError ? .serverError : .miss
    }

    // MARK: - Provider 2: NetEase Cloud Music

    private enum NetEaseResult {
        case word(LyricsDocument)
        case lineFallback(LyricsDocument)
        case miss
        case serverError
    }

    private struct NetEaseSearchResponse: Decodable {
        struct Result: Decodable {
            let songs: [Song]?
        }
        struct Song: Decodable {
            struct Artist: Decodable { let name: String? }
            let id: Int
            let name: String
            let duration: Double?
            let artists: [Artist]?
        }
        let code: Int?
        let result: Result?
    }

    private struct NetEaseLyricResponse: Decodable {
        struct LyricBlock: Decodable { let lyric: String? }
        let yrc: LyricBlock?
        let lrc: LyricBlock?
    }

    private static let formAllowed: CharacterSet = {
        var cs = CharacterSet()
        cs.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return cs
    }()

    private static func formEncode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: formAllowed) ?? value
    }

    private func fetchNetEase(for key: LyricsTrackKey) async throws -> NetEaseResult {
        var hadServerError = false
        var lineFallback: LyricsDocument?

        for variant in Self.queryVariants(for: key) {
            try Task.checkCancellation()
            let query = variant.artist.isEmpty ? variant.title : "\(variant.title) \(variant.artist)"
            guard let searchURL = URL(string: "https://music.163.com/api/search/get") else { continue }
            var searchReq = URLRequest(url: searchURL)
            searchReq.httpMethod = "POST"
            searchReq.timeoutInterval = Self.defaultRequestTimeout
            searchReq.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
            searchReq.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            searchReq.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
            searchReq.httpBody = Data("s=\(Self.formEncode(query))&type=1&limit=5&offset=0".utf8)

            let (searchData, searchStatus) = try await fetchData(searchReq)
            if searchStatus >= 500 || searchStatus == 0 {
                hadServerError = true
                continue
            }
            guard searchStatus == 200,
                  let searchResp = try? JSONDecoder().decode(NetEaseSearchResponse.self, from: searchData),
                  let songs = searchResp.result?.songs, !songs.isEmpty else {
                continue
            }

            // Validate candidates strictly by title + version compatibility, artist match, and duration <= 4 s.
            let candidates = songs.filter { song in
                guard Self.titlesMatch(key.rawTitle, song.name) else { return false }
                let artistNames = song.artists?.compactMap(\.name).filter { !$0.isEmpty } ?? []
                if !key.rawArtist.isEmpty, !artistNames.isEmpty {
                    guard Self.artistMatches(key.rawArtist, artistNames) else { return false }
                }
                if let trackDur = key.duration {
                    guard let songDurMs = song.duration, songDurMs > 0 else { return false }
                    if abs(songDurMs / 1000.0 - trackDur) > Self.durationTolerance { return false }
                }
                return true
            }
            guard !candidates.isEmpty else { continue }

            let chosen = candidates.min { a, b in
                let aArtistMatch = Self.artistMatches(key.rawArtist, a.artists?.compactMap(\.name) ?? [])
                let bArtistMatch = Self.artistMatches(key.rawArtist, b.artists?.compactMap(\.name) ?? [])
                if aArtistMatch != bArtistMatch { return aArtistMatch }
                if let d = key.duration {
                    let da = abs((a.duration ?? 0) / 1000.0 - d)
                    let db = abs((b.duration ?? 0) / 1000.0 - d)
                    if da != db { return da < db }
                }
                return false
            }!

            try Task.checkCancellation()
            guard let lyricURL = URL(string: "https://music.163.com/api/song/lyric?id=\(chosen.id)&lv=1&yv=1&tv=1") else {
                continue
            }
            var lyricReq = URLRequest(url: lyricURL)
            lyricReq.httpMethod = "GET"
            lyricReq.timeoutInterval = Self.defaultRequestTimeout
            lyricReq.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
            lyricReq.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")

            let (lyricData, lyricStatus) = try await fetchData(lyricReq)
            if lyricStatus >= 500 || lyricStatus == 0 {
                hadServerError = true
                continue
            }
            guard lyricStatus == 200,
                  let lyricResp = try? JSONDecoder().decode(NetEaseLyricResponse.self, from: lyricData) else {
                continue
            }

            if let yrc = lyricResp.yrc?.lyric, !yrc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let doc = parseYRC(yrc, provider: "netease"),
               Self.passesTimelineSanity(doc, trackDuration: key.duration) {
                return .word(doc)
            }
            if lineFallback == nil,
               let lrc = lyricResp.lrc?.lyric, !lrc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let doc = parseLRC(lrc, provider: "netease"),
               Self.passesTimelineSanity(doc, trackDuration: key.duration) {
                lineFallback = doc
            }
        }

        if let lineFallback { return .lineFallback(lineFallback) }
        return hadServerError ? .serverError : .miss
    }

    private static let anyBracketRegex = try! NSRegularExpression(pattern: #"\s*[\(\[][^\)\]]*[\)\]]"#)

    /// Strict title match with mutual version-qualifier compatibility:
    /// - Rejects any mismatch in timing-altering version tokens (e.g. `2015 Version`, `Acoustic`, `Remix`, `Live`).
    /// - Rejects bogus substring matches with extra non-parenthetical words (e.g. `"Repeat It"` vs `"Rewind Repeat It"`).
    static func titlesMatch(_ expected: String, _ candidate: String) -> Bool {
        let expectedVersions = LyricsTrackKey.extractVersionTokens(expected)
        let candidateVersions = LyricsTrackKey.extractVersionTokens(candidate)
        guard expectedVersions == candidateVersions else { return false }

        let coreA = LyricsTrackKey.coreTitle(expected)
        let coreB = LyricsTrackKey.coreTitle(candidate)
        let a = cleanForComparison(coreA)
        let b = cleanForComparison(coreB)
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b { return true }

        let af = a.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        let bf = b.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        if af == bf { return true }

        // Allow untagged parentheticals (e.g. "(From Barbie)") to differ only if the paren-free cores are identical.
        let stripParens: (String) -> String = { raw in
            let stripped = anyBracketRegex.stringByReplacingMatches(
                in: raw,
                range: NSRange(raw.startIndex..., in: raw),
                withTemplate: ""
            )
            return cleanForComparison(stripped).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        }
        let baseA = stripParens(coreA)
        let baseB = stripParens(coreB)
        return !baseA.isEmpty && baseA == baseB
    }

    static func artistMatches(_ expected: String, _ candidates: [String]) -> Bool {
        let expectedNames = LyricsTrackKey.artistParts(expected)
            .map { cleanForComparison($0).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current) }
            .filter { !$0.isEmpty }
        guard !expectedNames.isEmpty else { return true }

        let candidateNames = candidates.flatMap { LyricsTrackKey.artistParts($0) }
            .map { cleanForComparison($0).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current) }
            .filter { !$0.isEmpty }
        guard !candidateNames.isEmpty else { return false }

        for e in expectedNames {
            for c in candidateNames {
                if e == c { return true }
                let eTokens = Set(e.split(separator: " ").filter { $0.count >= 2 && $0 != "the" && $0 != "and" })
                let cTokens = Set(c.split(separator: " ").filter { $0.count >= 2 && $0 != "the" && $0 != "and" })
                if !eTokens.isEmpty && !cTokens.isEmpty && !eTokens.intersection(cTokens).isEmpty {
                    return true
                }
            }
        }
        return false
    }

    private static func cleanForComparison(_ s: String) -> String {
        let noApostrophe = s.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\u{2019}", with: "")
        let scalars = noApostrophe.lowercased().unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : " "
        }
        return String(scalars)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    // MARK: - Provider 3: LRCLIB

    private enum LRCLIBResult {
        case synced(LyricsDocument)
        case plain(LyricsDocument)
        case miss
        case serverError
    }

    private struct LRCLIBItem: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let syncedLyrics: String?
        let plainLyrics: String?
    }

    private static func isValidLRCLIBCandidate(_ item: LRCLIBItem, for key: LyricsTrackKey) -> Bool {
        if let trackDur = key.duration, let candDur = item.duration {
            guard candDur.isFinite, candDur > 0, abs(candDur - trackDur) <= Self.durationTolerance else {
                return false
            }
        }
        if let candTrack = item.trackName?.trimmingCharacters(in: .whitespacesAndNewlines), !candTrack.isEmpty {
            guard Self.titlesMatch(key.rawTitle, candTrack) else { return false }
        }
        if !key.rawArtist.isEmpty,
           let candArtist = item.artistName?.trimmingCharacters(in: .whitespacesAndNewlines), !candArtist.isEmpty {
            guard Self.artistMatches(key.rawArtist, [candArtist]) else { return false }
        }
        return true
    }

    private func fetchLRCLIB(for key: LyricsTrackKey) async throws -> LRCLIBResult {
        var plainFallback: LyricsDocument?
        var hadServerError = false
        let variants = Self.queryVariants(for: key)

        // Step A: `/api/get` exact first (with album -> without album), then relaxed fallback if different.
        for variant in variants where !variant.artist.isEmpty {
            let albumAttempts: [String?] = key.album != nil ? [key.album, nil] : [nil]
            for album in albumAttempts {
                try Task.checkCancellation()
                var comps = URLComponents(string: "https://lrclib.net/api/get")!
                var items = [
                    URLQueryItem(name: "track_name", value: variant.title),
                    URLQueryItem(name: "artist_name", value: variant.artist),
                ]
                if let album { items.append(URLQueryItem(name: "album_name", value: album)) }
                if let d = key.duration { items.append(URLQueryItem(name: "duration", value: String(Int(d.rounded())))) }
                comps.queryItems = items
                guard let url = comps.url else { continue }

                var req = URLRequest(url: url)
                req.httpMethod = "GET"
                req.timeoutInterval = Self.defaultRequestTimeout
                req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")

                let (data, status) = try await fetchData(req)
                if status == 200, let item = try? JSONDecoder().decode(LRCLIBItem.self, from: data) {
                    guard Self.isValidLRCLIBCandidate(item, for: key) else { continue }
                    if let synced = item.syncedLyrics,
                       let doc = parseLRC(synced, provider: "lrclib"),
                       Self.passesTimelineSanity(doc, trackDuration: key.duration) {
                        return .synced(doc)
                    }
                    if plainFallback == nil, let plain = item.plainLyrics, let doc = parsePlainLyrics(plain, provider: "lrclib") {
                        plainFallback = doc
                    }
                } else if status >= 500 || status == 0 {
                    hadServerError = true
                }
            }
        }

        // Step B: `/api/search?q=...` fallback with strict title/artist/version/duration validation.
        for variant in variants {
            try Task.checkCancellation()
            let query = variant.artist.isEmpty ? variant.title : "\(variant.title) \(variant.artist)"
            var searchComps = URLComponents(string: "https://lrclib.net/api/search")!
            searchComps.queryItems = [URLQueryItem(name: "q", value: query)]
            guard let searchURL = searchComps.url else { continue }

            var req = URLRequest(url: searchURL)
            req.httpMethod = "GET"
            req.timeoutInterval = Self.defaultRequestTimeout
            req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")

            let (data, status) = try await fetchData(req)
            if status == 200, let items = try? JSONDecoder().decode([LRCLIBItem].self, from: data) {
                let validItems = items.filter { Self.isValidLRCLIBCandidate($0, for: key) }
                let syncedItems = validItems.filter {
                    ($0.syncedLyrics?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                }
                let ranked: [LRCLIBItem]
                if let targetDur = key.duration {
                    ranked = syncedItems.sorted { a, b in
                        let da = a.duration.map { abs($0 - targetDur) } ?? .greatestFiniteMagnitude
                        let db = b.duration.map { abs($0 - targetDur) } ?? .greatestFiniteMagnitude
                        return da < db
                    }
                } else {
                    ranked = syncedItems
                }
                for item in ranked {
                    if let synced = item.syncedLyrics,
                       let doc = parseLRC(synced, provider: "lrclib"),
                       Self.passesTimelineSanity(doc, trackDuration: key.duration) {
                        return .synced(doc)
                    }
                }
                if plainFallback == nil {
                    for item in validItems {
                        if let plain = item.plainLyrics, let doc = parsePlainLyrics(plain, provider: "lrclib") {
                            plainFallback = doc
                            break
                        }
                    }
                }
            } else if status >= 500 || status == 0 {
                hadServerError = true
            }
        }

        if let plainFallback { return .plain(plainFallback) }
        return hadServerError ? .serverError : .miss
    }
}
