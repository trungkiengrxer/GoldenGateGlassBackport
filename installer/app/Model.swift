import Foundation

enum UILanguage: String, CaseIterable, Identifiable {
    case english = "en"
    case vietnamese = "vi"

    static let prefKey = "GGApp.uiLanguage"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .english: return "English"
        case .vietnamese: return "Tiếng Việt"
        }
    }

    var shortCode: String {
        switch self {
        case .english: return "EN"
        case .vietnamese: return "VI"
        }
    }

    var localeIdentifier: String {
        switch self {
        case .english: return "en_US"
        case .vietnamese: return "vi_VN"
        }
    }

    static func parse(_ raw: String?) -> UILanguage {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              let language = UILanguage(rawValue: raw) else { return .english }
        return language
    }
}

struct Effect {
    let key: String
    let prefKey: String
    let title: String
    let detail: String
    let defaultOn: Bool

    init(key: String, prefKey: String? = nil, title: String, detail: String, defaultOn: Bool) {
        self.key = key
        self.prefKey = prefKey ?? ("GGApp." + key)
        self.title = title
        self.detail = detail
        self.defaultOn = defaultOn
    }

    func localizedTitle(_ language: UILanguage) -> String {
        guard language == .vietnamese else { return title }
        return vietnameseEffectCopy[key]?.title ?? title
    }

    func localizedDetail(_ language: UILanguage) -> String {
        guard language == .vietnamese else { return detail }
        return vietnameseEffectCopy[key]?.detail ?? detail
    }
}

private let vietnameseEffectCopy: [String: (title: String, detail: String)] = [
    "flex": ("Nút kính tương tác", "Cho phép nút kính co giãn nhẹ khi nhấn."),
    "flexGlassButton": ("Kiểu nút kính tương tác", "Áp dụng hiệu ứng tương tác cho các nút mang kiểu kính."),
    "trafficLights": ("Nút điều khiển cửa sổ", "Tạo hoạt ảnh cho các nút đóng, thu nhỏ và phóng to."),
    "toolbarPress": ("Nhấn nút thanh công cụ", "Hiển thị vệt sáng khi bạn nhấn vào nút trên thanh công cụ."),
    "segmentedLens": ("Thấu kính thanh phân đoạn", "Trượt và nâng thấu kính kính trên các thanh phân đoạn được hỗ trợ."),
    "controlLens": ("Thấu kính công tắc & thanh trượt", "Áp dụng thấu kính kính trong suốt và chuyển động của macOS 27.3 cho công tắc và thanh trượt tuyến tính."),
    "menuGlass": ("Menu tương tác", "Tạo hoạt ảnh ánh kính khi bạn di chuyển qua các mục menu."),
    "menuIcons": ("Tinh gọn biểu tượng menu", "Dùng quy tắc hiển thị biểu tượng menu của macOS 27.3, giữ lại các biểu tượng mang thông tin."),
    "sidebar": ("Thanh bên", "Áp dụng giao diện kính mới cho các thanh bên được hỗ trợ."),
    "sidebarCatalyst": ("Thanh bên Mac Catalyst", "Áp dụng giao diện thanh bên mới cho các ứng dụng Mac Catalyst được hỗ trợ."),
    "sidebarGlass": ("Kiểu kính thanh bên", "Dùng công thức kính của macOS 27 cho các thanh bên được hỗ trợ."),
    "windowCorners": ("Góc cửa sổ", "Áp dụng kiểu bo góc của macOS 27 cho các cửa sổ được hỗ trợ."),
    "alertGlow": ("Ánh sáng kính hộp thoại cảnh báo", "Hiển thị ánh kính nhẹ theo con trỏ của macOS 27.3 trên hộp thoại và bảng cảnh báo."),
    "servicesRollover": ("Nút kính Dịch vụ & Chia sẻ", "Áp dụng kiểu nút kính macOS 27.3 cho nút menu thả xuống dịch vụ và chia sẻ khi di chuột."),
    "toolbarConfigGlass": ("Bảng tùy chỉnh thanh công cụ kính", "Áp dụng giao diện nền kính macOS 27.3 cho bảng tùy chỉnh thanh công cụ."),
    "pocket": ("Hiệu ứng mép cuộn", "Hiển thị dải kính mờ ở nơi nội dung cuộn bên dưới các nút điều khiển."),
    "legibility": ("Độ trong suốt kính trong ứng dụng", "Áp dụng thiết lập độ trong suốt kính cho các ứng dụng được hỗ trợ."),
    "systemUI": ("Độ trong suốt kính trong Dock và Trung tâm điều khiển", "Áp dụng thiết lập độ trong suốt kính cho các giao diện hệ thống được hỗ trợ."),
    "fastControlCenter": ("Tối ưu Trung tâm điều khiển", "Dùng điều phối yêu cầu của macOS 27.3 cho bảng Trung tâm điều khiển trên các bản dựng được hỗ trợ."),
    "appRecipes": ("Công thức theo từng bề mặt kính", "Dùng giao diện macOS 27 cho các bề mặt kính được hỗ trợ."),
    "notificationGlassButtons": ("Nút kính Trung tâm thông báo", "Áp dụng Liquid Glass của macOS 27.3 cho các nút chữ trong Trung tâm thông báo."),
    "iconGlassStyle": ("Kiểu kính biểu tượng macOS 27", "Áp dụng shader ánh sáng kính biểu tượng của macOS 27.3 trong IconRendering."),
    "iconPack27": ("Biểu tượng hệ thống macOS 27", "Chuyển hướng Assets.car của ứng dụng hệ thống sang gói biểu tượng macOS 27 đã trích xuất."),
    "settingsSlider": ("Thanh trượt Liquid Glass trong Cài đặt hệ thống", "Hiển thị thanh trượt độ trong suốt kính trong Cài đặt hệ thống."),
    "appex": ("Tiện ích mở rộng ứng dụng", "Mở rộng các hiệu ứng cho các tiện ích mở rộng ứng dụng được hỗ trợ."),
    "island": ("Dynamic Island", "Hiển thị Dynamic Island của macOS 27 trong Trung tâm điều khiển."),
    "showWhenIdle": ("Luôn hiển thị khi rảnh", "Giữ thanh viên thuốc ở phía trên màn hình khi không có hoạt động nào."),
    "timerNumericTransition": ("Số đếm ngược cuộn", "Tạo hoạt ảnh cuộn số khi bộ đếm giờ của Đồng hồ chạy."),
    "syncedLyrics": ("Lời bài hát đồng bộ", "Hiển thị lời bài hát đồng bộ kiểu Apple Music trong Now Playing thu gọn và mở rộng (Apple Music, Spotify và các ứng dụng phát nhạc khác)."),
    "lyricsBackdrop": ("Nền màu theo ảnh bìa lời bài hát", "Hiển thị nền chuyển màu động từ ảnh bìa kiểu Apple Music phía sau lời bài hát mở rộng."),
    "lyricsBackdropNotchMask": ("Che đen vùng đỉnh nền lời bài hát", "Giữ vùng cảm biến/đục lỗ phía trên màu đen thuần trên nền chuyển màu của lời bài hát."),
    "spotlightCampo": ("Giao diện Spotlight Campo", "Áp dụng kiểu kính và chuyển động lò xo Campo của macOS 27.3 cho Spotlight."),
    "spotlightDock": ("Gắn Spotlight vào Dynamic Island", "Gắn Spotlight vào Dynamic Island với thao tác kéo tách và ghép lại. Tắt để dùng chế độ cửa sổ nổi độc lập."),
]

