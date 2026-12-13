import AppKit
import CoreGraphics
import Foundation

// Renders a crisp native macOS squircle app icon depicting the Philips SMP4000 SpeechMike Air.
guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: swift make-icon.swift <output-iconset-dir>\n", stderr)
    exit(1)
}

let outDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    guard let rep = NSBitmapImageRep(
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
    ) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    guard let ctx = NSGraphicsContext.current?.cgContext else { return nil }

    let inset = s * 0.08
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = cardRect.width * 0.225
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Background dark anodized graphite gradient
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()
    let bgColors = [
        CGColor(red: 0.16, green: 0.19, blue: 0.24, alpha: 1.0),
        CGColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 1.0),
    ] as CFArray
    if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(grad, start: CGPoint(x: s * 0.5, y: cardRect.maxY), end: CGPoint(x: s * 0.5, y: cardRect.minY), options: [])
    }

    // Subtle radial crimson/cyan ambient glow
    let glowColors = [
        CGColor(red: 0.96, green: 0.22, blue: 0.26, alpha: 0.25),
        CGColor(red: 0.96, green: 0.22, blue: 0.26, alpha: 0.0),
    ] as CFArray
    if let radial = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            radial,
            startCenter: CGPoint(x: s * 0.5, y: s * 0.56),
            startRadius: 0,
            endCenter: CGPoint(x: s * 0.5, y: s * 0.56),
            endRadius: s * 0.42,
            options: []
        )
    }
    ctx.restoreGState()

    // Crisp glass border
    ctx.addPath(cardPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
    ctx.setLineWidth(max(1, s * 0.014))
    ctx.strokePath()

    // SpeechMike handheld silhouette
    let bodyW = s * 0.34
    let bodyH = s * 0.68
    let bodyRect = CGRect(x: (s - bodyW) / 2, y: (s - bodyH) / 2, width: bodyW, height: bodyH)
    let bodyPath = CGPath(roundedRect: bodyRect, cornerWidth: bodyW * 0.36, cornerHeight: bodyW * 0.36, transform: nil)

    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.clip()
    let bodyColors = [
        CGColor(red: 0.32, green: 0.34, blue: 0.38, alpha: 1.0),
        CGColor(red: 0.15, green: 0.16, blue: 0.19, alpha: 1.0),
    ] as CFArray
    if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: bodyColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(grad, start: CGPoint(x: bodyRect.midX, y: bodyRect.maxY), end: CGPoint(x: bodyRect.midX, y: bodyRect.minY), options: [])
    }
    ctx.restoreGState()

    ctx.addPath(bodyPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.32))
    ctx.setLineWidth(max(1, s * 0.012))
    ctx.strokePath()

    // Top microphone grille
    let grilleW = bodyW * 0.56
    let grilleH = bodyH * 0.14
    let grilleRect = CGRect(x: bodyRect.midX - grilleW / 2, y: bodyRect.maxY - grilleH - bodyH * 0.08, width: grilleW, height: grilleH)
    let grillePath = CGPath(roundedRect: grilleRect, cornerWidth: grilleH / 2, cornerHeight: grilleH / 2, transform: nil)
    ctx.setFillColor(CGColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 0.9))
    ctx.addPath(grillePath)
    ctx.fillPath()

    // Glowing Red Record LED Bar
    let ledW = bodyW * 0.42
    let ledH = max(2, s * 0.026)
    let ledRect = CGRect(x: bodyRect.midX - ledW / 2, y: grilleRect.minY - ledH - s * 0.032, width: ledW, height: ledH)
    let ledPath = CGPath(roundedRect: ledRect, cornerWidth: ledH / 2, cornerHeight: ledH / 2, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.04, color: CGColor(red: 1.0, green: 0.18, blue: 0.22, alpha: 0.95))
    ctx.setFillColor(CGColor(red: 1.0, green: 0.24, blue: 0.26, alpha: 1.0))
    ctx.addPath(ledPath)
    ctx.fillPath()
    ctx.restoreGState()

    // Iconic circular Record button in center
    let recD = bodyW * 0.44
    let recRect = CGRect(x: bodyRect.midX - recD / 2, y: bodyRect.midY - recD * 0.18, width: recD, height: recD)
    ctx.setFillColor(CGColor(red: 0.92, green: 0.20, blue: 0.23, alpha: 1.0))
    ctx.fillEllipse(in: recRect)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.45))
    ctx.setLineWidth(max(1, s * 0.01))
    ctx.strokeEllipse(in: recRect)

    // Wireless Air arcs on left & right of mic head
    ctx.setStrokeColor(CGColor(red: 0.35, green: 0.78, blue: 1.0, alpha: 0.85))
    ctx.setLineCap(.round)
    ctx.setLineWidth(max(1.2, s * 0.022))
    let arcCenterY = grilleRect.midY
    for i in 1...2 {
        let radius = bodyW * 0.52 + CGFloat(i) * s * 0.068
        // Right arc
        ctx.addArc(center: CGPoint(x: bodyRect.midX, y: arcCenterY), radius: radius, startAngle: -0.45, endAngle: 0.45, clockwise: false)
        ctx.strokePath()
        // Left arc
        ctx.addArc(center: CGPoint(x: bodyRect.midX, y: arcCenterY), radius: radius, startAngle: .pi - 0.45, endAngle: .pi + 0.45, clockwise: false)
        ctx.strokePath()
    }

    // Lower F1-F4 button cluster dots
    let fY = bodyRect.minY + bodyH * 0.16
    let fW = bodyW * 0.26
    let fH = bodyH * 0.055
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.24))
    for row in 0..<2 {
        for col in 0..<2 {
            let fx = bodyRect.midX + (col == 0 ? -fW - s * 0.015 : s * 0.015)
            let fy = fY + CGFloat(row) * (fH + s * 0.02)
            let p = CGPath(roundedRect: CGRect(x: fx, y: fy, width: fW, height: fH), cornerWidth: fH * 0.4, cornerHeight: fH * 0.4, transform: nil)
            ctx.addPath(p)
            ctx.fillPath()
        }
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for (filename, size) in specs {
    guard let data = renderIcon(size: size) else {
        fputs("Failed to render \(filename)\n", stderr)
        exit(1)
    }
    try data.write(to: outDir.appendingPathComponent(filename))
}
print("Generated iconset at \(outDir.path)")
