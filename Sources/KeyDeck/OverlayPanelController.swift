import AppKit
import QuartzCore
import SwiftUI

final class NonActivatingOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class OverlayPanelController {
    static let shared = OverlayPanelController()

    private var barPanel: NonActivatingOverlayPanel?
    private var ringPanel: NonActivatingOverlayPanel?
    private var toastPanel: NonActivatingOverlayPanel?
    private var toastHideWorkItem: DispatchWorkItem?
    private var hideOrderOutWorkItem: DispatchWorkItem?
    private var windowExpandDwellWorkItem: DispatchWorkItem?

    private var ringPointerTimer: Timer?
    private var ringOpenPointer: NSPoint = .zero
    private var ringPointerEngaged: Bool = false
    private var activeRingLayout: RingGeometry.Layout?
    private var activeRingSlots: [RingGeometry.Slot] = []
    private var activeProfileSnapshot: AppProfile?
    private var isHoldSession: Bool = false
    private var windowEnumGeneration: UInt64 = 0

    private let state = OverlayState()
    private var activePresentation: SwitcherPresentation = .bar
    private var activeTriggerLabel: String = ""
    private var isShowPending: Bool = false

    var currentPresentation: SwitcherPresentation {
        activePresentation
    }

    var isVisible: Bool {
        isShowPending || (activePanel?.isVisible == true && state.isVisibleContent)
    }

    func markShowPending() {
        isShowPending = true
    }

    var currentFrame: NSRect? {
        guard let p = activePanel, p.isVisible else { return nil }
        return p.frame
    }

    var hasActiveSelection: Bool {
        state.activeEntry != nil
    }

    var hasExpandedWindows: Bool {
        state.expandedAppIndex != nil && state.expandedWindows.count >= 2
    }

    private var activePanel: NonActivatingOverlayPanel? {
        activePresentation == .ring ? ringPanel : barPanel
    }

    private init() {}

    /// Pre-creates both borderless SwiftUI panels offscreen shortly after launch so the very first trigger has 0ms cold-start hitch.
    func prewarmPanels() {
        _ = ensureBarPanel()
        _ = ensureRingPanel()
    }

    // MARK: - Target Screen Selection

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

    private func ensureBarPanel() -> NonActivatingOverlayPanel {
        if let existing = barPanel { return existing }
        let p = makePanel(initialRect: NSRect(x: 0, y: 0, width: 480, height: 150))
        let hosting = NSHostingView(rootView: AppBarView(
            state: state,
            onSelectEntry: { [weak self] entry in
                self?.activate(entry: entry, triggerLabel: self?.activeTriggerLabel ?? "点击")
                TriggerEngine.shared.resetSessionState()
                self?.hide(switchHoveredIfEnabled: false)
            },
            onSelectWindow: { [weak self] win, entry in
                self?.activateWindow(win, entry: entry, triggerLabel: self?.activeTriggerLabel ?? "点击")
                TriggerEngine.shared.resetSessionState()
                self?.hide(switchHoveredIfEnabled: false)
            },
            onHoverIndexChanged: { [weak self] idx in
                self?.scheduleWindowExpandIfNeeded(for: idx)
            },
            onQuickAction: { [weak self] action, entry in
                _ = self?.executeQuickAction(action, on: entry)
            }
        ))
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        p.contentView = hosting
        barPanel = p
        return p
    }

    private func ensureRingPanel() -> NonActivatingOverlayPanel {
        if let existing = ringPanel { return existing }
        let p = makePanel(initialRect: NSRect(x: 0, y: 0, width: 420, height: 420))
        let hosting = NSHostingView(rootView: RingHUDView(
            state: state,
            onSelectEntry: { [weak self] entry in
                self?.activate(entry: entry, triggerLabel: self?.activeTriggerLabel ?? "点击")
                TriggerEngine.shared.resetSessionState()
                self?.hide(switchHoveredIfEnabled: false)
            },
            onSelectWindow: { [weak self] win, entry in
                self?.activateWindow(win, entry: entry, triggerLabel: self?.activeTriggerLabel ?? "点击")
                TriggerEngine.shared.resetSessionState()
                self?.hide(switchHoveredIfEnabled: false)
            },
            onTapCenterDismiss: { [weak self] in
                TriggerEngine.shared.resetSessionState()
                self?.hide(switchHoveredIfEnabled: false)
            }
        ))
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        p.contentView = hosting
        ringPanel = p
        return p
    }