let effects = [
    Effect(key: "flex", title: "Interactive Glass Buttons", detail: "Let glass buttons flex when pressed.", defaultOn: true),
    Effect(key: "flexGlassButton", title: "Interactive Glass Button Styles", detail: "Apply the interaction to glass-styled buttons.", defaultOn: true),
    Effect(key: "trafficLights", title: "Window Controls", detail: "Animate the close, minimize, and zoom buttons.", defaultOn: true),
    Effect(key: "toolbarPress", title: "Toolbar Button Press", detail: "Show a highlight when you press a toolbar button.", defaultOn: true),
    Effect(key: "segmentedLens", title: "Segmented Control Lens", detail: "Slide and lift a glass lens over supported segmented controls.", defaultOn: true),
    Effect(key: "controlLens", title: "Switch & Slider Lens", detail: "Apply the macOS 27.3 clear glass lens and motion to switches and linear sliders.", defaultOn: true),
    Effect(key: "pocket", title: "Scroll Edge Effect", detail: "Show a glass edge where content scrolls under controls.", defaultOn: true),
    Effect(key: "sidebar", title: "Sidebar", detail: "Apply the updated glass appearance to supported sidebars.", defaultOn: true),
    Effect(key: "sidebarCatalyst", title: "Mac Catalyst Sidebars", detail: "Apply the updated sidebar appearance to supported Mac Catalyst apps.", defaultOn: true),
    Effect(key: "sidebarGlass", title: "Sidebar Glass Recipe", detail: "Use the macOS 27 glass recipe for supported sidebars.", defaultOn: false),
    Effect(key: "windowCorners", title: "Window Corners", detail: "Apply the macOS 27 corner shape to supported windows.", defaultOn: true),
    Effect(key: "alertGlow", title: "Alert Glass Glow", detail: "Show the macOS 27.3 subtle pointer glow on glass alert dialogs and sheets.", defaultOn: true),
    Effect(key: "servicesRollover", title: "Services Rollover Glass Button", detail: "Apply the macOS 27.3 glass button style to hover rollover sharing and services menus.", defaultOn: true),
    Effect(key: "toolbarConfigGlass", title: "Toolbar Customize Glass Sheet", detail: "Apply the macOS 27.3 glass surface to the Customize Toolbar sheet.", defaultOn: true),
    Effect(key: "menuGlass", title: "Interactive Menus", detail: "Animate glass highlights as you move through menus.", defaultOn: true),
    Effect(key: "menuIcons", title: "Simplified Menu Icons", detail: "Use macOS 27.3 menu icon visibility while keeping meaningful images.", defaultOn: true),
    Effect(key: "appex", title: "App Extensions", detail: "Extend the effects to supported app extensions.", defaultOn: true),
    Effect(key: "settingsSlider", title: "Liquid Glass Slider in System Settings", detail: "Show the glass transparency slider in System Settings.", defaultOn: true),
    Effect(key: "legibility", title: "Glass Transparency in Apps", detail: "Apply the glass transparency setting to supported apps.", defaultOn: true),
    Effect(key: "systemUI", title: "Glass Transparency in Dock and Control Center", detail: "Apply the glass transparency setting to supported system interfaces.", defaultOn: true),
    Effect(key: "fastControlCenter", title: "Fast Control Center", detail: "Use macOS 27.3 request coordination for Control Center panels on supported builds.", defaultOn: true),
    Effect(key: "appRecipes", title: "Per-Glass Recipes", detail: "Use the macOS 27 appearance for supported glass surfaces.", defaultOn: true),
    Effect(key: "notificationGlassButtons", title: "Notification Center Glass Buttons", detail: "Style Notification Center text buttons with macOS 27.3 Liquid Glass.", defaultOn: true),
    Effect(key: "iconGlassStyle", title: "macOS 27 Icon Glass Style", detail: "Apply macOS 27.3 icon glass highlight shaders in IconRendering.", defaultOn: true),
    Effect(key: "iconPack27", title: "macOS 27 System Icons", detail: "Redirect system app Assets.car lookups to an extracted macOS 27 icon pack.", defaultOn: true),
]

