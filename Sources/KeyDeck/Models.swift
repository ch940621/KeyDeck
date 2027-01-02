import Foundation

// MARK: - Switcher Presentation Mode (Linear Bar vs Radial Ring vs Vertical Window Palette)

enum SwitcherPresentation: String, Codable, CaseIterable, Identifiable {
    case bar
    case ring
    case palette

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .bar: return "切换条"
        case .ring: return "环形轮盘"
        case .palette: return "窗口竖条"
        }
    }

    var symbolName: String {
        switch self {
        case .bar: return "rectangle.split.3x1"
        case .ring: return "circle.hexagongrid"
        case .palette: return "list.bullet.rectangle.portrait"
        }
    }
}

// MARK: - Standard Combo Hotkey & Non-Keyboard Mouse Trigger (For Vertical Palette)

struct PaletteHotkeyPreset: Identifiable, Hashable {
    let id: String
    let label: String
    let modifiers: [ModifierFamily]
    let keyCode: UInt16

    static let all: [PaletteHotkeyPreset] = [
        PaletteHotkeyPreset(id: "opt_space", label: "⌥ + Space", modifiers: [.option], keyCode: KeyCodeMap.spaceKeyCode),
        PaletteHotkeyPreset(id: "opt_tab", label: "⌥ + Tab", modifiers: [.option], keyCode: KeyCodeMap.tabKeyCode),
        PaletteHotkeyPreset(id: "ctrl_space", label: "⌃ + Space", modifiers: [.control], keyCode: KeyCodeMap.spaceKeyCode),
        PaletteHotkeyPreset(id: "ctrl_tab", label: "⌃ + Tab", modifiers: [.control], keyCode: KeyCodeMap.tabKeyCode),
        PaletteHotkeyPreset(id: "opt_grave", label: "⌥ + `", modifiers: [.option], keyCode: 50),
        PaletteHotkeyPreset(id: "cmd_shift_k", label: "⌘ + ⇧ + K", modifiers: [.command, .shift], keyCode: 40),
        PaletteHotkeyPreset(id: "opt_cmd_space", label: "⌥ + ⌘ + Space", modifiers: [.option, .command], keyCode: KeyCodeMap.spaceKeyCode)
    ]

    static func match(modifiers: [ModifierFamily], keyCode: UInt16) -> PaletteHotkeyPreset? {
        let sorted = modifiers.sortedFamilies
        return all.first { $0.modifiers.sortedFamilies == sorted && $0.keyCode == keyCode }
    }
}

struct PaletteHotkey: Codable, Equatable {
    var isEnabled: Bool = true
    var modifiers: [ModifierFamily] = [.option]
    var keyCode: UInt16 = KeyCodeMap.spaceKeyCode

    var displayString: String {
        if let preset = PaletteHotkeyPreset.match(modifiers: modifiers, keyCode: keyCode) {
            return preset.label
        }
        let modStr = modifiers.sortedFamilies.map(\.symbol).joined(separator: " + ")
        let keyStr = KeyCodeMap.displayName(for: keyCode)
        return modStr.isEmpty ? keyStr : "\(modStr) + \(keyStr)"
    }
}

enum PaletteMouseTrigger: String, Codable, CaseIterable, Identifiable {
    case none
    case middleClick
    case sideButtonBack
    case sideButtonForward

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "关闭"
        case .middleClick: return "鼠标中键（滚轮按下）"
        case .sideButtonBack: return "鼠标侧键（后退 / 按钮 4）"
        case .sideButtonForward: return "鼠标侧键（前进 / 按钮 5）"
        }
    }

    var shortName: String {
        switch self {
        case .none: return ""
        case .middleClick: return "鼠标中键"
        case .sideButtonBack: return "鼠标侧键 4"
        case .sideButtonForward: return "鼠标侧键 5"
        }
    }

    /// CGEvent `.mouseEventButtonNumber` (2 = middle, 3 = back/side1, 4 = forward/side2)
    var cgButtonNumber: Int64? {
        switch self {
        case .none: return nil
        case .middleClick: return 2
        case .sideButtonBack: return 3
        case .sideButtonForward: return 4
        }
    }
}