    private func makePanel(initialRect: NSRect) -> NonActivatingOverlayPanel {
        let p = NonActivatingOverlayPanel(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .screenSaver
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        p.ignoresMouseEvents = false
        p.hidesOnDeactivate = false
        p.acceptsMouseMovedEvents = true
        p.animationBehavior = .none
        return p
    }

    // MARK: - Show / Prepare

    func show(profile: AppProfile, trigger: TriggerBinding, isHoldMode: Bool, silentHUD: Bool) {
        isShowPending = false
        hideOrderOutWorkItem?.cancel()
        hideOrderOutWorkItem = nil
        windowExpandDwellWorkItem?.cancel()
        windowExpandDwellWorkItem = nil

        let store = SettingsStore.shared
        let entries = store.resolveEntries(for: profile)
        guard let screen = targetScreen() else { return }
        let visibleFrame = screen.visibleFrame
        let presentation = trigger.presentation

        if presentation != activePresentation {
            stopRingMouseMonitors()
            if activePresentation == .bar {
                barPanel?.orderOut(nil)
            } else {
                ringPanel?.orderOut(nil)
            }
            activePresentation = presentation
        }

        activeProfileSnapshot = profile
        isHoldSession = isHoldMode
        windowEnumGeneration &+= 1
        activeTriggerLabel = "\(presentation.displayName) · \(trigger.fullDisplayString)"
        state.prepareForShow(
            entries: entries,
            appearance: store.config.appearance,
            quickActionsEnabled: store.config.enableQuickActions,
            maxAvailableWidth: max(460, visibleFrame.width * 0.92 - 52)
        )

        guard !silentHUD else { return }

        switch presentation {
        case .bar:
            showBar(entries: entries, visibleFrame: visibleFrame)
        case .ring:
            showRing(entries: entries, visibleFrame: visibleFrame)
        case .palette:
            PalettePanelController.shared.show(profile: profile, triggerLabel: trigger.fullDisplayString)
        }
    }

    private func showBar(entries: [ResolvedAppEntry], visibleFrame: NSRect) {
        stopRingMouseMonitors()
        let p = ensureBarPanel()
        let layout = AppBarView.computeLayout(
            entryCount: entries.count,
            appearance: state.appearance,
            maxAvailableWidth: state.maxAvailableWidth
        )

        let totalWidth = max(320, (entries.isEmpty ? 320 : layout.barWidth) + 52)
        let totalHeight = (entries.isEmpty ? 84 : layout.barHeight) + 78

        let originX = round(visibleFrame.midX - totalWidth / 2)
        let originY: CGFloat
        switch state.appearance.barPosition {
        case .top:
            originY = round(visibleFrame.maxY - totalHeight - 28)
        case .center:
            originY = round(visibleFrame.midY - totalHeight / 2 - 12)
        case .bottom:
            originY = round(visibleFrame.minY + 18)
        }

        present(panel: p, frame: NSRect(x: originX, y: originY, width: totalWidth, height: totalHeight))
    }

    private func showRing(entries: [ResolvedAppEntry], visibleFrame: NSRect) {
        let p = ensureRingPanel()
        let layout = RingGeometry.computeLayout(
            count: entries.count,
            userScale: CGFloat(state.appearance.ringScale),
            singleRingLimit: state.appearance.ringSingleMaxCount
        )
        activeRingLayout = layout
        activeRingSlots = RingGeometry.slots(for: layout)

        let pointer = NSEvent.mouseLocation
        let anchor: CGPoint
        switch state.appearance.ringAnchor {
        case .cursor:
            anchor = pointer
        case .screenCenter:
            anchor = CGPoint(x: visibleFrame.midX, y: visibleFrame.midY)
        }

        let targetFrame = RingGeometry.panelFrame(
            anchor: anchor,
            visibleFrame: visibleFrame,
            canvasSize: layout.canvasSize
        )

        ringOpenPointer = pointer
        ringPointerEngaged = false

        present(panel: p, frame: targetFrame)
        startRingMouseMonitors()
    }

    private func present(panel p: NonActivatingOverlayPanel, frame targetFrame: NSRect) {
        if p.frame != targetFrame {
            p.setFrame(targetFrame, display: false)
        }

        let wasVisible = p.isVisible && state.isVisibleContent
        if !wasVisible {
            p.alphaValue = 0.0
            state.setVisibleContent(false)
            p.orderFrontRegardless()

            let duration: TimeInterval = state.appearance.enableSpringAnimation ? 0.16 : 0.08
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = duration
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                p.animator().alphaValue = 1.0
            }
            DispatchQueue.main.async { [weak self] in
                self?.state.setVisibleContent(true)
            }
        } else {
            p.alphaValue = 1.0
            p.orderFrontRegardless()
        }
    }

