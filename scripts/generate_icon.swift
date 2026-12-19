#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation
import ImageIO

// Packs a 1024x1024 artwork image into an authentic macOS squircle-masked AppIcon.icns (16..1024px @1x/@2x),
// and optionally writes a 512x512 squircle PNG preview (e.g. docs/icon.png).
// Usage: swift scripts/generate_icon.swift [sourceImagePath] [outputIcnsPath] [outputPreviewPngPath]

let fm = FileManager.default
let args = Array(CommandLine.arguments.dropFirst())
let sourcePath: String?
let outPath: String
let previewPngPath: String?

if args.count >= 3 {
    sourcePath = args[0]
    outPath = args[1]
    previewPngPath = args[2]
} else if args.count == 2 {
    sourcePath = args[0]
    outPath = args[1]
    previewPngPath = nil
} else if args.count == 1 {
    if args[0].lowercased().hasSuffix(".icns") {
        sourcePath = nil
        outPath = args[0]
    } else {
        sourcePath = args[0]
        outPath = "Resources/AppIcon.icns"
    }
    previewPngPath = nil
} else {
    sourcePath = nil
    outPath = "Resources/AppIcon.icns"
    previewPngPath = nil
}

let sourceImage: CGImage? = {
    guard let p = sourcePath else { return nil }
    let url = URL(fileURLWithPath: p)
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        fputs("Failed to load image at \(p)\n", stderr)
        exit(1)
    }
    return cg
}()

let outURL = URL(fileURLWithPath: outPath)
try fm.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data {
    let s = CGFloat(size)
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // Authentic macOS icon grid inset (~9.5% margin, 22.5% squircle radius)
    let inset = s * 0.095
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225
    let bgPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Subtle macOS Dock drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.018),
        blur: s * 0.038,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.44)
    )
    ctx.addPath(bgPath)
    ctx.setFillColor(CGColor(red: 0.04, green: 0.05, blue: 0.07, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to macOS squircle
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    if let img = sourceImage {
        // Fill squircle cleanly with slight 4% center zoom so edges stay 100% bleed-free
        let drawRect = rect.insetBy(dx: -rect.width * 0.02, dy: -rect.height * 0.02)
        ctx.draw(img, in: drawRect)
    } else {
        // Clean obsidian + sky-blue orb fallback
        let bgColors = [
            CGColor(red: 0.04, green: 0.05, blue: 0.07, alpha: 1.0),
            CGColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 1.0)
        ] as CFArray
        let bgGrad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 1.0])!
        ctx.drawLinearGradient(bgGrad, start: CGPoint(x: s * 0.5, y: rect.maxY), end: CGPoint(x: s * 0.5, y: rect.minY), options: [])

        let center = CGPoint(x: s * 0.5, y: s * 0.5)
        let orbR = rect.width * 0.28
        let orbColors = [
            CGColor(red: 0.55, green: 0.86, blue: 1.0, alpha: 1.0),
            CGColor(red: 0.14, green: 0.54, blue: 0.98, alpha: 1.0)
        ] as CFArray
        let orbGrad = CGGradient(colorsSpace: cs, colors: orbColors, locations: [0.0, 1.0])!
        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: center.x - orbR, y: center.y - orbR, width: orbR * 2, height: orbR * 2))
        ctx.clip()
        ctx.drawRadialGradient(
            orbGrad,
            startCenter: CGPoint(x: center.x - orbR * 0.28, y: center.y + orbR * 0.28),
            startRadius: 0,
            endCenter: center,
            endRadius: orbR * 1.15,
            options: []
        )
        ctx.restoreGState()
    }

    // Crisp Apple glass inner rim highlight
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
    ctx.setLineWidth(max(1.0, s * 0.009))
    ctx.addPath(bgPath)
    ctx.strokePath()

    ctx.restoreGState()

    let cgImg = ctx.makeImage()!
    let data = NSMutableData()
    let dest = CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, cgImg, nil)
    CGImageDestinationFinalize(dest)
    return data as Data
}

// Standard macOS .icns container (raw PNG chunks: 16..1024px @1x/@2x)
let chunks: [(String, Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("icp6", 64),
    ("ic07", 128),
    ("ic08", 256),
    ("ic09", 512),
    ("ic10", 1024),
    ("ic11", 32),
    ("ic12", 64),
    ("ic13", 256),
    ("ic14", 512)
]

var body = Data()
for (fourCC, px) in chunks {
    let png = renderIcon(size: px)
    body.append(contentsOf: fourCC.utf8)
    var chunkLen = UInt32(png.count + 8).bigEndian
    withUnsafeBytes(of: &chunkLen) { body.append(contentsOf: $0) }
    body.append(png)
}

var icns = Data()
icns.append(contentsOf: "icns".utf8)
var totalLen = UInt32(body.count + 8).bigEndian
withUnsafeBytes(of: &totalLen) { icns.append(contentsOf: $0) }
icns.append(body)

try icns.write(to: outURL, options: .atomic)
print("Generated \(outURL.path) (\(icns.count) bytes)")

if let pngPath = previewPngPath {
    let pngURL = URL(fileURLWithPath: pngPath)
    try fm.createDirectory(at: pngURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    let previewPNG = renderIcon(size: 512)
    try previewPNG.write(to: pngURL, options: .atomic)
    print("Generated \(pngURL.path) (\(previewPNG.count) bytes)")
}
