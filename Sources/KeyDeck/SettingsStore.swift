import AppKit
import Combine
import Foundation
import ServiceManagement

// MARK: - Dedicated Fast Retina App Icon Cache (Zero Lag!)

@MainActor
final class IconCache {
    static let shared = IconCache()
    private var cache: [String: NSImage] = [:]

    private init() {}

    func icon(for path: String) -> NSImage {
        if let existing = cache[path] {
            return existing
        }
        let raw = NSWorkspace.shared.icon(forFile: path)
        // Rasterize once at crisp 128×128 (64pt @2x Retina) so SwiftUI never decodes multi-rep TIFFs on redraw
        let targetPx = 128
        let targetPt: CGFloat = 64
        if let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: targetPx,
            pixelsHigh: targetPx,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) {
            rep.size = NSSize(width: targetPt, height: targetPt)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSGraphicsContext.current?.imageInterpolation = .high
            raw.draw(
                in: NSRect(x: 0, y: 0, width: targetPt, height: targetPt),
                from: .zero,
                operation: .sourceOver,
                fraction: 1.0
            )
            NSGraphicsContext.restoreGraphicsState()
            let crisp = NSImage(size: NSSize(width: targetPt, height: targetPt))
            crisp.addRepresentation(rep)
            cache[path] = crisp
            return crisp
        }
        raw.size = NSSize(width: targetPt, height: targetPt)
        cache[path] = raw
        return raw
    }

    func prewarm(paths: [String]) {
        for p in paths where cache[p] == nil {
            _ = icon(for: p)
        }
    }
}

// MARK: - Isolated Live Double-Tap Tester State (Does NOT trigger SettingsStore redraws!)

@MainActor
final class TapTestFeedbackState: ObservableObject {
    static let shared = TapTestFeedbackState()
    @Published var message: String = "试试双击任意已启用的修饰键，这里将实时反馈识别状态…"
    @Published var isSuccess: Bool = false
    private init() {}
}

// MARK: - Isolated Usage Statistics Store (App switching NEVER triggers Settings UI redraws!)

@MainActor
final class UsageStore: ObservableObject {
    static let shared = UsageStore()

    @Published var usage: UsageStats = UsageStats()