    // MARK: - Async Non-Blocking Multi-Window Secondary Expansion (Dwell + Keyboard ↓)

    private func scheduleWindowExpandIfNeeded(for index: Int?) {
        windowExpandDwellWorkItem?.cancel()
        windowExpandDwellWorkItem = nil
        windowEnumGeneration &+= 1

        let config = SettingsStore.shared.config
        guard config.enableMultiWindowExpand else { return }

        guard let idx = index, state.entries.indices.contains(idx) else {
            return
        }

        if state.expandedAppIndex == idx { return }

        let entry = state.entries[idx]
        guard entry.isRunning else {
            _ = collapseWindows()
            return
        }

        let ticket = windowEnumGeneration
        let delaySec = max(0.12, min(config.multiWindowHoverDelayMs / 1000.0, 1.0))
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            guard self.windowEnumGeneration == ticket,
                  self.isVisible,
                  self.state.activeIndex == idx,
                  self.state.entries.indices.contains(idx) else { return }
            let targetEntry = self.state.entries[idx]
            AppActivator.enumerateWindowsAsync(for: targetEntry, limit: 6) { [weak self] windows in
                guard let self = self,
                      self.windowEnumGeneration == ticket,
                      self.isVisible,
                      self.state.activeIndex == idx else { return }
                if windows.count >= 2 {
                    self.state.setExpandedWindows(appIndex: idx, windows: windows, selectedWindow: nil)
                } else if self.state.expandedAppIndex != nil {
                    _ = self.collapseWindows()
                }
            }
        }
        windowExpandDwellWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delaySec, execute: item)
    }

    @discardableResult
    func expandWindowsForActiveSelection() -> Bool {
        windowExpandDwellWorkItem?.cancel()
        windowExpandDwellWorkItem = nil
        windowEnumGeneration &+= 1

        guard let idx = state.activeIndex, state.entries.indices.contains(idx) else {
            return false
        }
        let ticket = windowEnumGeneration
        let targetEntry = state.entries[idx]
        AppActivator.enumerateWindowsAsync(for: targetEntry, limit: 6) { [weak self] windows in
            guard let self = self,
                  self.windowEnumGeneration == ticket,
                  self.isVisible else { return }
            if windows.count >= 2 {
                self.state.setExpandedWindows(appIndex: idx, windows: windows, selectedWindow: 0)
            }
        }
        return true
    }

    @discardableResult
    func collapseWindows() -> Bool {
        windowExpandDwellWorkItem?.cancel()
        windowExpandDwellWorkItem = nil
        windowEnumGeneration &+= 1
        let had = (state.expandedAppIndex != nil || !state.expandedWindows.isEmpty)
        if had {
            state.setExpandedWindows(appIndex: nil, windows: [], selectedWindow: nil)
        }
        return had
    }

    // MARK: - Zero-Allocation 60Hz Active-Only Radial Pointer Tracking

    private func startRingMouseMonitors() {
        stopRingMouseMonitors()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sampleRingPointerNow()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        ringPointerTimer = timer
    }

    private func stopRingMouseMonitors() {
        ringPointerTimer?.invalidate()
        ringPointerTimer = nil
    }

    private func sampleRingPointerNow() {
        guard activePresentation == .ring,
              let p = ringPanel,
              p.isVisible,
              let layout = activeRingLayout else { return }

        let screenPt = NSEvent.mouseLocation

        if !ringPointerEngaged {
            let moved = hypot(screenPt.x - ringOpenPointer.x, screenPt.y - ringOpenPointer.y)
            guard moved >= 4.0 else { return }
            ringPointerEngaged = true
        }

        let scaleX = layout.canvasSize / max(1, p.frame.width)
        let scaleY = layout.canvasSize / max(1, p.frame.height)
        let localX = (screenPt.x - p.frame.minX) * scaleX
        let localY = (p.frame.maxY - screenPt.y) * scaleY
        let canvasPoint = CGPoint(x: localX, y: localY)

        // 1. Check secondary multi-window fan FIRST when expanded!
        if let expIdx = state.expandedAppIndex,
           activeRingSlots.indices.contains(expIdx),
           state.expandedWindows.count >= 2 {
            let anchorAngle = activeRingSlots[expIdx].angle
            if let wHit = RingGeometry.windowFanHitIndex(
                at: canvasPoint,
                count: state.expandedWindows.count,
                anchorAngle: anchorAngle,
                layout: layout,
                allowOvershoot: true
            ) {
                state.setHoveredIndex(expIdx)
                state.setSelectedWindowIndex(wHit)
                state.setFlingQuitArmed(false)
                return
            } else if state.selectedWindowIndex != nil {
                state.setSelectedWindowIndex(nil)
            }
        }

        // 2. Hit-test primary/dual ring sectors
        let hit = RingGeometry.hitIndex(at: canvasPoint, layout: layout, allowOvershoot: true)
        if state.hoveredIndex != hit {
            state.setHoveredIndex(hit)
            if hit != state.expandedAppIndex {
                _ = collapseWindows()
            }
            scheduleWindowExpandIfNeeded(for: hit)
        }

        // 3. Opt-in Fling-to-Quit check
        let config = SettingsStore.shared.config
        if config.enableRingFlingToQuit &&
           isHoldSession &&
           !hasExpandedWindows,
           let hIdx = hit,
           state.entries.indices.contains(hIdx),
           state.entries[hIdx].isRunning {
            let armed = RingGeometry.isFlingQuitDistance(at: canvasPoint, layout: layout)
            state.setFlingQuitArmed(armed)
        } else if state.isFlingQuitArmed {
            state.setFlingQuitArmed(false)
        }
    }

    // MARK: - Hide

    func hide(switchHoveredIfEnabled: Bool) {
        isShowPending = false
        if activePresentation == .ring && switchHoveredIfEnabled {
            sampleRingPointerNow()
        }
        stopRingMouseMonitors()
        windowExpandDwellWorkItem?.cancel()
        windowExpandDwellWorkItem = nil
        windowEnumGeneration &+= 1

        if switchHoveredIfEnabled {
            if state.isFlingQuitArmed, let entry = state.activeEntry {
                _ = executeQuickAction(.quit, on: entry, refreshBar: false)
            } else if let win = state.activeWindow, let expEntry = state.expandedEntry {
                activateWindow(win, entry: expEntry, triggerLabel: activeTriggerLabel)
            } else if let entry = state.activeEntry {
                activate(entry: entry, triggerLabel: activeTriggerLabel)
            }
        }

        state.clearTransientOnHide()

        guard let p = activePanel, p.isVisible else {
            return
        }

        hideOrderOutWorkItem?.cancel()

        let duration: TimeInterval = state.appearance.enableSpringAnimation ? 0.11 : 0.05
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            p.animator().alphaValue = 0.0
        }

        let panelToHide = p
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, !self.state.isVisibleContent else { return }
            panelToHide.orderOut(nil)
            panelToHide.alphaValue = 1.0
        }
        hideOrderOutWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.015, execute: work)
    }

    // MARK: - Shortcut, Prefix & Quick Actions Helpers

    func updatePendingPrefix(_ prefix: String, countdownSeconds: Double) {
        state.setPendingPrefix(prefix, countdownSeconds: countdownSeconds)
    }

    func hasShortcutKey(_ key: String) -> Bool {
        let upper = key.uppercased()
        return state.entries.contains { $0.shortcutKey.uppercased() == upper }
    }

    func hasLongerShortcutPrefix(_ prefix: String) -> Bool {
        let upper = prefix.uppercased()
        return state.entries.contains { entry in
            let k = entry.shortcutKey.uppercased()
            return k.count > upper.count && k.hasPrefix(upper)
        }
    }

    @discardableResult
    func triggerShortcutKey(_ key: String, triggerLabel: String) -> Bool {
        if key.hasPrefix("WIN:"),
           let expEntry = state.expandedEntry {
            let winKey = String(key.dropFirst(4))
            if let win = state.expandedWindows.first(where: { $0.shortcutKey == winKey }) {
                activateWindow(win, entry: expEntry, triggerLabel: triggerLabel)
                return true
            }
            return false
        }

        let upper = key.uppercased()
        guard let entry = state.entries.first(where: { $0.shortcutKey.uppercased() == upper }) else {
            return false
        }
        activate(entry: entry, triggerLabel: triggerLabel)
        return true
    }

    func moveSelection(delta: Int) {
        if hasExpandedWindows, !state.expandedWindows.isEmpty {
            let count = state.expandedWindows.count
            if let cur = state.selectedWindowIndex {
                state.setSelectedWindowIndex((cur + delta + count) % count)
            } else {
                state.setSelectedWindowIndex(delta >= 0 ? 0 : (count - 1))
            }
            return
        }

        guard !state.entries.isEmpty else { return }
        if let current = state.selectedIndex ?? state.hoveredIndex {
            let next = (current + delta + state.entries.count) % state.entries.count
            state.setSelectedIndex(next)
        } else {
            state.setSelectedIndex(delta >= 0 ? 0 : (state.entries.count - 1))
        }
    }

    @discardableResult
    func activateSelectedEntry(triggerLabel: String) -> Bool {
        if let win = state.activeWindow, let expEntry = state.expandedEntry {
            activateWindow(win, entry: expEntry, triggerLabel: triggerLabel)
            return true
        }
        guard let entry = state.activeEntry else { return false }
        activate(entry: entry, triggerLabel: triggerLabel)
        return true
    }

    @discardableResult
    func performQuickActionOnSelection(_ action: QuickAppAction) -> Bool {
        guard let entry = state.activeEntry else { return false }
        return executeQuickAction(action, on: entry, refreshBar: true)
    }

    @discardableResult
    private func executeQuickAction(_ action: QuickAppAction, on entry: ResolvedAppEntry, refreshBar: Bool = true) -> Bool {
        let feedback = AppActivator.performQuickAction(action, entry: entry)
        if SettingsStore.shared.config.showToastFeedback {
            showToast(feedback)
        }
        if refreshBar && action == .quit, let profile = activeProfileSnapshot {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
                guard let self = self, self.isVisible else { return }
                self.state.setEntries(SettingsStore.shared.resolveEntries(for: profile))
                if let layout = self.activeRingLayout, self.activePresentation == .ring {
                    let newLayout = RingGeometry.computeLayout(
                        count: self.state.entries.count,
                        userScale: CGFloat(self.state.appearance.ringScale),
                        singleRingLimit: self.state.appearance.ringSingleMaxCount
                    )
                    if newLayout.count != layout.count {
                        self.activeRingLayout = newLayout
                        self.activeRingSlots = RingGeometry.slots(for: newLayout)
                    }
                }
            }
        }
        return true
    }

    private func activate(entry: ResolvedAppEntry, triggerLabel: String) {
        let store = SettingsStore.shared
        let label = triggerLabel.isEmpty ? "快捷切换" : triggerLabel
        let feedback = AppActivator.activateOrToggle(
            entry: entry,
            frontmostAction: store.config.frontmostAction
        )
        store.recordSwitch(to: entry, triggerLabel: label)
        if store.config.showToastFeedback && (feedback.hasPrefix("已隐藏") || feedback.hasPrefix("已最小化")) {
            showToast(feedback)
        }
    }

    private func activateWindow(_ win: AppWindowItem, entry: ResolvedAppEntry, triggerLabel: String) {
        let store = SettingsStore.shared
        let label = triggerLabel.isEmpty ? "窗口直达" : triggerLabel
        _ = AppActivator.activateWindow(win, entry: entry)
        store.recordSwitch(to: entry, triggerLabel: label)
    }

    // MARK: - Subtle Floating Toast

    func showToast(_ message: String) {
        toastHideWorkItem?.cancel()

        guard let screen = targetScreen() else { return }
        let visibleFrame = screen.visibleFrame

        if toastPanel == nil {
            let p = NonActivatingOverlayPanel(
                contentRect: NSRect(x: 0, y: 0, width: 260, height: 64),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.level = .screenSaver
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            p.ignoresMouseEvents = true
            toastPanel = p
        }

        guard let p = toastPanel else { return }
        let hosting = NSHostingView(rootView: ToastPillView(text: message))
        let fitting = hosting.fittingSize
        p.contentView = hosting
        let w = max(160, fitting.width)
        let h = max(56, fitting.height)
        let x = round(visibleFrame.midX - w / 2)
        let y = round(visibleFrame.maxY - h - 54)
        p.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)
        p.alphaValue = 0.0
        p.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            p.animator().alphaValue = 1.0
        }

        let hideWork = DispatchWorkItem { [weak self] in
            guard let self = self, let tp = self.toastPanel else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.18
                tp.animator().alphaValue = 0.0
            }, completionHandler: {
                tp.orderOut(nil)
            })
        }
        toastHideWorkItem = hideWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.35, execute: hideWork)
    }
}
