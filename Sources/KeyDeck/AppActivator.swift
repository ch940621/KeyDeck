import AppKit
import ApplicationServices

enum AppActivator {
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
    @discardableResult
    static func activateOrToggle(entry: ResolvedAppEntry, frontmostAction: FrontmostAppAction) -> String {
        let runningApps = NSWorkspace.shared.runningApplications
        let matchingApp: NSRunningApplication? = {
            if let bid = entry.bundleIdentifier,
               let match = runningApps.first(where: { $0.bundleIdentifier == bid }) {
                return match
            }
            return runningApps.first(where: { $0.bundleURL?.path == entry.path })
        }()

        if let app = matchingApp {
            let isFront = (NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier)

            if isFront {
                switch frontmostAction {
                case .hideApp:
                    app.hide()
                    return "已隐藏 \(entry.name)"

                case .minimizeWindow:
                    if minimizeFrontWindow(pid: app.processIdentifier) {
                        return "已最小化 \(entry.name)"
                    } else {
                        // Fallback to hiding if the frontmost app has no minimizable window
                        app.hide()
                        return "已隐藏 \(entry.name)"
                    }

                case .doNothing:
                    return entry.name
                }
            }

            // Not frontmost → wake it completely (unhide + unminimize if all windows minimized + activate)
            if app.isHidden {
                app.unhide()
            }

            let unminimized = unminimizeIfAllMinimized(pid: app.processIdentifier)

            if #available(macOS 14.0, *) {
                app.activate()
            } else {
                app.activate(options: [.activateIgnoringOtherApps])
            }

            // If no visible window was found (e.g. closed Finder/browser window), send a standard reopen
            if !unminimized && !hasAnyVisibleWindow(pid: app.processIdentifier) {
                let url = URL(fileURLWithPath: entry.path)
                if FileManager.default.fileExists(atPath: entry.path) {
                    let cfg = NSWorkspace.OpenConfiguration()
                    cfg.activates = true
                    cfg.addsToRecentItems = false
                    NSWorkspace.shared.openApplication(at: url, configuration: cfg, completionHandler: nil)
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
            if minimizeFrontWindow(pid: app.processIdentifier) {
                return "已最小化 \(entry.name)"
            }
            app.hide()
            return "已隐藏 \(entry.name)"
        }
    }

    // MARK: - Same-App Multi-Window Enumeration & Direct Window Activation

    static func enumerateWindows(for entry: ResolvedAppEntry, limit: Int = 6) -> [AppWindowItem] {
        guard isAccessibilityTrusted(prompt: false),
              let app = runningApplication(for: entry) else {
            return []
        }

        let pid = app.processIdentifier
        let appElement = AXUIElementCreateApplication(pid)
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let axWindows = windowsRef as? [AXUIElement],
              !axWindows.isEmpty else {
            return []
        }

        var items: [AppWindowItem] = []
        for (rawIdx, win) in axWindows.enumerated() {
            // Skip non-standard tiny helper popovers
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

            let displayTitle = rawTitle.isEmpty ? "\(entry.name) 窗口 \(items.count + 1)" : rawTitle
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

        if isAccessibilityTrusted(prompt: false) {
            let appElement = AXUIElementCreateApplication(item.pid)
            var windowsRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
               let axWindows = windowsRef as? [AXUIElement],
               axWindows.indices.contains(item.windowIndex) {
                let targetWin = axWindows[item.windowIndex]
                if item.isMinimized {
                    _ = AXUIElementSetAttributeValue(targetWin, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                }
                _ = AXUIElementSetAttributeValue(targetWin, kAXMainAttribute as CFString, kCFBooleanTrue)
                _ = AXUIElementSetAttributeValue(targetWin, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                _ = AXUIElementPerformAction(targetWin, kAXRaiseAction as CFString)
            }
        }

        if #available(macOS 14.0, *) {
            app.activate()
        } else {
            app.activate(options: [.activateIgnoringOtherApps])
        }

        return "已切换至 \(item.title)"
    }

    // MARK: - Accessibility Window Helpers (Minimize / Unminimize)

    private static func minimizeFrontWindow(pid: pid_t) -> Bool {
        guard isAccessibilityTrusted(prompt: false) else { return false }
        let appElement = AXUIElementCreateApplication(pid)

        var windowRef: CFTypeRef?
        let gotFocused = AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &windowRef)
        if gotFocused != .success || windowRef == nil {
            _ = AXUIElementCopyAttributeValue(appElement, kAXMainWindowAttribute as CFString, &windowRef)
        }
        guard let winObj = windowRef, CFGetTypeID(winObj) == AXUIElementGetTypeID() else { return false }
        let win = winObj as! AXUIElement

        let err = AXUIElementSetAttributeValue(win, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
        return err == .success
    }

    private static func unminimizeIfAllMinimized(pid: pid_t) -> Bool {
        guard isAccessibilityTrusted(prompt: false) else { return false }
        let appElement = AXUIElementCreateApplication(pid)
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement],
              !windows.isEmpty else {
            return false
        }

        var minimizedWindows: [AXUIElement] = []
        var visibleCount = 0

        for win in windows {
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
        let appElement = AXUIElementCreateApplication(pid)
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
    /// Renders an 18×18pt crisp vector template icon (rounded dock bar with 3 tiny app tiles + keycap accent).
    static func makeTemplateImage(isPaused: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: false) { rect in
            let strokeColor = NSColor.black
            strokeColor.setStroke()
            strokeColor.setFill()

            // Outer sleek switcher pill frame
            let barRect = NSRect(x: 1.0, y: 3.5, width: 16.0, height: 10.5)
            let barPath = NSBezierPath(roundedRect: barRect, xRadius: 3.6, yRadius: 3.6)
            barPath.lineWidth = 1.35
            barPath.stroke()

            // 3 harmonious rounded app tiles inside
            let tileSize: CGFloat = 3.2
            let tileY: CGFloat = 7.15
            let xs: [CGFloat] = [3.1, 7.4, 11.7]
            for (idx, x) in xs.enumerated() {
                let tileRect = NSRect(x: x, y: tileY, width: tileSize, height: tileSize)
                let tilePath = NSBezierPath(roundedRect: tileRect, xRadius: 0.9, yRadius: 0.9)
                if idx == 0 {
                    // Highlighted first tile (filled)
                    tilePath.fill()
                } else {
                    tilePath.lineWidth = 1.15
                    tilePath.stroke()
                }
            }

            // Tiny double-tap indicator dots underneath the pill
            NSBezierPath(ovalIn: NSRect(x: 6.2, y: 1.1, width: 1.8, height: 1.8)).fill()
            NSBezierPath(ovalIn: NSRect(x: 10.0, y: 1.1, width: 1.8, height: 1.8)).fill()

            // Subtle diagonal pause slash when temporarily paused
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