// MARK: - Quick App Actions (Opt-In)

enum QuickAppAction: String, CaseIterable {
    case quit
    case hide
    case minimize

    var label: String {
        switch self {
        case .quit: return "退出"
        case .hide: return "隐藏"
        case .minimize: return "最小化"
        }
    }
}

// MARK: - Trigger Models

enum TriggerMode: String, Codable, CaseIterable, Identifiable {
    case hold
    case doubleTapToggle
    case doubleTapHold

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .hold: return "按住触发"
        case .doubleTapToggle: return "双击切换"
        case .doubleTapHold: return "双击并按住"
        }
    }

    var shortName: String {
        switch self {
        case .hold: return "按住"
        case .doubleTapToggle: return "双击"
        case .doubleTapHold: return "双击按住"
        }
    }

    var description: String {
        switch self {
        case .hold:
            return "按住修饰键呼出切换界面，按键或指针选择目标，松开即完成操作。"
        case .doubleTapToggle:
            return "快速双击修饰键保持显示，按下快捷键、点击或按 Esc 收起。"
        case .doubleTapHold:
            return "快速双击并在第二次按住不放，完成选择后松开自动隐藏。"
        }
    }
}

enum ModifierSide: String, Codable, CaseIterable, Identifiable {
    case any
    case leftOnly
    case rightOnly

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .any: return "任意"
        case .leftOnly: return "仅左键"
        case .rightOnly: return "仅右键"
        }
    }

    var shortPrefix: String {
        switch self {
        case .any: return ""
        case .leftOnly: return "左"
        case .rightOnly: return "右"
        }
    }
}

struct ModifierPreset: Identifiable, Hashable {
    let id: String
    let families: [ModifierFamily]

    var label: String {
        if families.count == 1, let f = families.first {
            return "\(f.symbol)  (\(f.displayName))"
        }
        return families.symbolString
    }

    static let all: [ModifierPreset] = [
        ModifierPreset(id: "opt_cmd", families: [.option, .command]),
        ModifierPreset(id: "cmd", families: [.command]),
        ModifierPreset(id: "opt", families: [.option]),
        ModifierPreset(id: "ctrl", families: [.control]),
        ModifierPreset(id: "shift", families: [.shift]),
        ModifierPreset(id: "ctrl_opt", families: [.control, .option]),
        ModifierPreset(id: "ctrl_cmd", families: [.control, .command]),
        ModifierPreset(id: "opt_shift", families: [.option, .shift]),
        ModifierPreset(id: "cmd_shift", families: [.command, .shift]),
        ModifierPreset(id: "ctrl_shift", families: [.control, .shift]),
        ModifierPreset(id: "ctrl_opt_cmd", families: [.control, .option, .command])
    ]

    static func match(families: [ModifierFamily]) -> ModifierPreset? {
        let sorted = families.sortedFamilies
        return all.first { $0.families.sortedFamilies == sorted }
    }
}

struct TriggerBinding: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var mode: TriggerMode
    var modifiers: [ModifierFamily]
    var side: ModifierSide = .any
    var presentation: SwitcherPresentation = .bar
    var targetProfileID: UUID? = nil
    var isEnabled: Bool = true
    var isPrimary: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, mode, modifiers, side, presentation, targetProfileID, isEnabled, isPrimary
    }

    init(
        id: UUID = UUID(),
        mode: TriggerMode,
        modifiers: [ModifierFamily],
        side: ModifierSide = .any,
        presentation: SwitcherPresentation = .bar,
        targetProfileID: UUID? = nil,
        isEnabled: Bool = true,
        isPrimary: Bool = false
    ) {
        self.id = id
        self.mode = mode
        self.modifiers = modifiers
        self.side = side
        self.presentation = presentation
        self.targetProfileID = targetProfileID
        self.isEnabled = isEnabled
        self.isPrimary = isPrimary
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.mode = try c.decode(TriggerMode.self, forKey: .mode)
        self.modifiers = try c.decode([ModifierFamily].self, forKey: .modifiers)
        self.side = try c.decodeIfPresent(ModifierSide.self, forKey: .side) ?? .any
        self.presentation = try c.decodeIfPresent(SwitcherPresentation.self, forKey: .presentation) ?? .bar
        self.targetProfileID = try c.decodeIfPresent(UUID.self, forKey: .targetProfileID)
        self.isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        self.isPrimary = try c.decodeIfPresent(Bool.self, forKey: .isPrimary) ?? false
    }

    var sortedModifiers: [ModifierFamily] {
        modifiers.sortedFamilies
    }

    var keyDisplayString: String {
        let sorted = sortedModifiers
        if sorted.count == 1, let single = sorted.first {
            return "\(side.shortPrefix)\(single.symbol)"
        }
        return sorted.symbolString
    }

    var fullDisplayString: String {
        "\(mode.shortName) \(keyDisplayString)"
    }
}

