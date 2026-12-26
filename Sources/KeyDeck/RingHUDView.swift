import AppKit
import SwiftUI

// MARK: - Annular Sector Shape (For Crisp Frosted Wedge Highlights & Secondary Window Petals)

struct RingSectorShape: Shape {
    let center: CGPoint
    let innerRadius: CGFloat
    let outerRadius: CGFloat
    let startAngle: CGFloat
    let endAngle: CGFloat
    var angularInset: CGFloat = 0.014

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard outerRadius > innerRadius else { return path }

        if abs(endAngle - startAngle) >= .pi * 2 - 0.001 {
            path.addEllipse(in: CGRect(
                x: center.x - outerRadius,
                y: center.y - outerRadius,
                width: outerRadius * 2,
                height: outerRadius * 2
            ))
            return path
        }

        let s = startAngle + angularInset
        let e = endAngle - angularInset
        let rIn = max(0, innerRadius + 2)
        let rOut = max(rIn + 2, outerRadius - 2)

        path.addArc(
            center: center,
            radius: rOut,
            startAngle: .radians(Double(s)),
            endAngle: .radians(Double(e)),
            clockwise: false
        )
        path.addArc(
            center: center,
            radius: rIn,
            startAngle: .radians(Double(e)),
            endAngle: .radians(Double(s)),
            clockwise: true
        )
        path.closeSubpath()
        return path
    }
}

// MARK: - Radial Ring App Tile (Pure Visual Layer — Hit-Testing Handled Mathematically by Sector!)

struct RingAppTileView: View {
    let entry: ResolvedAppEntry
    let slot: RingGeometry.Slot
    let appearance: AppearanceSettings
    let isSelected: Bool
    let isVisibleContent: Bool
    let pendingPrefix: String
    var isFlingQuitArmed: Bool = false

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
        let iconSize = slot.iconSize
        let scale = max(0.68, iconSize / 60.0)
        let showGlow = entry.isFrontmost && appearance.showFrontmostGlow
        let rimSize = iconSize * 0.87
        let rimRadius = rimSize * 0.245
        let badgeSize = max(14, CGFloat(appearance.badgeSize) * scale * 0.94)

        let liftDist: CGFloat = (isSelected && appearance.enableSpringAnimation) ? (isFlingQuitArmed ? 11.0 : 5.0) : 0.0
        let bloomDist: CGFloat = isVisibleContent ? 0.0 : -16.0
        let totalRadialOffset = liftDist + bloomDist
        let dx = cos(slot.angle) * totalRadialOffset
        let dy = sin(slot.angle) * totalRadialOffset

        let badgeCenterX = CGFloat(appearance.badgeHorizontalOffset) * iconSize
        let badgeCenterY = CGFloat(appearance.badgeVerticalOffset) * iconSize