enum EffectGroup: String, CaseIterable, Identifiable {
    case controlsAndMenus
    case windowsAndSidebars
    case transparencyAndRecipes
    case extensions

    var id: String { rawValue }

    var effectKeys: [String] {
        switch self {
        case .controlsAndMenus:
            return ["flex", "flexGlassButton", "trafficLights", "toolbarPress", "segmentedLens", "controlLens", "menuGlass", "menuIcons"]
        case .windowsAndSidebars:
            return ["sidebar", "sidebarCatalyst", "sidebarGlass", "windowCorners", "alertGlow", "servicesRollover", "toolbarConfigGlass", "pocket"]
        case .transparencyAndRecipes:
            return ["legibility", "systemUI", "fastControlCenter", "appRecipes", "notificationGlassButtons", "iconGlassStyle", "iconPack27", "settingsSlider"]
        case .extensions:
            return ["appex"]
        }
    }

    var groupedEffects: [Effect] {
        let byKey = Dictionary(uniqueKeysWithValues: effects.map { ($0.key, $0) })
        return effectKeys.compactMap { byKey[$0] }
    }

    func title(in language: UILanguage) -> String {
        switch (self, language) {
        case (.controlsAndMenus, .english): return "Controls & Menus"
        case (.controlsAndMenus, .vietnamese): return "Điều khiển & Menu"
        case (.windowsAndSidebars, .english): return "Windows & Sidebars"
        case (.windowsAndSidebars, .vietnamese): return "Cửa sổ & Thanh bên"
        case (.transparencyAndRecipes, .english): return "Transparency & Recipes"
        case (.transparencyAndRecipes, .vietnamese): return "Độ trong suốt & Kiểu kính"
        case (.extensions, .english): return "Extensions"
        case (.extensions, .vietnamese): return "Tiện ích mở rộng"
        }
    }
}