// MARK: - Shortcut Layout Style

enum ShortcutLayoutStyle: String, Codable, CaseIterable, Identifiable {
    case classicMixed
    case numericSequence
    case customSequence

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .classicMixed: return "数字 + 字母（1-9, 0, Q-P）"
        case .numericSequence: return "纯数字序号（1-9, 10-19, 20…）"
        case .customSequence: return "自定义按键序列"
        }
    }

    var shortName: String {
        switch self {
        case .classicMixed: return "1-9, 0, Q-P"
        case .numericSequence: return "1-9, 10-20…"
        case .customSequence: return "自定义序列"
        }
    }

    var description: String {
        switch self {
        case .classicMixed:
            return "前 10 个应用使用数字 1–9、0，第 11 个起使用键盘上排字母 Q–P，单键直达。"
        case .numericSequence:
            return "连续按 1–9、10–19、20… 编号；无歧义数字即时触发，连续快按两位数字（如 1→5）直达 15 号应用。"
        case .customSequence:
            return "按个人习惯自定义每个位置的单键字母或数字序列。"
        }
    }
}

// MARK: - Multi-Digit Numeric Disambiguation Mode

enum NumericDisambiguationMode: String, Codable, CaseIterable, Identifiable {
    case countdown
    case waitUntilConfirmed

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .countdown: return "倒计时自动确认"
        case .waitUntilConfirmed: return "持续等待确认"
        }
    }

    var description: String {
        switch self {
        case .countdown:
            return "按下可能存在两位编号的首位数字（如 1）后，高亮所有候选并开始倒计时；倒计时内继续按第二位直达两位数，按空格/回车或松开修饰键可立即确认单位数。"
        case .waitUntilConfirmed:
            return "按下存在两位候选的首位数字后，高亮所有候选并保持等待（不会误超时）；继续按第二位直达两位数，按空格/回车或松开修饰键确认单位数，按 Esc/退格取消。"
        }
    }
}

// MARK: - Frontmost App Behavior

enum FrontmostAppAction: String, Codable, CaseIterable, Identifiable {
    case hideApp
    case minimizeWindow
    case doNothing

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .hideApp: return "隐藏该应用"
        case .minimizeWindow: return "最小化当前窗口"
        case .doNothing: return "保持置顶"
        }
    }

    var explanation: String {
        switch self {
        case .hideApp:
            return "再次触发当前前台应用时隐藏其全部窗口并切回上一个应用，重新唤起时瞬间恢复。"
        case .minimizeWindow:
            return "将当前最前窗口收起至程序坞；再次选择该应用时自动展开并置顶唤醒。"
        case .doNothing:
            return "目标应用已在前台时不执行隐藏或最小化操作。"
        }
    }
}

// MARK: - Display, Bar & Ring Appearance Settings

enum DisplayScreenOption: String, Codable, CaseIterable, Identifiable {
    case active
    case primary

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .active: return "鼠标所在的屏幕"
        case .primary: return "主屏幕"
        }
    }
}

enum AppBarPosition: String, Codable, CaseIterable, Identifiable {
    case top
    case center
    case bottom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .top: return "顶部"
        case .center: return "中部"
        case .bottom: return "底部"
        }
    }
}