        ZStack(alignment: .topLeading) {
            if showGlow || (isSelected && isFlingQuitArmed) {
                let colors: [Color] = (isSelected && isFlingQuitArmed)
                    ? [Color.red.opacity(0.95), Color.orange.opacity(0.85)]
                    : [
                        Color(red: 0.42, green: 0.84, blue: 1.0).opacity(0.90),
                        Color(red: 0.30, green: 0.62, blue: 1.0).opacity(0.80),
                        Color(red: 0.62, green: 0.56, blue: 1.0).opacity(0.72)
                    ]
                RoundedRectangle(cornerRadius: rimRadius, style: .continuous)
                    .stroke(
                        LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 2.5 * scale
                    )
                    .frame(width: rimSize + 1.5 * scale, height: rimSize + 1.5 * scale)
                    .blur(radius: 3.4 * scale)
                    .position(x: iconSize / 2, y: iconSize / 2)
            }

            Image(nsImage: IconCache.shared.icon(for: entry.path))
                .resizable()
                .interpolation(.high)
                .frame(width: iconSize, height: iconSize)
                .shadow(
                    color: (isSelected && isFlingQuitArmed)
                        ? Color.red.opacity(0.55)
                        : (showGlow ? Color(red: 0.34, green: 0.76, blue: 1.0).opacity(0.45) : Color.black.opacity(isSelected ? 0.30 : 0.20)),
                    radius: isSelected ? 7.5 * scale : 3.5 * scale,
                    x: 0,
                    y: isSelected ? 3.5 * scale : 1.5 * scale
                )

            if showGlow || (isSelected && isFlingQuitArmed) {
                let borderColors: [Color] = (isSelected && isFlingQuitArmed)
                    ? [Color.white.opacity(0.92), Color.red.opacity(0.95)]
                    : [
                        Color.white.opacity(0.95),
                        Color(red: 0.45, green: 0.85, blue: 1.0).opacity(0.95),
                        Color(red: 0.48, green: 0.64, blue: 1.0).opacity(0.88)
                    ]
                RoundedRectangle(cornerRadius: rimRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(colors: borderColors, startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: max(1.25, 1.75 * scale)
                    )
                    .frame(width: rimSize, height: rimSize)
                    .position(x: iconSize / 2, y: iconSize / 2)
            }

            if appearance.ringShowShortcutBadges && !entry.shortcutKey.isEmpty {
                ShortcutBadgeView(
                    key: entry.shortcutKey,
                    appearance: appearance,
                    scale: scale * 0.94,
                    isPrefixMatch: isExactPrefixMatch || (isPrefixActive && matchesPrefix)
                )
                .position(
                    x: min(max(badgeSize * 0.35, badgeCenterX), iconSize - badgeSize * 0.12),
                    y: min(max(badgeSize * 0.35, badgeCenterY), iconSize - badgeSize * 0.12)
                )
            }
        }
        .frame(width: iconSize, height: iconSize)
        .scaleEffect(
            !isVisibleContent
                ? 0.76
                : (isSelected ? (isFlingQuitArmed ? 1.18 : 1.15) : (isExactPrefixMatch ? 1.10 : (matchesPrefix ? 1.04 : 1.0)))
        )
        .offset(x: dx, y: dy)
        .opacity(
            !isVisibleContent
                ? 0.0
                : (isPrefixActive && !matchesPrefix ? 0.26 : 1.0)
        )
        .animation(
            appearance.enableSpringAnimation
                ? .spring(response: 0.23, dampingFraction: 0.74)
                    .delay(isVisibleContent ? min(0.08, Double(slot.index) * 0.008) : 0)
                : .easeOut(duration: 0.08),
            value: isVisibleContent
        )
        .animation(
            appearance.enableSpringAnimation
                ? .spring(response: 0.18, dampingFraction: 0.72)
                : .easeOut(duration: 0.07),
            value: isSelected
        )
        .animation(.easeOut(duration: 0.12), value: pendingPrefix)
        .animation(.easeOut(duration: 0.12), value: isFlingQuitArmed)
        .position(slot.position)
        .allowsHitTesting(false)
    }
}

// MARK: - Main Radial Ring HUD View (Single/Dual Ring + Secondary Window Petal Fan)

struct RingHUDView: View {
    @ObservedObject var state: OverlayState
    let onSelectEntry: (ResolvedAppEntry) -> Void
    let onSelectWindow: (AppWindowItem, ResolvedAppEntry) -> Void
    let onTapCenterDismiss: () -> Void

