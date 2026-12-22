// Draws the Mindsurf ad around a real recording of the app (build/ad/real.mov).
// Run ./scripts/ad/make.sh
import AppKit
import SwiftUI

let W = 1920.0, H = 1080.0, fps = 60.0, length = 25.5
let ink = NSColor(srgbRed: 0.035, green: 0.094, blue: 0.286, alpha: 1), blue = NSColor(srgbRed: 0.027, green: 0.235, blue: 0.949, alpha: 1)

/// Slow at both ends. Everything that moves in the film uses it.
func smooth(_ t: Double, _ a: Double, _ b: Double) -> Double { let x = min(1, max(0, (t - a) / (b - a))); return x * x * x * (x * (6 * x - 15) + 10) }
func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

// The recording starts here. The wait while the model thinks is cut, with a soft fade.
let rolls = 3.5, cut = rolls + 4.3, done = 16.5, finale = 19.0
/// Where the voice is heard, matching the ring in the recording.
let voice = rolls + 1.35

/// The mark over the recording follows what the app was doing then: it hears, thinks, draws and rests.
func mood(_ t: Double) -> SurfRibbon.Mood {
    if (0.4...2.0).contains(t) || (voice...voice + 1.5).contains(t) { return .voice }
    if t > voice + 1.5, t < cut { return .thinking }
    return t >= cut && t < done ? .acting : .calm
}
func level(_ t: Double) -> Double {
    if (0.4...1.8).contains(t) { return 0.24 + 0.10 * sin(t * 6) }
    return (voice...voice + 1.25).contains(t) ? 0.42 + 0.16 * sin(t * 9) : 0
}

// MARK: - Drawing helpers

func font(_ size: Double, _ weight: NSFont.Weight = .semibold) -> NSFont { .systemFont(ofSize: size, weight: weight) }
func attributed(_ s: String, _ f: NSFont, _ color: NSColor, tight: Double = 0.022) -> NSAttributedString {
    NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: color, .kern: -f.pointSize * tight])
}
func write(_ s: String, x: Double, y: Double, _ f: NSFont, _ color: NSColor = ink, centered: Bool = false, tight: Double = 0.022) {
    let a = attributed(s, f, color, tight: tight), size = a.size()
    a.draw(at: CGPoint(x: centered ? x - size.width / 2 : x, y: y - size.height / 2))
}
func round(_ r: CGRect, _ radius: Double) -> CGPath { CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil) }
func fill(_ c: CGContext, _ r: CGRect, _ radius: Double, _ color: NSColor) { c.addPath(round(r, radius)); c.setFillColor(color.cgColor); c.fillPath() }
func shadow(_ c: CGContext, _ y: Double, _ blur: Double, _ alpha: Double) {
    c.setShadow(offset: CGSize(width: 0, height: -y), blur: blur, color: ink.withAlphaComponent(alpha).cgColor)
}
func picture(_ c: CGContext, _ image: CGImage, _ r: CGRect) {
    c.saveGState(); c.translateBy(x: r.minX, y: r.maxY); c.scaleBy(x: 1, y: -1)
    c.interpolationQuality = .high; c.draw(image, in: CGRect(x: 0, y: 0, width: r.width, height: r.height)); c.restoreGState()
}

let folder = "build/ad/foot/"
var kept: [String: CGImage] = [:]
func page(_ name: String) -> CGImage {
    if let image = kept[name] { return image }
    let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: folder + name + ".jpg") as CFURL, nil)!
    let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)!
    if kept.count > 3 { kept.removeAll() }
    kept[name] = image
    return image
}
// MARK: - The recording

let sheet = CGRect(x: 552, y: 130, width: 1300, height: 1300.0 * 1898 / 3024)
/// The middle of the app's own mark inside the recording, and its size there.
let landing = CGPoint(x: sheet.minX + 1512 * 1300.0 / 3024, y: sheet.minY + 86 * 1300.0 / 3024), landingSize = 2.4 * 1300.0 / 3024

func recording(_ c: CGContext, _ t: Double) {
    c.saveGState(); shadow(c, 26, 74, 0.24); fill(c, sheet, 18, .white); c.restoreGState()
    c.saveGState(); c.addPath(round(sheet, 18)); c.clip()
    let first = min(294, max(1, Int((t - rolls) * fps) + 1)), second = min(636, max(1, Int((t - cut) * fps) + 1)), over = smooth(t, cut, cut + 0.55)
    if over < 1 { picture(c, page(String(format: "a-%04d", first)), sheet) }
    if over > 0 { c.setAlpha(over); picture(c, page(String(format: "b-%04d", second)), sheet) }
    c.setAlpha(1)
    // The recording is from build 74, whose ring still had an arrow. Its mark is covered with the empty bar beside it
    // and drawn again by the app's current code. Nothing else about the app's work is touched.
    let now = page(over < 1 ? String(format: "a-%04d", first) : String(format: "b-%04d", second))
    c.saveGState(); c.clip(to: CGRect(x: landing.x - 105, y: sheet.minY, width: 210, height: 75)); picture(c, now, sheet.offsetBy(dx: 212, dy: 0)); c.restoreGState()
    // Chrome's own "Sign in" button folds away during the recording. Here it is folded from the start.
    if t < 11 { c.saveGState(); c.clip(to: CGRect(x: 1555, y: 165, width: 290, height: 39)); picture(c, page("b-0240"), sheet); c.restoreGState() }
    c.restoreGState()
    c.addPath(round(sheet.insetBy(dx: 0.5, dy: 0.5), 18)); c.setStrokeColor(ink.withAlphaComponent(0.14).cgColor); c.setLineWidth(1); c.strokePath()
}