enum RingAnchorMode: String, Codable, CaseIterable, Identifiable {
    case cursor
    case screenCenter

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .cursor: return "跟随光标位置"
        case .screenCenter: return "屏幕中央"
        }
    }
}

enum AppBarTheme: String, Codable, CaseIterable, Identifiable {
    case frostedSystem
    case frostedLight
    case frostedDark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .frostedSystem: return "通透毛玻璃"
        case .frostedLight: return "明亮银霜"
        case .frostedDark: return "深色烟熏"
        }
    }
}

struct AppearanceSettings: Codable, Equatable {
    // 角标指示器
    var badgeSize: Double = 22.0              // 16...32
    var badgeHorizontalOffset: Double = 0.88  // 0...1
    var badgeVerticalOffset: Double = 0.12    // 0...1
    var badgeBorderWidth: Double = 1.25       // 0...3.0
    var badgeOpacity: Double = 0.90           // 0.35...1.0

    // 切换条
    var barPosition: AppBarPosition = .center
    var barTheme: AppBarTheme = .frostedSystem
    var iconSize: Double = 60.0               // 44...84
    var iconSpacing: Double = 14.0            // 6...24
    var barOpacity: Double = 0.96             // 0.65...1.0
    var showFrontmostGlow: Bool = true
    var showHoverAppName: Bool = true
    var enableSpringAnimation: Bool = true

    // 环形轮盘
    var ringAnchor: RingAnchorMode = .cursor
    var ringScale: Double = 1.0               // 0.70...1.50
    var ringSingleMaxCount: Int = 12          // 8, 10, 12
    var ringShowShortcutBadges: Bool = true
    var ringSelectOnRelease: Bool = true

    // 窗口竖条
    var paletteWidth: Double = 560.0          // 440...740
    var paletteMaxVisibleRows: Int = 8        // 5...14
    var paletteShowIndividualWindows: Bool = true
    var paletteShowNumberShortcuts: Bool = true

    enum CodingKeys: String, CodingKey {
        case badgeSize, badgeHorizontalOffset, badgeVerticalOffset, badgeBorderWidth, badgeOpacity
        case barPosition, barTheme, iconSize, iconSpacing, barOpacity
        case showFrontmostGlow, showHoverAppName, enableSpringAnimation
        case ringAnchor, ringScale, ringSingleMaxCount, ringShowShortcutBadges, ringSelectOnRelease
        case paletteWidth, paletteMaxVisibleRows, paletteShowIndividualWindows, paletteShowNumberShortcuts
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        badgeSize = try c.decodeIfPresent(Double.self, forKey: .badgeSize) ?? 22.0
        badgeHorizontalOffset = try c.decodeIfPresent(Double.self, forKey: .badgeHorizontalOffset) ?? 0.88
        badgeVerticalOffset = try c.decodeIfPresent(Double.self, forKey: .badgeVerticalOffset) ?? 0.12
        badgeBorderWidth = try c.decodeIfPresent(Double.self, forKey: .badgeBorderWidth) ?? 1.25
        badgeOpacity = try c.decodeIfPresent(Double.self, forKey: .badgeOpacity) ?? 0.90
        barPosition = try c.decodeIfPresent(AppBarPosition.self, forKey: .barPosition) ?? .center
        barTheme = try c.decodeIfPresent(AppBarTheme.self, forKey: .barTheme) ?? .frostedSystem
        iconSize = try c.decodeIfPresent(Double.self, forKey: .iconSize) ?? 60.0
        iconSpacing = try c.decodeIfPresent(Double.self, forKey: .iconSpacing) ?? 14.0
        barOpacity = try c.decodeIfPresent(Double.self, forKey: .barOpacity) ?? 0.96
        showFrontmostGlow = try c.decodeIfPresent(Bool.self, forKey: .showFrontmostGlow) ?? true
        showHoverAppName = try c.decodeIfPresent(Bool.self, forKey: .showHoverAppName) ?? true
        enableSpringAnimation = try c.decodeIfPresent(Bool.self, forKey: .enableSpringAnimation) ?? true
        ringAnchor = try c.decodeIfPresent(RingAnchorMode.self, forKey: .ringAnchor) ?? .cursor
        ringScale = try c.decodeIfPresent(Double.self, forKey: .ringScale) ?? 1.0
        ringSingleMaxCount = try c.decodeIfPresent(Int.self, forKey: .ringSingleMaxCount) ?? 12
        ringShowShortcutBadges = try c.decodeIfPresent(Bool.self, forKey: .ringShowShortcutBadges) ?? true
        ringSelectOnRelease = try c.decodeIfPresent(Bool.self, forKey: .ringSelectOnRelease) ?? true
        paletteWidth = try c.decodeIfPresent(Double.self, forKey: .paletteWidth) ?? 560.0
        paletteMaxVisibleRows = try c.decodeIfPresent(Int.self, forKey: .paletteMaxVisibleRows) ?? 8
        paletteShowIndividualWindows = try c.decodeIfPresent(Bool.self, forKey: .paletteShowIndividualWindows) ?? true
        paletteShowNumberShortcuts = try c.decodeIfPresent(Bool.self, forKey: .paletteShowNumberShortcuts) ?? true
    }