let islandEffects = [
    Effect(key: "island", title: "Dynamic Island", detail: "Show the macOS 27 Dynamic Island in Control Center.", defaultOn: true),
    Effect(key: "showWhenIdle", prefKey: "GGIsland.showWhenIdle", title: "Always Show When Idle", detail: "Keep the idle pill visible at the top of the screen when no activity is active.", defaultOn: false),
    Effect(key: "timerNumericTransition", prefKey: "GGIsland.timerNumericTransition", title: "Timer Rolling Digits", detail: "Animate countdown digits when the Clock timer ticks.", defaultOn: false),
    Effect(key: "syncedLyrics", prefKey: "GGIsland.syncedLyrics", title: "Synced Lyrics", detail: "Show Apple Music-style synced lyrics in compact and expanded Now Playing (Apple Music, Spotify, and other players).", defaultOn: false),
    Effect(key: "lyricsBackdrop", prefKey: "GGIsland.lyricsBackdrop", title: "Lyrics Colorful Backdrop", detail: "Show an Apple Music-style animated artwork gradient behind expanded lyrics.", defaultOn: false),
    Effect(key: "lyricsBackdropNotchMask", prefKey: "GGIsland.lyricsBackdropNotchMask", title: "Mask Top Area of Lyrics Backdrop", detail: "Keep the top sensor/notch area pure black over the colorful lyrics backdrop.", defaultOn: true),
]

let spotlightEffects = [
    Effect(key: "spotlightCampo", title: "Spotlight Campo UI", detail: "Style Spotlight with the macOS 27.3 Campo glass appearance and spring motion.", defaultOn: true),
    Effect(key: "spotlightDock", title: "Dock Spotlight to Dynamic Island", detail: "Attach Spotlight to Dynamic Island with drag-to-detach and re-dock. Turn off for standalone floating mode.", defaultOn: true),
]

var allEffects: [Effect] { effects + islandEffects + spotlightEffects }
let islandSettingsNotificationName = "com.goldengate.island.settings"
let spotlightSettingsNotificationName = "com.goldengate.spotlight.settings"
let logLevelPrefKey = "GGApp.logLevel"

enum LogLevel: String, CaseIterable {
    case errors
    case standard
    case verbose

    var title: String { title(in: .english) }
    var detail: String { detail(in: .english) }

    func title(in language: UILanguage) -> String {
        switch (self, language) {
        case (.errors, .english): return "Errors Only"
        case (.errors, .vietnamese): return "Chỉ lỗi"
        case (.standard, .english): return "Standard"
        case (.standard, .vietnamese): return "Tiêu chuẩn"
        case (.verbose, .english): return "Verbose"
        case (.verbose, .vietnamese): return "Chi tiết"
        }
    }

    func detail(in language: UILanguage) -> String {
        switch (self, language) {
        case (.errors, .english): return "Log only errors and crash guard events. Keeps log files minimal."
        case (.errors, .vietnamese): return "Chỉ ghi lỗi và sự kiện bảo vệ chống sập ứng dụng. Giữ tệp nhật ký gọn nhất."
        case (.standard, .english): return "Log feature status and errors without verbose hook chatter (capped at 512 KB)."
        case (.standard, .vietnamese): return "Ghi trạng thái tính năng và lỗi mà không ghi chi tiết hook rườm rà (tối đa 512 KB)."
        case (.verbose, .english): return "Log detailed hook diagnostics for troubleshooting (capped at 512 KB)."
        case (.verbose, .vietnamese): return "Ghi chẩn đoán hook chi tiết để khắc phục sự cố (tối đa 512 KB)."
        }
    }

    static func parse(_ raw: String?) -> LogLevel {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              let level = LogLevel(rawValue: raw) else { return .standard }
        return level
    }
}

func isIslandSubtoggleDisabled(key: String, appOff: Bool, islandOn: Bool, syncedLyricsOn: Bool = true, lyricsBackdropOn: Bool = true) -> Bool {
    appOff
        || (key != "island" && !islandOn)
        || (key == "lyricsBackdrop" && !syncedLyricsOn)
        || (key == "lyricsBackdropNotchMask" && (!syncedLyricsOn || !lyricsBackdropOn))
}

func isSpotlightSubtoggleDisabled(key: String, appOff: Bool, spotlightOn: Bool, islandOn: Bool) -> Bool {
    appOff || (key == "spotlightDock" && (!spotlightOn || !islandOn))
}

func isEffectToggleDisabled(key: String, appOff: Bool, values: [String: Bool]) -> Bool {
    appOff || (key == "flexGlassButton" && values["flex"] == false)
        || (["sidebarGlass", "sidebarCatalyst"].contains(key) && values["sidebar"] == false)
        || (key == "fastControlCenter" && values["systemUI"] == false)
        || (key == "notificationGlassButtons" && (values["systemUI"] == false || values["appRecipes"] == false))
}

func notifiesIslandSettings(key: String) -> Bool {
    key == "showWhenIdle" || key == "timerNumericTransition" || key == "syncedLyrics" || key == "lyricsBackdrop" || key == "lyricsBackdropNotchMask"
}
func notifiesSpotlightSettings(key: String) -> Bool { key == "spotlightDock" || key == "island" }

