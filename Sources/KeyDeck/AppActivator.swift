import AppKit
import ApplicationServices

enum AppActivator {
    /// Dedicated high-priority background queue for all cross-process Accessibility IPC.
    /// Keeps the Main Thread and CGEventTap 100% non-blocking even when Chrome/Electron apps are busy!
    private static let axQueue = DispatchQueue(label: "com.local.keydeck.ax.ipc", qos: .userInteractive)
    private static let axTimeoutSeconds: Float = 0.16

    static func isAccessibilityTrusted(prompt: Bool) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Activates, wakes (unhides / unminimizes), launches, or hides/minimizes if already frontmost.
    /// Guaranteed non-blocking on the Main Thread: fast NSRunningApplication calls run immediately,
    /// while all cross-process AXUIElement IPC executes asynchronously on `axQueue` with a strict timeout.
    @discardableResult
    static func activateOrToggle(entry: ResolvedAppEntry, frontmostAction: FrontmostAppAction) -> String {
        if let app = runningApplication(for: entry) {
            let pid = app.processIdentifier
            let isFront = (NSWorkspace.shared.frontmostApplication?.processIdentifier == pid)

            if isFront {
                switch frontmostAction {
                case .hideApp:
                    app.hide()
                    return "已隐藏 \(entry.name)"

                case .minimizeWindow:
                    axQueue.async {
                        if !minimizeFrontWindow(pid: pid) {
                            DispatchQueue.main.async { app.hide() }
                        }
                    }
                    return "已最小化 \(entry.name)"

                case .doNothing:
                    return entry.name
                }
            }

            // Immediate non-blocking activation (~0.2ms!)
            if app.isHidden {
                app.unhide()
            }
            if #available(macOS 14.0, *) {
                app.activate()
            } else {
                app.activate(options: [.activateIgnoringOtherApps])
            }

            // Offload slow AX unminimize / reopen check to background queue so HUD & keyboard never hitch!
            let path = entry.path
            axQueue.async {
                let unminimized = unminimizeIfAllMinimized(pid: pid)
                if !unminimized && !hasAnyVisibleWindow(pid: pid) {
                    DispatchQueue.main.async {
                        let url = URL(fileURLWithPath: path)
                        if FileManager.default.fileExists(atPath: path) {
                            let cfg = NSWorkspace.OpenConfiguration()
                            cfg.activates = true
                            cfg.addsToRecentItems = false
                            NSWorkspace.shared.openApplication(at: url, configuration: cfg, completionHandler: nil)
                        }
                    }
                }
            }
            return "已切换至 \(entry.name)"
        } else {
            let url = URL(fileURLWithPath: entry.path)
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: cfg, completionHandler: nil)
            return "正在启动 \(entry.name)"
        }
    }

    // MARK: - Running App Lookup & Quick Window Actions (Quit / Hide / Minimize)

    static func runningApplication(for entry: ResolvedAppEntry) -> NSRunningApplication? {
        let runningApps = NSWorkspace.shared.runningApplications
        if let bid = entry.bundleIdentifier,
           let match = runningApps.first(where: { $0.bundleIdentifier == bid }) {
            return match
        }
        return runningApps.first(where: { $0.bundleURL?.path == entry.path })
    }

    @discardableResult
    static func performQuickAction(_ action: QuickAppAction, entry: ResolvedAppEntry) -> String {
        guard let app = runningApplication(for: entry) else {
            return "\(entry.name) 未运行"
        }
        switch action {
        case .quit:
            if app.bundleIdentifier == "com.apple.finder" {
                app.hide()
                return "已隐藏 \(entry.name)"
            }
            app.terminate()
            return "已退出 \(entry.name)"
        case .hide:
            app.hide()
            return "已隐藏 \(entry.name)"
        case .minimize:
            let pid = app.processIdentifier
            axQueue.async {
                if !minimizeFrontWindow(pid: pid) {
                    DispatchQueue.main.async { app.hide() }
                }
            }
            return "已最小化 \(entry.name)"
        }
    }

    // MARK: - Async Non-Blocking Same-App Multi-Window Enumeration & Direct Activation

    static func enumerateWindowsAsync(
        for entry: ResolvedAppEntry,
        limit: Int = 6,
        completion: @escaping @MainActor ([AppWindowItem]) -> Void
    ) {
        guard isAccessibilityTrusted(prompt: false),
              let app = runningApplication(for: entry) else {
            Task { @MainActor in completion([]) }
            return
        }
        let pid = app.processIdentifier
        let appName = entry.name
        axQueue.async {
            let items = enumerateWindowsSync(pid: pid, appName: appName, limit: limit)
            Task { @MainActor in
                completion(items)
            }
        }
    }

    /// Rapidly enumerates all windows across a list of resolved apps on `axQueue` for the Vertical Window Palette.
    /// Uses a strict 100ms per-app timeout so a sluggish Electron/browser process can never stall the list!
    static func enumerateAllPaletteRowsAsync(
        entries: [ResolvedAppEntry],
        includeIndividualWindows: Bool,
        completion: @escaping @MainActor ([PaletteRowItem]) -> Void
    ) {
        if !includeIndividualWindows || !isAccessibilityTrusted(prompt: false) {
            let rows = entries.map { makeAppOnlyPaletteRow($0) }
            Task { @MainActor in completion(rows) }
            return
        }

        // Snapshot pids on main thread first (NSWorkspace.runningApplications is main-thread-safe)
        let runningApps = NSWorkspace.shared.runningApplications
        var entryPIDs: [(ResolvedAppEntry, pid_t?)] = []
        entryPIDs.reserveCapacity(entries.count)
        for entry in entries {
            let match: NSRunningApplication? = {
                if let bid = entry.bundleIdentifier,
                   let m = runningApps.first(where: { $0.bundleIdentifier == bid }) {
                    return m
                }
                return runningApps.first(where: { $0.bundleURL?.path == entry.path })
            }()
            entryPIDs.append((entry, match?.processIdentifier))
        }

        axQueue.async {
            var rows: [PaletteRowItem] = []
            rows.reserveCapacity(entryPIDs.count * 2)

            for (entry, pidOpt) in entryPIDs {
                guard let pid = pidOpt else {
                    rows.append(makeAppOnlyPaletteRow(entry))
                    continue
                }
                let windows = enumerateWindowsSync(pid: pid, appName: entry.name, limit: 8, timeout: 0.10)
                if windows.isEmpty {
                    rows.append(makeAppOnlyPaletteRow(entry))
                } else {
                    for (wIdx, win) in windows.enumerated() {
                        let isFrontWin = entry.isFrontmost && (win.isMain || wIdx == 0) && !win.isMinimized
                        let subtitle: String
                        if win.isMinimized {
                            subtitle = "\(entry.name) · 已最小化"
                        } else if windows.count > 1 {
                            subtitle = "\(entry.name) · 窗口 \(wIdx + 1)/\(windows.count)"
                        } else {
                            subtitle = entry.name
                        }
                        let blob = "\(win.title) \(entry.name) \(entry.bundleIdentifier ?? "")".lowercased()
                        rows.append(PaletteRowItem(
                            id: "win_\(entry.id)_\(win.id)",
                            entry: entry,
                            window: win,
                            title: win.title,
                            subtitle: subtitle,
                            isFrontmost: isFrontWin,
                            isMinimized: win.isMinimized,
                            searchBlob: blob
                        ))
                    }
                }
            }

            Task { @MainActor in
                completion(rows)
            }
        }
    }

    static func makeAppOnlyPaletteRow(_ entry: ResolvedAppEntry) -> PaletteRowItem {
        let subtitle = entry.isRunning ? (entry.isFrontmost ? "当前前台应用" : "运行中") : "未启动"
        return PaletteRowItem(
            id: "app_\(entry.id)",
            entry: entry,
            window: nil,
            title: entry.name,
            subtitle: subtitle,
            isFrontmost: entry.isFrontmost,
            isMinimized: false,
            searchBlob: "\(entry.name) \(entry.bundleIdentifier ?? "")".lowercased()
        )
    }

    private static func makeAppElement(pid: pid_t, timeout: Float = axTimeoutSeconds) -> AXUIElement {
        let el = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(el, timeout)
        return el
    }

    private static func enumerateWindowsSync(pid: pid_t, appName: String, limit: Int, timeout: Float = axTimeoutSeconds) -> [AppWindowItem] {
        let appElement = makeAppElement(pid: pid, timeout: timeout)
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let axWindows = windowsRef as? [AXUIElement],
              !axWindows.isEmpty else {
            return []
        }

        var items: [AppWindowItem] = []
        for (rawIdx, win) in axWindows.enumerated() {
            AXUIElementSetMessagingTimeout(win, axTimeoutSeconds)

            var subroleRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(win, kAXSubroleAttribute as CFString, &subroleRef) == .success,
               let subrole = subroleRef as? String,
               subrole != kAXStandardWindowSubrole as String && subrole != kAXDialogSubrole as String {
                continue
            }

            var sizeRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(win, kAXSizeAttribute as CFString, &sizeRef) == .success,
               let axVal = sizeRef, CFGetTypeID(axVal) == AXValueGetTypeID() {
                var size = CGSize.zero
                if AXValueGetValue(axVal as! AXValue, .cgSize, &size), (size.width < 80 || size.height < 60) {
                    continue
                }
            }

            var titleRef: CFTypeRef?
            let rawTitle: String = {
                if AXUIElementCopyAttributeValue(win, kAXTitleAttribute as CFString, &titleRef) == .success,
                   let str = titleRef as? String {
                    return str.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                return ""
            }()

            var minRef: CFTypeRef?
            let isMinimized: Bool = {
                if AXUIElementCopyAttributeValue(win, kAXMinimizedAttribute as CFString, &minRef) == .success,
                   let num = minRef as? NSNumber {
                    return num.boolValue
                }
                return false
            }()

            var mainRef: CFTypeRef?
            let isMain: Bool = {
                if AXUIElementCopyAttributeValue(win, kAXMainAttribute as CFString, &mainRef) == .success,
                   let num = mainRef as? NSNumber {
                    return num.boolValue
                }
                return false
            }()

            let displayTitle = rawTitle.isEmpty ? "\(appName) 窗口 \(items.count + 1)" : rawTitle
            let key = "\(items.count + 1)"
            items.append(AppWindowItem(
                id: "\(pid)_\(rawIdx)_\(items.count)",
                pid: pid,
                windowIndex: rawIdx,
                title: displayTitle,
                isMinimized: isMinimized,
                isMain: isMain,
                shortcutKey: key
            ))
            if items.count >= limit { break }
        }

        return items
    }

    @discardableResult
    static func activateWindow(_ item: AppWindowItem, entry: ResolvedAppEntry) -> String {
        guard let app = runningApplication(for: entry) else {
            return activateOrToggle(entry: entry, frontmostAction: .doNothing)
        }

        if app.isHidden {
            app.unhide()
        }
        if #available(macOS 14.0, *) {
            app.activate()
        } else {
            app.activate(options: [.activateIgnoringOtherApps])
        }

        if isAccessibilityTrusted(prompt: false) {
            let pid = item.pid
            let winIdx = item.windowIndex
            let wasMin = item.isMinimized
            axQueue.async {
                let appElement = makeAppElement(pid: pid)
                var windowsRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
                   let axWindows = windowsRef as? [AXUIElement],
                   axWindows.indices.contains(winIdx) {
                    let targetWin = axWindows[winIdx]
                    AXUIElementSetMessagingTimeout(targetWin, axTimeoutSeconds)
                    if wasMin {
                        _ = AXUIElementSetAttributeValue(targetWin, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                    }
                    _ = AXUIElementSetAttributeValue(targetWin, kAXMainAttribute as CFString, kCFBooleanTrue)
                    _ = AXUIElementSetAttributeValue(targetWin, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                    _ = AXUIElementPerformAction(targetWin, kAXRaiseAction as CFString)
                }
            }
        }

        return "已切换至 \(item.title)"
    }

    // MARK: - Accessibility Window Helpers (Run on axQueue with Timeout)

    private static func minimizeFrontWindow(pid: pid_t) -> Bool {
        guard isAccessibilityTrusted(prompt: false) else { return false }
        let appElement = makeAppElement(pid: pid)

        var windowRef: CFTypeRef?
        let gotFocused = AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &windowRef)
        if gotFocused != .success || windowRef == nil {
            _ = AXUIElementCopyAttributeValue(appElement, kAXMainWindowAttribute as CFString, &windowRef)
        }
        guard let winObj = windowRef, CFGetTypeID(winObj) == AXUIElementGetTypeID() else { return false }
        let win = winObj as! AXUIElement
        AXUIElementSetMessagingTimeout(win, axTimeoutSeconds)

        let err = AXUIElementSetAttributeValue(win, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
        return err == .success
    }

    private static func unminimizeIfAllMinimized(pid: pid_t) -> Bool {
        guard isAccessibilityTrusted(prompt: false) else { return false }
        let appElement = makeAppElement(pid: pid)
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement],
              !windows.isEmpty else {
            return false
        }

        var minimizedWindows: [AXUIElement] = []
        var visibleCount = 0

        for win in windows {
            AXUIElementSetMessagingTimeout(win, axTimeoutSeconds)
            var minRef: CFTypeRef?
            let isMin: Bool = {
                if AXUIElementCopyAttributeValue(win, kAXMinimizedAttribute as CFString, &minRef) == .success,
                   let num = minRef as? NSNumber {
                    return num.boolValue
                }
                return false
            }()
            if isMin {
                minimizedWindows.append(win)
            } else {
                visibleCount += 1
            }
        }

        if visibleCount == 0, let firstMin = minimizedWindows.first {
            let err = AXUIElementSetAttributeValue(firstMin, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            if err == .success {
                _ = AXUIElementPerformAction(firstMin, kAXRaiseAction as CFString)
                return true
            }
        }
        return false
    }

    private static func hasAnyVisibleWindow(pid: pid_t) -> Bool {
        guard isAccessibilityTrusted(prompt: false) else { return true }
        let appElement = makeAppElement(pid: pid)
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement] else {
            return false
        }
        return !windows.isEmpty
    }

    // MARK: - App Picker Dialog

    static func pickApplications(multiple: Bool = true) -> [AppItemRef] {
        let panel = NSOpenPanel()
        panel.title = "选择应用程序"
        panel.prompt = "添加"
        panel.allowsMultipleSelection = multiple
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.treatsFilePackagesAsDirectories = false
        panel.allowedContentTypes = [.applicationBundle, .application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")

        guard panel.runModal() == .OK else { return [] }
        return panel.urls.compactMap { url in
            let path = url.path
            let bundle = Bundle(url: url)
            let name = FileManager.default.displayName(atPath: path)
            let cleanName = name.hasSuffix(".app") ? String(name.dropLast(4)) : name
            return AppItemRef(
                name: cleanName,
                path: path,
                bundleIdentifier: bundle?.bundleIdentifier
            )
        }
    }
}

// MARK: - Custom Crisp Retina Vector Menu Bar Icon

enum MenuBarIconFactory {
    static func makeTemplateImage(isPaused: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: false) { _ in
            let strokeColor = NSColor.black
            strokeColor.setStroke()
            strokeColor.setFill()

            let barRect = NSRect(x: 1.0, y: 3.5, width: 16.0, height: 10.5)
            let barPath = NSBezierPath(roundedRect: barRect, xRadius: 3.6, yRadius: 3.6)
            barPath.lineWidth = 1.35
            barPath.stroke()

            let tileSize: CGFloat = 3.2
            let tileY: CGFloat = 7.15
            let xs: [CGFloat] = [3.1, 7.4, 11.7]
            for (idx, x) in xs.enumerated() {
                let tileRect = NSRect(x: x, y: tileY, width: tileSize, height: tileSize)
                let tilePath = NSBezierPath(roundedRect: tileRect, xRadius: 0.9, yRadius: 0.9)
                if idx == 0 {
                    tilePath.fill()
                } else {
                    tilePath.lineWidth = 1.15
                    tilePath.stroke()
                }
            }

            NSBezierPath(ovalIn: NSRect(x: 6.2, y: 1.1, width: 1.8, height: 1.8)).fill()
            NSBezierPath(ovalIn: NSRect(x: 10.0, y: 1.1, width: 1.8, height: 1.8)).fill()

            if isPaused {
                let slash = NSBezierPath()
                slash.move(to: NSPoint(x: 2.5, y: 2.0))
                slash.line(to: NSPoint(x: 15.5, y: 15.5))
                slash.lineWidth = 1.6
                slash.lineCapStyle = .round
                slash.stroke()
            }

            return true
        }
        img.isTemplate = true
        return img
    }
}
