#!/usr/bin/env swift
import AppKit

/// Generates an Apple HIG macOS squircle AppIcon.icns (and optional 512px preview PNG) for KeyDeck (瞬切).

let args = CommandLine.arguments
guard args.count >= 2 else {
    fputs("Usage: make_icon.swift <output.icns> [preview.png]\n", stderr)
    exit(1)
}
let outIcnsPath = args[1]
let previewPngPath = args.count >= 3 ? args[2] : nil

func roundedPath(_ rect: CGRect, radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
}

func renderIcon(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // 1. Apple macOS Squircle Base with calibrated ambient shadow
    let inset = s * 0.095
    let bgRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let corner = bgRect.width * 0.225
    let bgPath = roundedPath(bgRect, radius: corner)

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.02),
        blur: s * 0.045,
        color: NSColor.black.withAlphaComponent(0.32).cgColor
    )
    NSColor(calibratedRed: 0.09, green: 0.14, blue: 0.28, alpha: 1.0).setFill()
    bgPath.fill()
    ctx.restoreGState()

    ctx.saveGState()
    bgPath.addClip()

    // Deep midnight sapphire-slate backdrop (matching EdgeShelf family aesthetic)
    let bgGrad = NSGradient(colorsAndLocations:
        (NSColor(calibratedRed: 0.16, green: 0.30, blue: 0.62, alpha: 1.0), 0.0),
        (NSColor(calibratedRed: 0.09, green: 0.15, blue: 0.33, alpha: 1.0), 0.58),
        (NSColor(calibratedRed: 0.05, green: 0.08, blue: 0.18, alpha: 1.0), 1.0)
    )!
    bgGrad.draw(in: bgRect, angle: -62)

    // Soft top-left luminous sky glow
    let glow1 = CGPoint(x: bgRect.minX + bgRect.width * 0.20, y: bgRect.maxY - bgRect.height * 0.16)
    NSGradient(colors: [
        NSColor(calibratedRed: 0.36, green: 0.78, blue: 1.0, alpha: 0.44),
        NSColor(calibratedRed: 0.36, green: 0.78, blue: 1.0, alpha: 0.0)
    ])!.draw(fromCenter: glow1, radius: 0, toCenter: glow1, radius: bgRect.width * 0.68, options: [])

    // Subtle bottom-right warm indigo glow
    let glow2 = CGPoint(x: bgRect.maxX - bgRect.width * 0.18, y: bgRect.minY + bgRect.height * 0.15)
    NSGradient(colors: [
        NSColor(calibratedRed: 0.48, green: 0.34, blue: 0.96, alpha: 0.28),
        NSColor(calibratedRed: 0.48, green: 0.34, blue: 0.96, alpha: 0.0)
    ])!.draw(fromCenter: glow2, radius: 0, toCenter: glow2, radius: bgRect.width * 0.52, options: [])

    // 2. Frosted Glass Switcher Pill Bar — cleanly inset inside the squircle
    let barW = bgRect.width * 0.84
    let barH = bgRect.height * 0.39
    let barRect = CGRect(
        x: bgRect.midX - barW / 2,
        y: bgRect.midY - barH / 2 + bgRect.height * 0.03,
        width: barW,
        height: barH
    )
    let barPath = roundedPath(barRect, radius: barH * 0.36)

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.024),
        blur: s * 0.055,
        color: NSColor.black.withAlphaComponent(0.45).cgColor
    )
    let barGrad = NSGradient(colors: [
        NSColor(calibratedWhite: 1.0, alpha: 0.25),
        NSColor(calibratedWhite: 0.86, alpha: 0.12)
    ])!
    barGrad.draw(in: barPath, angle: -90)
    ctx.restoreGState()

    NSColor.white.withAlphaComponent(0.40).setStroke()
    barPath.lineWidth = max(1.0, s * 0.008)
    barPath.stroke()

    // 3. Three harmonious app tiles comfortably INSIDE the glass pill (1, 2, 3 left-to-right!)
    let tileSize = barH * 0.64
    let gap = (barW - tileSize * 3) / 4.2
    let totalTilesW = tileSize * 3 + gap * 2
    let startX = barRect.midX - totalTilesW / 2
    let baseY = barRect.midY - tileSize / 2

    // Tile 1 — Luminous White Active Hero Tile (slightly raised + crisp ⌘ glyph)
    let tile1Rect = CGRect(x: startX, y: baseY + s * 0.005, width: tileSize, height: tileSize)
    drawAppTile(
        ctx: ctx,
        rect: tile1Rect,
        topColor: NSColor(calibratedRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
        bottomColor: NSColor(calibratedRed: 0.89, green: 0.93, blue: 0.99, alpha: 1.0),
        shadowScale: s,
        elevated: true
    )
    let cmdAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: tileSize * 0.50, weight: .semibold),
        .foregroundColor: NSColor(calibratedRed: 0.14, green: 0.42, blue: 0.96, alpha: 1.0)
    ]
    let cmdStr = NSAttributedString(string: "⌘", attributes: cmdAttrs)
    let cmdSz = cmdStr.size()
    cmdStr.draw(at: NSPoint(x: tile1Rect.midX - cmdSz.width / 2, y: tile1Rect.midY - cmdSz.height / 2 - tileSize * 0.02))

    // Tile 2 — Vibrant Sky Cyan Tile with minimal abstract glyph
    let tile2Rect = CGRect(x: startX + tileSize + gap, y: baseY, width: tileSize, height: tileSize)
    drawAppTile(
        ctx: ctx,
        rect: tile2Rect,
        topColor: NSColor(calibratedRed: 0.36, green: 0.84, blue: 1.0, alpha: 1.0),
        bottomColor: NSColor(calibratedRed: 0.12, green: 0.52, blue: 0.97, alpha: 1.0),
        shadowScale: s,
        elevated: false
    )
    // Crisp white inner accent pill
    let inner2 = tile2Rect.insetBy(dx: tileSize * 0.25, dy: tileSize * 0.32)
    NSColor.white.withAlphaComponent(0.85).setFill()
    roundedPath(inner2, radius: inner2.height * 0.36).fill()

    // Tile 3 — Warm Sunset Amber Tile with minimal circle accent
    let tile3Rect = CGRect(x: startX + (tileSize + gap) * 2, y: baseY, width: tileSize, height: tileSize)
    drawAppTile(
        ctx: ctx,
        rect: tile3Rect,
        topColor: NSColor(calibratedRed: 1.0, green: 0.78, blue: 0.34, alpha: 1.0),
        bottomColor: NSColor(calibratedRed: 0.98, green: 0.48, blue: 0.24, alpha: 1.0),
        shadowScale: s,
        elevated: false
    )
    let inner3 = tile3Rect.insetBy(dx: tileSize * 0.28, dy: tileSize * 0.28)
    NSColor.white.withAlphaComponent(0.85).setFill()
    NSBezierPath(ovalIn: inner3).fill()

    // 4. Signature Circular Shortcut Badges ("1", "2", "3") cleanly perched on each tile's top-right corner!
    let badgeD = tileSize * 0.44
    drawBadge(ctx: ctx, tileRect: tile1Rect, diameter: badgeD, label: "1", highlighted: true, scale: s)
    drawBadge(ctx: ctx, tileRect: tile2Rect, diameter: badgeD * 0.92, label: "2", highlighted: false, scale: s)
    drawBadge(ctx: ctx, tileRect: tile3Rect, diameter: badgeD * 0.92, label: "3", highlighted: false, scale: s)

    // 5. Crisp twin keycap-tap indicator pills below the bar (subtle double-tap signature)
    let pillW = bgRect.width * 0.16
    let pillH = s * 0.036
    let pillGap = s * 0.032
    let pillY = barRect.minY - bgRect.height * 0.14
    let leftTap = CGRect(x: bgRect.midX - pillW - pillGap / 2, y: pillY, width: pillW, height: pillH)
    let rightTap = CGRect(x: bgRect.midX + pillGap / 2, y: pillY, width: pillW, height: pillH)

    NSColor.white.withAlphaComponent(0.28).setFill()
    roundedPath(leftTap, radius: pillH / 2).fill()

    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.03, color: NSColor(calibratedRed: 0.35, green: 0.80, blue: 1.0, alpha: 0.65).cgColor)
    NSColor(calibratedRed: 0.44, green: 0.84, blue: 1.0, alpha: 0.96).setFill()
    roundedPath(rightTap, radius: pillH / 2).fill()
    ctx.restoreGState()

    // 6. Apple-style outer squircle inner rim highlight
    let rimPath = roundedPath(bgRect.insetBy(dx: max(0.5, s * 0.004), dy: max(0.5, s * 0.004)), radius: corner)
    NSColor.white.withAlphaComponent(0.25).setStroke()
    rimPath.lineWidth = max(1.0, s * 0.008)
    rimPath.stroke()

    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()

    return rep.representation(using: .png, properties: [:])!
}