func systemInterfaceRestarts(key: String) -> [String] {
    switch key {
    case "island":
        return ["com.apple.Dock.agent", "com.apple.WindowManager.agent", "com.apple.controlcenter", "com.apple.notificationcenterui.agent"]
    case "systemUI":
        return ["com.apple.Dock.agent", "com.apple.controlcenter", "com.apple.notificationcenterui.agent", "com.apple.SystemUIServer.agent", "com.apple.Spotlight"]
    case "fastControlCenter":
        return ["com.apple.controlcenter"]
    case "notificationGlassButtons":
        return ["com.apple.notificationcenterui.agent"]
    case "spotlightCampo":
        return ["com.apple.Spotlight"]
    case "iconGlassStyle", "iconPack27":
        return ["com.apple.iconservices.iconservicesagent", "com.apple.Dock.agent", "com.apple.Finder"]
    case "disable":
        var seen = Set<String>()
        return (["com.apple.iconservices.iconservicesagent"] + systemInterfaceRestarts(key: "island") + systemInterfaceRestarts(key: "systemUI") + systemInterfaceRestarts(key: "iconGlassStyle")).filter { seen.insert($0).inserted }
    default: return []
    }
}

func iconCachePaths(userCacheDir: String) -> [String] {
    let base = userCacheDir.hasSuffix("/") ? String(userCacheDir.dropLast()) : userCacheDir
    guard !base.isEmpty else { return [] }
    return [
        base + "/com.apple.iconservices/store.index",
        base + "/com.apple.iconservices/__cache_info__",
        base + "/com.apple.dock.iconcache",
    ]
}

func systemInterfaceDisplayName(_ service: String, language: UILanguage = .english) -> String {
    switch (service, language) {
    case ("com.apple.Dock.agent", _): return "Dock"
    case ("com.apple.WindowManager.agent", .english): return "WindowManager"
    case ("com.apple.WindowManager.agent", .vietnamese): return "WindowManager"
    case ("com.apple.controlcenter", .english): return "Control Center"
    case ("com.apple.controlcenter", .vietnamese): return "Trung tâm điều khiển"
    case ("com.apple.notificationcenterui.agent", .english): return "Notification Center"
    case ("com.apple.notificationcenterui.agent", .vietnamese): return "Trung tâm thông báo"
    case ("com.apple.SystemUIServer.agent", _): return "SystemUIServer"
    case ("com.apple.Spotlight", _): return "Spotlight"
    case ("com.apple.iconservices.iconservicesagent", _): return "iconservicesagent"
    case ("com.apple.Finder", _): return "Finder"
    default: return service
    }
}

func applySystemInterfaceRestarts(_ pending: Set<String>, restart: (String) -> Bool) -> Set<String> {
    var remaining = pending
    for service in systemInterfaceRestarts(key: "disable") where pending.contains(service) {
        if restart(service) { remaining.remove(service) }
    }
    return remaining
}

func machineProblem(checkExitCode: Int32, language: UILanguage = .english) -> String? {
    switch (checkExitCode, language) {
    case (0, _): return nil
    case (1, .english): return "This Mac is not running macOS 26.5 to 26.x (before 27)."
    case (1, .vietnamese): return "Máy Mac này không chạy macOS 26.5 đến 26.x (trước bản 27)."
    case (2, .english): return "Golden Gate Glass requires an Intel Mac."
    case (2, .vietnamese): return "Golden Gate Glass yêu cầu máy Mac dùng chip Intel."
    case (3, .english): return "System Integrity Protection (filesystem) must be disabled."
    case (3, .vietnamese): return "Cần tắt System Integrity Protection (bảo vệ hệ thống tệp)."
    case (4, .english): return "AMFI must be disabled (amfi_get_out_of_my_way=1 in boot-args)."
    case (4, .vietnamese): return "Cần tắt AMFI (amfi_get_out_of_my_way=1 trong boot-args)."
    case (_, .english): return "Could not check this Mac."
    case (_, .vietnamese): return "Không thể kiểm tra máy Mac này."
    }
}

func glassLoaded(log: String, windowServerPID: Int32) -> Bool {
    let event = "[\(windowServerPID)] enabled"
    return log.split(whereSeparator: \.isNewline).contains {
        $0.hasSuffix(event) || $0.contains(event + " (")
    }
}

struct FeatureStatus: Equatable, Sendable {
    let name: String
    let active: Bool
    let reason: String
    let pid: Int32
    let reportedAt: Date
}

struct FileStamp: Equatable, Sendable {
    let device: UInt64
    let inode: UInt64
    let size: Int64
    let mtimeSec: Int
    let mtimeNsec: Int
}

struct FeatureLogCache: Sendable {
    private var entries: [String: (stamp: FileStamp, reports: [FeatureStatus])] = [:]