    private let supportDirectory: URL
    private let usageURL: URL
    private let ioQueue = DispatchQueue(label: "com.local.keydeck.usage.io", qos: .utility)
    private var saveWorkItem: DispatchWorkItem?

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        self.supportDirectory = appSupport.appendingPathComponent("KeyDeck", isDirectory: true)
        self.usageURL = supportDirectory.appendingPathComponent("usage.json")
        load()
    }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: usageURL),
           let loaded = try? decoder.decode(UsageStats.self, from: data) {
            self.usage = loaded
        }
    }

    func recordSwitch(to entry: ResolvedAppEntry, triggerLabel: String) {
        usage.totalSwitches += 1
        let dayKey = UsageStats.todayKey()
        usage.dailyCounts[dayKey, default: 0] += 1

        var appEntry = usage.appCounts[entry.path] ?? UsageStats.AppUsageEntry(
            name: entry.name,
            path: entry.path,
            bundleIdentifier: entry.bundleIdentifier,
            count: 0
        )
        appEntry.count += 1
        usage.appCounts[entry.path] = appEntry
        usage.triggerCounts[triggerLabel, default: 0] += 1
        scheduleSave()
    }

    func resetUsage() {
        usage = UsageStats()
        saveNow()
    }

    private func scheduleSave() {
        saveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.saveNow()
        }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: item)
    }

    func saveNow() {
        let snapshot = usage
        let dir = supportDirectory
        let url = usageURL
        ioQueue.async {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            if let data = try? encoder.encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}

// MARK: - Main Settings Store

@MainActor
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    @Published var config: AppConfig {
        didSet {
            guard !isLoading else { return }
            if !isApplyingCloudSync {
                lastLocalEditDate = Date()
            }
            scheduleSaveConfig()
        }
    }

    @Published var isTemporarilyPaused: Bool = false
    @Published var accessibilityGranted: Bool = false
    @Published var isEventTapRunning: Bool = false
    @Published var isSecureInputActive: Bool = false

    // Non-@Published hot runtime state so normal app switching NEVER triggers Settings UI re-renders!
    private var mruAppIdentifiers: [String] = []
    private var cachedDockApps: [AppItemRef] = []
    private var cachedDockPlistMtime: Date = .distantPast
    private let diskIOQueue = DispatchQueue(label: "com.local.keydeck.config.io", qos: .utility)

    let supportDirectory: URL
    let configURL: URL

    private var isLoading = false
    private var isApplyingCloudSync = false
    private(set) var lastLocalEditDate: Date = Date()
    private var saveConfigWorkItem: DispatchWorkItem?
    private var cloudSyncTimer: Timer?
    private var workspaceObserver: NSObjectProtocol?
    private var launchObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?
    private var permissionTimer: Timer?

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        self.supportDirectory = appSupport.appendingPathComponent("KeyDeck", isDirectory: true)
        self.configURL = supportDirectory.appendingPathComponent("config.json")

        self.config = AppConfig()

        ensureDirectoryExists()
        loadAll()
        refreshMRUSeed()
        startWorkspaceObservers()
        refreshAccessibilityStatus()
        startPermissionWatcher()
        startCloudSyncWatcher()

        if config.iCloudSyncEnabled {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self = self else { return }
                CloudSyncManager.shared.syncNow(with: self)
            }
        }

        // Pre-warm icons and Dock cache shortly after launch
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.prewarmCommonIcons()
            _ = self?.readDockApps()
        }
    }

    deinit {
        if let o = workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        if let o = launchObserver { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        if let o = terminateObserver { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        permissionTimer?.invalidate()
        cloudSyncTimer?.invalidate()
    }

    private func prewarmCommonIcons() {
        var paths: [String] = [
            "/System/Library/CoreServices/Finder.app",
            "/System/Applications/Utilities/Terminal.app",
            "/System/Applications/System Settings.app",
            "/System/Applications/Notes.app",
            "/System/Applications/App Store.app"
        ]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if let p = app.bundleURL?.path { paths.append(p) }
        }
        IconCache.shared.prewarm(paths: paths)
    }

    // MARK: - Persistence

    private func ensureDirectoryExists() {
        try? FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
    }

    private func loadAll() {
        isLoading = true
        defer { isLoading = false }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        if let data = try? Data(contentsOf: configURL),
           let loaded = try? decoder.decode(AppConfig.self, from: data) {
            self.config = loaded
            self.lastLocalEditDate = loaded.configUpdatedAt
        }

        if !config.profiles.contains(where: { $0.kind == .dock }) {
            config.profiles.insert(.defaultDockProfile(), at: 0)
        }
        if !config.profiles.contains(where: { $0.kind == .switcher }) {
            let idx = config.profiles.firstIndex(where: { $0.kind == .dock }).map { $0 + 1 } ?? 0
            config.profiles.insert(.defaultSwitcherProfile(), at: idx)
        }
        if !config.profiles.contains(where: { $0.kind == .hybrid }) {
            let idx = config.profiles.firstIndex(where: { $0.kind == .switcher }).map { $0 + 1 } ?? 0
            config.profiles.insert(.defaultHybridProfile(), at: idx)
        }
        if !config.profiles.contains(where: { $0.id == config.activeProfileID }) {
            config.activeProfileID = config.profiles.first(where: { $0.kind == .switcher })?.id
                ?? config.profiles.first?.id
                ?? AppProfile.defaultSwitcherProfile().id
        }
    }

    private func scheduleSaveConfig() {
        saveConfigWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.saveConfigNow()
        }
        saveConfigWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    func saveConfigNow() {
        var snapshot = config
        snapshot.configUpdatedAt = lastLocalEditDate
        let dir = supportDirectory
        let url = configURL
        let shouldPushCloud = snapshot.iCloudSyncEnabled && !isApplyingCloudSync
        diskIOQueue.async {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            if let data = try? encoder.encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
        if shouldPushCloud {
            CloudSyncManager.shared.pushToCloud(snapshot)
        }
    }

    func applySyncedConfig(_ synced: AppConfig) {
        isLoading = true
        isApplyingCloudSync = true
        self.config = synced
        self.lastLocalEditDate = synced.configUpdatedAt
        isApplyingCloudSync = false
        isLoading = false

        let dir = supportDirectory
        let url = configURL
        diskIOQueue.async {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            if let data = try? encoder.encode(synced) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    func setICloudSyncEnabled(_ enabled: Bool) {
        config.iCloudSyncEnabled = enabled
        if enabled {
            CloudSyncManager.shared.syncNow(with: self, preferCloudOnFirstEnable: true)
        } else {
            CloudSyncManager.shared.statusText = "未开启"
        }
    }

    private func startCloudSyncWatcher() {
        cloudSyncTimer = Timer.scheduledTimer(withTimeInterval: 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.config.iCloudSyncEnabled else { return }
                CloudSyncManager.shared.syncNow(with: self)
            }
        }
    }

    // MARK: - Accessibility

    func refreshAccessibilityStatus() {
        let granted = AppActivator.isAccessibilityTrusted(prompt: false)
        if granted != accessibilityGranted {
            accessibilityGranted = granted
            reschedulePermissionWatcher()
        }
    }

    func requestAccessibilityPermission() {
        _ = AppActivator.isAccessibilityTrusted(prompt: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.refreshAccessibilityStatus()
        }
    }

    private func startPermissionWatcher() {
        reschedulePermissionWatcher()
    }

    private func reschedulePermissionWatcher() {
        permissionTimer?.invalidate()
        // Poll rapidly (1.5s) while waiting for initial grant, then relax to 12s once trusted (eliminates idle IPC jitter)
        let interval: TimeInterval = accessibilityGranted ? 12.0 : 1.5
        permissionTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAccessibilityStatus()
            }
        }
    }

    // MARK: - Launch at Login

    func setLaunchAtLogin(_ enabled: Bool) {
        config.launchAtLogin = enabled
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                NSLog("SMAppService launchAtLogin note: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Triggers

    var allEnabledTriggers: [TriggerBinding] {
        var list: [TriggerBinding] = []
        if config.primaryTrigger.isEnabled && !config.primaryTrigger.modifiers.isEmpty {
            list.append(config.primaryTrigger)
        }
        for t in config.extraTriggers where t.isEnabled && !t.modifiers.isEmpty {
            list.append(t)
        }
        return list
    }

    func enabledTriggers(for presentation: SwitcherPresentation) -> [TriggerBinding] {
        allEnabledTriggers.filter { $0.presentation == presentation }
    }

    var isBarEnabled: Bool {
        !enabledTriggers(for: .bar).isEmpty
    }

    var isRingEnabled: Bool {
        !enabledTriggers(for: .ring).isEmpty
    }

    var isPaletteEnabled: Bool {
        !enabledTriggers(for: .palette).isEmpty
            || config.paletteHotkey.isEnabled
            || config.paletteMouseTrigger != .none
    }

    var paletteTriggerSummary: String {
        var parts: [String] = []
        if config.paletteHotkey.isEnabled {
            parts.append(config.paletteHotkey.displayString)
        }
        if config.paletteMouseTrigger != .none {
            parts.append(config.paletteMouseTrigger.shortName)
        }
        parts.append(contentsOf: enabledTriggers(for: .palette).map(\.fullDisplayString))
        return parts.isEmpty ? "未配置触发方式（未启用）" : parts.joined(separator: "  ·  ")
    }

    var activeTriggerSummary: String {
        var parts = allEnabledTriggers.map { "\($0.presentation.displayName)：\($0.fullDisplayString)" }
        if config.paletteHotkey.isEnabled {
            parts.append("窗口竖条：\(config.paletteHotkey.displayString)")
        }
        if config.paletteMouseTrigger != .none {
            parts.append("窗口竖条：\(config.paletteMouseTrigger.shortName)")
        }
        return parts.isEmpty ? "未配置触发按键" : parts.joined(separator: "  ·  ")
    }

    var hasTriggerConflict: Bool {
        let enabled = allEnabledTriggers
        var signatures = Set<String>()
        for t in enabled {
            let sig = "\(t.mode.rawValue)|\(t.sortedModifiers.map(\.rawValue).joined(separator: "+"))|\(t.side.rawValue)"
            if !signatures.insert(sig).inserted { return true }
        }
        return false
    }

    // MARK: - Profiles

    var activeProfile: AppProfile {
        config.profiles.first(where: { $0.id == config.activeProfileID })
            ?? config.profiles.first(where: { $0.kind == .switcher })
            ?? config.profiles.first
            ?? .defaultSwitcherProfile()
    }

    func profile(for id: UUID?) -> AppProfile {
        if let id = id, let found = config.profiles.first(where: { $0.id == id }) {
            return found
        }
        return activeProfile
    }

    func addCustomProfile(
        name: String? = nil,
        kind: ProfileKind = .custom,
        iconSymbol: String = "square.grid.2x2",
        apps: [AppItemRef] = []
    ) -> AppProfile {
        let count = config.profiles.filter { $0.kind == .custom }.count
        let profile = AppProfile(
            id: UUID(),
            name: name ?? "工作场景 \(count + 1)",
            kind: kind,
            iconSymbol: iconSymbol,
            includeFinderFirst: false,
            excludeNotRunning: false,
            shortcutLayout: activeProfile.shortcutLayout,
            shortcutSequence: KeyCodeMap.defaultSequence,
            maxItems: 20,
            pinnedApps: kind == .hybrid ? apps : [],
            customApps: kind == .custom ? apps : [],
            excludedApps: []
        )
        config.profiles.append(profile)
        return profile
    }

    func runningAppRefs() -> [AppItemRef] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .compactMap { app in
                guard let url = app.bundleURL else { return nil }
                let name = app.localizedName ?? url.deletingPathExtension().lastPathComponent
                return AppItemRef(name: name, path: url.path, bundleIdentifier: app.bundleIdentifier)
            }
    }

    func triggersBound(to profileID: UUID) -> [TriggerBinding] {
        allEnabledTriggers.filter { $0.targetProfileID == profileID }
    }

    func bindNewTrigger(
        to profileID: UUID,
        presentation: SwitcherPresentation,
        mode: TriggerMode = .doubleTapToggle,
        modifiers: [ModifierFamily] = [.option],
        side: ModifierSide = .any
    ) {
        config.extraTriggers.append(
            TriggerBinding(
                mode: mode,
                modifiers: modifiers,
                side: side,
                presentation: presentation,
                targetProfileID: profileID,
                isEnabled: true,
                isPrimary: false
            )
        )
    }

    func duplicateProfile(_ profile: AppProfile) -> AppProfile {
        var copy = profile
        copy.id = UUID()
        copy.kind = .custom
        copy.name = "\(profile.name) 副本"
        if copy.customApps.isEmpty {
            let resolved = resolveEntries(for: profile)
            copy.customApps = resolved.map {
                AppItemRef(name: $0.name, path: $0.path, bundleIdentifier: $0.bundleIdentifier, customKey: nil)
            }
        }
        config.profiles.append(copy)
        return copy
    }

    func deleteProfile(_ id: UUID) {
        guard let idx = config.profiles.firstIndex(where: { $0.id == id }) else { return }
        let kind = config.profiles[idx].kind
        let canDelete = (kind == .custom) || (kind == .hybrid && config.profiles.filter { $0.kind == .hybrid }.count > 1)
        guard canDelete else { return }
        config.profiles.remove(at: idx)
        if config.activeProfileID == id {
            config.activeProfileID = config.profiles.first(where: { $0.kind == .switcher })?.id
                ?? config.profiles.first?.id
                ?? AppProfile.defaultSwitcherProfile().id
        }
        for i in config.extraTriggers.indices where config.extraTriggers[i].targetProfileID == id {
            config.extraTriggers[i].targetProfileID = nil
        }
        if config.primaryTrigger.targetProfileID == id {
            config.primaryTrigger.targetProfileID = nil
        }
    }

    // MARK: - Silent Mode

    func silentModeRuleForFrontmost() -> SilentModeApp? {
        guard let front = NSWorkspace.shared.frontmostApplication else { return nil }
        let bid = front.bundleIdentifier
        let path = front.bundleURL?.path
        return config.silentModeApps.first { app in
            if let bid = bid, let abid = app.bundleIdentifier, bid == abid { return true }
            if let path = path, path == app.path { return true }
            return false
        }
    }

    // MARK: - MRU Tracking

    private func refreshMRUSeed() {
        let regularApps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular
        }
        var ordered: [String] = []
        if let front = NSWorkspace.shared.frontmostApplication,
           let key = appKey(for: front) {
            ordered.append(key)
        }
        for app in regularApps {
            guard let key = appKey(for: app), !ordered.contains(key) else { continue }
            ordered.append(key)
        }
        mruAppIdentifiers = ordered
    }

    private func appKey(for app: NSRunningApplication) -> String? {
        app.bundleIdentifier ?? app.bundleURL?.path
    }

    private func startWorkspaceObservers() {
        let center = NSWorkspace.shared.notificationCenter
        workspaceObserver = center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                guard app.activationPolicy == .regular,
                      app.bundleIdentifier != Bundle.main.bundleIdentifier,
                      let key = self.appKey(for: app) else { return }
                self.mruAppIdentifiers.removeAll { $0 == key }
                self.mruAppIdentifiers.insert(key, at: 0)
            }
        }

        launchObserver = center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                guard app.activationPolicy == .regular,
                      app.bundleIdentifier != Bundle.main.bundleIdentifier,
                      let key = self.appKey(for: app) else { return }
                if !self.mruAppIdentifiers.contains(key) {
                    self.mruAppIdentifiers.append(key)
                }
                if let path = app.bundleURL?.path {
                    _ = IconCache.shared.icon(for: path)
                }
            }
        }

        terminateObserver = center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                guard let key = self.appKey(for: app) else { return }
                self.mruAppIdentifiers.removeAll { $0 == key }
            }
        }
    }

    // MARK: - Resolving Bar Entries (Supports Classic Mixed, Pure Numeric 1-9/10-19/20..., and Custom!)

    func resolveEntries(for profile: AppProfile) -> [ResolvedAppEntry] {
        let runningApps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier
        }
        let runningByBundle = Dictionary(
            runningApps.compactMap { app in app.bundleIdentifier.map { ($0, app) } },
            uniquingKeysWith: { first, _ in first }
        )
        let pathPairs: [(String, NSRunningApplication)] = runningApps.compactMap { app in
            guard let path = app.bundleURL?.path else { return nil }
            return (path, app)
        }
        let runningByPath = Dictionary(pathPairs, uniquingKeysWith: { first, _ in first })
        let frontBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let excludedIDs = Set(profile.excludedApps.compactMap { $0.bundleIdentifier })
        let excludedPaths = Set(profile.excludedApps.map { $0.path })

        func isExcluded(bundleID: String?, path: String) -> Bool {
            if let bid = bundleID, excludedIDs.contains(bid) { return true }
            return excludedPaths.contains(path)
        }

        var rawItems: [AppItemRef] = []
        var pinnedKeys = Set<String>()

        func orderedRunningApps() -> [NSRunningApplication] {
            var byKey: [String: NSRunningApplication] = [:]
            for app in runningApps {
                if let key = appKey(for: app) { byKey[key] = app }
            }
            var orderedApps: [NSRunningApplication] = []
            for key in mruAppIdentifiers {
                if let app = byKey.removeValue(forKey: key) {
                    orderedApps.append(app)
                }
            }
            for app in runningApps {
                if let key = appKey(for: app), byKey.removeValue(forKey: key) != nil {
                    orderedApps.append(app)
                }
            }
            return orderedApps
        }

        switch profile.kind {
        case .dock:
            if profile.includeFinderFirst {
                rawItems.append(AppItemRef(
                    name: "Finder",
                    path: "/System/Library/CoreServices/Finder.app",
                    bundleIdentifier: "com.apple.finder"
                ))
            }
            for dockApp in readDockApps() {
                if rawItems.contains(where: { $0.path == dockApp.path || ($0.bundleIdentifier != nil && $0.bundleIdentifier == dockApp.bundleIdentifier) }) {
                    continue
                }
                rawItems.append(dockApp)
            }

        case .switcher:
            var orderedApps = orderedRunningApps()
            if profile.includeFinderFirst {
                if let finderIdx = orderedApps.firstIndex(where: { $0.bundleIdentifier == "com.apple.finder" }) {
                    let finder = orderedApps.remove(at: finderIdx)
                    orderedApps.insert(finder, at: 0)
                } else {
                    rawItems.append(AppItemRef(
                        name: "Finder",
                        path: "/System/Library/CoreServices/Finder.app",
                        bundleIdentifier: "com.apple.finder"
                    ))
                }
            }
            for app in orderedApps {
                guard let url = app.bundleURL else { continue }
                let name = app.localizedName ?? url.deletingPathExtension().lastPathComponent
                let ref = AppItemRef(name: name, path: url.path, bundleIdentifier: app.bundleIdentifier)
                if !rawItems.contains(where: { $0.path == ref.path }) {
                    rawItems.append(ref)
                }
            }

        case .hybrid:
            // Pinned muscle-memory apps ALWAYS occupy the leading slots in exact fixed order!
            for pinned in profile.pinnedApps {
                guard !rawItems.contains(where: { $0.path == pinned.path || ($0.bundleIdentifier != nil && $0.bundleIdentifier == pinned.bundleIdentifier) }) else { continue }
                rawItems.append(pinned)
                pinnedKeys.insert(pinned.bundleIdentifier ?? pinned.path)
            }
            // Trailing slots dynamically fill with other running apps in MRU order!
            for app in orderedRunningApps() {
                guard let url = app.bundleURL else { continue }
                let name = app.localizedName ?? url.deletingPathExtension().lastPathComponent
                let ref = AppItemRef(name: name, path: url.path, bundleIdentifier: app.bundleIdentifier)
                if !rawItems.contains(where: { $0.path == ref.path || ($0.bundleIdentifier != nil && $0.bundleIdentifier == ref.bundleIdentifier) }) {
                    rawItems.append(ref)
                }
            }

        case .custom:
            rawItems = profile.customApps
        }

        var filtered = rawItems.filter { !isExcluded(bundleID: $0.bundleIdentifier, path: $0.path) }
        if profile.excludeNotRunning && profile.kind != .switcher {
            filtered = filtered.filter { ref in
                // In hybrid mode, always keep pinned muscle-memory slots visible
                if profile.kind == .hybrid && pinnedKeys.contains(ref.bundleIdentifier ?? ref.path) {
                    return true
                }
                if let bid = ref.bundleIdentifier, runningByBundle[bid] != nil { return true }
                return runningByPath[ref.path] != nil
            }
        }

        // Generate shortcut labels according to layout style
        let maxCount = max(1, min(profile.maxItems, 30))
        let classicKeys = Array(KeyCodeMap.defaultSequence).map { String($0) }
        let customKeys = Array(KeyCodeMap.sanitizeSequence(profile.shortcutSequence)).map { String($0) }

        var usedKeys = Set<String>()
        var nextIndex = 0

        func nextGeneratedKey() -> String {
            switch profile.shortcutLayout {
            case .numericSequence:
                while nextIndex < 99 {
                    nextIndex += 1
                    let candidate = "\(nextIndex)"
                    if !usedKeys.contains(candidate) {
                        usedKeys.insert(candidate)
                        return candidate
                    }
                }
                return ""

            case .classicMixed:
                while nextIndex < classicKeys.count {
                    let candidate = classicKeys[nextIndex]
                    nextIndex += 1
                    if !usedKeys.contains(candidate) {
                        usedKeys.insert(candidate)
                        return candidate
                    }
                }
                return ""

            case .customSequence:
                while nextIndex < customKeys.count {
                    let candidate = customKeys[nextIndex]
                    nextIndex += 1
                    if !usedKeys.contains(candidate) {
                        usedKeys.insert(candidate)
                        return candidate
                    }
                }
                return ""
            }
        }

        var resolved: [ResolvedAppEntry] = []
        for item in filtered {
            guard resolved.count < maxCount else { break }

            let assignedKey: String
            if (profile.kind == .custom || profile.kind == .hybrid),
               let custom = item.customKey?.trimmingCharacters(in: .whitespaces).uppercased(),
               !custom.isEmpty,
               !usedKeys.contains(custom) {
                assignedKey = String(custom.prefix(2))
                usedKeys.insert(assignedKey)
            } else {
                assignedKey = nextGeneratedKey()
            }

            let isRunning: Bool
            if let bid = item.bundleIdentifier, runningByBundle[bid] != nil {
                isRunning = true
            } else {
                isRunning = runningByPath[item.path] != nil
            }

            let isFront = (item.bundleIdentifier != nil && item.bundleIdentifier == frontBundleID)
            let isPinned = pinnedKeys.contains(item.bundleIdentifier ?? item.path)

            resolved.append(ResolvedAppEntry(
                id: "\(item.id)_\(resolved.count)",
                name: item.name,
                path: item.path,
                bundleIdentifier: item.bundleIdentifier,
                shortcutKey: assignedKey,
                isRunning: isRunning,
                isFrontmost: isFront,
                isPinned: isPinned
            ))
        }

        return resolved
    }

    // MARK: - Read macOS Dock Plist (Mtime-Cached for 0ms Popup!)

    func readDockApps() -> [AppItemRef] {
        let plistPath = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/com.apple.dock.plist")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: plistPath.path),
           let mtime = attrs[.modificationDate] as? Date,
           !cachedDockApps.isEmpty && mtime == cachedDockPlistMtime {
            return cachedDockApps
        }

        guard let dict = NSDictionary(contentsOf: plistPath),
              let persistentApps = dict["persistent-apps"] as? [[String: Any]] else {
            return cachedDockApps
        }

        var items: [AppItemRef] = []
        for entry in persistentApps {
            guard let tileData = entry["tile-data"] as? [String: Any],
                  let fileData = tileData["file-data"] as? [String: Any],
                  let urlString = fileData["_CFURLString"] as? String else {
                continue
            }
            let url: URL? = urlString.hasPrefix("file://")
                ? URL(string: urlString)
                : URL(fileURLWithPath: urlString)
            guard let appURL = url else { continue }
            let path = appURL.path
            guard FileManager.default.fileExists(atPath: path) else { continue }

            let bundle = Bundle(url: appURL)
            let label = (tileData["file-label"] as? String) ?? FileManager.default.displayName(atPath: path)
            let cleanName = label.hasSuffix(".app") ? String(label.dropLast(4)) : label

            items.append(AppItemRef(name: cleanName, path: path, bundleIdentifier: bundle?.bundleIdentifier))
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: plistPath.path),
           let mtime = attrs[.modificationDate] as? Date {
            cachedDockPlistMtime = mtime
        }
        cachedDockApps = items
        return items
    }

    func icon(for path: String) -> NSImage {
        IconCache.shared.icon(for: path)
    }

    func recordSwitch(to entry: ResolvedAppEntry, triggerLabel: String) {
        UsageStore.shared.recordSwitch(to: entry, triggerLabel: triggerLabel)
    }

    func resetUsage() {
        UsageStore.shared.resetUsage()
    }

    func saveUsageNow() {
        UsageStore.shared.saveNow()
    }

    func resetAppearanceDefaults() {
        config.appearance = .defaultValue
    }

    func resetIndicatorAppearanceDefaults() {
        let d = AppearanceSettings.defaultValue
        config.appearance.badgeSize = d.badgeSize
        config.appearance.badgeHorizontalOffset = d.badgeHorizontalOffset
        config.appearance.badgeVerticalOffset = d.badgeVerticalOffset
        config.appearance.badgeBorderWidth = d.badgeBorderWidth
        config.appearance.badgeOpacity = d.badgeOpacity
    }

    func resetBarAppearanceDefaults() {
        let d = AppearanceSettings.defaultValue
        config.appearance.barPosition = d.barPosition
        config.appearance.barTheme = d.barTheme
        config.appearance.iconSize = d.iconSize
        config.appearance.iconSpacing = d.iconSpacing
        config.appearance.barOpacity = d.barOpacity
        config.appearance.showFrontmostGlow = d.showFrontmostGlow
        config.appearance.showHoverAppName = d.showHoverAppName
        config.appearance.enableSpringAnimation = d.enableSpringAnimation
    }

    func resetRingAppearanceDefaults() {
        let d = AppearanceSettings.defaultValue
        config.appearance.ringAnchor = d.ringAnchor
        config.appearance.ringScale = d.ringScale
        config.appearance.ringSingleMaxCount = d.ringSingleMaxCount
        config.appearance.ringShowShortcutBadges = d.ringShowShortcutBadges
        config.appearance.ringSelectOnRelease = d.ringSelectOnRelease
    }

    func resetPaletteAppearanceDefaults() {
        let d = AppearanceSettings.defaultValue
        config.appearance.paletteWidth = d.paletteWidth
        config.appearance.paletteMaxVisibleRows = d.paletteMaxVisibleRows
        config.appearance.paletteShowIndividualWindows = d.paletteShowIndividualWindows
        config.appearance.paletteShowNumberShortcuts = d.paletteShowNumberShortcuts
    }

    func resetPaletteTriggersDefaults() {
        let d = AppConfig()
        config.paletteHotkey = d.paletteHotkey
        config.paletteMouseTrigger = d.paletteMouseTrigger
        config.paletteTargetProfileID = d.paletteTargetProfileID
        config.extraTriggers.removeAll { $0.presentation == .palette }
    }

    func resetGeneralIntegrationDefaults() {
        let d = AppConfig()
        config.showMenuBarIcon = d.showMenuBarIcon
        config.showToastFeedback = d.showToastFeedback
        setLaunchAtLogin(d.launchAtLogin)
    }

    func resetTriggersDefaults(for presentation: SwitcherPresentation) {
        let d = AppConfig()
        if presentation == .bar {
            config.primaryTrigger = d.primaryTrigger
        }
        config.extraTriggers.removeAll { $0.presentation == presentation }
        let defaultsForPresentation = d.extraTriggers.filter { $0.presentation == presentation }
        config.extraTriggers.append(contentsOf: defaultsForPresentation)
    }

    func resetTimingDefaults() {
        let d = AppConfig()
        config.displayScreen = d.displayScreen
        config.showDelaySeconds = d.showDelaySeconds
        config.autoHideSeconds = d.autoHideSeconds
        config.doubleTapIntervalMs = d.doubleTapIntervalMs
        config.maxTapDurationMs = d.maxTapDurationMs
        config.numericDisambiguationMode = d.numericDisambiguationMode
        config.multiDigitTimeoutMs = d.multiDigitTimeoutMs
    }

    func resetActivationDefaults() {
        let d = AppConfig()
        config.frontmostAction = d.frontmostAction
        config.switchHoveredOnRelease = d.switchHoveredOnRelease
        config.allowArrowKeyNavigation = d.allowArrowKeyNavigation
        config.doubleTapPrimaryTogglesPause = d.doubleTapPrimaryTogglesPause
    }

    func resetMultiWindowAndActionsDefaults() {
        let d = AppConfig()
        config.enableMultiWindowExpand = d.enableMultiWindowExpand
        config.multiWindowHoverDelayMs = d.multiWindowHoverDelayMs
        config.enableQuickActions = d.enableQuickActions
        config.enableRingFlingToQuit = d.enableRingFlingToQuit
    }

    func resetProfileRuleDefaults(id: UUID) {
        guard let idx = config.profiles.firstIndex(where: { $0.id == id }) else { return }
        let kind = config.profiles[idx].kind
        config.profiles[idx].shortcutLayout = .classicMixed
        config.profiles[idx].shortcutSequence = KeyCodeMap.defaultSequence
        config.profiles[idx].maxItems = 20
        config.profiles[idx].excludeNotRunning = false
        if kind == .dock || kind == .switcher {
            config.profiles[idx].includeFinderFirst = true
        }
    }

    func resetAllDefaults() {
        let keepSync = config.iCloudSyncEnabled
        config = AppConfig()
        config.iCloudSyncEnabled = keepSync
        saveConfigNow()
    }
}
