import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, TriggerEngineDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()

    private let store = SettingsStore.shared
    private let nav = SettingsNavigationState.shared
    private let overlay = OverlayPanelController.shared
    private let palette = PalettePanelController.shared
    private let engine = TriggerEngine.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupStandardMainMenu()

        engine.delegate = self

        // Start event tap automatically whenever accessibility permission is granted
        store.$accessibilityGranted
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] granted in
                guard let self = self else { return }
                if granted {
                    _ = self.engine.start()
                } else {
                    self.engine.stop()
                }
                self.updateStatusBarIcon()
            }
            .store(in: &cancellables)

        store.$isTemporarilyPaused
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateStatusBarIcon()
            }
            .store(in: &cancellables)

        if store.config.showMenuBarIcon {
            setupStatusItem()
        }

        if store.accessibilityGranted {
            _ = engine.start()
        }

        // Pre-warm all HUD panels offscreen so the very first trigger has 0ms cold-start hitch
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.overlay.prewarmPanels()
            self?.palette.prewarmPanel()
        }

        // Open Settings window on launch so user can verify permissions, triggers, and preview immediately
        openSettingsWindow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettingsWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine.stop()
        store.saveConfigNow()
        store.saveUsageNow()
    }

    // MARK: - Standard Hidden Main Menu (Enables ⌘W, ⌘Q, ⌘C/⌘V/⌘A in Settings Window)

    private func setupStandardMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "退出 瞬切 KeyDeck", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }

    // MARK: - Menu Bar Status Item

    private func setupStatusItem() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        updateStatusBarIcon()
    }

    private func removeStatusItem() {
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    func setMenuBarVisible(_ visible: Bool) {
        if visible {
            setupStatusItem()
        } else {
            removeStatusItem()
        }
    }

    private func updateStatusBarIcon() {
        guard let button = statusItem?.button else { return }
        button.image = MenuBarIconFactory.makeTemplateImage(isPaused: store.isTemporarilyPaused)
        button.imagePosition = .imageOnly
        button.toolTip = store.isTemporarilyPaused ? "瞬切 KeyDeck（已暂停）" : "瞬切 KeyDeck"
    }

    // MARK: - Dynamic NSMenu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        // Status line
        let statusText: String
        if !store.accessibilityGranted {
            statusText = "状态：等待辅助功能权限"
        } else if store.isTemporarilyPaused {
            statusText = "状态：已临时暂停"
        } else if store.isSecureInputActive {
            statusText = "状态：系统安全输入模式（暂停监听）"
        } else if store.isEventTapRunning {
            statusText = "运行中 · \(store.activeTriggerSummary)"
        } else {
            statusText = "状态：未启动监听"
        }
        let statusEntry = NSMenuItem(title: statusText, action: nil, keyEquivalent: "")
        statusEntry.isEnabled = false
        menu.addItem(statusEntry)

        menu.addItem(.separator())

        // Show HUD actions
        let showBarItem = NSMenuItem(title: "呼出切换条", action: #selector(menuPreviewBar), keyEquivalent: "")
        showBarItem.target = self
        menu.addItem(showBarItem)

        if store.isRingEnabled {
            let showRingItem = NSMenuItem(title: "呼出环形轮盘", action: #selector(menuPreviewRing), keyEquivalent: "")
            showRingItem.target = self
            menu.addItem(showRingItem)
        }

        let showPaletteItem = NSMenuItem(title: "呼出窗口竖条", action: #selector(menuPreviewPalette), keyEquivalent: "")
        showPaletteItem.target = self
        menu.addItem(showPaletteItem)

        // Active Profile Submenu
        let profileMenu = NSMenu()
        for profile in store.config.profiles {
            let pItem = NSMenuItem(title: profile.name, action: #selector(menuSelectProfile(_:)), keyEquivalent: "")
            pItem.target = self
            pItem.representedObject = profile.id
            pItem.state = (profile.id == store.config.activeProfileID) ? .on : .off
            profileMenu.addItem(pItem)
        }
        let profileRoot = NSMenuItem(title: "当前模式（\(store.activeProfile.name)）", action: nil, keyEquivalent: "")
        profileRoot.submenu = profileMenu
        menu.addItem(profileRoot)

        // Shortcut Layout Quick Switch Submenu
        let layoutMenu = NSMenu()
        for style in ShortcutLayoutStyle.allCases {
            let lItem = NSMenuItem(title: style.displayName, action: #selector(menuSelectShortcutLayout(_:)), keyEquivalent: "")
            lItem.target = self
            lItem.representedObject = style.rawValue
            lItem.state = (store.activeProfile.shortcutLayout == style) ? .on : .off
            layoutMenu.addItem(lItem)
        }
        let layoutRoot = NSMenuItem(title: "按键排布（\(store.activeProfile.shortcutLayout.shortName)）", action: nil, keyEquivalent: "")
        layoutRoot.submenu = layoutMenu
        menu.addItem(layoutRoot)

        menu.addItem(.separator())

        // Pause / Resume + Manual Tap Reconnect
        let pauseTitle = store.isTemporarilyPaused ? "恢复瞬切 KeyDeck" : "暂停瞬切 KeyDeck"
        let pauseItem = NSMenuItem(title: pauseTitle, action: #selector(menuTogglePause), keyEquivalent: "")
        pauseItem.target = self
        menu.addItem(pauseItem)

        if store.accessibilityGranted {
            let reconnectItem = NSMenuItem(title: "重连快捷键监听", action: #selector(menuReconnectEventTap), keyEquivalent: "")
            reconnectItem.target = self
            menu.addItem(reconnectItem)
        }

        if !store.accessibilityGranted {
            let authItem = NSMenuItem(title: "授予辅助功能权限…", action: #selector(menuRequestPermission), keyEquivalent: "")
            authItem.target = self
            menu.addItem(authItem)
        }

        menu.addItem(.separator())

        let prefsItem = NSMenuItem(title: "偏好设置…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        prefsItem.target = self
        menu.addItem(prefsItem)

        let quitItem = NSMenuItem(title: "退出 瞬切 KeyDeck", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func menuPreviewBar() {
        previewOverlay(.bar)
    }

    @objc private func menuPreviewRing() {
        previewOverlay(.ring)
    }

    @objc private func menuPreviewPalette() {
        previewOverlay(.palette)
    }

    @objc private func menuSelectProfile(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        store.config.activeProfileID = id
    }

    @objc private func menuSelectShortcutLayout(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let style = ShortcutLayoutStyle(rawValue: raw),
              let idx = store.config.profiles.firstIndex(where: { $0.id == store.config.activeProfileID }) else { return }
        store.config.profiles[idx].shortcutLayout = style
    }

    @objc private func menuTogglePause() {
        store.isTemporarilyPaused.toggle()
        if store.isTemporarilyPaused {
            engine.resetSessionState()
            overlay.hide(switchHoveredIfEnabled: false)
        }
        if store.config.showToastFeedback {
            overlay.showToast(store.isTemporarilyPaused ? "瞬切 KeyDeck 已暂停" : "瞬切 KeyDeck 已恢复")
        }
    }

    @objc private func menuReconnectEventTap() {
        let ok = engine.restartEventTap()
        if store.config.showToastFeedback {
            overlay.showToast(ok ? "快捷键监听已重新连接" : "重连失败，请检查辅助功能权限")
        }
    }

    @objc private func menuRequestPermission() {
        store.requestAccessibilityPermission()
        AppActivator.openAccessibilitySettings()
    }

    @objc private func menuOpenSettings() {
        openSettingsWindow()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }

    // MARK: - Settings Window

    func openSettingsWindow() {
        if let win = settingsWindow {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "瞬切 KeyDeck — \(nav.selectedTab.rawValue)"
        win.isReleasedWhenClosed = false
        win.minSize = NSSize(width: 660, height: 560)
        win.setFrameAutosaveName("KeyDeckSettingsWindow")
        if !win.setFrameUsingName("KeyDeckSettingsWindow") {
            win.center()
        }

        let rootView = SettingsWindowView(
            store: store,
            nav: nav,
            window: win,
            onPreviewOverlay: { [weak self] presentation in
                self?.previewOverlay(presentation)
            },
            onMenuBarVisibilityChanged: { [weak self] visible in
                self?.setMenuBarVisible(visible)
            }
        )
        win.contentView = NSHostingView(rootView: rootView)
        settingsWindow = win

        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func previewOverlay(_ presentation: SwitcherPresentation = .bar) {
        if presentation == .palette {
            overlay.hide(switchHoveredIfEnabled: false)
            let profile = store.profile(for: store.config.paletteTargetProfileID)
            palette.toggle(profile: profile, triggerLabel: "手动呼出")
            return
        }
        if palette.isVisible {
            palette.hide(restorePreviousApp: false)
        }
        if overlay.isVisible && overlay.currentPresentation == presentation {
            engine.resetSessionState()
            overlay.hide(switchHoveredIfEnabled: false)
        } else {
            engine.notifyManualToggleShow(profile: store.activeProfile, presentation: presentation)
        }
    }

    // MARK: - TriggerEngineDelegate (Async HUD Presentation Keeps CGEventTap Return Time < 0.1ms!)

    func triggerEngineDidRequestShow(profile: AppProfile, trigger: TriggerBinding, isHoldMode: Bool, silentHUD: Bool) {
        if silentHUD {
            overlay.show(profile: profile, trigger: trigger, isHoldMode: isHoldMode, silentHUD: true)
        } else {
            overlay.markShowPending()
            DispatchQueue.main.async { [weak self] in
                self?.overlay.show(profile: profile, trigger: trigger, isHoldMode: isHoldMode, silentHUD: false)
            }
        }
    }

    func triggerEngineDidRequestHide(switchHoveredIfEnabled: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.overlay.hide(switchHoveredIfEnabled: switchHoveredIfEnabled)
        }
    }

    func triggerEngineDidSelectShortcutKey(_ key: String, triggerLabel: String) -> Bool {
        overlay.triggerShortcutKey(key, triggerLabel: triggerLabel)
    }

    func triggerEngineDidUpdatePendingPrefix(_ prefix: String, countdownSeconds: Double) {
        overlay.updatePendingPrefix(prefix, countdownSeconds: countdownSeconds)
    }

    func triggerEngineHasShortcutKey(_ key: String) -> Bool {
        overlay.hasShortcutKey(key)
    }

    func triggerEngineHasLongerShortcutPrefix(_ prefix: String) -> Bool {
        overlay.hasLongerShortcutPrefix(prefix)
    }

    func triggerEngineHasActiveSelection() -> Bool {
        overlay.hasActiveSelection
    }

    func triggerEngineHasExpandedWindows() -> Bool {
        overlay.hasExpandedWindows
    }

    func triggerEngineDidRequestExpandWindows() -> Bool {
        overlay.expandWindowsForActiveSelection()
    }

    func triggerEngineDidRequestCollapseWindows() -> Bool {
        overlay.collapseWindows()
    }

    func triggerEngineDidRequestMoveSelection(delta: Int) {
        overlay.moveSelection(delta: delta)
    }

    func triggerEngineDidRequestActivateSelection(triggerLabel: String) -> Bool {
        overlay.activateSelectedEntry(triggerLabel: triggerLabel)
    }

    func triggerEngineDidRequestQuickAction(_ action: QuickAppAction) -> Bool {
        overlay.performQuickActionOnSelection(action)
    }

    func triggerEngineDidRequestTogglePalette(profile: AppProfile, triggerLabel: String) {
        DispatchQueue.main.async { [weak self] in
            self?.palette.toggle(profile: profile, triggerLabel: triggerLabel)
        }
    }

    func triggerEngineIsPaletteVisible() -> Bool {
        palette.isVisible
    }

    func triggerEngineDidTogglePause(isPaused: Bool) {
        updateStatusBarIcon()
        if store.config.showToastFeedback {
            overlay.showToast(isPaused ? "瞬切 KeyDeck 已暂停" : "瞬切 KeyDeck 已恢复")
        }
    }

    func triggerEngineIsOverlayVisible() -> Bool {
        overlay.isVisible
    }

    func triggerEngineOverlayFrame() -> NSRect? {
        overlay.currentFrame
    }

    func triggerEngineDidEmitTestStatus(_ message: String, isSuccess: Bool) {
        TapTestFeedbackState.shared.message = message
        TapTestFeedbackState.shared.isSuccess = isSuccess
    }
}