    mutating func reports(for path: String, stamp: (String) -> FileStamp?, read: (String) -> String) -> [FeatureStatus] {
        guard let current = stamp(path) else {
            entries.removeValue(forKey: path)
            return []
        }
        if let cached = entries[path], cached.stamp == current {
            return cached.reports
        }
        let parsed = parseFeatureStatuses(log: read(path))
        entries[path] = (stamp: current, reports: parsed)
        return parsed
    }

    mutating func prune(keeping paths: Set<String>) {
        entries = entries.filter { paths.contains($0.key) }
    }
}

func shouldStartAutoRefresh(lastCompletedAt: TimeInterval?, now: TimeInterval, cooldown: TimeInterval, inFlight: Bool) -> Bool {
    guard !inFlight else { return false }
    guard let lastCompletedAt else { return true }
    return (now - lastCompletedAt) >= cooldown
}

func featureDisplayName(_ key: String, language: UILanguage = .english) -> String {
    if let effect = allEffects.first(where: { $0.key == key }) {
        return effect.localizedTitle(language)
    }
    switch (key, language) {
    case ("sidebarCatalyst", .english): return "Mac Catalyst Sidebars"
    case ("sidebarCatalyst", .vietnamese): return "Thanh bên Mac Catalyst"
    case ("sidebarIcon", .english): return "Sidebar Icons"
    case ("sidebarIcon", .vietnamese): return "Biểu tượng thanh bên"
    case ("searchField", .english): return "Search Fields"
    case ("searchField", .vietnamese): return "Ô tìm kiếm"
    case ("settingsMoof", .english): return "System Settings Preview"
    case ("settingsMoof", .vietnamese): return "Xem trước Cài đặt hệ thống"
    case ("settingsToolbarStyle", .english): return "System Settings Toolbar"
    case ("settingsToolbarStyle", .vietnamese): return "Thanh công cụ Cài đặt hệ thống"
    case ("voiceMemosWaveform", .english): return "Voice Memos Live Activity"
    case ("voiceMemosWaveform", .vietnamese): return "Hoạt động trực tiếp Ghi âm"
    case ("screenRecording", .english): return "Screen Recording Live Activity"
    case ("screenRecording", .vietnamese): return "Hoạt động trực tiếp Quay màn hình"
    case ("coordinatedGlass", .english): return "Coordinated Glass Effects"
    case ("coordinatedGlass", .vietnamese): return "Hiệu ứng kính đồng bộ"
    case ("constantAccessors", .english): return "Glass Settings"
    case ("constantAccessors", .vietnamese): return "Cài đặt kính"
    case ("glassShaders", .english): return "Glass Rendering"
    case ("glassShaders", .vietnamese): return "Kết xuất kính"
    case ("highlightSuppression", .english): return "Glass Highlights"
    case ("highlightSuppression", .vietnamese): return "Vệt sáng kính"
    case ("osd-hooks", .english): return "Volume and Brightness Indicators"
    case ("osd-hooks", .vietnamese): return "Chỉ báo âm lượng và độ sáng"
    case ("banner-window", .english): return "Notification Banners"
    case ("banner-window", .vietnamese): return "Biểu ngữ thông báo"
    case ("focus", .english): return "Focus Notifications"
    case ("focus", .vietnamese): return "Thông báo Tập trung"
    case ("focus-controls", .english): return "Focus Controls"
    case ("focus-controls", .vietnamese): return "Điều khiển Tập trung"
    case ("media-status", .english): return "Camera, Microphone and Screen Sharing"
    case ("media-status", .vietnamese): return "Camera, Micro và Chia sẻ màn hình"
    case ("timers", .english): return "Clock Timers"
    case ("timers", .vietnamese): return "Hẹn giờ Đồng hồ"
    case ("clock-alarm", .english): return "Clock Alarms"
    case ("clock-alarm", .vietnamese): return "Báo thức Đồng hồ"
    case ("clock-stopwatch", .english): return "Clock Stopwatch"
    case ("clock-stopwatch", .vietnamese): return "Bấm giờ Đồng hồ"
    case ("facetime-call", .english): return "FaceTime Calls"
    case ("facetime-call", .vietnamese): return "Cuộc gọi FaceTime"
    case ("now-playing", .english): return "Media Playback"
    case ("now-playing", .vietnamese): return "Phát phương tiện"
    case ("now-playing-ca", .english): return "Media Playback Animations"
    case ("now-playing-ca", .vietnamese): return "Hoạt ảnh phát phương tiện"
    case ("now-playing-colormatrix", .english): return "Album Artwork Colors"
    case ("now-playing-colormatrix", .vietnamese): return "Màu ảnh bìa album"
    case ("private-symbols", .english): return "Dynamic Island Support"
    case ("private-symbols", .vietnamese): return "Hỗ trợ Dynamic Island"
    case ("display-brightness", .english): return "Display Brightness"
    case ("display-brightness", .vietnamese): return "Độ sáng màn hình"
    case ("keyboard-brightness", .english): return "Keyboard Brightness"
    case ("keyboard-brightness", .vietnamese): return "Độ sáng bàn phím"
    case ("energy-mode", .english): return "Low Power Mode"
    case ("energy-mode", .vietnamese): return "Chế độ nguồn điện thấp"
    case ("lock-screen", .english): return "Lock Screen Support"
    case ("lock-screen", .vietnamese): return "Hỗ trợ Màn hình khóa"
    case ("centerhud-hosting", .english): return "Island Desktop Hosting"
    case ("centerhud-hosting", .vietnamese): return "Hiển thị Island trên màn hình nền"
    case ("island-obstruction", .english): return "Mission Control Obstruction Geometry"
    case ("island-obstruction", .vietnamese): return "Hình học vùng che Mission Control"
    case ("mission-control-policy", .english): return "Mission Control Presentation"
    case ("mission-control-policy", .vietnamese): return "Hiển thị trong Mission Control"
    case ("keyline-backdrop", .english): return "Dynamic Island Background"
    case ("keyline-backdrop", .vietnamese): return "Nền Dynamic Island"
    case ("client-layer-host", .english): return "Live Activity Display"
    case ("client-layer-host", .vietnamese): return "Hiển thị Hoạt động trực tiếp"
    case ("menu-bar-suppression", .english): return "Menu Bar Duplicate Suppression"
    case ("menu-bar-suppression", .vietnamese): return "Ẩn biểu tượng trùng trên thanh menu"
    case ("low-battery-notification", .english): return "Low Battery Notification Suppression"
    case ("low-battery-notification", .vietnamese): return "Ẩn thông báo pin yếu"
    case ("notification-suppression", .english): return "Notification Center Suppression"
    case ("notification-suppression", .vietnamese): return "Ẩn trùng lặp Trung tâm thông báo"
    case ("notification-suppression-dnd", .english): return "AirDrop Notification Matching"
    case ("notification-suppression-dnd", .vietnamese): return "Khớp thông báo AirDrop"
    case ("airdrop-transfers", .english): return "AirDrop Transfers"
    case ("airdrop-transfers", .vietnamese): return "Chuyển tệp AirDrop"
    case ("music-recognition", .english): return "Music Recognition (Shazam)"
    case ("music-recognition", .vietnamese): return "Nhận dạng nhạc (Shazam)"
    case ("spotlight-dock", .english): return "Spotlight Dynamic Island Docking"
    case ("spotlight-dock", .vietnamese): return "Gắn Spotlight vào Dynamic Island"
    case ("spotlight-swift-hooks", .english): return "Spotlight Layout Hooks"
    case ("spotlight-swift-hooks", .vietnamese): return "Móc bố cục Spotlight"
    case ("notificationButtons", .english): return "Notification Center Glass Buttons"
    case ("notificationButtons", .vietnamese): return "Nút kính Trung tâm thông báo"
    case (_, .english): return "Additional Feature"
    case (_, .vietnamese): return "Tính năng bổ sung"
    }
}

