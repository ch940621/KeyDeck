import AppKit
import SwiftUI

// MARK: - Annular Sector Shape (For Crisp Frosted Wedge Highlights)

struct RingSectorShape: Shape {
    let center: CGPoint
    let innerRadius: CGFloat
    let outerRadius: CGFloat
    let startAngle: CGFloat
    let endAngle: CGFloat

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

        let insetAngle: CGFloat = 0.014
        let s = startAngle + insetAngle
        let e = endAngle - insetAngle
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

        let liftDist: CGFloat = (isSelected && appearance.enableSpringAnimation) ? 5.0 : 0.0
        let bloomDist: CGFloat = isVisibleContent ? 0.0 : -16.0
        let totalRadialOffset = liftDist + bloomDist
        let dx = cos(slot.angle) * totalRadialOffset
        let dy = sin(slot.angle) * totalRadialOffset

        let badgeCenterX = CGFloat(appearance.badgeHorizontalOffset) * iconSize
        let badgeCenterY = CGFloat(appearance.badgeVerticalOffset) * iconSize

        ZStack(alignment: .topLeading) {
            if showGlow {
                RoundedRectangle(cornerRadius: rimRadius, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color(red: 0.42, green: 0.84, blue: 1.0).opacity(0.90),
                                Color(red: 0.30, green: 0.62, blue: 1.0).opacity(0.80),
                                Color(red: 0.62, green: 0.56, blue: 1.0).opacity(0.72)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 2.4 * scale
                    )
                    .frame(width: rimSize + 1.5 * scale, height: rimSize + 1.5 * scale)
                    .blur(radius: 3.2 * scale)
                    .position(x: iconSize / 2, y: iconSize / 2)
            }

            Image(nsImage: IconCache.shared.icon(for: entry.path))
                .resizable()
                .interpolation(.high)
                .frame(width: iconSize, height: iconSize)
                .shadow(
                    color: showGlow
                        ? Color(red: 0.34, green: 0.76, blue: 1.0).opacity(0.45)
                        : Color.black.opacity(isSelected ? 0.30 : 0.20),
                    radius: isSelected ? 7.5 * scale : 3.5 * scale,
                    x: 0,
                    y: isSelected ? 3.5 * scale : 1.5 * scale
                )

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
                        lineWidth: max(1.25, 1.7 * scale)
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
                : (isSelected ? 1.15 : (isExactPrefixMatch ? 1.10 : (matchesPrefix ? 1.04 : 1.0)))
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
        .position(slot.position)
        .allowsHitTesting(false)
    }
}

// MARK: - Main Radial Ring HUD View

struct RingHUDView: View {
    @ObservedObject var state: OverlayState
    let onSelectEntry: (ResolvedAppEntry) -> Void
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
                    .strokeBorder(ringGlassBorder(for: appearance.barTheme), lineWidth: 0.9)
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
                RingSectorShape(
                    center: layout.center,
                    innerRadius: slot.sectorInnerRadius,
                    outerRadius: slot.sectorOuterRadius,
                    startAngle: slot.startAngle,
                    endAngle: slot.endAngle
                )
                .fill(
                    RadialGradient(
                        colors: [
                            Color.accentColor.opacity(0.24),
                            Color.white.opacity(0.28)
                        ],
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
                    .stroke(Color.white.opacity(0.45), lineWidth: 0.9)
                )
                .allowsHitTesting(false)
                .animation(.easeOut(duration: 0.10), value: activeIdx)
            }

            // Layer 4: Center Hub Well
            if layout.deadzoneRadius > 0 {
                RingCenterHubView(
                    radius: layout.deadzoneRadius,
                    activeEntry: state.activeEntry,
                    pendingPrefix: state.pendingPrefix,
                    pendingCountdownSeconds: state.pendingCountdownSeconds,
                    pendingPrefixToken: state.pendingPrefixToken,
                    totalCount: state.entries.count,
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
                        pendingPrefix: state.pendingPrefix
                    )
                }
            }
        }
        .frame(width: layout.canvasSize, height: layout.canvasSize)
        .contentShape(Circle())
        // Single unified mathematical sector tap handler: clicking anywhere inside a sector activates THAT exact app!
        .gesture(
            SpatialTapGesture()
                .onEnded { value in
                    let pt = value.location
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

// MARK: - Center Hub View (Shows Hovered App Name / Multi-Digit Countdown / Neutral State)

private struct RingCenterHubView: View {
    let radius: CGFloat
    let activeEntry: ResolvedAppEntry?
    let pendingPrefix: String
    let pendingCountdownSeconds: Double
    let pendingPrefixToken: UUID
    let totalCount: Int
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
                .fill(theme == .frostedLight ? Color.white.opacity(0.36) : Color.black.opacity(0.22))
            Circle()
                .strokeBorder(Color.white.opacity(theme == .frostedDark ? 0.18 : 0.36), lineWidth: 0.8)

            VStack(spacing: 3.5) {
                if !pendingPrefix.isEmpty {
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
                } else if let active = activeEntry {
                    Text(active.name)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(primaryTextColor)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, 6)

                    if active.isFrontmost {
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
