import CoreGraphics
import Foundation

// MARK: - Adaptive Radial Ring Geometry (1..24+ Apps, Zero Overlap, Fitts's-Law Tuned)

enum RingGeometry {
    static let innerRingCapacity = 8

    struct Layout {
        let count: Int
        let isDualRing: Bool
        let innerCount: Int
        let outerCount: Int
        let canvasSize: CGFloat
        let center: CGPoint
        let deadzoneRadius: CGFloat
        let innerIconRadius: CGFloat
        let innerOuterEdge: CGFloat   // Divider between inner & outer ring (or outer glass rim in single-ring)
        let outerIconRadius: CGFloat
        let outerGlassRadius: CGFloat // Visual glass disk radius
        let innerIconSize: CGFloat
        let outerIconSize: CGFloat
        let outerPhaseOffset: CGFloat // Half-step angular stagger for outer petals
        let scale: CGFloat
    }

    struct Slot {
        let index: Int
        let isOuterRing: Bool
        let angle: CGFloat            // Radians in SwiftUI (0 = +x right, -π/2 = 12 o'clock top, clockwise positive)
        let position: CGPoint         // Position in SwiftUI top-left coordinates
        let iconSize: CGFloat
        let startAngle: CGFloat
        let endAngle: CGFloat
        let sectorInnerRadius: CGFloat
        let sectorOuterRadius: CGFloat
    }

    /// Computes mathematically optimal single-ring (N <= singleRingLimit) or staggered concentric dual-ring layout.
    static func computeLayout(
        count rawCount: Int,
        userScale: CGFloat = 1.0,
        singleRingLimit: Int = 12
    ) -> Layout {
        let count = max(1, rawCount)
        let s = max(0.70, min(userScale, 1.50))
        let maxSingle = max(6, min(singleRingLimit, 12))

        if count <= maxSingle {
            // Adaptive single ring: compact for 2–4 items, gracefully expands up to 12 items with >=25pt chord gap
            let deadzone: CGFloat
            let iconRadius: CGFloat
            let iconSize: CGFloat
            let glassPad: CGFloat

            switch count {
            case 1:
                deadzone = 0
                iconRadius = 0
                iconSize = 58 * s
                glassPad = 36 * s
            case 2:
                deadzone = 30 * s
                iconRadius = 76 * s
                iconSize = 50 * s
                glassPad = 36 * s
            case 3:
                deadzone = 32 * s
                iconRadius = 82 * s
                iconSize = 50 * s
                glassPad = 36 * s
            case 4:
                deadzone = 34 * s
                iconRadius = 86 * s
                iconSize = 48 * s
                glassPad = 36 * s
            case 5...6:
                deadzone = 36 * s
                iconRadius = (88 + CGFloat(count - 5) * 6) * s
                iconSize = 46 * s
                glassPad = 35 * s
            case 7...8:
                deadzone = 38 * s
                iconRadius = (98 + CGFloat(count - 7) * 7) * s
                iconSize = 45 * s
                glassPad = 35 * s
            default: // 9...12
                deadzone = 42 * s
                iconRadius = (112 + CGFloat(count - 9) * 6.5) * s
                iconSize = max(40, (44 - CGFloat(count - 9) * 0.7)) * s
                glassPad = 34 * s
            }

            let outerGlass = (count == 1 ? (iconSize * 0.5 + glassPad) : (iconRadius + glassPad))
            // Extra transparent margin keeps the ring center rock-steady when secondary window fans bloom outward
            let canvas = ceil(outerGlass * 2 + 176)
            let center = CGPoint(x: canvas / 2, y: canvas / 2)

            return Layout(
                count: count,
                isDualRing: false,
                innerCount: count,
                outerCount: 0,
                canvasSize: canvas,
                center: center,
                deadzoneRadius: deadzone,
                innerIconRadius: iconRadius,
                innerOuterEdge: outerGlass,
                outerIconRadius: iconRadius,
                outerGlassRadius: outerGlass,
                innerIconSize: iconSize,
                outerIconSize: iconSize,
                outerPhaseOffset: 0,
                scale: s
            )
        } else {
            // Concentric dual-ring layout:
            // Inner ring holds top 8 most recent/important apps; outer ring holds remaining apps (up to 16)
            // with half-sector phase stagger so outer icons nestle cleanly in the visual gaps!
            let innerCount = innerRingCapacity
            let outerCount = count - innerCount

            let deadzone: CGFloat = 42 * s
            let innerIconSize: CGFloat = 42 * s
            let innerRadius: CGFloat = 95 * s
            let splitRadius: CGFloat = 131 * s

            // Adapt outer radius slightly for 13..24 items to guarantee >= 24pt clear chord spacing
            let outerIconSize: CGFloat = (outerCount <= 12 ? 40 : 38) * s
            let minOuterRadius: CGFloat = 166 * s
            let desiredChord = outerIconSize + 24 * s
            let neededRadius = outerCount > 2
                ? desiredChord / (2 * sin(.pi / CGFloat(outerCount)))
                : minOuterRadius
            let outerRadius = max(minOuterRadius, min(neededRadius, 198 * s))
            let outerGlass = outerRadius + 34 * s

            let canvas = ceil(outerGlass * 2 + 176)
            let center = CGPoint(x: canvas / 2, y: canvas / 2)

            // Half-step stagger aligns outer petals cleanly between inner icons
            let outerPhase = CGFloat.pi / CGFloat(max(outerCount, 1))

            return Layout(
                count: count,
                isDualRing: true,
                innerCount: innerCount,
                outerCount: outerCount,
                canvasSize: canvas,
                center: center,
                deadzoneRadius: deadzone,
                innerIconRadius: innerRadius,
                innerOuterEdge: splitRadius,
                outerIconRadius: outerRadius,
                outerGlassRadius: outerGlass,
                innerIconSize: innerIconSize,
                outerIconSize: outerIconSize,
                outerPhaseOffset: outerPhase,
                scale: s
            )
        }
    }