func featureStatusDescription(_ feature: FeatureStatus, language: UILanguage = .english) -> String {
    if feature.active {
        return language == .vietnamese ? "Khả dụng." : "Available."
    }
    if feature.reason.contains("disabled in settings") {
        return language == .vietnamese ? "Đã tắt trong cài đặt." : "Turned off in settings."
    }
    return language == .vietnamese ? "Không khả dụng. Xem nhật ký để biết chi tiết." : "Not available. See logs for details."
}

private func parseFeatureTimestamp(_ text: Substring) -> Date? {
    let bytes = Array(text.utf8)
    guard bytes.count == 25,
          bytes[4] == 45, bytes[7] == 45, bytes[10] == 32,
          bytes[13] == 58, bytes[16] == 58,
          bytes[19] == 32, bytes[20] == 43, bytes[21] == 48,
          bytes[22] == 48, bytes[23] == 48, bytes[24] == 48 else { return nil }
    func digits(_ start: Int, _ count: Int) -> Int? {
        var value = 0
        for i in start..<(start + count) {
            let b = bytes[i]
            guard b >= 48 && b <= 57 else { return nil }
            value = value * 10 + Int(b - 48)
        }
        return value
    }
    guard let year = digits(0, 4), (1...9999).contains(year),
          let month = digits(5, 2), (1...12).contains(month),
          let day = digits(8, 2),
          let hour = digits(11, 2), (0...23).contains(hour),
          let minute = digits(14, 2), (0...59).contains(minute),
          let second = digits(17, 2), (0...59).contains(second) else { return nil }
    let isLeap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
    let maxDay: Int
    switch month {
    case 2: maxDay = isLeap ? 29 : 28
    case 4, 6, 9, 11: maxDay = 30
    default: maxDay = 31
    }
    guard (1...maxDay).contains(day) else { return nil }
    // Howard Hinnant civil-to-days formula (UTC Unix epoch 1970-01-01).
    let y = year - (month <= 2 ? 1 : 0)
    let era = (y >= 0 ? y : y - 399) / 400
    let yoe = y - era * 400
    let m = month + (month > 2 ? -3 : 9)
    let doy = (153 * m + 2) / 5 + day - 1
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    let days = era * 146097 + doe - 719468
    let seconds = Int64(days) * 86_400 + Int64(hour) * 3_600 + Int64(minute) * 60 + Int64(second)
    return Date(timeIntervalSince1970: TimeInterval(seconds))
}

