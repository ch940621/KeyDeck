import AppKit
import SwiftUI

// MARK: - Native Rounded Frosted Glass Backing (Zero Opaque Black Slab!)

struct FrostedGlassSurface: NSViewRepresentable {
    var theme: AppBarTheme
    var cornerRadius: CGFloat
    var opacity: Double

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .active
        view.isEmphasized = false
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        applyStyle(to: view)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        applyStyle(to: nsView)
    }

    private func applyStyle(to view: NSVisualEffectView) {
        switch theme {
        case .frostedSystem:
            // Airy translucent macOS frosted glass vibrancy
            view.material = .hudWindow
            view.appearance = nil
        case .frostedLight:
            view.material = .popover
            view.appearance = NSAppearance(named: .aqua)
        case .frostedDark:
            view.material = .hudWindow
            view.appearance = NSAppearance(named: .darkAqua)
        }
        view.alphaValue = CGFloat(opacity)
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
    }
}

// MARK: - Corner Shortcut Badge (Circle for 1 char, Sleek Capsule for 10-20)

struct ShortcutBadgeView: View {
    let key: String
    let appearance: AppearanceSettings
    let scale: CGFloat
    var isPrefixMatch: Bool = false

    var body: some View {
        let baseSize = max(14, CGFloat(appearance.badgeSize) * scale)
        let isTwoChar = key.count >= 2
        let width = isTwoChar ? baseSize * 1.28 : baseSize
        let height = baseSize
        let stroke = CGFloat(appearance.badgeBorderWidth) * scale
        let fontSize = max(8.5, baseSize * (isTwoChar ? 0.46 : 0.54))

        let fillColor: Color = isPrefixMatch
            ? Color.accentColor
            : Color(nsColor: NSColor(white: 0.13, alpha: 0.88))

        let borderColor: Color = isPrefixMatch
            ? Color.white.opacity(0.98)
            : Color.white.opacity(0.90)

        ZStack {
            Capsule(style: .continuous)
                .fill(fillColor)
            if stroke > 0.05 {
                Capsule(style: .continuous)
                    .strokeBorder(borderColor, lineWidth: stroke)
            }
            Text(key)
                .font(.system(size: fontSize, weight: .semibold, design: .rounded))
                .foregroundColor(.white)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(width: width, height: height)
        .shadow(color: Color.black.opacity(0.32), radius: 2.2 * scale, x: 0, y: 1.0 * scale)
        .opacity(appearance.badgeOpacity)
    }
}

// MARK: - Animated Countdown Bar (For Multi-Digit Numeric Disambiguation)

struct PrefixCountdownBar: View {
    let token: UUID
    let duration: Double
    var width: CGFloat = 56
    var height: CGFloat = 3.5

    @State private var progress: CGFloat = 1.0

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule(style: .continuous)
                .fill(Color.white.opacity(0.22))
            Capsule(style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.42, green: 0.85, blue: 1.0), Color.accentColor],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: max(0, width * progress))
        }
        .frame(width: width, height: height)
        .onAppear {
            startCountdown()
        }
        .onChange(of: token) { _ in
            startCountdown()
        }
    }

    private func startCountdown() {
        progress = 1.0
        guard duration > 0.05 else { return }
        DispatchQueue.main.async {
            withAnimation(.linear(duration: duration)) {
                progress = 0.0
            }
        }
    }
}

// MARK: - Overlay State Model

@MainActor
final class OverlayState: ObservableObject {
    var entries: [ResolvedAppEntry] = []
    var hoveredIndex: Int? = nil
    var selectedIndex: Int? = nil
    var pendingPrefix: String = ""
    var pendingCountdownSeconds: Double = 0.0
    var pendingPrefixToken: UUID = UUID()
    var isVisibleContent: Bool = false
    var appearance: AppearanceSettings = .defaultValue
    var maxAvailableWidth: CGFloat = 1360

    // Multi-Window Secondary Expansion
    var expandedAppIndex: Int? = nil
    var expandedWindows: [AppWindowItem] = []
    var selectedWindowIndex: Int? = nil

