#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_iconset_dir>\n", stderr)
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

func renderIcon(pixelSize: Int) -> Data {
    let size = CGFloat(pixelSize)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS Sequoia icon inset (~10% padding for Dock optical alignment)
    let pad = size * 0.085
    let rect = CGRect(x: pad, y: pad, width: size - pad * 2, height: size - pad * 2)
    // Superellipse with continuous curvature at the shoulder.
    let squircle = CGMutablePath()
    func coordinate(_ v: CGFloat) -> CGFloat {
        copysign(pow(abs(v), 2.0 / 5.0), v)
    }
    for step in 0..<720 {
        let angle = CGFloat(step) * .pi / 360
        let point = CGPoint(x: rect.midX + rect.width * 0.5 * coordinate(cos(angle)),
                            y: rect.midY + rect.height * 0.5 * coordinate(sin(angle)))
        if step == 0 { squircle.move(to: point) } else { squircle.addLine(to: point) }
    }
    squircle.closeSubpath()

    // Drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -size * 0.018),
        blur: size * 0.04,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.28)
    )
    ctx.addPath(squircle)
    ctx.setFillColor(CGColor(red: 0.09, green: 0.14, blue: 0.28, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Gradient background fill clipped to squircle
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    let bgColors = [
        CGColor(red: 0.09, green: 0.34, blue: 0.88, alpha: 1.0), // Top bright cobalt
        CGColor(red: 0.14, green: 0.18, blue: 0.48, alpha: 1.0), // Mid indigo
        CGColor(red: 0.08, green: 0.10, blue: 0.24, alpha: 1.0)  // Deep slate bottom
    ] as CFArray
    let gradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: rect.minX, y: rect.maxY),
        end: CGPoint(x: rect.maxX, y: rect.minY),
        options: []
    )

    // Subtle radial top-left glow
    let glowColors = [
        CGColor(red: 0.35, green: 0.78, blue: 1.0, alpha: 0.35),
        CGColor(red: 0.35, green: 0.78, blue: 1.0, alpha: 0.0)
    ] as CFArray
    let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0])!
    ctx.drawRadialGradient(
        glow,
        startCenter: CGPoint(x: rect.minX + rect.width * 0.25, y: rect.maxY - rect.height * 0.2),
        startRadius: 0,
        endCenter: CGPoint(x: rect.minX + rect.width * 0.25, y: rect.maxY - rect.height * 0.2),
        endRadius: rect.width * 0.65,
        options: []
    )

    // Inner glass border
    ctx.addPath(squircle)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
    ctx.setLineWidth(max(1, size * 0.012))
    ctx.strokePath()

    let highlight = CGGradient(colorsSpace: colorSpace, colors: [
        CGColor(gray: 1, alpha: 0.36), CGColor(gray: 1, alpha: 0)
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(highlight, start: CGPoint(x: rect.midX, y: rect.maxY),
                           end: CGPoint(x: rect.midX, y: rect.maxY - max(1, size / 100)), options: [])
    ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.008), blur: size * 0.014, color: CGColor(gray: 0, alpha: 0.18))

    // Git Branch Graph Emblem (crisp white + emerald accent node)
    let cxLeft = rect.minX + rect.width * 0.34
    let cxRight = rect.minX + rect.width * 0.67
    let yBottom = rect.minY + rect.height * 0.27
    let yTopLeft = rect.minY + rect.height * 0.73
    let yTopRight = rect.minY + rect.height * 0.65
    let strokeW = rect.width * 0.072
    let nodeR = rect.width * 0.088

    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    // Main vertical branch line
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.94))
    ctx.setLineWidth(strokeW)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: cxLeft, y: yBottom))
    ctx.addLine(to: CGPoint(x: cxLeft, y: yTopLeft))
    ctx.strokePath()

    // Smooth curved feature branch
    ctx.setStrokeColor(CGColor(red: 0.48, green: 0.92, blue: 0.78, alpha: 0.95))
    ctx.beginPath()
    ctx.move(to: CGPoint(x: cxLeft, y: yBottom))
    ctx.addCurve(
        to: CGPoint(x: cxRight, y: yTopRight),
        control1: CGPoint(x: cxLeft, y: rect.midY + rect.height * 0.02),
        control2: CGPoint(x: cxRight, y: rect.midY - rect.height * 0.06)
    )
    ctx.strokePath()

    func drawNode(center: CGPoint, fill: CGColor, ring: CGColor) {
        let outer = CGRect(x: center.x - nodeR, y: center.y - nodeR, width: nodeR * 2, height: nodeR * 2)
        ctx.setFillColor(ring)
        ctx.fillEllipse(in: outer)

        let innerR = nodeR * 0.56
        let inner = CGRect(x: center.x - innerR, y: center.y - innerR, width: innerR * 2, height: innerR * 2)
        ctx.setFillColor(fill)
        ctx.fillEllipse(in: inner)
    }

    let deepFill = CGColor(red: 0.09, green: 0.22, blue: 0.58, alpha: 1.0)
    let whiteRing = CGColor(red: 1, green: 1, blue: 1, alpha: 1.0)
    let mintRing = CGColor(red: 0.48, green: 0.96, blue: 0.78, alpha: 1.0)

    drawNode(center: CGPoint(x: cxLeft, y: yBottom), fill: deepFill, ring: whiteRing)
    drawNode(center: CGPoint(x: cxLeft, y: yTopLeft), fill: deepFill, ring: whiteRing)
    drawNode(center: CGPoint(x: cxRight, y: yTopRight), fill: deepFill, ring: mintRing)

    ctx.restoreGState()

    let cgImage = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: cgImage)
    return rep.representation(using: .png, properties: [:])!
}

let specs: [(name: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for spec in specs {
    let data = renderIcon(pixelSize: spec.pixels)
    try data.write(to: outputDir.appendingPathComponent(spec.name))
}
print("Generated iconset in \(outputDir.path)")