    /// Returns geometry for every slot in SwiftUI coordinates (origin top-left, y downward).
    static func slots(for layout: Layout) -> [Slot] {
        var result: [Slot] = []
        result.reserveCapacity(layout.count)

        if layout.count == 1 {
            result.append(Slot(
                index: 0,
                isOuterRing: false,
                angle: -.pi / 2,
                position: layout.center,
                iconSize: layout.innerIconSize,
                startAngle: 0,
                endAngle: .pi * 2,
                sectorInnerRadius: 0,
                sectorOuterRadius: layout.outerGlassRadius
            ))
            return result
        }

        // Inner (or only) ring
        let innerStep = (CGFloat.pi * 2) / CGFloat(layout.innerCount)
        // Special ergonomic case for 2 items: horizontal left (9 o'clock) & right (3 o'clock)
        let innerBaseAngle: CGFloat = (layout.innerCount == 2 && !layout.isDualRing) ? .pi : -.pi / 2

        for i in 0..<layout.innerCount {
            let angle = innerBaseAngle + CGFloat(i) * innerStep
            let pos = CGPoint(
                x: layout.center.x + cos(angle) * layout.innerIconRadius,
                y: layout.center.y + sin(angle) * layout.innerIconRadius
            )
            result.append(Slot(
                index: i,
                isOuterRing: false,
                angle: angle,
                position: pos,
                iconSize: layout.innerIconSize,
                startAngle: angle - innerStep / 2,
                endAngle: angle + innerStep / 2,
                sectorInnerRadius: layout.deadzoneRadius,
                sectorOuterRadius: layout.innerOuterEdge
            ))
        }

        // Outer ring (when dual-ring)
        if layout.isDualRing && layout.outerCount > 0 {
            let outerStep = (CGFloat.pi * 2) / CGFloat(layout.outerCount)
            let outerBaseAngle = -.pi / 2 + layout.outerPhaseOffset

            for j in 0..<layout.outerCount {
                let angle = outerBaseAngle + CGFloat(j) * outerStep
                let pos = CGPoint(
                    x: layout.center.x + cos(angle) * layout.outerIconRadius,
                    y: layout.center.y + sin(angle) * layout.outerIconRadius
                )
                result.append(Slot(
                    index: layout.innerCount + j,
                    isOuterRing: true,
                    angle: angle,
                    position: pos,
                    iconSize: layout.outerIconSize,
                    startAngle: angle - outerStep / 2,
                    endAngle: angle + outerStep / 2,
                    sectorInnerRadius: layout.innerOuterEdge,
                    sectorOuterRadius: layout.outerGlassRadius
                ))
            }
        }

        return result
    }

    /// Hit-tests a point in SwiftUI canvas coordinates.
    /// Supports infinite outer flick tolerance (Fitts's Law) when `allowOvershoot` is true.
    static func hitIndex(
        at point: CGPoint,
        layout: Layout,
        allowOvershoot: Bool = true
    ) -> Int? {
        guard layout.count > 0 else { return nil }
        let dx = point.x - layout.center.x
        let dy = point.y - layout.center.y
        let dist = hypot(dx, dy)

        if layout.count == 1 {
            let maxDist = allowOvershoot ? layout.outerGlassRadius + 80 : layout.outerGlassRadius
            return dist <= maxDist ? 0 : nil
        }

        // Inside center neutral deadzone -> no selection (cancels safely!)
        if dist < layout.deadzoneRadius {
            return nil
        }

        let maxOuter = allowOvershoot ? layout.outerGlassRadius + 120 : layout.outerGlassRadius
        if dist > maxOuter {
            return nil
        }

        let rawAngle = atan2(dy, dx) // SwiftUI coords: +x=0, +y=+π/2 (down), -y=-π/2 (top)

        if !layout.isDualRing || dist < layout.innerOuterEdge {
            let n = layout.innerCount
            let step = (CGFloat.pi * 2) / CGFloat(n)
            let base: CGFloat = (n == 2 && !layout.isDualRing) ? .pi : -.pi / 2
            let rel = normalizedAngle(rawAngle - base + step / 2)
            return min(n - 1, Int(rel / step))
        } else {
            let m = layout.outerCount
            guard m > 0 else { return nil }
            let step = (CGFloat.pi * 2) / CGFloat(m)
            let base = -.pi / 2 + layout.outerPhaseOffset
            let rel = normalizedAngle(rawAngle - base + step / 2)
            return layout.innerCount + min(m - 1, Int(rel / step))
        }
    }