func drawAppTile(
    ctx: CGContext,
    rect: CGRect,
    topColor: NSColor,
    bottomColor: NSColor,
    shadowScale s: CGFloat,
    elevated: Bool
) {
    let path = roundedPath(rect, radius: rect.width * 0.25)
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * (elevated ? 0.018 : 0.012)),
        blur: s * (elevated ? 0.04 : 0.024),
        color: NSColor.black.withAlphaComponent(elevated ? 0.40 : 0.26).cgColor
    )
    NSGradient(colors: [topColor, bottomColor])!.draw(in: path, angle: -90)
    ctx.restoreGState()

    NSColor.white.withAlphaComponent(elevated ? 0.72 : 0.30).setStroke()
    path.lineWidth = max(0.8, s * 0.006)
    path.stroke()
}

func drawBadge(ctx: CGContext, tileRect: CGRect, diameter: CGFloat, label: String, highlighted: Bool, scale s: CGFloat) {
    let center = CGPoint(
        x: tileRect.maxX - diameter * 0.16,
        y: tileRect.maxY - diameter * 0.14
    )
    let rect = CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
    let path = NSBezierPath(ovalIn: rect)

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.012),
        blur: s * 0.025,
        color: NSColor.black.withAlphaComponent(0.45).cgColor
    )
    (highlighted
        ? NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.14, alpha: 0.98)
        : NSColor(calibratedRed: 0.13, green: 0.14, blue: 0.18, alpha: 0.90)
    ).setFill()
    path.fill()
    ctx.restoreGState()

    NSColor.white.withAlphaComponent(highlighted ? 0.98 : 0.85).setStroke()
    path.lineWidth = max(1.0, s * (highlighted ? 0.013 : 0.010))
    path.stroke()

    if diameter >= 10 {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: diameter * 0.56, weight: .bold),
            .foregroundColor: NSColor.white.withAlphaComponent(highlighted ? 1.0 : 0.94)
        ]
        let str = NSAttributedString(string: label, attributes: attrs)
        let sz = str.size()
        str.draw(at: NSPoint(x: rect.midX - sz.width / 2, y: rect.midY - sz.height / 2 - diameter * 0.02))
    }
}

let entries: [(String, Int)] = [
    ("icp4", 16), ("icp5", 32), ("icp6", 64),
    ("ic07", 128), ("ic08", 256), ("ic09", 512), ("ic10", 1024),
    ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512)
]

func be32(_ v: UInt32) -> Data {
    var b = v.bigEndian
    return Data(bytes: &b, count: 4)
}

var body = Data()
for (tag, px) in entries {
    let png = renderIcon(size: px)
    body.append(tag.data(using: .ascii)!)
    body.append(be32(UInt32(png.count + 8)))
    body.append(png)
    if tag == "ic09", let preview = previewPngPath {
        try png.write(to: URL(fileURLWithPath: preview), options: .atomic)
    }
}

var icns = Data()
icns.append("icns".data(using: .ascii)!)
icns.append(be32(UInt32(body.count + 8)))
icns.append(body)
try icns.write(to: URL(fileURLWithPath: outIcnsPath), options: .atomic)
