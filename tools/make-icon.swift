// make-icon.swift — generates AppIcon.iconset (and prints the path).
//
// Vector-drawn so every size is crisp. Concept: macOS rounded-square, Claude
// coral gradient, a dark "Touch Bar" with three buttons in the app's real
// state colours (orange / blue / green), and the Claude sunburst above.
//
// Usage: swift make-icon.swift <output.iconset-dir>

import AppKit

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    NSColor(srgbRed: r/255, green: g/255, blue: b/255, alpha: a).cgColor
}

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func drawIcon(size S: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let g = ctx.cgContext

    g.clear(CGRect(x: 0, y: 0, width: S, height: S))

    // ── Rounded-square background with coral gradient ──────────────────
    let pad = S * 0.06
    let inner = S - 2 * pad
    let bgRect = CGRect(x: pad, y: pad, width: inner, height: inner)
    let bgRadius = inner * 0.2237      // Apple's squircle-ish corner ratio

    g.saveGState()
    g.addPath(rounded(bgRect, bgRadius))
    g.clip()
    let grad = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [rgb(232, 142, 96), rgb(196, 90, 56)] as CFArray,
        locations: [0, 1])!
    g.drawLinearGradient(grad, start: CGPoint(x: 0, y: S), end: CGPoint(x: 0, y: 0), options: [])
    g.restoreGState()

    // ── Claude sunburst (upper area) ───────────────────────────────────
    let cx = S / 2
    let cy = pad + inner * 0.66
    let rays = 12
    let rInner = inner * 0.050
    let rOuterLong = inner * 0.170
    let rOuterShort = inner * 0.130
    let thick = inner * 0.030
    g.setStrokeColor(rgb(245, 237, 226))   // warm cream
    g.setLineWidth(thick)
    g.setLineCap(.round)
    for i in 0..<rays {
        let a = CGFloat(i) * (2 * .pi / CGFloat(rays))
        let outer = (i % 2 == 0) ? rOuterLong : rOuterShort
        g.move(to: CGPoint(x: cx + cos(a) * rInner, y: cy + sin(a) * rInner))
        g.addLine(to: CGPoint(x: cx + cos(a) * outer, y: cy + sin(a) * outer))
    }
    g.strokePath()

    // ── Dark "Touch Bar" pill ──────────────────────────────────────────
    let barW = inner * 0.66
    let barH = inner * 0.26
    let barX = (S - barW) / 2
    let barY = pad + inner * 0.135
    let barRect = CGRect(x: barX, y: barY, width: barW, height: barH)
    g.addPath(rounded(barRect, barH * 0.34))
    g.setFillColor(rgb(28, 26, 25))
    g.fillPath()

    // ── Three state-coloured buttons ───────────────────────────────────
    let n = 3
    let insetX = barH * 0.30
    let insetY = barH * 0.22
    let gap = barW * 0.055
    let areaW = barW - 2 * insetX
    let btnW = (areaW - gap * CGFloat(n - 1)) / CGFloat(n)
    let btnH = barH - 2 * insetY
    let stateColors = [rgb(255, 159, 10), rgb(10, 132, 255), rgb(52, 199, 89)]
    for i in 0..<n {
        let x = barX + insetX + CGFloat(i) * (btnW + gap)
        let r = CGRect(x: x, y: barY + insetY, width: btnW, height: btnH)
        g.addPath(rounded(r, btnH * 0.32))
        g.setFillColor(stateColors[i])
        g.fillPath()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func write(_ rep: NSBitmapImageRep, to name: String) {
    guard let data = rep.representation(using: .png, properties: [:]) else { return }
    try? data.write(to: URL(fileURLWithPath: "\(outDir)/\(name)"))
}

// iconset entries: (pixel size, filename)
let entries: [(CGFloat, String)] = [
    (16,   "icon_16x16.png"),
    (32,   "icon_16x16@2x.png"),
    (32,   "icon_32x32.png"),
    (64,   "icon_32x32@2x.png"),
    (128,  "icon_128x128.png"),
    (256,  "icon_128x128@2x.png"),
    (256,  "icon_256x256.png"),
    (512,  "icon_256x256@2x.png"),
    (512,  "icon_512x512.png"),
    (1024, "icon_512x512@2x.png"),
]

// Render each distinct pixel size once, reuse for duplicate dimensions.
var cache: [Int: NSBitmapImageRep] = [:]
for (size, name) in entries {
    let key = Int(size)
    let rep = cache[key] ?? drawIcon(size: size)
    cache[key] = rep
    write(rep, to: name)
}

print(outDir)
