import AppKit

/// A breaking wave as a one-color template image. macOS tints it black or white to match the menu bar.
/// The cloud logo needs its gradients to read, so it is not used at this size.
enum MenuBarGlyph {
    /// Filled while Mindsurf is listening or working, outlined while the microphone is off.
    static func image(filled: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 21.6, height: 16), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setFillColor(.black)
            context.setStrokeColor(.black)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.setLineWidth(1.4)
            context.addPath(wave)
            if filled { context.fillPath() } else { context.strokePath() }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Mindsurf"
        return image
    }

    private static var wave: CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 1, y: 13.8))
        // Up the back to the crest, over to the lip, then down the hollow.
        path.addCurve(to: CGPoint(x: 12.2, y: 1.6), control1: CGPoint(x: 4.6, y: 12.4), control2: CGPoint(x: 4.6, y: 1.8))
        path.addCurve(to: CGPoint(x: 18.4, y: 7.6), control1: CGPoint(x: 16.2, y: 1.5), control2: CGPoint(x: 18.6, y: 4.2))
        path.addCurve(to: CGPoint(x: 13.2, y: 6.4), control1: CGPoint(x: 17.4, y: 5.6), control2: CGPoint(x: 14.8, y: 4.9))
        path.addCurve(to: CGPoint(x: 20.6, y: 13.8), control1: CGPoint(x: 10.8, y: 8.9), control2: CGPoint(x: 13.6, y: 13.6))
        path.closeSubpath()
        return path
    }
}
