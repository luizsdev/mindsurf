// Cuts the rounded tile out of the logo artwork and writes a macOS iconset.
// swift scripts/make_icon.swift Resources/Brand/logo-artwork.jpg build/icon/Mindsurf.iconset
// iconutil -c icns build/icon/Mindsurf.iconset -o Resources/AppIcon.icns
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

let args = CommandLine.arguments
guard args.count == 3, let source = NSImage(contentsOfFile: args[1])?.cgImage(forProposedRect: nil, context: nil, hints: nil)
else { fatalError("usage: make_icon.swift artwork output.iconset") }
let w = source.width, h = source.height
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
var px = [UInt8](repeating: 0, count: w * h * 4)
let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: srgb,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))

// Flood the pale backdrop from the border. White parts of the logo are walled off by the navy tile.
var mask = [UInt8](repeating: 255, count: w * h)
var queue: [Int] = []
func visit(_ i: Int) {
    if mask[i] == 255, min(px[i * 4], px[i * 4 + 1], px[i * 4 + 2]) > 115 { mask[i] = 0; queue.append(i) }
}
for x in 0..<w { visit(x); visit((h - 1) * w + x) }
for y in 0..<h { visit(y * w); visit(y * w + w - 1) }
while let i = queue.popLast() {
    let x = i % w, y = i / w
    if x > 0 { visit(i - 1) }
    if x < w - 1 { visit(i + 1) }
    if y > 0 { visit(i - w) }
    if y < h - 1 { visit(i + w) }
}
var minX = w, maxX = 0, minY = h, maxY = 0
for y in 0..<h { for x in 0..<w where mask[y * w + x] == 255 {
    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
} }
print("tile x \(minX)...\(maxX) y \(minY)...\(maxY) of \(w)x\(h)")
let maskImage = CGContext(data: &mask, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!.makeImage()!

// Trim the antialiased fringe, then soften the edge.
let erode = CIFilter.morphologyMinimum()
erode.inputImage = CIImage(cgImage: maskImage, options: [.colorSpace: NSNull()])
erode.radius = 3
let cut = CIFilter.blendWithMask()
cut.inputImage = CIImage(cgImage: ctx.makeImage()!)
cut.backgroundImage = CIImage.empty()
cut.maskImage = erode.outputImage!.applyingGaussianBlur(sigma: 0.8)
let tileRect = CGRect(x: minX + 3, y: h - 1 - maxY + 3, width: maxX - minX - 5, height: maxY - minY - 5)
let tile = CIContext().createCGImage(cut.outputImage!, from: tileRect, format: .RGBA8, colorSpace: srgb)!

try FileManager.default.createDirectory(atPath: args[2], withIntermediateDirectories: true)
for side in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = side * scale, k = CGFloat(n) / 1024
        let out = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        out.interpolationQuality = .high
        out.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 20 * k, color: CGColor(gray: 0, alpha: 0.3))
        out.draw(tile, in: CGRect(x: 100 * k, y: 100 * k, width: 824 * k, height: 824 * k))
        let png = NSBitmapImageRep(cgImage: out.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: URL(fileURLWithPath: args[2]).appendingPathComponent("icon_\(side)x\(side)\(scale == 2 ? "@2x" : "").png"))
    }
}