    // Opt-In Quick Actions & Ring Fling-to-Quit
    var quickActionsEnabled: Bool = false
    var isFlingQuitArmed: Bool = false

    var activeIndex: Int? {
        hoveredIndex ?? selectedIndex
    }

    var activeEntry: ResolvedAppEntry? {
        guard let idx = activeIndex, entries.indices.contains(idx) else { return nil }
        return entries[idx]
    }

    var expandedEntry: ResolvedAppEntry? {
        guard let idx = expandedAppIndex, entries.indices.contains(idx) else { return nil }
        return entries[idx]
    }

    var activeWindow: AppWindowItem? {
        guard let idx = selectedWindowIndex, expandedWindows.indices.contains(idx) else { return nil }
        return expandedWindows[idx]
    }

    /// Single batched state update for popup (1 SwiftUI invalidation instead of 12!).
    func prepareForShow(
        entries: [ResolvedAppEntry],
        appearance: AppearanceSettings,
        quickActionsEnabled: Bool,
        maxAvailableWidth: CGFloat
    ) {
        objectWillChange.send()
        self.entries = entries
        self.appearance = appearance
        self.quickActionsEnabled = quickActionsEnabled
        self.maxAvailableWidth = maxAvailableWidth
        self.hoveredIndex = nil
        self.selectedIndex = nil
        self.expandedAppIndex = nil
        self.expandedWindows = []
        self.selectedWindowIndex = nil
        self.isFlingQuitArmed = false
        self.pendingPrefix = ""
        self.pendingCountdownSeconds = 0.0
    }

    func setVisibleContent(_ visible: Bool) {
        guard isVisibleContent != visible else { return }
        objectWillChange.send()
        isVisibleContent = visible
    }

    func setHoveredIndex(_ idx: Int?) {
        guard hoveredIndex != idx else { return }
        objectWillChange.send()
        hoveredIndex = idx
        if idx != nil {
            selectedIndex = nil
        }
    }

    func setSelectedIndex(_ idx: Int?) {
        guard selectedIndex != idx else { return }
        objectWillChange.send()
        selectedIndex = idx
        if idx != nil {
            hoveredIndex = nil
        }
    }

    func setExpandedWindows(appIndex: Int?, windows: [AppWindowItem], selectedWindow: Int? = nil) {
        if expandedAppIndex == appIndex && expandedWindows == windows && selectedWindowIndex == selectedWindow {
            return
        }
        objectWillChange.send()
        expandedAppIndex = appIndex
        expandedWindows = windows
        selectedWindowIndex = selectedWindow
    }

    func setSelectedWindowIndex(_ idx: Int?) {
        guard selectedWindowIndex != idx else { return }
        objectWillChange.send()
        selectedWindowIndex = idx
    }

    func setFlingQuitArmed(_ armed: Bool) {
        guard isFlingQuitArmed != armed else { return }
        objectWillChange.send()
        isFlingQuitArmed = armed
    }

    func setPendingPrefix(_ prefix: String, countdownSeconds: Double) {
        objectWillChange.send()
        pendingPrefix = prefix
        pendingCountdownSeconds = countdownSeconds
        pendingPrefixToken = UUID()
    }

    func setEntries(_ newEntries: [ResolvedAppEntry]) {
        guard entries != newEntries else { return }
        objectWillChange.send()
        entries = newEntries
    }

    func clearTransientOnHide() {
        objectWillChange.send()
        hoveredIndex = nil
        selectedIndex = nil
        expandedAppIndex = nil
        expandedWindows = []
        selectedWindowIndex = nil
        isFlingQuitArmed = false
        pendingPrefix = ""
        pendingCountdownSeconds = 0.0
        isVisibleContent = false
    }
}

// MARK: - Single App Icon Tile with Luminous Frontmost Rim Glow (No Ugly Bottom Dot!)