    static let defaultValue = AppearanceSettings()
}

// MARK: - Apps & Profiles (Dock, Switcher, Hybrid Pinned+Dynamic, Custom Scene Sets)

struct AppItemRef: Codable, Identifiable, Equatable, Hashable {
    var id: String { bundleIdentifier ?? path }
    var name: String
    var path: String
    var bundleIdentifier: String?
    var customKey: String? = nil
}

struct SilentModeApp: Codable, Identifiable, Equatable {
    var id: String { bundleIdentifier ?? path }
    var name: String
    var path: String
    var bundleIdentifier: String?
    var disableShortcuts: Bool = true
}

enum ProfileKind: String, Codable {
    case dock
    case switcher
    case hybrid   // Pinned muscle-memory slots first + dynamic MRU running apps trailing!
    case custom   // Scene / Workspace fixed app collection
}

struct AppProfile: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String
    var kind: ProfileKind
    var iconSymbol: String? = nil
    var includeFinderFirst: Bool = true
    var excludeNotRunning: Bool = false
    var shortcutLayout: ShortcutLayoutStyle = .classicMixed
    var shortcutSequence: String = KeyCodeMap.defaultSequence
    var maxItems: Int = 20
    var pinnedApps: [AppItemRef] = []
    var customApps: [AppItemRef] = []
    var excludedApps: [AppItemRef] = []

    enum CodingKeys: String, CodingKey {
        case id, name, kind, iconSymbol, includeFinderFirst, excludeNotRunning
        case shortcutLayout, shortcutSequence, maxItems, pinnedApps, customApps, excludedApps
    }

    init(
        id: UUID = UUID(),
        name: String,
        kind: ProfileKind,
        iconSymbol: String? = nil,
        includeFinderFirst: Bool = true,
        excludeNotRunning: Bool = false,
        shortcutLayout: ShortcutLayoutStyle = .classicMixed,
        shortcutSequence: String = KeyCodeMap.defaultSequence,
        maxItems: Int = 20,
        pinnedApps: [AppItemRef] = [],
        customApps: [AppItemRef] = [],
        excludedApps: [AppItemRef] = []
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.iconSymbol = iconSymbol
        self.includeFinderFirst = includeFinderFirst
        self.excludeNotRunning = excludeNotRunning
        self.shortcutLayout = shortcutLayout
        self.shortcutSequence = shortcutSequence
        self.maxItems = maxItems
        self.pinnedApps = pinnedApps
        self.customApps = customApps
        self.excludedApps = excludedApps
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        kind = try c.decode(ProfileKind.self, forKey: .kind)
        iconSymbol = try c.decodeIfPresent(String.self, forKey: .iconSymbol)
        includeFinderFirst = try c.decodeIfPresent(Bool.self, forKey: .includeFinderFirst) ?? true
        excludeNotRunning = try c.decodeIfPresent(Bool.self, forKey: .excludeNotRunning) ?? false
        shortcutLayout = try c.decodeIfPresent(ShortcutLayoutStyle.self, forKey: .shortcutLayout) ?? .classicMixed
        shortcutSequence = try c.decodeIfPresent(String.self, forKey: .shortcutSequence) ?? KeyCodeMap.defaultSequence
        maxItems = try c.decodeIfPresent(Int.self, forKey: .maxItems) ?? 20
        pinnedApps = try c.decodeIfPresent([AppItemRef].self, forKey: .pinnedApps) ?? []
        customApps = try c.decodeIfPresent([AppItemRef].self, forKey: .customApps) ?? []
        excludedApps = try c.decodeIfPresent([AppItemRef].self, forKey: .excludedApps) ?? []
    }

    static func defaultDockProfile() -> AppProfile {
        AppProfile(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: "程序坞",
            kind: .dock,
            iconSymbol: "dock.rectangle",
            includeFinderFirst: true,
            excludeNotRunning: false,
            shortcutLayout: .classicMixed,
            shortcutSequence: KeyCodeMap.defaultSequence,
            maxItems: 20
        )
    }

    static func defaultSwitcherProfile() -> AppProfile {
        AppProfile(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
            name: "切换器",
            kind: .switcher,
            iconSymbol: "rectangle.stack",
            includeFinderFirst: true,
            excludeNotRunning: false,
            shortcutLayout: .classicMixed,
            shortcutSequence: KeyCodeMap.defaultSequence,
            maxItems: 20
        )
    }

    static func defaultHybridProfile() -> AppProfile {
        AppProfile(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000004")!,
            name: "固定 + 动态",
            kind: .hybrid,
            iconSymbol: "pin.circle",
            includeFinderFirst: false,
            excludeNotRunning: false,
            shortcutLayout: .classicMixed,
            shortcutSequence: KeyCodeMap.defaultSequence,
            maxItems: 20,
            pinnedApps: [
                AppItemRef(name: "Finder", path: "/System/Library/CoreServices/Finder.app", bundleIdentifier: "com.apple.finder")
            ]
        )
    }

    static func defaultCustomProfile() -> AppProfile {
        AppProfile(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!,
            name: "工作场景 1",
            kind: .custom,
            iconSymbol: "square.grid.2x2",
            includeFinderFirst: false,
            excludeNotRunning: false,
            shortcutLayout: .classicMixed,
            shortcutSequence: KeyCodeMap.defaultSequence,
            maxItems: 20
        )
    }
}

