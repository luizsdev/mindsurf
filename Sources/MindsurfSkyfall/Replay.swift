import AppKit
import ImageIO
import JarvisCore

struct Replay {
    let frame: CapturedFrame
    let image: CGImage

    static func render(_ size: CGSize, _ draw: () -> Void) throws -> CGImage {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width),
            pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw ProbeError("Invalid dimensions") }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        draw()
        guard let image = bitmap.cgImage else { throw ProbeError("Rendering failed") }
        return image
    }

    static let buttons = ["Open", "Edit", "Save", "Back", "Export", "Back"]
    static func box(_ i: Int) -> CGRect {
        CGRect(x: 60 + 300 * (i % 3), y: 120 + 240 * (i / 3), width: 240, height: 60)
    }

    static func fixture() throws -> CGImage {
        try render(CGSize(width: 960, height: 540)) {
            NSColor(white: 0.12, alpha: 1).setFill()
            CGRect(x: 0, y: 0, width: 960, height: 540).fill()
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            for (i, name) in buttons.enumerated() {
                var rect = box(i)
                rect.origin.y = 540 - rect.maxY
                NSColor(red: 0.13, green: 0.32, blue: 0.62, alpha: 1).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).fill()
                (name as NSString).draw(in: rect.insetBy(dx: 0, dy: 15), withAttributes: [
                    .foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 23), .paragraphStyle: style])
            }
        }
    }

    init(file: String?) throws {
        if let file {
            let url = URL(fileURLWithPath: file)
            let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard info.isRegularFile == true, let bytes = info.fileSize, bytes <= 32 * 1024 * 1024,
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let type = CGImageSourceGetType(source) as String?, ["public.png", "public.jpeg"].contains(type),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1280
                  ] as CFDictionary) else { throw ProbeError("Expected a local PNG or JPEG up to 32 MiB") }
            image = cg
        } else {
            image = try Self.fixture()
        }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.92])
        else { throw ProbeError("Cannot encode frame") }
        frame = CapturedFrame(jpegData: jpeg, logicalBounds: bounds, encodedSize: bounds.size,
                              dHash: 0, captureMs: 0, isWindowCrop: false, redactedCount: 0, cursorInImage: nil)
    }

    func mark(_ point: CGPoint, at url: URL) throws {
        let preview = try Self.render(frame.encodedSize) {
            NSGraphicsContext.current?.cgContext.draw(image, in: frame.logicalBounds)
            let ring = NSBezierPath(ovalIn: CGRect(x: point.x - 15, y: frame.encodedSize.height - point.y - 15,
                                                   width: 30, height: 30))
            for (color, width) in [(NSColor.white, 7.0), (NSColor.red, 4.0)] {
                color.setStroke()
                ring.lineWidth = width
                ring.stroke()
            }
        }
        guard let png = NSBitmapImageRep(cgImage: preview).representation(using: .png, properties: [:])
        else { throw ProbeError("Cannot encode preview") }
        try png.write(to: url, options: .withoutOverwriting)
    }
}