struct AppTileView: View {
    let entry: ResolvedAppEntry
    let index: Int
    let iconSize: CGFloat
    let scale: CGFloat
    let appearance: AppearanceSettings
    let isHovered: Bool
    let isKeyboardSelected: Bool
    let pendingPrefix: String
    let onTap: () -> Void
    let onHover: (Bool) -> Void

    private var isPrefixActive: Bool { !pendingPrefix.isEmpty }
    private var matchesPrefix: Bool {
        guard isPrefixActive else { return false }
        return entry.shortcutKey.hasPrefix(pendingPrefix)
    }
    private var isExactPrefixMatch: Bool {
        guard isPrefixActive else { return false }
        return entry.shortcutKey == pendingPrefix
    }

    var body: some View {
        let badgeSize = max(14, CGFloat(appearance.badgeSize) * scale)
        let isHighlighted = isHovered || isKeyboardSelected
        let showGlow = entry.isFrontmost && appearance.showFrontmostGlow

        // Squircle rim tightly hugs macOS app icon geometry (~84% body inside icon frame)
        let rimSize = iconSize * 0.87
        let rimRadius = rimSize * 0.245

        // Compute badge anchor relative to icon box (0.88, 0.12 -> crisp upper-right corner)
        let badgeCenterX = CGFloat(appearance.badgeHorizontalOffset) * iconSize
        let badgeCenterY = CGFloat(appearance.badgeVerticalOffset) * iconSize

        ZStack(alignment: .topLeading) {
            // Subtle glass hover/selection plate (only when hovered or keyboard-selected)
            if isHighlighted {
                RoundedRectangle(cornerRadius: rimRadius + 3 * scale, style: .continuous)
                    .fill(Color.white.opacity(0.20))
                    .frame(width: iconSize * 0.96, height: iconSize * 0.96)
                    .position(x: iconSize / 2, y: iconSize / 2)
                    .transition(.opacity)
            }

            // Luminous Ambient Aura for Frontmost Active App (GPU-light layered glow, zero live offscreen blur pass!)
            if showGlow {
                RoundedRectangle(cornerRadius: rimRadius + 1.5 * scale, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color(red: 0.42, green: 0.84, blue: 1.0).opacity(0.50),
                                Color(red: 0.30, green: 0.62, blue: 1.0).opacity(0.42),
                                Color(red: 0.62, green: 0.56, blue: 1.0).opacity(0.36)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 3.8 * scale
                    )
                    .frame(width: rimSize + 2.5 * scale, height: rimSize + 2.5 * scale)
                    .position(x: iconSize / 2, y: iconSize / 2)
            }

            // Crisp App Icon (pre-rasterized Retina image from IconCache)
            Image(nsImage: IconCache.shared.icon(for: entry.path))
                .resizable()
                .interpolation(.high)
                .frame(width: iconSize, height: iconSize)
                .shadow(
                    color: showGlow
                        ? Color(red: 0.34, green: 0.76, blue: 1.0).opacity(0.45)
                        : Color.black.opacity(isHighlighted ? 0.28 : 0.18),
                    radius: showGlow ? 7.5 * scale : (isHighlighted ? 6 * scale : 3 * scale),
                    x: 0,
                    y: isHighlighted ? 3 * scale : 1.5 * scale
                )

            // Razor-crisp iridescent specular rim over the frontmost app icon edge
            if showGlow {
                RoundedRectangle(cornerRadius: rimRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.95),
                                Color(red: 0.45, green: 0.85, blue: 1.0).opacity(0.95),
                                Color(red: 0.48, green: 0.64, blue: 1.0).opacity(0.88)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: max(1.3, 1.75 * scale)
                    )
                    .frame(width: rimSize, height: rimSize)
                    .position(x: iconSize / 2, y: iconSize / 2)
            }

            // Corner Shortcut Indicator Badge
            if !entry.shortcutKey.isEmpty {
                ShortcutBadgeView(
                    key: entry.shortcutKey,
                    appearance: appearance,
                    scale: scale,
                    isPrefixMatch: isExactPrefixMatch || (isPrefixActive && matchesPrefix)
                )
                .position(
                    x: min(max(badgeSize * 0.35, badgeCenterX), iconSize - badgeSize * 0.12),
                    y: min(max(badgeSize * 0.35, badgeCenterY), iconSize - badgeSize * 0.12)
                )
            }
        }
        .frame(width: iconSize, height: iconSize)
        .scaleEffect(isHighlighted ? 1.08 : (isExactPrefixMatch ? 1.07 : (matchesPrefix ? 1.03 : 1.0)))
        .opacity(isPrefixActive && !matchesPrefix ? 0.26 : 1.0)
        .animation(
            appearance.enableSpringAnimation
                ? .spring(response: 0.22, dampingFraction: 0.72)
                : .easeOut(duration: 0.08),
            value: isHighlighted
        )
        .animation(.easeOut(duration: 0.12), value: pendingPrefix)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .onHover(perform: onHover)
    }
}

