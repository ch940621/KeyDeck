import AppKit
import QuartzCore
import SwiftUI

final class KeyablePalettePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class PalettePanelController: NSObject, NSWindowDelegate {
    static let shared = PalettePanelController()

    private var panel: KeyablePalettePanel?
    private var localKeyMonitor: Any?
    private var hideWorkItem: DispatchWorkItem?
    private var previousFrontApp: NSRunningApplication?
    private var activeTriggerLabel: String = "窗口竖条"
    private var activeProfileSnapshot: AppProfile?
    private var enumGeneration: UInt64 = 0

    let state = PaletteState()

    var isVisible: Bool {
        panel?.isVisible == true && state.isVisibleContent
    }

    var currentFrame: NSRect? {
        guard let p = panel, p.isVisible else { return nil }
        return p.frame
    }

    private override init() {
        super.init()
    }

    func prewarmPanel() {
        _ = ensurePanel()
    }

    private func targetScreen() -> NSScreen? {
        let option = SettingsStore.shared.config.displayScreen
        switch option {
        case .primary:
            return NSScreen.screens.first ?? NSScreen.main
        case .active:
            let mouseLoc = NSEvent.mouseLocation
            if let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) }) {
                return screen
            }
            return NSScreen.main ?? NSScreen.screens.first
        }
    }

    private func ensurePanel() -> KeyablePalettePanel {
        if let existing = panel { return existing }
        let p = KeyablePalettePanel(
            contentRect: NSRect(x: 0, y: 0, width: 604, height: 480),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .screenSaver
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.hidesOnDeactivate = false
        p.isMovableByWindowBackground = false
        p.animationBehavior = .none
        p.delegate = self

        let hosting = NSHostingView(rootView: WindowPaletteView(
            state: state,
            onSelectRow: { [weak self] row in
                self?.activateRow(row)
            },
            onQuickAction: { [weak self] action, row in
                self?.performQuickAction(action, row: row)
            },
            onDismiss: { [weak self] in
                self?.hide(restorePreviousApp: true)
            }
        ))
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        p.contentView = hosting
        panel = p
        return p
    }

    // MARK: - Show / Toggle

    func toggle(profile: AppProfile, triggerLabel: String) {
        if isVisible {
            hide(restorePreviousApp: true)
        } else {
            show(profile: profile, triggerLabel: triggerLabel)
        }
    }

    func show(profile: AppProfile, triggerLabel: String) {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        enumGeneration &+= 1

        // Dismiss Bar/Ring if open so only one switcher HUD is ever active
        OverlayPanelController.shared.hide(switchHoveredIfEnabled: false)

        let store = SettingsStore.shared
        let appearance = store.config.appearance
        guard let screen = targetScreen() else { return }
        let visibleFrame = screen.visibleFrame

        // Capture previous frontmost app (if not ourselves) for clean Esc cancellation
        if let front = NSWorkspace.shared.frontmostApplication,
           front.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousFrontApp = front
        }

        activeProfileSnapshot = profile
        activeTriggerLabel = triggerLabel.isEmpty ? "窗口竖条" : "窗口竖条 · \(triggerLabel)"

        // Frame 0 (0ms!): immediately display MRU apps so popup is instant with zero IPC wait!
        let entries = store.resolveEntries(for: profile)
        let initialRows = entries.map { AppActivator.makeAppOnlyPaletteRow($0) }

        state.prepareForShow(
            initialRows: initialRows,
            appearance: appearance,
            quickActionsEnabled: store.config.enableQuickActions,
            isLoadingWindows: appearance.paletteShowIndividualWindows
        )

        let p = ensurePanel()
        let panelWidth = CGFloat(appearance.paletteWidth) + 44
        let maxListH = CGFloat(appearance.paletteMaxVisibleRows) * 48 + 12
        let panelHeight = 52 + maxListH + 30 + 44

        let originX = round(visibleFrame.midX - panelWidth / 2)
        // Positioned slightly above vertical center (classic Spotlight / Raycast sweet spot!)
        let originY = round(visibleFrame.midY - panelHeight / 2 + visibleFrame.height * 0.06)
        let clampedY = max(visibleFrame.minY + 20, min(originY, visibleFrame.maxY - panelHeight - 20))

        p.setFrame(NSRect(x: originX, y: clampedY, width: panelWidth, height: panelHeight), display: false)
        p.alphaValue = 0.0
        state.isVisibleContent = false

        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)

        let duration: TimeInterval = appearance.enableSpringAnimation ? 0.15 : 0.08
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            p.animator().alphaValue = 1.0
        }
        DispatchQueue.main.async { [weak self] in
            self?.state.isVisibleContent = true
        }

        installLocalKeyMonitor()

        // Async background enrichment: pull every individual window (including minimized & multi-window) on axQueue!
        if appearance.paletteShowIndividualWindows {
            let ticket = enumGeneration
            AppActivator.enumerateAllPaletteRowsAsync(
                entries: entries,
                includeIndividualWindows: true
            ) { [weak self] enriched in
                guard let self = self, self.enumGeneration == ticket, self.isVisible else { return }
                self.state.updateEnrichedRows(enriched)
            }
        }
    }

    // MARK: - Hide

    func hide(restorePreviousApp: Bool) {
        removeLocalKeyMonitor()
        enumGeneration &+= 1
        TriggerEngine.shared.resetSessionState()

        guard let p = panel, p.isVisible else {
            state.isVisibleContent = false
            return
        }

        state.isVisibleContent = false
        hideWorkItem?.cancel()

        let duration: TimeInterval = state.appearance.enableSpringAnimation ? 0.10 : 0.05
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            p.animator().alphaValue = 0.0
        }

        let restoreTarget = restorePreviousApp ? previousFrontApp : nil
        previousFrontApp = nil

        let work = DispatchWorkItem { [weak self] in
            guard let self = self, !self.state.isVisibleContent else { return }
            self.panel?.orderOut(nil)
            self.panel?.alphaValue = 1.0
            if let prev = restoreTarget {
                if #available(macOS 14.0, *) {
                    prev.activate()
                } else {
                    prev.activate(options: [.activateIgnoringOtherApps])
                }
            }
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.015, execute: work)
    }

    // MARK: - NSWindowDelegate (Click Outside Auto-Dismisses!)

    func windowDidResignKey(_ notification: Notification) {
        if isVisible {
            hide(restorePreviousApp: false)
        }
    }

    // MARK: - Local Keyboard Shortcuts While Palette Is Key (⌘1–9, ⌃N/⌃P, Quick Actions)

    private func installLocalKeyMonitor() {
        removeLocalKeyMonitor()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.isVisible else { return event }
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])

            // ⌘1 .. ⌘9 -> instant jump to visible row 1..9!
            if mods == .command, let chars = event.charactersIgnoringModifiers, let digit = Int(chars), digit >= 1, digit <= 9 {
                let idx = digit - 1
                if self.state.filteredRows.indices.contains(idx) {
                    self.activateRow(self.state.filteredRows[idx])
                    return nil
                }
            }

            // ⌃N / ⌃P -> Emacs/Vim style down/up navigation
            if mods == .control, let ch = event.charactersIgnoringModifiers?.lowercased() {
                if ch == "n" {
                    self.state.moveSelection(delta: 1)
                    return nil
                }
                if ch == "p" {
                    self.state.moveSelection(delta: -1)
                    return nil
                }
            }

            // Opt-in quick actions inside palette: ⇧⌘Q quit, ⇧⌘H hide, ⇧⌘M minimize
            if SettingsStore.shared.config.enableQuickActions && mods == [.command, .shift],
               let ch = event.charactersIgnoringModifiers?.uppercased(),
               let row = self.state.selectedRow {
                if ch == "Q" {
                    self.performQuickAction(.quit, row: row)
                    return nil
                }
                if ch == "H" {
                    self.performQuickAction(.hide, row: row)
                    return nil
                }
                if ch == "M" {
                    self.performQuickAction(.minimize, row: row)
                    return nil
                }
            }

            return event
        }
    }

    private func removeLocalKeyMonitor() {
        if let mon = localKeyMonitor {
            NSEvent.removeMonitor(mon)
            localKeyMonitor = nil
        }
    }

    // MARK: - Actions

    private func activateRow(_ row: PaletteRowItem) {
        hide(restorePreviousApp: false)
        let store = SettingsStore.shared
        let feedback: String
        if let win = row.window {
            feedback = AppActivator.activateWindow(win, entry: row.entry)
        } else {
            feedback = AppActivator.activateOrToggle(
                entry: row.entry,
                frontmostAction: store.config.frontmostAction
            )
        }
        store.recordSwitch(to: row.entry, triggerLabel: activeTriggerLabel)
        if store.config.showToastFeedback && (feedback.hasPrefix("已隐藏") || feedback.hasPrefix("已最小化")) {
            OverlayPanelController.shared.showToast(feedback)
        }
    }

    private func performQuickAction(_ action: QuickAppAction, row: PaletteRowItem) {
        let feedback = AppActivator.performQuickAction(action, entry: row.entry)
        if SettingsStore.shared.config.showToastFeedback {
            OverlayPanelController.shared.showToast(feedback)
        }
        if action == .quit, let profile = activeProfileSnapshot {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self = self, self.isVisible else { return }
                let entries = SettingsStore.shared.resolveEntries(for: profile)
                AppActivator.enumerateAllPaletteRowsAsync(
                    entries: entries,
                    includeIndividualWindows: self.state.appearance.paletteShowIndividualWindows
                ) { [weak self] refreshed in
                    guard let self = self, self.isVisible else { return }
                    self.state.updateEnrichedRows(refreshed)
                }
            }
        }
    }
}