func parseFeatureStatuses(log: String) -> [FeatureStatus] {
    return log.split(whereSeparator: \.isNewline).compactMap { line in
        guard let marker = line.range(of: "] feature "),
              let pidStart = line[..<marker.lowerBound].range(of: " [", options: .backwards) else { return nil }
        let dateText = line[..<pidStart.lowerBound]
        let pidText = line[pidStart.upperBound..<marker.lowerBound]
        guard let date = parseFeatureTimestamp(dateText),
              !pidText.isEmpty, pidText.utf8.allSatisfy({ (48...57).contains($0) }),
              let pid = Int32(pidText), pid > 0 else { return nil }
        let parts = line[marker.upperBound...].split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[0].contains(where: \.isWhitespace) else { return nil }
        // Older test runs wrote this fixture into the user's log; it is not a shipped feature.
        guard parts[0] != "legacy-client-stop-test" else { return nil }
        let active: Bool
        let reason: String
        if parts[1] == "on (checks passed)" {
            active = true
            reason = "checks passed"
        } else if parts[1].hasPrefix("off ("), parts[1].hasSuffix(")") {
            active = false
            reason = String(parts[1].dropFirst(5).dropLast())
            guard !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        } else {
            return nil
        }
        return FeatureStatus(name: String(parts[0]), active: active, reason: reason, pid: pid, reportedAt: date)
    }
}

func latestFeatureStatuses(_ reports: [FeatureStatus], pid: Int32? = nil) -> [FeatureStatus] {
    if let pid, pid <= 0 { return [] }
    var latest: [String: FeatureStatus] = [:]
    for report in reports where pid == nil || report.pid == pid {
        if let previous = latest[report.name], previous.reportedAt > report.reportedAt { continue }
        latest[report.name] = report
    }
    return latest.values.sorted { $0.name < $1.name }
}

func latestReportingPID(_ reports: [FeatureStatus]) -> Int32? {
    var latest: FeatureStatus?
    for report in reports {
        if let previous = latest, previous.reportedAt > report.reportedAt { continue }
        latest = report
    }
    return latest?.pid
}

// A pending third launch owns an exclusive lock until it resets the count or exits.
private func readLaunchCount(_ path: String) -> String? {
    let fd = open(path, O_RDONLY | O_SHLOCK | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var bytes = [UInt8](repeating: 0, count: 32)
    let n = Darwin.read(fd, &bytes, bytes.count)
    return n > 0 ? String(bytes: bytes.prefix(n), encoding: .utf8) : nil
}

func excludedBundleIDs(guardDirs: [String], list: (String) -> [String], read: (String) -> String? = readLaunchCount) -> [String] {
    let excludedSuffix = ".excluded"
    let bootsSuffix = ".legibility-boots"
    var ids: Set<String> = []
    for dir in guardDirs {
        for name in list(dir) {
            if name.hasSuffix(excludedSuffix), name.count > excludedSuffix.count {
                ids.insert(String(name.dropLast(excludedSuffix.count)))
            } else if name.hasSuffix(bootsSuffix), name.count > bootsSuffix.count,
                      let raw = read("\(dir)/\(name)")?.trimmingCharacters(in: .whitespacesAndNewlines),
                      let boots = Int(raw), boots >= 3 {
                ids.insert(String(name.dropLast(bootsSuffix.count)))
            }
        }
    }
    return ids.sorted()
}

func systemInterfaceService(forExcludedName name: String) -> String? {
    switch name {
    case "Dock.app": return "com.apple.Dock.agent"
    case "ControlCenter.app": return "com.apple.controlcenter"
    case "NotificationCenter.app": return "com.apple.notificationcenterui.agent"
    case "SystemUIServer.app": return "com.apple.SystemUIServer.agent"
    case "Spotlight.app": return "com.apple.Spotlight"
    case "WindowManager.app": return "com.apple.WindowManager.agent"
    case "iconservicesagent": return "com.apple.iconservices.iconservicesagent"
    default: return nil
    }
}
