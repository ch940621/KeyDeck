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

    private var ringPointerTimer: Timer?
    private var ringOpenPointer: NSPoint = .zero
    private var ringPointerEngaged: Bool = false
    private var activeRingLayout: RingGeometry.Layout?

    private let state = OverlayState()
    private var activePresentation: SwitcherPresentation = .bar
    private var activeTriggerLabel: String = ""

    var currentPresentation: SwitcherPresentation {
        activePresentation
    }

    var isVisible: Bool {
        activePanel?.isVisible == true && state.isVisibleContent
    }

    var currentFrame: NSRect? {
        guard let p = activePanel, p.isVisible else { return nil }
        return p.frame
    }

    private var activePanel: NonActivatingOverlayPanel? {
        activePresentation == .ring ? ringPanel : barPanel
    }

    private init() {}

    // MARK: - Target Screen Selection

    private func targetScreen() -> NSScreen {
        let option = SettingsStore.shared.config.displayScreen
        switch option {
        case .primary:
            return NSScreen.screens.first ?? NSScreen.main!
        case .active:
            let mouseLoc = NSEvent.mouseLocation
            if let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) }) {
                return screen
            }
            return NSScreen.main ?? NSScreen.screens.first!
        }
    }

    private func ensureBarPanel() -> NonActivatingOverlayPanel {
        if let existing = barPanel { return existing }
        let p = makePanel(initialRect: NSRect(x: 0, y: 0, width: 480, height: 150))
        let hosting = NSHostingView(rootView: AppBarView(state: state) { [weak self] entry in
            self?.activate(entry: entry, triggerLabel: self?.activeTriggerLabel ?? "点击")
            TriggerEngine.shared.resetSessionState()
            self?.hide(switchHoveredIfEnabled: false)
        })
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        p.contentView = hosting
        barPanel = p
        return p
    }

    private func ensureRingPanel() -> NonActivatingOverlayPanel {
        if let existing = ringPanel { return existing }
        let p = makePanel(initialRect: NSRect(x: 0, y: 0, width: 320, height: 320))
        let hosting = NSHostingView(rootView: RingHUDView(
            state: state,
            onSelectEntry: { [weak self] entry in
                self?.activate(entry: entry, triggerLabel: self?.activeTriggerLabel ?? "点击")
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

    func show(profile: AppProfile, trigger: TriggerBinding, silentHUD: Bool) {
        hideOrderOutWorkItem?.cancel()
        hideOrderOutWorkItem = nil

        let store = SettingsStore.shared
        let entries = store.resolveEntries(for: profile)
        let screen = targetScreen()
        let visibleFrame = screen.visibleFrame
        let presentation = trigger.presentation

        // If switching directly between Bar and Ring, immediately order out the other panel
        if presentation != activePresentation {
            stopRingMouseMonitors()
            if activePresentation == .bar {
                barPanel?.orderOut(nil)
            } else {
                ringPanel?.orderOut(nil)
            }
            activePresentation = presentation
        }

        activeTriggerLabel = "\(presentation.displayName) · \(trigger.fullDisplayString)"
        state.entries = entries
        state.appearance = store.config.appearance
        state.hoveredIndex = nil
        state.selectedIndex = nil
        state.pendingPrefix = ""
        state.maxAvailableWidth = max(460, visibleFrame.width * 0.92 - 52)

        guard !silentHUD else { return }

        switch presentation {
        case .bar:
            showBar(entries: entries, visibleFrame: visibleFrame)
        case .ring:
            showRing(entries: entries, visibleFrame: visibleFrame)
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

        let totalWidth = max(280, (entries.isEmpty ? 280 : layout.barWidth) + 52)
        let totalHeight = (entries.isEmpty ? 84 : layout.barHeight) + 74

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
        p.setFrame(targetFrame, display: true)

        let wasVisible = p.isVisible && state.isVisibleContent
        if !wasVisible {
            p.alphaValue = 0.0
            state.isVisibleContent = false
            p.orderFrontRegardless()

            let duration: TimeInterval = state.appearance.enableSpringAnimation ? 0.16 : 0.08
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = duration
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                p.animator().alphaValue = 1.0
            }
            DispatchQueue.main.async { [weak self] in
                self?.state.isVisibleContent = true
            }
        } else {
            p.alphaValue = 1.0
            p.orderFrontRegardless()
        }
    }

    // MARK: - 60Hz Active-Only Radial Pointer Tracking (Zero Dropped Events Across Non-Activating Panels & Overshoot!)

    private func startRingMouseMonitors() {
        stopRingMouseMonitors()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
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

        // Edge-clamp safety: wait for >= 4pt real pointer travel before engaging hover so corner spawns never auto-select
        if !ringPointerEngaged {
            let moved = hypot(screenPt.x - ringOpenPointer.x, screenPt.y - ringOpenPointer.y)
            guard moved >= 4.0 else { return }
            ringPointerEngaged = true
        }

        // Convert AppKit bottom-left screen coords -> SwiftUI canvas top-left coords
        let scaleX = layout.canvasSize / max(1, p.frame.width)
        let scaleY = layout.canvasSize / max(1, p.frame.height)
        let localX = (screenPt.x - p.frame.minX) * scaleX
        let localY = (p.frame.maxY - screenPt.y) * scaleY
        let canvasPoint = CGPoint(x: localX, y: localY)

        let hit = RingGeometry.hitIndex(at: canvasPoint, layout: layout, allowOvershoot: true)
        if state.hoveredIndex != hit {
            state.hoveredIndex = hit
            if hit != nil {
                state.selectedIndex = nil
            }
        }
    }

    // MARK: - Hide

    func hide(switchHoveredIfEnabled: Bool) {
        // Perform one final synchronous pointer sample right at key release so ultra-fast flicks never lag!
        if activePresentation == .ring && switchHoveredIfEnabled {
            sampleRingPointerNow()
        }
        stopRingMouseMonitors()

        if switchHoveredIfEnabled, let entry = state.activeEntry {
            activate(entry: entry, triggerLabel: activeTriggerLabel)
        }

        state.hoveredIndex = nil
        state.selectedIndex = nil
        state.pendingPrefix = ""
        state.pendingCountdownSeconds = 0.0

        guard let p = activePanel, p.isVisible else {
            state.isVisibleContent = false
            return
        }

        state.isVisibleContent = false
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

    // MARK: - Shortcut & Prefix Helpers

    func updatePendingPrefix(_ prefix: String, countdownSeconds: Double) {
        state.pendingPrefix = prefix
        state.pendingCountdownSeconds = countdownSeconds
        state.pendingPrefixToken = UUID()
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
        let upper = key.uppercased()
        guard let entry = state.entries.first(where: { $0.shortcutKey.uppercased() == upper }) else {
            return false
        }
        activate(entry: entry, triggerLabel: triggerLabel)
        return true
    }

    func moveSelection(delta: Int) {
        guard !state.entries.isEmpty else { return }
        if let current = state.selectedIndex ?? state.hoveredIndex {
            let next = (current + delta + state.entries.count) % state.entries.count
            state.selectedIndex = next
            state.hoveredIndex = nil
        } else {
            state.selectedIndex = delta >= 0 ? 0 : (state.entries.count - 1)
        }
    }

    @discardableResult
    func activateSelectedEntry(triggerLabel: String) -> Bool {
        guard let entry = state.activeEntry else { return false }
        activate(entry: entry, triggerLabel: triggerLabel)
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

    // MARK: - Subtle Floating Toast

    func showToast(_ message: String) {
        toastHideWorkItem?.cancel()

        let screen = targetScreen()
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
