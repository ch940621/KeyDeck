import AppKit
import ApplicationServices
import Carbon
import Foundation

// MARK: - Trigger Engine Delegate

@MainActor
protocol TriggerEngineDelegate: AnyObject {
    func triggerEngineDidRequestShow(profile: AppProfile, trigger: TriggerBinding, isHoldMode: Bool, silentHUD: Bool)
    func triggerEngineDidRequestHide(switchHoveredIfEnabled: Bool)
    func triggerEngineDidSelectShortcutKey(_ key: String, triggerLabel: String) -> Bool
    func triggerEngineDidUpdatePendingPrefix(_ prefix: String, countdownSeconds: Double)
    func triggerEngineHasShortcutKey(_ key: String) -> Bool
    func triggerEngineHasLongerShortcutPrefix(_ prefix: String) -> Bool
    func triggerEngineHasActiveSelection() -> Bool
    func triggerEngineHasExpandedWindows() -> Bool
    func triggerEngineDidRequestExpandWindows() -> Bool
    func triggerEngineDidRequestCollapseWindows() -> Bool
    func triggerEngineDidRequestMoveSelection(delta: Int)
    func triggerEngineDidRequestActivateSelection(triggerLabel: String) -> Bool
    func triggerEngineDidRequestQuickAction(_ action: QuickAppAction) -> Bool
    func triggerEngineDidRequestTogglePalette(profile: AppProfile, triggerLabel: String)
    func triggerEngineIsPaletteVisible() -> Bool
    func triggerEngineDidTogglePause(isPaused: Bool)
    func triggerEngineIsOverlayVisible() -> Bool
    func triggerEngineOverlayFrame() -> NSRect?
    func triggerEngineDidEmitTestStatus(_ message: String, isSuccess: Bool)
}

// MARK: - Global CGEventTap Trigger Engine (Hold, Double-Tap Toggle, Double-Tap Hold, Multi-Digit Numeric)

final class TriggerEngine {
    static let shared = TriggerEngine()

    weak var delegate: TriggerEngineDelegate?

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var pressedKeyCodes = Set<UInt16>()

    // System lifecycle, App Nap guard, dual-channel passive fallback, and tap health watchdog
    private var appNapActivity: NSObjectProtocol?
    private var healthTimer: Timer?
    private var passiveFlagsMonitor: Any?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var recoveryWorkItems: [DispatchWorkItem] = []
    private var lastTapEventReceivedAt: TimeInterval = 0
    private var lastTapFlagsReceivedAt: TimeInterval = 0
    private var lastZombieRebuildAt: TimeInterval = 0
    private var wasSecureInputActive: Bool = false

    // Per-binding double-tap state machine
    private enum TapState {
        case idle
        case firstPress(downAt: TimeInterval, sawExact: Bool, invalidated: Bool)
        case waitingSecond(firstUpAt: TimeInterval)
        case secondPress(downAt: TimeInterval, sawExact: Bool, invalidated: Bool)
    }

    private var tapStates: [UUID: TapState] = [:]
    private var pauseToggleTapState: TapState = .idle

    private struct ActiveSession {
        let binding: TriggerBinding
        let profile: AppProfile
        let isHoldMode: Bool
        var silentHUD: Bool
        var didTriggerShortcut: Bool = false
        var overlayShown: Bool = false
    }

    private var activeSession: ActiveSession?
    private var holdShowWorkItem: DispatchWorkItem?
    private var doubleTapHoldGuardWorkItem: DispatchWorkItem?
    private var autoHideWorkItem: DispatchWorkItem?
    private var holdWasInvalidatedByKey = false

    // Multi-digit numeric shortcut buffer (e.g. typing "1" -> "2" to jump to 12 in numeric mode)
    private var pendingDigitPrefix: String = ""
    private var pendingDigitWorkItem: DispatchWorkItem?

    private init() {}

    // MARK: - Lifecycle

