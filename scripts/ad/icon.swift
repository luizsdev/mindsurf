// Draws the app icon: the cloud and its ring of water, over the engraved waves. Writes <folder>/icon.png at 1024 px.
import AppKit
import SwiftUI

@main struct Icon {
    @MainActor static func main() throws {
        let c = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.translateBy(x: 0, y: 1024); c.scaleBy(x: 1, y: -1)
        let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
        let shape = RoundedRectangle(cornerRadius: 186, style: .continuous).path(in: tile).cgPath
        c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: CGColor(gray: 0, alpha: 0.28)); c.addPath(shape); c.setFillColor(.white); c.fillPath(); c.restoreGState()
        c.saveGState(); c.addPath(shape); c.clip()
        let sky = CGGradient(colorsSpace: nil, colors: [CGColor(srgbRed: 0.88, green: 0.93, blue: 1, alpha: 1), .white] as CFArray, locations: [0, 0.8])!
        c.drawLinearGradient(sky, start: CGPoint(x: 0, y: 100), end: CGPoint(x: 0, y: 924), options: [])
        let sea = Porcelain.panorama!.cgImage(forProposedRect: nil, context: nil, hints: nil)!, h = 700.0, w = h * Double(sea.width) / Double(sea.height)
        c.saveGState(); c.setAlpha(0.42); c.setBlendMode(.multiply); c.translateBy(x: 512 - w / 2, y: 960); c.scaleBy(x: 1, y: -1); c.interpolationQuality = .high
        c.draw(sea, in: CGRect(x: 0, y: 0, width: w, height: h)); c.restoreGState()
        var ribbon = SurfRibbon(.calm)
        // The moment when the water is widest in front, on the left.
        ribbon.advance(0.1, mood: .calm, level: 0)
        for _ in 0..<Int(CommandLine.arguments[2])! { ribbon.advance(1 / 60, mood: .calm, level: 0) }
        let size = 7.9
        c.translateBy(x: 512 - SurfRibbon.canvas.width / 2 * size, y: 486 - SurfRibbon.canvas.height / 2 * size); c.scaleBy(x: size, y: size)
        paint(c, ribbon.shape(), SurfMark.cloudImage(scale: 16)!, scale: 16)
        c.restoreGState()
        try NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
    }
}