    static func normalizedAngle(_ angle: CGFloat) -> CGFloat {
        let twoPi = CGFloat.pi * 2
        let r = angle.truncatingRemainder(dividingBy: twoPi)
        return r < 0 ? r + twoPi : r
    }

    /// Computes screen-clamped AppKit panel frame centered on `anchor` without clipping screen edges.
    static func panelFrame(
        anchor: CGPoint,
        visibleFrame: CGRect,
        canvasSize: CGFloat
    ) -> CGRect {
        let margin: CGFloat = 10
        let maxW = max(240, visibleFrame.width - margin * 2)
        let maxH = max(240, visibleFrame.height - margin * 2)
        let size = min(canvasSize, min(maxW, maxH))

        let x = min(
            max(anchor.x - size / 2, visibleFrame.minX + margin),
            visibleFrame.maxX - size - margin
        )
        let y = min(
            max(anchor.y - size / 2, visibleFrame.minY + margin),
            visibleFrame.maxY - size - margin
        )
        return CGRect(x: round(x), y: round(y), width: round(size), height: round(size))
    }

    // MARK: - Secondary Multi-Window Fan Arc Geometry

    struct WindowFanSlot {
        let index: Int
        let angle: CGFloat
        let position: CGPoint
        let startAngle: CGFloat
        let endAngle: CGFloat
        let innerRadius: CGFloat
        let outerRadius: CGFloat
    }

    static func windowFanInnerRadius(for layout: Layout) -> CGFloat {
        layout.outerGlassRadius + 8
    }

    static func windowFanOuterRadius(for layout: Layout) -> CGFloat {
        layout.outerGlassRadius + 76
    }

    static func windowFanStep(count: Int, outerRadius: CGFloat) -> CGFloat {
        // Keep arc petals spacious (~62pt arc width) while fitting up to 6 windows gracefully around anchor
        let minStep: CGFloat = 24 * .pi / 180
        let maxStep: CGFloat = 34 * .pi / 180
        let ideal = 72 / max(120, outerRadius)
        let clamped = min(max(ideal, minStep), maxStep)
        if count > 5 {
            return min(clamped, (165 * .pi / 180) / CGFloat(count))
        }
        return clamped
    }

    static func windowFanSlots(
        count: Int,
        anchorAngle: CGFloat,
        layout: Layout
    ) -> [WindowFanSlot] {
        guard count > 0 else { return [] }
        let rIn = windowFanInnerRadius(for: layout)
        let rOut = windowFanOuterRadius(for: layout)
        let rMid = (rIn + rOut) / 2
        let step = windowFanStep(count: count, outerRadius: rMid)

        return (0..<count).map { i in
            let offset = (CGFloat(i) - CGFloat(count - 1) / 2.0) * step
            let angle = anchorAngle + offset
            let pos = CGPoint(
                x: layout.center.x + cos(angle) * rMid,
                y: layout.center.y + sin(angle) * rMid
            )
            return WindowFanSlot(
                index: i,
                angle: angle,
                position: pos,
                startAngle: angle - step / 2,
                endAngle: angle + step / 2,
                innerRadius: rIn,
                outerRadius: rOut
            )
        }
    }

    static func windowFanHitIndex(
        at point: CGPoint,
        count: Int,
        anchorAngle: CGFloat,
        layout: Layout,
        allowOvershoot: Bool = true
    ) -> Int? {
        guard count > 0 else { return nil }
        let dx = point.x - layout.center.x
        let dy = point.y - layout.center.y
        let dist = hypot(dx, dy)
        let rIn = windowFanInnerRadius(for: layout) - 2
        let rOut = allowOvershoot ? (windowFanOuterRadius(for: layout) + 70) : (windowFanOuterRadius(for: layout) + 4)
        guard dist >= rIn, dist <= rOut else { return nil }

        let rMid = (windowFanInnerRadius(for: layout) + windowFanOuterRadius(for: layout)) / 2
        let step = windowFanStep(count: count, outerRadius: rMid)
        let rawAngle = atan2(dy, dx)
        let diff = atan2(sin(rawAngle - anchorAngle), cos(rawAngle - anchorAngle))
        let halfSpan = (CGFloat(count) / 2.0) * step + 0.04
        guard abs(diff) <= halfSpan else { return nil }

        let idx = Int(floor((diff + halfSpan) / step))
        return min(count - 1, max(0, idx))
    }

    /// Returns true if pointer is flung well past the outer rim (for opt-in Fling-to-Quit).
    static func isFlingQuitDistance(at point: CGPoint, layout: Layout) -> Bool {
        let dist = hypot(point.x - layout.center.x, point.y - layout.center.y)
        return dist >= layout.outerGlassRadius + 64
    }
}