// MARK: - Usage Statistics

struct UsageStats: Codable, Equatable {
    var totalSwitches: Int = 0
    var dailyCounts: [String: Int] = [:]
    var appCounts: [String: AppUsageEntry] = [:]
    var triggerCounts: [String: Int] = [:]
    var firstRecordedDate: Date = Date()

    struct AppUsageEntry: Codable, Equatable, Identifiable {
        var id: String { path }
        var name: String
        var path: String
        var bundleIdentifier: String?
        var count: Int
    }

    static func todayKey(from date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    var todayCount: Int {
        dailyCounts[Self.todayKey()] ?? 0
    }
}

// MARK: - Persisted Configuration Root

struct AppConfig: Codable, Equatable {
    // General & Sync
    var showMenuBarIcon: Bool = true
    var launchAtLogin: Bool = false
    var showToastFeedback: Bool = true
    var iCloudSyncEnabled: Bool = false
    var configUpdatedAt: Date = Date()

    // Display timing
    var displayScreen: DisplayScreenOption = .active
    var showDelaySeconds: Double = 0.2
    var autoHideSeconds: Double = 0.0

    // Triggers
    var primaryTrigger: TriggerBinding = TriggerBinding(
        id: UUID(uuidString: "10000000-0000-0000-0000-000000000001")!,
        mode: .hold,
        modifiers: [.option, .command],
        side: .any,
        presentation: .bar,
        targetProfileID: nil,
        isEnabled: true,
        isPrimary: true
    )
    var extraTriggers: [TriggerBinding] = [
        TriggerBinding(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000002")!,
            mode: .doubleTapToggle,
            modifiers: [.command],
            side: .leftOnly,
            presentation: .bar,
            targetProfileID: nil,
            isEnabled: true,
            isPrimary: false
        ),
        TriggerBinding(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000003")!,
            mode: .hold,
            modifiers: [.command],
            side: .rightOnly,
            presentation: .ring,
            targetProfileID: nil,
            isEnabled: true,
            isPrimary: false
        ),
        TriggerBinding(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000004")!,
            mode: .doubleTapToggle,
            modifiers: [.option],
            side: .any,
            presentation: .bar,
            targetProfileID: nil,
            isEnabled: false,
            isPrimary: false
        ),
        TriggerBinding(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000005")!,
            mode: .doubleTapToggle,
            modifiers: [.control],
            side: .any,
            presentation: .ring,
            targetProfileID: nil,
            isEnabled: false,
            isPrimary: false
        )
    ]
    var doubleTapIntervalMs: Double = 320.0
    var maxTapDurationMs: Double = 280.0
    var numericDisambiguationMode: NumericDisambiguationMode = .countdown
    var multiDigitTimeoutMs: Double = 1000.0
    var doubleTapPrimaryTogglesPause: Bool = false