    var body: some View {
        let appearance = state.appearance
        let layout = RingGeometry.computeLayout(
            count: state.entries.count,
            userScale: CGFloat(appearance.ringScale),
            singleRingLimit: appearance.ringSingleMaxCount
        )
        let slots = RingGeometry.slots(for: layout)
        let diameter = layout.outerGlassRadius * 2

        let hasWindowFan: Bool = {
            guard let expIdx = state.expandedAppIndex,
                  slots.indices.contains(expIdx),
                  state.expandedWindows.count >= 2 else { return false }
            return true
        }()
        let fanAnchorAngle: CGFloat = (hasWindowFan && state.expandedAppIndex != nil)
            ? slots[state.expandedAppIndex!].angle
            : 0
        let fanSlots: [RingGeometry.WindowFanSlot] = hasWindowFan
            ? RingGeometry.windowFanSlots(count: state.expandedWindows.count, anchorAngle: fanAnchorAngle, layout: layout)
            : []

        ZStack {
            // Layer 1: Circular Frosted Glass Disk
            ZStack {
                FrostedGlassSurface(
                    theme: appearance.barTheme,
                    cornerRadius: layout.outerGlassRadius,
                    opacity: appearance.barOpacity
                )
                .clipShape(Circle())

                Circle()
                    .fill(ringGlassSheen(for: appearance.barTheme))

                Circle()
                    .strokeBorder(
                        state.isFlingQuitArmed
                            ? LinearGradient(colors: [Color.red.opacity(0.82), Color.orange.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                            : ringGlassBorder(for: appearance.barTheme),
                        lineWidth: state.isFlingQuitArmed ? 1.6 : 0.9
                    )
            }
            .frame(width: diameter, height: diameter)
            .position(layout.center)
            .shadow(color: Color.black.opacity(0.24), radius: 20, x: 0, y: 10)
            .shadow(color: Color.black.opacity(0.10), radius: 4, x: 0, y: 1)
            .allowsHitTesting(false)

            // Layer 2: Concentric Dual-Ring Divider
            if layout.isDualRing {
                Circle()
                    .strokeBorder(
                        Color.white.opacity(appearance.barTheme == .frostedDark ? 0.16 : 0.28),
                        lineWidth: 0.8
                    )
                    .frame(width: layout.innerOuterEdge * 2, height: layout.innerOuterEdge * 2)
                    .position(layout.center)
                    .allowsHitTesting(false)
            }

            // Layer 3: Active Sector Highlight Wedge
            if let activeIdx = state.activeIndex, slots.indices.contains(activeIdx) {
                let slot = slots[activeIdx]
                let wedgeColors: [Color] = state.isFlingQuitArmed
                    ? [Color.red.opacity(0.32), Color.red.opacity(0.16)]
                    : [Color.accentColor.opacity(0.24), Color.white.opacity(0.28)]
                RingSectorShape(
                    center: layout.center,
                    innerRadius: slot.sectorInnerRadius,
                    outerRadius: slot.sectorOuterRadius,
                    startAngle: slot.startAngle,
                    endAngle: slot.endAngle
                )
                .fill(
                    RadialGradient(
                        colors: wedgeColors,
                        center: .center,
                        startRadius: slot.sectorInnerRadius,
                        endRadius: slot.sectorOuterRadius
                    )
                )
                .overlay(
                    RingSectorShape(
                        center: layout.center,
                        innerRadius: slot.sectorInnerRadius,
                        outerRadius: slot.sectorOuterRadius,
                        startAngle: slot.startAngle,
                        endAngle: slot.endAngle
                    )
                    .stroke(state.isFlingQuitArmed ? Color.red.opacity(0.65) : Color.white.opacity(0.45), lineWidth: 0.9)
                )
                .allowsHitTesting(false)
                .animation(.easeOut(duration: 0.10), value: activeIdx)
            }

            // Layer 3.5: Secondary Multi-Window Fan Petals (Blooms cleanly outside outer glass rim!)
            if hasWindowFan {
                ForEach(Array(zip(fanSlots.indices, fanSlots)), id: \.0) { wIdx, wSlot in
                    let win = state.expandedWindows[wIdx]
                    let isWinSelected = (state.selectedWindowIndex == wIdx)

                    ZStack {
                        RingSectorShape(
                            center: layout.center,
                            innerRadius: wSlot.innerRadius,
                            outerRadius: wSlot.outerRadius,
                            startAngle: wSlot.startAngle,
                            endAngle: wSlot.endAngle,
                            angularInset: 0.018
                        )
                        .fill(
                            isWinSelected
                                ? Color.accentColor.opacity(0.76)
                                : Color.black.opacity(appearance.barTheme == .frostedLight ? 0.44 : 0.62)
                        )
                        .overlay(
                            RingSectorShape(
                                center: layout.center,
                                innerRadius: wSlot.innerRadius,
                                outerRadius: wSlot.outerRadius,
                                startAngle: wSlot.startAngle,
                                endAngle: wSlot.endAngle,
                                angularInset: 0.018
                            )
                            .stroke(Color.white.opacity(isWinSelected ? 0.72 : 0.28), lineWidth: isWinSelected ? 1.2 : 0.8)
                        )
                        .shadow(color: Color.black.opacity(0.24), radius: 8, x: 0, y: 4)

                        // Window Badge + Concise Title inside Petal
                        VStack(spacing: 2) {
                            HStack(spacing: 3) {
                                Text(win.shortcutKey)
                                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                    .foregroundColor(.white)
                                    .frame(width: 15, height: 15)
                                    .background(Circle().fill(isWinSelected ? Color.white.opacity(0.28) : Color.accentColor.opacity(0.85)))
                                if win.isMinimized {
                                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                                        .font(.system(size: 8.5, weight: .semibold))
                                        .foregroundColor(.yellow)
                                }
                            }
                            Text(win.title)
                                .font(.system(size: 9.5, weight: isWinSelected ? .semibold : .medium))
                                .foregroundColor(.white.opacity(0.95))
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                                .frame(width: 54)
                        }
                        .position(wSlot.position)
                    }
                    .allowsHitTesting(false)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }

            // Layer 4: Center Hub Well
            if layout.deadzoneRadius > 0 {
                RingCenterHubView(
                    radius: layout.deadzoneRadius,
                    activeEntry: state.activeEntry,
                    activeWindow: state.activeWindow,
                    expandedWindowCount: state.expandedAppIndex == state.activeIndex ? state.expandedWindows.count : 0,
                    pendingPrefix: state.pendingPrefix,
                    pendingCountdownSeconds: state.pendingCountdownSeconds,
                    pendingPrefixToken: state.pendingPrefixToken,
                    totalCount: state.entries.count,
                    isFlingQuitArmed: state.isFlingQuitArmed,
                    theme: appearance.barTheme
                )
                .position(layout.center)
                .allowsHitTesting(false)
            }

            // Layer 5: App Icons (Pure Visual — Zero Frame Overlap Conflicts!)
            ForEach(Array(zip(state.entries.indices, state.entries)), id: \.1.id) { idx, entry in
                if slots.indices.contains(idx) {
                    RingAppTileView(
                        entry: entry,
                        slot: slots[idx],
                        appearance: appearance,
                        isSelected: state.activeIndex == idx,
                        isVisibleContent: state.isVisibleContent,
                        pendingPrefix: state.pendingPrefix,
                        isFlingQuitArmed: state.isFlingQuitArmed
                    )
                }
            }
        }
        .frame(width: layout.canvasSize, height: layout.canvasSize)
        .contentShape(Rectangle())
        // Single unified mathematical tap handler covering BOTH secondary window fan & primary sectors!
        .gesture(
            SpatialTapGesture()
                .onEnded { value in
                    let pt = value.location
                    if hasWindowFan,
                       let expEntry = state.expandedEntry,
                       let wIdx = RingGeometry.windowFanHitIndex(
                           at: pt,
                           count: state.expandedWindows.count,
                           anchorAngle: fanAnchorAngle,
                           layout: layout,
                           allowOvershoot: false
                       ),
                       state.expandedWindows.indices.contains(wIdx) {
                        onSelectWindow(state.expandedWindows[wIdx], expEntry)
                        return
                    }

                    if let hitIdx = RingGeometry.hitIndex(at: pt, layout: layout, allowOvershoot: false),
                       state.entries.indices.contains(hitIdx) {
                        onSelectEntry(state.entries[hitIdx])
                    } else {
                        let dist = hypot(pt.x - layout.center.x, pt.y - layout.center.y)
                        if dist < layout.deadzoneRadius || dist > layout.outerGlassRadius {
                            onTapCenterDismiss()
                        }
                    }
                }
        )
        .scaleEffect(state.isVisibleContent ? 1.0 : 0.88)
        .opacity(state.isVisibleContent ? 1.0 : 0.0)
        .animation(
            appearance.enableSpringAnimation
                ? .spring(response: 0.22, dampingFraction: 0.78)
                : .easeOut(duration: 0.10),
            value: state.isVisibleContent
        )
        .animation(.spring(response: 0.22, dampingFraction: 0.78), value: hasWindowFan)
    }

    private func ringGlassSheen(for theme: AppBarTheme) -> LinearGradient {
        switch theme {
        case .frostedSystem:
            return LinearGradient(
                colors: [Color.white.opacity(0.24), Color.white.opacity(0.10), Color.white.opacity(0.05)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .frostedLight:
            return LinearGradient(
                colors: [Color.white.opacity(0.38), Color.white.opacity(0.16)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .frostedDark:
            return LinearGradient(
                colors: [Color.white.opacity(0.10), Color.white.opacity(0.02)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    private func ringGlassBorder(for theme: AppBarTheme) -> LinearGradient {
        switch theme {
        case .frostedSystem:
            return LinearGradient(
                colors: [Color.white.opacity(0.60), Color.white.opacity(0.24), Color.white.opacity(0.14)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .frostedLight:
            return LinearGradient(
                colors: [Color.white.opacity(0.76), Color.white.opacity(0.30)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .frostedDark:
            return LinearGradient(
                colors: [Color.white.opacity(0.32), Color.white.opacity(0.10)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

// MARK: - Center Hub View

private struct RingCenterHubView: View {
    let radius: CGFloat
    let activeEntry: ResolvedAppEntry?
    let activeWindow: AppWindowItem?
    let expandedWindowCount: Int
    let pendingPrefix: String
    let pendingCountdownSeconds: Double
    let pendingPrefixToken: UUID
    let totalCount: Int
    let isFlingQuitArmed: Bool
    let theme: AppBarTheme

    private var primaryTextColor: Color {
        theme == .frostedLight ? Color.black.opacity(0.86) : Color.white.opacity(0.95)
    }

    private var secondaryTextColor: Color {
        theme == .frostedLight ? Color.black.opacity(0.50) : Color.white.opacity(0.60)
    }

    var body: some View {
        let diameter = max(56, radius * 2 - 4)
        ZStack {
            Circle()
                .fill(
                    isFlingQuitArmed
                        ? Color.red.opacity(0.72)
                        : (theme == .frostedLight ? Color.white.opacity(0.36) : Color.black.opacity(0.22))
                )
            Circle()
                .strokeBorder(
                    isFlingQuitArmed ? Color.white.opacity(0.75) : Color.white.opacity(theme == .frostedDark ? 0.18 : 0.36),
                    lineWidth: isFlingQuitArmed ? 1.2 : 0.8
                )

            VStack(spacing: 3) {
                if isFlingQuitArmed, let active = activeEntry {
                    Image(systemName: "power")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white)
                    Text("松手退出")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(.white)
                    Text(active.name)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundColor(.white.opacity(0.9))
                        .lineLimit(1)
                } else if !pendingPrefix.isEmpty {
                    Text("\(pendingPrefix)_")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.accentColor))

                    if pendingCountdownSeconds > 0.05 {
                        PrefixCountdownBar(
                            token: pendingPrefixToken,
                            duration: pendingCountdownSeconds,
                            width: min(44, diameter * 0.56),
                            height: 3.5
                        )
                    } else {
                        Text("空格确认 \(pendingPrefix)")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundColor(secondaryTextColor)
                    }
                } else if let win = activeWindow {
                    Text(win.title)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(primaryTextColor)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, 5)
                    Text(win.isMinimized ? "已最小化" : "窗口 \(win.shortcutKey)")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(win.isMinimized ? .yellow : Color(red: 0.45, green: 0.85, blue: 1.0))
                } else if let active = activeEntry {
                    Text(active.name)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(primaryTextColor)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, 6)

                    if expandedWindowCount >= 2 {
                        Text("\(expandedWindowCount) 个窗口")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(Color(red: 0.45, green: 0.85, blue: 1.0))
                    } else if active.isFrontmost {
                        Text("当前前台")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(Color(red: 0.45, green: 0.85, blue: 1.0))
                    } else if !active.shortcutKey.isEmpty {
                        Text(active.shortcutKey)
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(secondaryTextColor)
                    }
                } else {
                    Circle()
                        .fill(Color.white.opacity(0.55))
                        .frame(width: 6, height: 6)
                    Text("\(totalCount) 应用")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(secondaryTextColor)
                }
            }
            .frame(width: diameter - 8)
        }
        .frame(width: diameter, height: diameter)
    }
}