// MARK: - Main Floating App Bar View (Harmonious Proportions + Pure Frosted Glass)

struct AppBarView: View {
    @ObservedObject var state: OverlayState
    let onSelectEntry: (ResolvedAppEntry) -> Void
    let onSelectWindow: (AppWindowItem, ResolvedAppEntry) -> Void
    let onHoverIndexChanged: (Int?) -> Void
    let onQuickAction: (QuickAppAction, ResolvedAppEntry) -> Void

    static func computeLayout(
        entryCount: Int,
        appearance: AppearanceSettings,
        maxAvailableWidth: CGFloat
    ) -> (iconSize: CGFloat, spacing: CGFloat, scale: CGFloat, hPad: CGFloat, vPad: CGFloat, cornerRadius: CGFloat, barWidth: CGFloat, barHeight: CGFloat) {
        let count = max(1, entryCount)
        let desiredIcon = CGFloat(appearance.iconSize)
        let desiredSpacing = CGFloat(appearance.iconSpacing)
        let desiredHPad = max(14, desiredIcon * 0.27)
        let desiredVPad = max(10, desiredIcon * 0.18)

        let rawWidth = CGFloat(count) * desiredIcon
            + CGFloat(max(0, count - 1)) * desiredSpacing
            + desiredHPad * 2

        let scale: CGFloat
        if rawWidth > maxAvailableWidth && rawWidth > 0 {
            scale = max(0.58, maxAvailableWidth / rawWidth)
        } else {
            scale = 1.0
        }

        let iconSize = desiredIcon * scale
        let spacing = desiredSpacing * scale
        let hPad = desiredHPad * scale
        let vPad = desiredVPad * scale
        let barWidth = CGFloat(count) * iconSize + CGFloat(max(0, count - 1)) * spacing + hPad * 2
        let barHeight = iconSize + vPad * 2
        // Graceful continuous pill corner radius (~27.5% of bar height)
        let cornerRadius = min(26, barHeight * 0.275)

        return (iconSize, spacing, scale, hPad, vPad, cornerRadius, barWidth, barHeight)
    }