    @discardableResult
    func start() -> Bool {
        installSystemLifecycleObserversIfNeeded()
        beginAppNapGuardIfNeeded()
        startPassiveFlagsFallbackMonitorIfNeeded()
        startHealthWatchdogIfNeeded()

        if let tap = eventTap {
            if CFMachPortIsValid(tap) {
                if !CGEvent.tapIsEnabled(tap: tap) {
                    CGEvent.tapEnable(tap: tap, enable: true)
                }
                if CGEvent.tapIsEnabled(tap: tap) {
                    Task { @MainActor in
                        SettingsStore.shared.isEventTapRunning = true
                    }
                    return true
                }
            }
            // Existing Mach port is invalid or refused re-enable -> tear down and recreate cleanly
            teardownEventTapOnly()
        }

        guard AppActivator.isAccessibilityTrusted(prompt: false) else {
            Task { @MainActor in
                SettingsStore.shared.isEventTapRunning = false
            }
            return false
        }

        let mask: CGEventMask =
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.rightMouseDown.rawValue) |
            (1 << CGEventType.otherMouseDown.rawValue)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo = userInfo else {
                    return Unmanaged.passUnretained(event)
                }
                let engine = Unmanaged<TriggerEngine>.fromOpaque(userInfo).takeUnretainedValue()
                return engine.handleCGEvent(type: type, event: event)
            },
            userInfo: refcon
        ) else {
            DiagnosticsLog.shared.log("CGEvent.tapCreate failed (trusted=\(AppActivator.isAccessibilityTrusted(prompt: false)), screenLocked=\(Self.isConsoleScreenLocked()))")
            Task { @MainActor in
                SettingsStore.shared.isEventTapRunning = false
            }
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        self.lastTapEventReceivedAt = ProcessInfo.processInfo.systemUptime
        DiagnosticsLog.shared.log("CGEventTap started successfully")

        Task { @MainActor in
            SettingsStore.shared.isEventTapRunning = true
        }
        return true
    }

    func stop() {
        cancelRecoveryWorkItems()
        stopHealthWatchdog()
        stopPassiveFlagsFallbackMonitor()
        endAppNapGuard()
        clearTransientInputState(hideOverlay: false)
        teardownEventTapOnly()

        Task { @MainActor in
            SettingsStore.shared.isEventTapRunning = false
        }
    }

    /// Tears down and recreates the CGEventTap cleanly (essential after lock/unlock, sleep/wake, or zombie tap detection).
    @discardableResult
    func restartEventTap(reason: String = "manual") -> Bool {
        DiagnosticsLog.shared.log("Restarting CGEventTap (reason=\(reason))")
        clearTransientInputState(hideOverlay: true)
        teardownEventTapOnly()
        return start()
    }

    /// Queries macOS WindowServer synchronously for the real screen lock state (never gets stuck like async notifications!).
    private static func isConsoleScreenLocked() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else {
            return false
        }
        if let locked = dict["CGSSessionScreenIsLocked"] as? Bool, locked {
            return true
        }
        if let onConsole = dict["kCGSSessionOnConsoleKey"] as? Bool, !onConsole {
            return true
        }
        return false
    }

    // MARK: - Dual-Channel Passive Modifier Monitor (Instant Zombie-Tap Detection & Zero-Miss Fallback)

    private func startPassiveFlagsFallbackMonitorIfNeeded() {
        guard passiveFlagsMonitor == nil else { return }
        passiveFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] nsEvent in
            self?.handlePassiveFlagsFallback(nsEvent)
        }
    }

    private func stopPassiveFlagsFallbackMonitor() {
        if let monitor = passiveFlagsMonitor {
            NSEvent.removeMonitor(monitor)
            passiveFlagsMonitor = nil
        }
    }

    private func handlePassiveFlagsFallback(_ nsEvent: NSEvent) {
        let now = ProcessInfo.processInfo.systemUptime
        // If primary CGEventTap already handled a flagsChanged event moments ago, do nothing (zero duplicate work!)
        if now - lastTapFlagsReceivedAt < 0.10 {
            return
        }

        // Primary CGEventTap MISSED this live modifier event while AppKit received it -> ZOMBIE TAP!
        // 1. Feed this modifier event directly into the state machine so even THIS VERY FIRST double-tap succeeds!
        if let cgEvent = nsEvent.cgEvent {
            handleFlagsChanged(cgEvent)
        }

        // 2. Immediately rebuild CGEventTap in the background (debounced to at most once every 2s)
        if now - lastZombieRebuildAt > 2.0,
           !Self.isConsoleScreenLocked(),
           AppActivator.isAccessibilityTrusted(prompt: false) {
            lastZombieRebuildAt = now
            DiagnosticsLog.shared.log("Zombie CGEventTap detected via passive AppKit monitor; rebuilding tap immediately")
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.teardownEventTapOnly()
                _ = self.start()
            }
        }
    }

    private func teardownEventTapOnly() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source = runLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            }
            CFMachPortInvalidate(tap)
        }
        eventTap = nil
        runLoopSource = nil
    }

    private func clearTransientInputState(hideOverlay: Bool) {
        cancelAllTimers()
        pressedKeyCodes.removeAll()
        tapStates.removeAll()
        pauseToggleTapState = .idle
        holdWasInvalidatedByKey = false
        let hadSession = (activeSession != nil)
        activeSession = nil
        clearPendingDigits(notifyDelegate: true)
        if hideOverlay && hadSession {
            Task { @MainActor [weak self] in
                self?.delegate?.triggerEngineDidRequestHide(switchHoveredIfEnabled: false)
            }
        }
    }

    // MARK: - App Nap Guard, Health Watchdog & Sleep / Lock-Screen Recovery

    private func beginAppNapGuardIfNeeded() {
        guard appNapActivity == nil else { return }
        appNapActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "Maintain responsive global keyboard event tap"
        )
    }

    private func endAppNapGuard() {
        if let token = appNapActivity {
            ProcessInfo.processInfo.endActivity(token)
            appNapActivity = nil
        }
    }

    private func startHealthWatchdogIfNeeded() {
        guard healthTimer == nil else { return }
        let timer = Timer(timeInterval: 3.0, repeats: true) { [weak self] _ in
            self?.verifyEventTapHealth()
        }
        RunLoop.main.add(timer, forMode: .common)
        healthTimer = timer
    }

    private func stopHealthWatchdog() {
        healthTimer?.invalidate()
        healthTimer = nil
    }

    private func verifyEventTapHealth() {
        let secureInput = IsSecureEventInputEnabled()
        let secureJustEnded = (wasSecureInputActive && !secureInput)
        wasSecureInputActive = secureInput

        Task { @MainActor in
            if SettingsStore.shared.isSecureInputActive != secureInput {
                SettingsStore.shared.isSecureInputActive = secureInput
            }
        }

        // Check live macOS session lock state directly (cannot get stuck out-of-order!)
        guard !Self.isConsoleScreenLocked() else { return }

        guard AppActivator.isAccessibilityTrusted(prompt: false) else {
            if eventTap != nil {
                teardownEventTapOnly()
                Task { @MainActor in
                    SettingsStore.shared.isEventTapRunning = false
                }
            }
            return
        }

        // When Secure Input ends (e.g. exiting password field / lock screen), clear any missed modifier states
        if secureJustEnded {
            DiagnosticsLog.shared.log("Secure Event Input ended; clearing modifier state & verifying tap")
            clearTransientInputState(hideOverlay: false)
        }

        // 1. Check Mach port validity & tap enabled status
        if let tap = eventTap {
            if !CFMachPortIsValid(tap) {
                _ = restartEventTap(reason: "machPortInvalid")
                return
            } else if !CGEvent.tapIsEnabled(tap: tap) {
                CGEvent.tapEnable(tap: tap, enable: true)
                if !CGEvent.tapIsEnabled(tap: tap) {
                    _ = restartEventTap(reason: "tapReenableFailed")
                    return
                } else {
                    DiagnosticsLog.shared.log("Re-enabled disabled CGEventTap in watchdog")
                }
            }

            // 2. Cross-check against macOS HID event source to catch silent "Zombie Taps"!
            if !secureInput {
                let now = ProcessInfo.processInfo.systemUptime
                let sysFlagsAge = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .flagsChanged)
                let sysKeyAge = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
                let sysMinKeyAge = min(sysFlagsAge, sysKeyAge)
                let tapSilentAge = now - lastTapEventReceivedAt

                if sysMinKeyAge < 2.5 && tapSilentAge > 4.5 && (now - lastZombieRebuildAt > 4.0) {
                    lastZombieRebuildAt = now
                    _ = restartEventTap(reason: String(format: "zombieTap(sysKeyAge=%.2fs,tapSilent=%.2fs)", sysMinKeyAge, tapSilentAge))
                    return
                }
            }
        } else {
            _ = start()
        }

        // 3. Self-heal any orphaned non-hold session if overlay is no longer visible
        MainActor.assumeIsolated {
            if let session = activeSession,
               !session.isHoldMode,
               !session.silentHUD,
               delegate?.triggerEngineIsOverlayVisible() == false {
                resetSessionState()
            }
        }
    }

    private func installSystemLifecycleObserversIfNeeded() {
        guard workspaceObservers.isEmpty && distributedObservers.isEmpty else { return }

        let wsCenter = NSWorkspace.shared.notificationCenter
        let suspendNames: [NSNotification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification
        ]
        for name in suspendNames {
            let obs = wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.handleSystemSuspended(reason: name.rawValue)
            }
            workspaceObservers.append(obs)
        }

        let resumeNames: [NSNotification.Name] = [
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification
        ]
        for name in resumeNames {
            let obs = wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.handleSystemResumed(reason: name.rawValue)
            }
            workspaceObservers.append(obs)
        }

        let distCenter = DistributedNotificationCenter.default()
        let lockObs = distCenter.addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleSystemSuspended(reason: "screenIsLocked")
        }
        let unlockObs = distCenter.addObserver(
            forName: NSNotification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleSystemResumed(reason: "screenIsUnlocked")
        }
        distributedObservers.append(contentsOf: [lockObs, unlockObs])
    }

    private func handleSystemSuspended(reason: String) {
        DiagnosticsLog.shared.log("System suspended: \(reason)")
        cancelRecoveryWorkItems()
        clearTransientInputState(hideOverlay: true)
    }

    private func handleSystemResumed(reason: String) {
        DiagnosticsLog.shared.log("System resumed: \(reason)")
        cancelRecoveryWorkItems()
        clearTransientInputState(hideOverlay: true)

        // Rebuild CGEventTap at staggered intervals (0.4s, 1.8s, 4.0s) so both WindowServer Secure Input
        // teardown AND virtual HID drivers (e.g. Karabiner-Elements) have settled cleanly.
        for delay in [0.4, 1.8, 4.0] {
            let work = DispatchWorkItem { [weak self] in
                guard let self = self, !Self.isConsoleScreenLocked() else { return }
                guard AppActivator.isAccessibilityTrusted(prompt: false) else { return }
                if delay < 1.0 {
                    _ = self.restartEventTap(reason: "resume_\(reason)")
                } else {
                    self.verifyEventTapHealth()
                }
            }
            recoveryWorkItems.append(work)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    private func cancelRecoveryWorkItems() {
        for item in recoveryWorkItems { item.cancel() }
        recoveryWorkItems.removeAll()
    }

    func resetSessionState() {
        cancelHoldTimers()
        cancelAutoHideTimer()
        clearPendingDigits(notifyDelegate: true)
        activeSession = nil
    }

    func notifyManualToggleShow(profile: AppProfile, presentation: SwitcherPresentation = .bar) {
        cancelAutoHideTimer()
        clearPendingDigits(notifyDelegate: true)
        let manualTrigger = TriggerBinding(mode: .doubleTapToggle, modifiers: [], presentation: presentation, isEnabled: true)
        activeSession = ActiveSession(
            binding: manualTrigger,
            profile: profile,
            isHoldMode: false,
            silentHUD: false,
            didTriggerShortcut: false,
            overlayShown: true
        )
        Task { @MainActor in
            delegate?.triggerEngineDidRequestShow(profile: profile, trigger: manualTrigger, isHoldMode: false, silentHUD: false)
            scheduleAutoHideIfNeeded()
        }
    }

    // MARK: - Event Tap Callback (Runs on Main RunLoop)

    private func handleCGEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            DiagnosticsLog.shared.log("CGEventTap disabled by system: \(type == .tapDisabledByTimeout ? "timeout" : "userInput")")
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
                if !CGEvent.tapIsEnabled(tap: tap) {
                    DispatchQueue.main.async { [weak self] in
                        _ = self?.restartEventTap(reason: "tapDisabledCallback")
                    }
                }
            }
            return Unmanaged.passUnretained(event)
        }

        let now = ProcessInfo.processInfo.systemUptime
        lastTapEventReceivedAt = now

        switch type {
        case .flagsChanged:
            lastTapFlagsReceivedAt = now
            handleFlagsChanged(event)
            return Unmanaged.passUnretained(event)

        case .keyDown:
            let shouldSwallow = handleKeyDown(event)
            return shouldSwallow ? nil : Unmanaged.passUnretained(event)

        case .leftMouseDown, .rightMouseDown:
            handleMouseDown(event)
            return Unmanaged.passUnretained(event)

        case .otherMouseDown:
            let swallowed = handleOtherMouseDown(event)
            return swallowed ? nil : Unmanaged.passUnretained(event)

        default:
            return Unmanaged.passUnretained(event)
        }
    }

    // MARK: - Modifier State Tracking

    private func updatePressedModifiers(from event: CGEvent) {
        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags
        let raw = flags.rawValue

        // Clear any modifier family whose device-independent flag is off (prevents stuck state)
        for family in ModifierFamily.allCases {
            if !flags.contains(family.cgFlag) {
                pressedKeyCodes.remove(family.leftKeyCode)
                pressedKeyCodes.remove(family.rightKeyCode)
            }
        }

        if let (family, isRight) = ModifierFamily.family(for: keyCode) {
            let familyFlagOn = flags.contains(family.cgFlag)
            if !familyFlagOn {
                pressedKeyCodes.remove(keyCode)
            } else {
                let sideMask = isRight ? family.rightDeviceMask : family.leftDeviceMask
                let otherMask = isRight ? family.leftDeviceMask : family.rightDeviceMask
                let deviceBitsPresent = (raw & (sideMask | otherMask)) != 0
                if deviceBitsPresent {
                    if (raw & sideMask) != 0 {
                        pressedKeyCodes.insert(keyCode)
                    } else {
                        pressedKeyCodes.remove(keyCode)
                    }
                } else {
                    if pressedKeyCodes.contains(keyCode) {
                        pressedKeyCodes.remove(keyCode)
                    } else {
                        pressedKeyCodes.insert(keyCode)
                    }
                }
            }
        }

        // Sync any missing family from device masks
        for family in ModifierFamily.allCases where flags.contains(family.cgFlag) {
            let hasLeft = pressedKeyCodes.contains(family.leftKeyCode)
            let hasRight = pressedKeyCodes.contains(family.rightKeyCode)
            if !hasLeft && !hasRight {
                if (raw & family.rightDeviceMask) != 0 {
                    pressedKeyCodes.insert(family.rightKeyCode)
                } else {
                    pressedKeyCodes.insert(family.leftKeyCode)
                }
            }
        }
    }

    private func currentFamilies() -> Set<ModifierFamily> {
        var result = Set<ModifierFamily>()
        for code in pressedKeyCodes {
            if let (family, _) = ModifierFamily.family(for: code) {
                result.insert(family)
            }
        }
        return result
    }

    private func matchesExactly(_ binding: TriggerBinding) -> Bool {
        let target = Set(binding.modifiers)
        guard !target.isEmpty else { return false }
        let current = currentFamilies()
        guard current == target else { return false }

        if target.count == 1, let single = target.first {
            switch binding.side {
            case .any:
                return true
            case .leftOnly:
                return pressedKeyCodes.contains(single.leftKeyCode) && !pressedKeyCodes.contains(single.rightKeyCode)
            case .rightOnly:
                return pressedKeyCodes.contains(single.rightKeyCode) && !pressedKeyCodes.contains(single.leftKeyCode)
            }
        }
        return true
    }

    private func isSubsetOf(_ binding: TriggerBinding) -> Bool {
        let target = Set(binding.modifiers)
        guard !target.isEmpty else { return false }
        let current = currentFamilies()
        guard !current.isEmpty, current.isSubset(of: target) else { return false }

        if target.count == 1, let single = target.first {
            switch binding.side {
            case .any:
                return true
            case .leftOnly:
                return pressedKeyCodes.contains(single.leftKeyCode) && !pressedKeyCodes.contains(single.rightKeyCode)
            case .rightOnly:
                return pressedKeyCodes.contains(single.rightKeyCode) && !pressedKeyCodes.contains(single.leftKeyCode)
            }
        }
        return true
    }

    // MARK: - Flags Changed Handling

    private func handleFlagsChanged(_ event: CGEvent) {
        updatePressedModifiers(from: event)
        let now = ProcessInfo.processInfo.systemUptime

        MainActor.assumeIsolated {
            let store = SettingsStore.shared
            let config = store.config

            // Self-heal any orphaned non-hold session if overlay is no longer on screen
            if let session = activeSession,
               !session.isHoldMode,
               !session.silentHUD,
               delegate?.triggerEngineIsOverlayVisible() == false {
                resetSessionState()
            }

            if pressedKeyCodes.isEmpty {
                holdWasInvalidatedByKey = false
            }

            // 1. Optional double-tap primary key to toggle temporary pause
            if config.doubleTapPrimaryTogglesPause && !config.primaryTrigger.modifiers.isEmpty {
                if evaluatePauseToggle(binding: config.primaryTrigger, now: now, config: config) {
                    store.isTemporarilyPaused.toggle()
                    let paused = store.isTemporarilyPaused
                    if paused {
                        endActiveSession(switchHovered: false)
                    }
                    delegate?.triggerEngineDidTogglePause(isPaused: paused)
                    return
                }
            } else {
                pauseToggleTapState = .idle
            }

            guard !store.isTemporarilyPaused else { return }

            let silentRule = store.silentModeRuleForFrontmost()
            if let rule = silentRule, rule.disableShortcuts {
                if activeSession != nil {
                    endActiveSession(switchHovered: false)
                }
                return
            }
            let silentHUD = (silentRule != nil)

            // 2. If a hold session is active, monitor whether its modifiers were released
            if let session = activeSession, session.isHoldMode {
                if !matchesExactly(session.binding) {
                    // If user had a pending multi-digit prefix (e.g., pressed "1" and released modifier), commit it!
                    if !pendingDigitPrefix.isEmpty {
                        let keyToCommit = pendingDigitPrefix
                        clearPendingDigits(notifyDelegate: true)
                        _ = delegate?.triggerEngineDidSelectShortcutKey(keyToCommit, triggerLabel: session.binding.fullDisplayString)
                    }
                    let releaseSwitches = (session.binding.presentation == .ring)
                        ? config.appearance.ringSelectOnRelease
                        : config.switchHoveredOnRelease
                    let shouldSwitchHovered = session.overlayShown && !session.didTriggerShortcut && releaseSwitches
                    endActiveSession(switchHovered: shouldSwitchHovered)
                }
                return
            }

            let enabledTriggers = store.allEnabledTriggers

            // 3. Evaluate all double-tap triggers (toggle & double-tap-hold)
            let doubleTapTriggers = enabledTriggers.filter {
                $0.mode == .doubleTapToggle || $0.mode == .doubleTapHold
            }
            var doubleTapHandled = false

            for binding in doubleTapTriggers {
                if evaluateDoubleTap(binding: binding, now: now, config: config, silentHUD: silentHUD) {
                    doubleTapHandled = true
                    break
                }
            }

            if doubleTapHandled {
                return
            }

            // 4. Evaluate hold triggers (only when no overlay is already active and not invalidated by a normal shortcut)
            guard activeSession == nil, !holdWasInvalidatedByKey else { return }

            let holdTriggers = enabledTriggers
                .filter { $0.mode == .hold }
                .sorted { lhs, rhs in
                    if lhs.modifiers.count != rhs.modifiers.count {
                        return lhs.modifiers.count > rhs.modifiers.count
                    }
                    return (lhs.side != .any) && (rhs.side == .any)
                }

            for binding in holdTriggers {
                if matchesExactly(binding) {
                    beginHoldSession(binding: binding, silentHUD: silentHUD, config: config)
                    break
                }
            }
        }
    }

    // MARK: - Double-Tap State Machine

    @MainActor
    private func evaluateDoubleTap(
        binding: TriggerBinding,
        now: TimeInterval,
        config: AppConfig,
        silentHUD: Bool
    ) -> Bool {
        let state = tapStates[binding.id] ?? .idle
        let maxInterval = config.doubleTapIntervalMs / 1000.0
        // Scale single-tap duration tolerance comfortably with user's double-tap interval (360ms..450ms)
        let maxTapDur = min(0.45, max(config.maxTapDurationMs / 1000.0, max(0.36, maxInterval * 0.85)))

        let empty = pressedKeyCodes.isEmpty
        let exact = matchesExactly(binding)
        let subset = isSubsetOf(binding)

        switch state {
        case .idle:
            if !empty && subset {
                tapStates[binding.id] = .firstPress(downAt: now, sawExact: exact, invalidated: false)
            }

        case let .firstPress(downAt, sawExact, invalidated):
            if empty {
                let dur = now - downAt
                if !invalidated && sawExact && dur <= maxTapDur {
                    tapStates[binding.id] = .waitingSecond(firstUpAt: now)
                } else {
                    tapStates[binding.id] = .idle
                }
            } else if now - downAt > maxTapDur * 3 {
                // Discard stale press leftover from before sleep/lock/Secure Input
                tapStates[binding.id] = subset ? .firstPress(downAt: now, sawExact: exact, invalidated: false) : .idle
            } else if exact {
                tapStates[binding.id] = .firstPress(downAt: downAt, sawExact: true, invalidated: invalidated)
            } else if !subset {
                tapStates[binding.id] = .firstPress(downAt: downAt, sawExact: sawExact, invalidated: true)
            }

        case let .waitingSecond(firstUpAt):
            if now - firstUpAt > maxInterval {
                if !empty && subset {
                    tapStates[binding.id] = .firstPress(downAt: now, sawExact: exact, invalidated: false)
                } else {
                    tapStates[binding.id] = .idle
                }
            } else if !empty {
                if subset {
                    tapStates[binding.id] = .secondPress(downAt: now, sawExact: exact, invalidated: false)
                    if binding.mode == .doubleTapHold && exact {
                        scheduleDoubleTapHoldStart(binding: binding, silentHUD: silentHUD)
                    }
                } else {
                    tapStates[binding.id] = .idle
                }
            }

        case let .secondPress(downAt, sawExact, invalidated):
            if empty {
                doubleTapHoldGuardWorkItem?.cancel()
                doubleTapHoldGuardWorkItem = nil
                let dur = now - downAt
                tapStates[binding.id] = .idle

                if binding.mode == .doubleTapToggle && !invalidated && sawExact && dur <= maxTapDur {
                    fireDoubleTapToggle(binding: binding, silentHUD: silentHUD)
                    return true
                }
            } else if exact {
                tapStates[binding.id] = .secondPress(downAt: downAt, sawExact: true, invalidated: invalidated)
                if binding.mode == .doubleTapHold && !invalidated && doubleTapHoldGuardWorkItem == nil && activeSession == nil {
                    scheduleDoubleTapHoldStart(binding: binding, silentHUD: silentHUD)
                }
            } else if !subset {
                doubleTapHoldGuardWorkItem?.cancel()
                doubleTapHoldGuardWorkItem = nil
                tapStates[binding.id] = .secondPress(downAt: downAt, sawExact: sawExact, invalidated: true)
            }
        }

        return false
    }

    @MainActor
    private func evaluatePauseToggle(binding: TriggerBinding, now: TimeInterval, config: AppConfig) -> Bool {
        let maxInterval = config.doubleTapIntervalMs / 1000.0
        let maxTapDur = config.maxTapDurationMs / 1000.0
        let empty = pressedKeyCodes.isEmpty
        let exact = matchesExactly(binding)
        let subset = isSubsetOf(binding)

        switch pauseToggleTapState {
        case .idle:
            if !empty && subset {
                pauseToggleTapState = .firstPress(downAt: now, sawExact: exact, invalidated: false)
            }
        case let .firstPress(downAt, sawExact, invalidated):
            if empty {
                let dur = now - downAt
                pauseToggleTapState = (!invalidated && sawExact && dur <= maxTapDur) ? .waitingSecond(firstUpAt: now) : .idle
            } else if exact {
                pauseToggleTapState = .firstPress(downAt: downAt, sawExact: true, invalidated: invalidated)
            } else if !subset {
                pauseToggleTapState = .firstPress(downAt: downAt, sawExact: sawExact, invalidated: true)
            }
        case let .waitingSecond(firstUpAt):
            if now - firstUpAt > maxInterval {
                pauseToggleTapState = (!empty && subset) ? .firstPress(downAt: now, sawExact: exact, invalidated: false) : .idle
            } else if !empty {
                pauseToggleTapState = subset ? .secondPress(downAt: now, sawExact: exact, invalidated: false) : .idle
            }
        case let .secondPress(downAt, sawExact, invalidated):
            if empty {
                let dur = now - downAt
                pauseToggleTapState = .idle
                if !invalidated && sawExact && dur <= maxTapDur {
                    return true
                }
            } else if exact {
                pauseToggleTapState = .secondPress(downAt: downAt, sawExact: true, invalidated: invalidated)
            } else if !subset {
                pauseToggleTapState = .secondPress(downAt: downAt, sawExact: sawExact, invalidated: true)
            }
        }
        return false
    }

    private func invalidateAllTapStates() {
        doubleTapHoldGuardWorkItem?.cancel()
        doubleTapHoldGuardWorkItem = nil

        for (id, state) in tapStates {
            switch state {
            case let .firstPress(downAt, sawExact, _):
                tapStates[id] = .firstPress(downAt: downAt, sawExact: sawExact, invalidated: true)
            case let .secondPress(downAt, sawExact, _):
                tapStates[id] = .secondPress(downAt: downAt, sawExact: sawExact, invalidated: true)
            case .waitingSecond:
                tapStates[id] = .idle
            case .idle:
                break
            }
        }
        switch pauseToggleTapState {
        case let .firstPress(downAt, sawExact, _):
            pauseToggleTapState = .firstPress(downAt: downAt, sawExact: sawExact, invalidated: true)
        case let .secondPress(downAt, sawExact, _):
            pauseToggleTapState = .secondPress(downAt: downAt, sawExact: sawExact, invalidated: true)
        case .waitingSecond:
            pauseToggleTapState = .idle
        case .idle:
            break
        }
    }

    // MARK: - Trigger Actions

    @MainActor
    private func fireDoubleTapToggle(binding: TriggerBinding, silentHUD: Bool) {
        cancelHoldTimers()
        clearPendingDigits(notifyDelegate: true)
        let store = SettingsStore.shared

        // Clicking same double-tap trigger while bar/ring is ACTUALLY visible dismisses it smoothly
        if let current = activeSession,
           !current.isHoldMode,
           current.binding.id == binding.id,
           delegate?.triggerEngineIsOverlayVisible() == true {
            endActiveSession(switchHovered: false)
            delegate?.triggerEngineDidEmitTestStatus("已识别 \(binding.fullDisplayString) → 收起\(binding.presentation.displayName)", isSuccess: true)
            return
        }

        let profile = store.profile(for: binding.targetProfileID)

        // Vertical Window Palette owns its own key-focused search session!
        if binding.presentation == .palette {
            endActiveSession(switchHovered: false)
            delegate?.triggerEngineDidEmitTestStatus("已触发 \(binding.fullDisplayString) → 窗口竖条（\(profile.name)）", isSuccess: true)
            delegate?.triggerEngineDidRequestTogglePalette(profile: profile, triggerLabel: binding.fullDisplayString)
            return
        }

        activeSession = ActiveSession(
            binding: binding,
            profile: profile,
            isHoldMode: false,
            silentHUD: silentHUD,
            didTriggerShortcut: false,
            overlayShown: !silentHUD
        )
        delegate?.triggerEngineDidEmitTestStatus("已触发 \(binding.fullDisplayString) → \(binding.presentation.displayName)（\(profile.name)）", isSuccess: true)
        delegate?.triggerEngineDidRequestShow(profile: profile, trigger: binding, isHoldMode: false, silentHUD: silentHUD)
        scheduleAutoHideIfNeeded()
    }

    @MainActor
    private func scheduleDoubleTapHoldStart(binding: TriggerBinding, silentHUD: Bool) {
        doubleTapHoldGuardWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            MainActor.assumeIsolated {
                guard self.matchesExactly(binding), self.activeSession == nil else { return }
                let store = SettingsStore.shared
                let profile = store.profile(for: binding.targetProfileID)
                self.activeSession = ActiveSession(
                    binding: binding,
                    profile: profile,
                    isHoldMode: true,
                    silentHUD: silentHUD,
                    didTriggerShortcut: false,
                    overlayShown: !silentHUD
                )
                self.tapStates[binding.id] = .idle
                self.delegate?.triggerEngineDidEmitTestStatus("已触发 \(binding.fullDisplayString) → \(binding.presentation.displayName)（\(profile.name)）", isSuccess: true)
                self.delegate?.triggerEngineDidRequestShow(profile: profile, trigger: binding, isHoldMode: true, silentHUD: silentHUD)
                self.scheduleAutoHideIfNeeded()
            }
        }
        doubleTapHoldGuardWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: item)
    }

    @MainActor
    private func beginHoldSession(binding: TriggerBinding, silentHUD: Bool, config: AppConfig) {
        cancelHoldTimers()
        clearPendingDigits(notifyDelegate: true)
        let store = SettingsStore.shared
        let profile = store.profile(for: binding.targetProfileID)

        if binding.presentation == .palette {
            let delay = max(0.15, max(0.0, config.showDelaySeconds))
            let work = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                MainActor.assumeIsolated {
                    guard self.matchesExactly(binding) else { return }
                    self.delegate?.triggerEngineDidRequestTogglePalette(profile: profile, triggerLabel: binding.fullDisplayString)
                }
            }
            holdShowWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            return
        }

        let neverShowHUD = (config.showDelaySeconds > 2.0) || silentHUD
        let baseDelay = neverShowHUD ? 0.0 : max(0.0, config.showDelaySeconds)
        // Single-modifier holds (e.g. Hold Right ⌘) use a subtle 150ms floor so fast system chords like ⌘C/⌘V never flash the HUD
        let delay = (binding.modifiers.count == 1 && !neverShowHUD) ? max(0.15, baseDelay) : baseDelay

        activeSession = ActiveSession(
            binding: binding,
            profile: profile,
            isHoldMode: true,
            silentHUD: neverShowHUD,
            didTriggerShortcut: false,
            overlayShown: false
        )

        if neverShowHUD {
            delegate?.triggerEngineDidRequestShow(profile: profile, trigger: binding, isHoldMode: true, silentHUD: true)
            return
        }

        if delay <= 0.01 {
            activeSession?.overlayShown = true
            delegate?.triggerEngineDidRequestShow(profile: profile, trigger: binding, isHoldMode: true, silentHUD: false)
            scheduleAutoHideIfNeeded()
        } else {
            // Prepare silent state immediately so fast blind shortcuts still work if user knows the key!
            delegate?.triggerEngineDidRequestShow(profile: profile, trigger: binding, isHoldMode: true, silentHUD: true)
            let work = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                MainActor.assumeIsolated {
                    guard var session = self.activeSession,
                          session.isHoldMode,
                          session.binding.id == binding.id,
                          self.matchesExactly(binding) else { return }
                    session.overlayShown = true
                    self.activeSession = session
                    self.delegate?.triggerEngineDidRequestShow(profile: profile, trigger: binding, isHoldMode: true, silentHUD: false)
                    self.scheduleAutoHideIfNeeded()
                }
            }
            holdShowWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    @MainActor
    private func endActiveSession(switchHovered: Bool) {
        cancelHoldTimers()
        cancelAutoHideTimer()
        clearPendingDigits(notifyDelegate: true)
        activeSession = nil
        delegate?.triggerEngineDidRequestHide(switchHoveredIfEnabled: switchHovered)
    }

    // MARK: - Key Down Handling (Shortcuts + Smart Multi-Digit Numeric Input)

    private func handleKeyDown(_ event: CGEvent) -> Bool {
        // Any normal key press invalidates in-progress double-tap sequences (so ⌘C/⌘V never misfire!)
        invalidateAllTapStates()

        return MainActor.assumeIsolated { () -> Bool in
            let store = SettingsStore.shared
            guard !store.isTemporarilyPaused else { return false }

            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))

            // 1. Dedicated Vertical Window Palette Hotkey (e.g. ⌥+Space / ⌥+Tab — works independently of modifier-hold/double-tap!)
            let pHotkey = store.config.paletteHotkey
            if pHotkey.isEnabled && keyCode == pHotkey.keyCode {
                var eventMods = Set<ModifierFamily>()
                if event.flags.contains(.maskCommand) { eventMods.insert(.command) }
                if event.flags.contains(.maskAlternate) { eventMods.insert(.option) }
                if event.flags.contains(.maskControl) { eventMods.insert(.control) }
                if event.flags.contains(.maskShift) { eventMods.insert(.shift) }

                if eventMods == Set(pHotkey.modifiers) {
                    let silentRule = store.silentModeRuleForFrontmost()
                    if silentRule?.disableShortcuts == true {
                        return false
                    }
                    let profile = store.profile(for: store.config.paletteTargetProfileID)
                    holdWasInvalidatedByKey = true
                    endActiveSession(switchHovered: false)
                    delegate?.triggerEngineDidEmitTestStatus("已触发 \(pHotkey.displayString) → 窗口竖条", isSuccess: true)
                    delegate?.triggerEngineDidRequestTogglePalette(profile: profile, triggerLabel: pHotkey.displayString)
                    return true
                }
            }

            // While Vertical Window Palette is visible & key-focused, let NSTextField / IME handle ALL typing natively!
            if delegate?.triggerEngineIsPaletteVisible() == true {
                return false
            }

            guard var session = activeSession else {
                if !pressedKeyCodes.isEmpty {
                    holdWasInvalidatedByKey = true
                }
                return false
            }

            // In hold mode before HUD appears, allow normal system shortcuts when a single common modifier is held
            if session.isHoldMode && !session.overlayShown && !session.silentHUD {
                let singleCommon = session.binding.modifiers.count == 1
                if singleCommon {
                    holdWasInvalidatedByKey = true
                    endActiveSession(switchHovered: false)
                    return false
                }
            }

            // Escape cancels pending digits first, then collapses windows, or dismisses HUD
            if keyCode == KeyCodeMap.escapeKeyCode {
                if !pendingDigitPrefix.isEmpty {
                    clearPendingDigits(notifyDelegate: true)
                    return true
                }
                if delegate?.triggerEngineDidRequestCollapseWindows() == true {
                    return true
                }
                endActiveSession(switchHovered: false)
                return true
            }

            // Backspace edits pending numeric prefix
            if keyCode == KeyCodeMap.deleteKeyCode && !pendingDigitPrefix.isEmpty {
                pendingDigitPrefix.removeLast()
                pendingDigitWorkItem?.cancel()
                pendingDigitWorkItem = nil
                let countdown = (store.config.numericDisambiguationMode == .countdown && !pendingDigitPrefix.isEmpty)
                    ? max(0.30, min(store.config.multiDigitTimeoutMs / 1000.0, 15.0))
                    : 0.0
                delegate?.triggerEngineDidUpdatePendingPrefix(pendingDigitPrefix, countdownSeconds: countdown)
                if !pendingDigitPrefix.isEmpty && countdown > 0 {
                    schedulePendingDigitCommit(triggerLabel: session.binding.fullDisplayString, isHoldMode: session.isHoldMode)
                }
                return true
            }

            // Arrow keys / Tab navigation + Multi-Window Down/Up Expand when bar or ring is visible
            if store.config.allowArrowKeyNavigation && delegate?.triggerEngineIsOverlayVisible() == true {
                if keyCode == KeyCodeMap.downArrowKeyCode && store.config.enableMultiWindowExpand {
                    clearPendingDigits(notifyDelegate: true)
                    _ = delegate?.triggerEngineDidRequestExpandWindows()
                    scheduleAutoHideIfNeeded()
                    return true
                }
                if keyCode == KeyCodeMap.upArrowKeyCode {
                    if delegate?.triggerEngineDidRequestCollapseWindows() == true {
                        scheduleAutoHideIfNeeded()
                        return true
                    }
                }
                if keyCode == KeyCodeMap.leftArrowKeyCode {
                    clearPendingDigits(notifyDelegate: true)
                    delegate?.triggerEngineDidRequestMoveSelection(delta: -1)
                    scheduleAutoHideIfNeeded()
                    return true
                }
                if keyCode == KeyCodeMap.rightArrowKeyCode || keyCode == KeyCodeMap.tabKeyCode {
                    clearPendingDigits(notifyDelegate: true)
                    delegate?.triggerEngineDidRequestMoveSelection(delta: 1)
                    scheduleAutoHideIfNeeded()
                    return true
                }
                if keyCode == KeyCodeMap.returnKeyCode || keyCode == KeyCodeMap.numpadEnterKeyCode || keyCode == KeyCodeMap.spaceKeyCode {
                    if !pendingDigitPrefix.isEmpty {
                        let key = pendingDigitPrefix
                        clearPendingDigits(notifyDelegate: true)
                        if delegate?.triggerEngineDidSelectShortcutKey(key, triggerLabel: session.binding.fullDisplayString) == true {
                            session.didTriggerShortcut = true
                            activeSession = session
                            if !session.isHoldMode {
                                endActiveSession(switchHovered: false)
                            }
                            return true
                        }
                    }
                    if delegate?.triggerEngineDidRequestActivateSelection(triggerLabel: session.binding.fullDisplayString) == true {
                        session.didTriggerShortcut = true
                        activeSession = session
                        if !session.isHoldMode {
                            endActiveSession(switchHovered: false)
                        }
                        return true
                    }
                }
            }

            // Map keyCode -> character
            guard let char = KeyCodeMap.character(for: keyCode, event: event) else {
                if session.isHoldMode && !session.overlayShown {
                    holdWasInvalidatedByKey = true
                    endActiveSession(switchHovered: false)
                }
                return false
            }

            // Opt-In Quick Window Actions (Q Quit / H Hide / M Minimize) on hovered/selected app
            if store.config.enableQuickActions &&
               delegate?.triggerEngineIsOverlayVisible() == true &&
               delegate?.triggerEngineHasActiveSelection() == true {
                let quickAction: QuickAppAction? = {
                    switch char {
                    case "Q": return .quit
                    case "H": return .hide
                    case "M": return .minimize
                    default: return nil
                    }
                }()
                if let action = quickAction {
                    let shiftHeld = event.flags.contains(.maskShift)
                    let collidesWithAppKey = delegate?.triggerEngineHasShortcutKey(char) ?? false
                    if shiftHeld || !collidesWithAppKey {
                        clearPendingDigits(notifyDelegate: true)
                        if delegate?.triggerEngineDidRequestQuickAction(action) == true {
                            session.didTriggerShortcut = true
                            activeSession = session
                            scheduleAutoHideIfNeeded()
                            return true
                        }
                    }
                }
            }

            // If secondary window list is expanded, pressing 1..6 directly activates that window!
            if delegate?.triggerEngineHasExpandedWindows() == true,
               char.count == 1, let num = Int(char), num >= 1, num <= 6 {
                clearPendingDigits(notifyDelegate: true)
                if delegate?.triggerEngineDidSelectShortcutKey("WIN:\(char)", triggerLabel: session.binding.fullDisplayString) == true {
                    session.didTriggerShortcut = true
                    activeSession = session
                    if !session.isHoldMode {
                        endActiveSession(switchHovered: false)
                    }
                    return true
                }
            }

            let isNumericMode = (session.profile.shortcutLayout == .numericSequence)
            let isDigit = (char.count == 1 && char.first?.isWholeNumber == true)

            if isNumericMode && isDigit {
                return handleNumericDigitInput(char, session: &session)
            }

            // Non-numeric / single-key shortcut matching
            clearPendingDigits(notifyDelegate: true)
            let matched = delegate?.triggerEngineDidSelectShortcutKey(char, triggerLabel: session.binding.fullDisplayString) ?? false
            if matched {
                session.didTriggerShortcut = true
                activeSession = session
                if !session.isHoldMode {
                    endActiveSession(switchHovered: false)
                } else {
                    scheduleAutoHideIfNeeded()
                }
                return true
            }

            // In hold mode before HUD is shown, let unmatched system shortcuts pass through cleanly
            if session.isHoldMode && !session.overlayShown {
                holdWasInvalidatedByKey = true
                endActiveSession(switchHovered: false)
                return false
            }

            return !session.isHoldMode
        }
    }

    // MARK: - Smart Multi-Digit Numeric Matching (1-9, 10-19, 20...)

    @MainActor
    private func handleNumericDigitInput(_ digit: String, session: inout ActiveSession) -> Bool {
        let candidate = pendingDigitPrefix + digit
        let hasExact = delegate?.triggerEngineHasShortcutKey(candidate) ?? false
        let hasLonger = delegate?.triggerEngineHasLongerShortcutPrefix(candidate) ?? false

        // Case 1: Exact match exists AND no longer key starts with this prefix -> FIRE IMMEDIATELY (0ms latency!)
        // Examples: pressing "3".."9" when <30 apps, or pressing "1" then "2" -> "12" fires instantly!
        if hasExact && !hasLonger {
            clearPendingDigits(notifyDelegate: true)
            let ok = delegate?.triggerEngineDidSelectShortcutKey(candidate, triggerLabel: session.binding.fullDisplayString) ?? false
            if ok {
                session.didTriggerShortcut = true
                activeSession = session
                if !session.isHoldMode {
                    endActiveSession(switchHovered: false)
                } else {
                    scheduleAutoHideIfNeeded()
                }
                return true
            }
            return true
        }

        // Case 2: Candidate is a prefix of longer keys (e.g. "1" when 10..19 exist, or "2" when 20 exists)
        if hasLonger {
            pendingDigitPrefix = candidate
            let config = SettingsStore.shared.config
            let countdown: Double = (config.numericDisambiguationMode == .countdown)
                ? max(0.30, min(config.multiDigitTimeoutMs / 1000.0, 15.0))
                : 0.0
            delegate?.triggerEngineDidUpdatePendingPrefix(candidate, countdownSeconds: countdown)
            if countdown > 0 {
                schedulePendingDigitCommit(triggerLabel: session.binding.fullDisplayString, isHoldMode: session.isHoldMode)
            } else {
                pendingDigitWorkItem?.cancel()
                pendingDigitWorkItem = nil
            }
            scheduleAutoHideIfNeeded()
            return true
        }

        // Case 3: Combined candidate doesn't match (e.g. user had "1" buffered and pressed "9" when max is 15)
        // Commit the previous prefix if valid, or retry the new digit directly
        if !pendingDigitPrefix.isEmpty {
            clearPendingDigits(notifyDelegate: true)
            if delegate?.triggerEngineHasShortcutKey(digit) == true {
                let ok = delegate?.triggerEngineDidSelectShortcutKey(digit, triggerLabel: session.binding.fullDisplayString) ?? false
                if ok {
                    session.didTriggerShortcut = true
                    activeSession = session
                    if !session.isHoldMode {
                        endActiveSession(switchHovered: false)
                    }
                    return true
                }
            }
        }

        return !session.isHoldMode
    }

    @MainActor
    private func schedulePendingDigitCommit(triggerLabel: String, isHoldMode: Bool) {
        pendingDigitWorkItem?.cancel()
        let timeoutSec = max(0.30, min(SettingsStore.shared.config.multiDigitTimeoutMs / 1000.0, 15.0))
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            MainActor.assumeIsolated {
                guard !self.pendingDigitPrefix.isEmpty else { return }
                let key = self.pendingDigitPrefix
                self.clearPendingDigits(notifyDelegate: true)
                if self.delegate?.triggerEngineDidSelectShortcutKey(key, triggerLabel: triggerLabel) == true {
                    self.activeSession?.didTriggerShortcut = true
                    if !isHoldMode {
                        self.endActiveSession(switchHovered: false)
                    }
                }
            }
        }
        pendingDigitWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + timeoutSec, execute: item)
    }

    private func clearPendingDigits(notifyDelegate: Bool) {
        pendingDigitWorkItem?.cancel()
        pendingDigitWorkItem = nil
        let hadPrefix = !pendingDigitPrefix.isEmpty
        pendingDigitPrefix = ""
        if notifyDelegate && hadPrefix {
            Task { @MainActor [weak self] in
                self?.delegate?.triggerEngineDidUpdatePendingPrefix("", countdownSeconds: 0)
            }
        }
    }

    // MARK: - Mouse Down Handling (Including Non-Keyboard Mouse Trigger for Vertical Window Palette!)

    private func handleOtherMouseDown(_ event: CGEvent) -> Bool {
        let buttonNumber = event.getIntegerValueField(.mouseEventButtonNumber)

        let handled = MainActor.assumeIsolated { () -> Bool in
            let store = SettingsStore.shared
            guard !store.isTemporarilyPaused else { return false }
            let mouseTrigger = store.config.paletteMouseTrigger
            guard let targetBtn = mouseTrigger.cgButtonNumber, buttonNumber == targetBtn else {
                return false
            }
            if store.silentModeRuleForFrontmost()?.disableShortcuts == true {
                return false
            }
            let profile = store.profile(for: store.config.paletteTargetProfileID)
            delegate?.triggerEngineDidEmitTestStatus("已触发 \(mouseTrigger.shortName) → 窗口竖条", isSuccess: true)
            delegate?.triggerEngineDidRequestTogglePalette(profile: profile, triggerLabel: mouseTrigger.shortName)
            return true
        }

        if handled {
            invalidateAllTapStates()
            return true
        }
        handleMouseDown(event)
        return false
    }

    private func handleMouseDown(_ event: CGEvent) {
        invalidateAllTapStates()

        MainActor.assumeIsolated {
            guard let session = activeSession, !session.isHoldMode else { return }
            guard let frame = delegate?.triggerEngineOverlayFrame() else {
                // Overlay is not visible -> self-heal orphaned toggle session instead of leaving it stuck
                endActiveSession(switchHovered: false)
                return
            }
            let mouseLoc = NSEvent.mouseLocation
            if !frame.insetBy(dx: -8, dy: -8).contains(mouseLoc) {
                endActiveSession(switchHovered: false)
            }
        }
    }

    // MARK: - Timers

    @MainActor
    private func scheduleAutoHideIfNeeded() {
        cancelAutoHideTimer()
        let seconds = SettingsStore.shared.config.autoHideSeconds
        guard seconds > 0.05 else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            MainActor.assumeIsolated {
                if self.activeSession != nil {
                    self.endActiveSession(switchHovered: false)
                }
            }
        }
        autoHideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func cancelHoldTimers() {
        holdShowWorkItem?.cancel()
        holdShowWorkItem = nil
        doubleTapHoldGuardWorkItem?.cancel()
        doubleTapHoldGuardWorkItem = nil
    }

    private func cancelAutoHideTimer() {
        autoHideWorkItem?.cancel()
        autoHideWorkItem = nil
    }

    private func cancelAllTimers() {
        cancelHoldTimers()
        cancelAutoHideTimer()
        pendingDigitWorkItem?.cancel()
        pendingDigitWorkItem = nil
    }
}
