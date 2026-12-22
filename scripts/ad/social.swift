// Draws the picture GitHub and social sites show with a link. Usage: social <out.png>, 2560x1280.
import AppKit
import SwiftUI

@main struct Social {
    @MainActor static func main() throws {
        let W = 2560.0, H = 1280.0
        let c = CGContext(data: nil, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.translateBy(x: 0, y: H); c.scaleBy(x: 1, y: -1); c.interpolationQuality = .high
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        let sky = CGGradient(colorsSpace: nil, colors: [CGColor(srgbRed: 0.90, green: 0.94, blue: 1, alpha: 1), .white] as CFArray, locations: [0, 0.85])!
        c.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: H), options: [])
        let sea = Porcelain.panorama!.cgImage(forProposedRect: nil, context: nil, hints: nil)!, h = W * Double(sea.height) / Double(sea.width)
        c.saveGState(); c.setAlpha(0.42); c.setBlendMode(.multiply); c.translateBy(x: 0, y: H + 130); c.scaleBy(x: 1, y: -1)
        c.draw(sea, in: CGRect(x: 0, y: 0, width: W, height: h)); c.restoreGState()
        var ribbon = SurfRibbon(.calm)
        for _ in 0..<126 { ribbon.advance(1 / 60, mood: .calm, level: 0) }
        let size = 10.4
        c.saveGState(); c.translateBy(x: W / 2 - SurfRibbon.canvas.width / 2 * size, y: 470 - SurfRibbon.canvas.height / 2 * size); c.scaleBy(x: size, y: size)
        paint(c, ribbon.shape(), SurfMark.cloudImage(scale: 22)!, scale: 22); c.restoreGState()
        func write(_ s: String, _ y: Double, _ size: Double, _ weight: NSFont.Weight, _ alpha: Double) {
            let a = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .kern: -size * 0.02,
                .foregroundColor: NSColor(srgbRed: 0.035, green: 0.094, blue: 0.286, alpha: alpha)]), box = a.size()
            a.draw(at: CGPoint(x: (W - box.width) / 2, y: y - box.height / 2))
        }
        write("Mindsurf", 862, 176, .bold, 1)
        write("Open-source voice assistant for macOS", 1006, 62, .medium, 0.8)
        try NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
    }
}