@MainActor func frame(_ t: Double, _ c: CGContext, _ shape: SurfRibbon.Shape, _ cloud: CGImage, _ sea: CGImage) {
    let sky = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [CGColor(srgbRed: 0.925, green: 0.953, blue: 0.992, alpha: 1), CGColor(srgbRed: 0.985, green: 0.992, blue: 1, alpha: 1)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: H), options: [.drawsAfterEndLocation])
    let work = smooth(t, 2.4, 3.9) * (1 - smooth(t, finale, finale + 1.5))
    let ratio = Double(sea.width) / Double(sea.height), sh = max(H, W / ratio) * 1.04, sw = sh * ratio
    c.saveGState(); c.setAlpha(mix(0.42, 0.20, work)); c.setBlendMode(.multiply); picture(c, sea, CGRect(x: W / 2 - sw / 2, y: H / 2 - sh / 2 + 40, width: sw, height: sh)); c.restoreGState()

    let shown = smooth(t, 2.9, 4.0) * (1 - smooth(t, finale, finale + 1.0))
    if shown > 0 { c.saveGState(); c.setAlpha(shown); c.beginTransparencyLayer(auxiliaryInfo: nil); recording(c, t); c.endTransparencyLayer(); c.restoreGState() }

    // What is said, as it is heard.
    var n = 0
    for (row, line) in [["Can", "you"], ["draw"], ["a", "cat?"]].enumerated() {
        var x = 92.0
        for word in line {
            let at = voice - 0.15 + Double(n) * 0.22, f = font(92, .bold)
            write(word, x: x, y: 432 + Double(row) * 104, f, ink.withAlphaComponent(smooth(t, at, at + 0.45) * (1 - smooth(t, done, done + 0.45))))
            x += attributed(word, f, ink).size().width + 24; n += 1
        }
    }

    // The answer, and what is real in the picture.
    let yes = smooth(t, done + 0.35, done + 0.85) * (1 - smooth(t, finale - 0.2, finale + 0.4))
    if yes > 0 { write("Yes.", x: 92, y: 536, font(150, .bold), blue.withAlphaComponent(yes)) }
    let note = smooth(t, 8.6, 9.6) * (1 - smooth(t, finale - 0.4, finale + 0.2))
    if note > 0 { write("Drawn by the app, at real speed.", x: 94, y: 884, font(22, .medium), ink.withAlphaComponent(0.55 * note), tight: 0); write("Thinking time is cut.", x: 94, y: 914, font(22, .medium), ink.withAlphaComponent(0.55 * note), tight: 0) }

    // One mark all the way: it lands where the app keeps it, and leaves from there at the end.
    let home = CGPoint(x: W / 2, y: t < 10 ? 420 : 400), x = mix(home.x, landing.x, work), y = mix(home.y, landing.y, work), size = mix(4.3, landingSize, work)
    c.saveGState()
    c.translateBy(x: x - SurfRibbon.canvas.width / 2 * size, y: y - SurfRibbon.canvas.height / 2 * size); c.scaleBy(x: size, y: size)
    paint(c, shape, cloud, scale: 12); c.restoreGState()

    let hello = 1 - smooth(t, 2.0, 2.8)
    if hello > 0 { write("Talk to your Mac.", x: W / 2, y: 720, font(112, .bold), ink.withAlphaComponent(hello), centered: true) }
    if t > finale + 0.8 {
        write("Mindsurf", x: W / 2, y: 690, font(140, .bold), ink.withAlphaComponent(smooth(t, finale + 0.9, finale + 1.8)), centered: true)
        write("A voice assistant for your Mac. Open source.", x: W / 2, y: 808, font(48, .medium), ink.withAlphaComponent(0.78 * smooth(t, finale + 1.3, finale + 2.2)), centered: true)
        write("github.com/luizsdev/mindsurf", x: W / 2, y: 888, font(44, .semibold), blue.withAlphaComponent(smooth(t, finale + 1.7, finale + 2.6)), centered: true)
    }
}

MainActor.assumeIsolated {
    // Raw frames go to stdout. `--stills` writes a few, for checking. `--part 2 4` writes the third quarter.
    let cloud = SurfMark.cloudImage(scale: 12)!, sea = Porcelain.panorama!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
    let c = CGContext(data: nil, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: Int(W) * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    c.translateBy(x: 0, y: H); c.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
    let arguments = CommandLine.arguments, every = arguments.contains("--stills") ? Int(fps * 0.95) : 1, total = Int(length * fps)
    var range = 0..<total
    if let i = arguments.firstIndex(of: "--part"), let part = Int(arguments[i + 1]), let parts = Int(arguments[i + 2]) { range = total * part / parts..<total * (part + 1) / parts }
    var ribbon = SurfRibbon(.calm)
    for n in 0..<range.upperBound {
        let t = Double(n) / fps
        // A little slower than in the app, to sit with the music.
        ribbon.advance(0.85 / fps, mood: mood(t), level: level(t))
        guard n >= range.lowerBound, n % every == 0 else { continue }
        autoreleasepool { frame(t, c, ribbon.shape(), cloud, sea) }
        FileHandle.standardOutput.write(Data(bytesNoCopy: c.data!, count: Int(W * H) * 4, deallocator: .none))
    }
}
