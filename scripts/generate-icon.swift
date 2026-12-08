import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: swift generate-icon.swift <output-png-path>\n", stderr)
    exit(1)
}

let outPath = CommandLine.arguments[1]
let size: CGFloat = 1024

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(size),
    pixelsHigh: Int(size),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    fputs("Failed to allocate bitmap\n", stderr)
    exit(1)
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
guard let ctx = NSGraphicsContext.current?.cgContext else { exit(1) }

ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

// Standard macOS icon inset (~100px on 1024px canvas)
let inset: CGFloat = 100
let cardRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let radius: CGFloat = 186

// Outer drop shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: NSColor.black.withAlphaComponent(0.32).cgColor)
let outerPath = NSBezierPath(roundedRect: cardRect, xRadius: radius, yRadius: radius)
NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.14, alpha: 1.0).setFill()
outerPath.fill()
ctx.restoreGState()

// Clip to squircle card
ctx.saveGState()
outerPath.addClip()

// Rich Apple graphite-obsidian vertical gradient
let colors = [
    NSColor(calibratedRed: 0.19, green: 0.21, blue: 0.26, alpha: 1.0).cgColor,
    NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.14, alpha: 1.0).cgColor,
    NSColor(calibratedRed: 0.06, green: 0.07, blue: 0.09, alpha: 1.0).cgColor,
] as CFArray
if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 0.55, 1.0]) {
    ctx.drawLinearGradient(
        grad,
        start: CGPoint(x: size / 2, y: cardRect.maxY),
        end: CGPoint(x: size / 2, y: cardRect.minY),
        options: []
    )
}

// Subtle top blue-white atmospheric specular bloom
let glowColors = [
    NSColor(calibratedRed: 0.04, green: 0.52, blue: 1.0, alpha: 0.26).cgColor,
    NSColor(calibratedRed: 0.04, green: 0.52, blue: 1.0, alpha: 0.0).cgColor,
] as CFArray
if let radial = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glowColors, locations: [0.0, 1.0]) {
    ctx.drawRadialGradient(
        radial,
        startCenter: CGPoint(x: size / 2, y: cardRect.maxY - 60),
        startRadius: 0,
        endCenter: CGPoint(x: size / 2, y: cardRect.maxY - 120),
        endRadius: 480,
        options: [.drawsBeforeStartLocation]
    )
}

// Shield outline path (centered in card)
let cx = size / 2
let cy = size / 2
let shield = NSBezierPath()
shield.move(to: CGPoint(x: cx, y: cy + 250))
shield.line(to: CGPoint(x: cx + 210, y: cy + 165))
shield.line(to: CGPoint(x: cx + 210, y: cy + 12))
shield.curve(
    to: CGPoint(x: cx, y: cy - 255),
    controlPoint1: CGPoint(x: cx + 210, y: cy - 120),
    controlPoint2: CGPoint(x: cx + 115, y: cy - 210)
)
shield.curve(
    to: CGPoint(x: cx - 210, y: cy + 12),
    controlPoint1: CGPoint(x: cx - 115, y: cy - 210),
    controlPoint2: CGPoint(x: cx - 210, y: cy - 120)
)
shield.line(to: CGPoint(x: cx - 210, y: cy + 165))
shield.close()

// Translucent glass fill inside shield
NSColor.white.withAlphaComponent(0.08).setFill()
shield.fill()

// Crisp white shield stroke
NSColor.white.withAlphaComponent(0.92).setStroke()
shield.lineWidth = 28
shield.lineJoinStyle = .round
shield.stroke()

// Crisp Apple System Blue cursor arrow centered inside shield
let cursor = NSBezierPath()
cursor.move(to: CGPoint(x: cx - 64, y: cy + 104))
cursor.line(to: CGPoint(x: cx + 96, y: cy - 10))
cursor.line(to: CGPoint(x: cx + 14, y: cy - 24))
cursor.line(to: CGPoint(x: cx - 24, y: cy - 106))
cursor.close()

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 20, color: NSColor(calibratedRed: 0.04, green: 0.52, blue: 1.0, alpha: 0.45).cgColor)
NSColor(calibratedRed: 0.04, green: 0.52, blue: 1.0, alpha: 1.0).setFill()
cursor.fill()
ctx.restoreGState()

NSColor.white.withAlphaComponent(0.92).setStroke()
cursor.lineWidth = 10
cursor.lineJoinStyle = .round
cursor.stroke()

// Inner hairline rim
ctx.restoreGState()
let rim = NSBezierPath(roundedRect: cardRect.insetBy(dx: 2, dy: 2), xRadius: radius - 2, yRadius: radius - 2)
NSColor.white.withAlphaComponent(0.18).setStroke()
rim.lineWidth = 4
rim.stroke()

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}
try png.write(to: URL(fileURLWithPath: outPath))
print("Generated icon PNG: \(outPath)")