    // Vertical Window Palette dedicated triggers (works independently without modifier-hold/double-tap!)
    var paletteHotkey: PaletteHotkey = PaletteHotkey()
    var paletteMouseTrigger: PaletteMouseTrigger = .none
    var paletteTargetProfileID: UUID? = nil

    // Activation & Multi-Window & Optional Quick Actions
    var frontmostAction: FrontmostAppAction = .hideApp
    var switchHoveredOnRelease: Bool = false
    var allowArrowKeyNavigation: Bool = true
    var enableMultiWindowExpand: Bool = true
    var multiWindowHoverDelayMs: Double = 320.0
    var enableQuickActions: Bool = false         // Opt-in: Q quit / H hide / M minimize
    var enableRingFlingToQuit: Bool = false      // Opt-in: fling pointer far outside ring to quit

    // Appearance
    var appearance: AppearanceSettings = .defaultValue

    // Silent mode
    var silentModeApps: [SilentModeApp] = []

    // Profiles
    var profiles: [AppProfile] = [
        .defaultDockProfile(),
        .defaultSwitcherProfile(),
        .defaultHybridProfile(),
        .defaultCustomProfile()
    ]
    var activeProfileID: UUID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

    enum CodingKeys: String, CodingKey {
        case showMenuBarIcon, launchAtLogin, showToastFeedback, iCloudSyncEnabled, configUpdatedAt
        case displayScreen, showDelaySeconds, autoHideSeconds
        case primaryTrigger, extraTriggers
        case doubleTapIntervalMs, maxTapDurationMs, numericDisambiguationMode, multiDigitTimeoutMs, doubleTapPrimaryTogglesPause
        case paletteHotkey, paletteMouseTrigger, paletteTargetProfileID
        case frontmostAction, switchHoveredOnRelease, allowArrowKeyNavigation
        case enableMultiWindowExpand, multiWindowHoverDelayMs, enableQuickActions, enableRingFlingToQuit
        case appearance, silentModeApps, profiles, activeProfileID
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppConfig()
        showMenuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? d.showMenuBarIcon
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? d.launchAtLogin
        showToastFeedback = try c.decodeIfPresent(Bool.self, forKey: .showToastFeedback) ?? d.showToastFeedback
        iCloudSyncEnabled = try c.decodeIfPresent(Bool.self, forKey: .iCloudSyncEnabled) ?? d.iCloudSyncEnabled
        configUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .configUpdatedAt) ?? d.configUpdatedAt
        displayScreen = try c.decodeIfPresent(DisplayScreenOption.self, forKey: .displayScreen) ?? d.displayScreen
        showDelaySeconds = try c.decodeIfPresent(Double.self, forKey: .showDelaySeconds) ?? d.showDelaySeconds
        autoHideSeconds = try c.decodeIfPresent(Double.self, forKey: .autoHideSeconds) ?? d.autoHideSeconds
        primaryTrigger = try c.decodeIfPresent(TriggerBinding.self, forKey: .primaryTrigger) ?? d.primaryTrigger
        extraTriggers = try c.decodeIfPresent([TriggerBinding].self, forKey: .extraTriggers) ?? d.extraTriggers
        doubleTapIntervalMs = try c.decodeIfPresent(Double.self, forKey: .doubleTapIntervalMs) ?? d.doubleTapIntervalMs
        maxTapDurationMs = try c.decodeIfPresent(Double.self, forKey: .maxTapDurationMs) ?? d.maxTapDurationMs
        numericDisambiguationMode = try c.decodeIfPresent(NumericDisambiguationMode.self, forKey: .numericDisambiguationMode) ?? d.numericDisambiguationMode
        multiDigitTimeoutMs = try c.decodeIfPresent(Double.self, forKey: .multiDigitTimeoutMs) ?? d.multiDigitTimeoutMs
        doubleTapPrimaryTogglesPause = try c.decodeIfPresent(Bool.self, forKey: .doubleTapPrimaryTogglesPause) ?? d.doubleTapPrimaryTogglesPause
        paletteHotkey = try c.decodeIfPresent(PaletteHotkey.self, forKey: .paletteHotkey) ?? d.paletteHotkey
        paletteMouseTrigger = try c.decodeIfPresent(PaletteMouseTrigger.self, forKey: .paletteMouseTrigger) ?? d.paletteMouseTrigger
        paletteTargetProfileID = try c.decodeIfPresent(UUID.self, forKey: .paletteTargetProfileID) ?? d.paletteTargetProfileID
        frontmostAction = try c.decodeIfPresent(FrontmostAppAction.self, forKey: .frontmostAction) ?? d.frontmostAction
        switchHoveredOnRelease = try c.decodeIfPresent(Bool.self, forKey: .switchHoveredOnRelease) ?? d.switchHoveredOnRelease
        allowArrowKeyNavigation = try c.decodeIfPresent(Bool.self, forKey: .allowArrowKeyNavigation) ?? d.allowArrowKeyNavigation
        enableMultiWindowExpand = try c.decodeIfPresent(Bool.self, forKey: .enableMultiWindowExpand) ?? d.enableMultiWindowExpand
        multiWindowHoverDelayMs = try c.decodeIfPresent(Double.self, forKey: .multiWindowHoverDelayMs) ?? d.multiWindowHoverDelayMs
        enableQuickActions = try c.decodeIfPresent(Bool.self, forKey: .enableQuickActions) ?? d.enableQuickActions
        enableRingFlingToQuit = try c.decodeIfPresent(Bool.self, forKey: .enableRingFlingToQuit) ?? d.enableRingFlingToQuit
        appearance = try c.decodeIfPresent(AppearanceSettings.self, forKey: .appearance) ?? d.appearance
        silentModeApps = try c.decodeIfPresent([SilentModeApp].self, forKey: .silentModeApps) ?? d.silentModeApps
        profiles = try c.decodeIfPresent([AppProfile].self, forKey: .profiles) ?? d.profiles
        activeProfileID = try c.decodeIfPresent(UUID.self, forKey: .activeProfileID) ?? d.activeProfileID
    }
}

// MARK: - Runtime Resolved App & Window Entries

struct ResolvedAppEntry: Identifiable, Equatable {
    let id: String
    let name: String
    let path: String
    let bundleIdentifier: String?
    let shortcutKey: String
    let isRunning: Bool
    let isFrontmost: Bool
    var isPinned: Bool = false
}

struct AppWindowItem: Identifiable, Equatable {
    let id: String
    let pid: pid_t
    let windowIndex: Int
    let title: String
    let isMinimized: Bool
    let isMain: Bool
    let shortcutKey: String
}

/// Unified row displayed inside the Vertical Window Palette (either a specific window or an app fallback).
struct PaletteRowItem: Identifiable, Equatable {
    let id: String
    let entry: ResolvedAppEntry
    let window: AppWindowItem?
    let title: String
    let subtitle: String
    let isFrontmost: Bool
    let isMinimized: Bool
    let searchBlob: String
}