    var body: some View {
        let appearance = state.appearance
        let layout = Self.computeLayout(
            entryCount: state.entries.count,
            appearance: appearance,
            maxAvailableWidth: state.maxAvailableWidth
        )

        let showFloatingPill: Bool = {
            if !state.pendingPrefix.isEmpty { return true }
            if appearance.showHoverAppName && state.activeEntry != nil { return true }
            return false
        }()

        VStack(spacing: 8) {
            // Main Frosted Glass App Bar Capsule
            ZStack {
                // Layer 1: True behind-window frosted glass vibrancy
                FrostedGlassSurface(
                    theme: appearance.barTheme,
                    cornerRadius: layout.cornerRadius,
                    opacity: appearance.barOpacity
                )

                // Layer 2: Subtle luminous glass sheen (NEVER opaque black!)
                RoundedRectangle(cornerRadius: layout.cornerRadius, style: .continuous)
                    .fill(glassSheenGradient(for: appearance.barTheme))
                    .allowsHitTesting(false)

                // Layer 3: Hairline top-lit specular glass rim
                RoundedRectangle(cornerRadius: layout.cornerRadius, style: .continuous)
                    .strokeBorder(glassBorderGradient(for: appearance.barTheme), lineWidth: 0.85)
                    .allowsHitTesting(false)

                // Layer 4: Harmonious horizontal row of app icons
                if state.entries.isEmpty {
                    Text("当前配置暂无可显示的应用")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.primary.opacity(0.75))
                        .padding(.horizontal, 26)
                        .padding(.vertical, 18)
                } else {
                    HStack(spacing: layout.spacing) {
                        ForEach(Array(state.entries.enumerated()), id: \.element.id) { idx, entry in
                            AppTileView(
                                entry: entry,
                                index: idx,
                                iconSize: layout.iconSize,
                                scale: layout.scale,
                                appearance: appearance,
                                isHovered: state.hoveredIndex == idx,
                                isKeyboardSelected: state.selectedIndex == idx,
                                pendingPrefix: state.pendingPrefix,
                                onTap: { onSelectEntry(entry) },
                                onHover: { hovering in
                                    if hovering {
                                        state.setHoveredIndex(idx)
                                        onHoverIndexChanged(idx)
                                    } else if state.hoveredIndex == idx {
                                        state.setHoveredIndex(nil)
                                        onHoverIndexChanged(nil)
                                    }
                                }
                            )
                            .contextMenu {
                                Button("切换到 \(entry.name)") { onSelectEntry(entry) }
                                if entry.isRunning {
                                    Divider()
                                    Button("隐藏 \(entry.name)") { onQuickAction(.hide, entry) }
                                    Button("最小化窗口") { onQuickAction(.minimize, entry) }
                                    Button("退出 \(entry.name)") { onQuickAction(.quit, entry) }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, layout.hPad)
                    .padding(.vertical, layout.vPad)
                }
            }
            .frame(
                width: state.entries.isEmpty ? nil : layout.barWidth,
                height: state.entries.isEmpty ? nil : layout.barHeight
            )
            .shadow(color: Color.black.opacity(0.24), radius: 18, x: 0, y: 10)
            .shadow(color: Color.black.opacity(0.10), radius: 3, x: 0, y: 1)

            // Secondary Multi-Window Strip OR Detached Info Pill Underneath (Never alters main bar proportions!)
            ZStack {
                if let expEntry = state.expandedEntry, state.expandedWindows.count >= 2 {
                    HStack(spacing: 6) {
                        ForEach(Array(state.expandedWindows.enumerated()), id: \.element.id) { wIdx, win in
                            let isWinSelected = (state.selectedWindowIndex == wIdx)
                            Button {
                                onSelectWindow(win, expEntry)
                            } label: {
                                HStack(spacing: 5) {
                                    Text(win.shortcutKey)
                                        .font(.system(size: 10, weight: .bold, design: .rounded))
                                        .foregroundColor(.white)
                                        .frame(width: 16, height: 16)
                                        .background(Circle().fill(isWinSelected ? Color.accentColor : Color.white.opacity(0.22)))
                                    if win.isMinimized {
                                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                                            .font(.system(size: 9))
                                            .foregroundColor(.yellow)
                                    }
                                    Text(win.title)
                                        .font(.system(size: 11.5, weight: isWinSelected ? .semibold : .medium))
                                        .foregroundColor(.white.opacity(0.95))
                                        .lineLimit(1)
                                        .frame(maxWidth: 150)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(isWinSelected ? Color.accentColor.opacity(0.75) : Color.black.opacity(0.56))
                                        .overlay(
                                            Capsule(style: .continuous)
                                                .strokeBorder(Color.white.opacity(isWinSelected ? 0.55 : 0.22), lineWidth: 0.75)
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                            .onHover { hovering in
                                if hovering {
                                    state.setSelectedWindowIndex(wIdx)
                                } else if state.selectedWindowIndex == wIdx {
                                    state.setSelectedWindowIndex(nil)
                                }
                            }
                        }
                    }
                    .shadow(color: Color.black.opacity(0.24), radius: 8, x: 0, y: 4)
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
                } else if showFloatingPill {
                    HStack(spacing: 8) {
                        if !state.pendingPrefix.isEmpty {
                            Text("\(state.pendingPrefix)_")
                                .font(.system(size: 11.5, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.accentColor))

                            if state.pendingCountdownSeconds > 0.05 {
                                PrefixCountdownBar(
                                    token: state.pendingPrefixToken,
                                    duration: state.pendingCountdownSeconds,
                                    width: 58,
                                    height: 4
                                )
                                Text("再按数字选 \(state.pendingPrefix)x · 空格确认 \(state.pendingPrefix)")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(.white.opacity(0.88))
                            } else {
                                Text("等待第二位数字 · 空格/松手确认 \(state.pendingPrefix)")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(.white.opacity(0.90))
                            }
                        } else if let active = state.activeEntry, appearance.showHoverAppName {
                            Text(active.name)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.white.opacity(0.96))
                            if active.isFrontmost {
                                Text("当前前台")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundColor(Color(red: 0.48, green: 0.86, blue: 1.0))
                            }
                            if state.quickActionsEnabled && active.isRunning {
                                Text("⇧Q 退出 · ⇧H 隐藏 · ⇧M 最小化")
                                    .font(.system(size: 10, weight: .regular))
                                    .foregroundColor(.white.opacity(0.62))
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.black.opacity(0.58))
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.75)
                            )
                    )
                    .shadow(color: Color.black.opacity(0.22), radius: 6, x: 0, y: 3)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                }
            }
            .frame(height: 30)
            .animation(.easeOut(duration: 0.14), value: showFloatingPill)
            .animation(.spring(response: 0.22, dampingFraction: 0.80), value: state.expandedWindows.count)
        }
        // Padding around panel for clean unclipped ambient shadow
        .padding(.horizontal, 26)
        .padding(.top, 22)
        .padding(.bottom, 18)
        .scaleEffect(state.isVisibleContent ? 1.0 : 0.945)
        .offset(y: state.isVisibleContent ? 0 : 6)
        .opacity(state.isVisibleContent ? 1.0 : 0.0)
        .animation(
            appearance.enableSpringAnimation
                ? .spring(response: 0.21, dampingFraction: 0.80)
                : .easeOut(duration: 0.10),
            value: state.isVisibleContent
        )
    }

    private func glassSheenGradient(for theme: AppBarTheme) -> LinearGradient {
        switch theme {
        case .frostedSystem:
            return LinearGradient(
                colors: [
                    Color.white.opacity(0.24),
                    Color.white.opacity(0.11),
                    Color.white.opacity(0.06)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        case .frostedLight:
            return LinearGradient(
                colors: [
                    Color.white.opacity(0.38),
                    Color.white.opacity(0.18)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        case .frostedDark:
            return LinearGradient(
                colors: [
                    Color.white.opacity(0.10),
                    Color.white.opacity(0.02)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    private func glassBorderGradient(for theme: AppBarTheme) -> LinearGradient {
        switch theme {
        case .frostedSystem:
            return LinearGradient(
                colors: [
                    Color.white.opacity(0.58),
                    Color.white.opacity(0.24),
                    Color.white.opacity(0.14)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        case .frostedLight:
            return LinearGradient(
                colors: [
                    Color.white.opacity(0.75),
                    Color.white.opacity(0.32)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        case .frostedDark:
            return LinearGradient(
                colors: [
                    Color.white.opacity(0.32),
                    Color.white.opacity(0.10)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

// MARK: - Subtle Floating Toast Pill

struct ToastPillView: View {
    let text: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(Color(red: 0.45, green: 0.85, blue: 1.0))
            Text(text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(.white)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 8)
        .background(
            ZStack {
                FrostedGlassSurface(theme: .frostedSystem, cornerRadius: 99, opacity: 0.96)
                Capsule(style: .continuous)
                    .fill(Color.black.opacity(0.28))
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.8)
            }
        )
        .shadow(color: Color.black.opacity(0.25), radius: 10, x: 0, y: 5)
        .padding(14)
    }
}
