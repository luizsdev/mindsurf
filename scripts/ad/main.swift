// Draws the Mindsurf ad around a real recording of the app (build/ad/talk.mov).
// Run ./scripts/ad/make.sh
import AppKit
import SwiftUI

let W = 1920.0, H = 1080.0, fps = 60.0, length = 25.4
let ink = NSColor(srgbRed: 0.035, green: 0.094, blue: 0.286, alpha: 1), blue = NSColor(srgbRed: 0.027, green: 0.235, blue: 0.949, alpha: 1)

/// Slow at both ends. Everything that moves in the film uses it.
func smooth(_ t: Double, _ a: Double, _ b: Double) -> Double { let x = min(1, max(0, (t - a) / (b - a))); return x * x * x * (x * (6 * x - 15) + 10) }
func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
func pop(_ t: Double, _ a: Double, _ long: Double = 0.42) -> Double { let x = min(1, max(0, (t - a) / long)); return 1 - pow(1 - x, 4) }

// MARK: - Timeline. Clips are parts of the recording; what lies between them is waiting, or a slip.

struct Clip { let name: String; let at: Double, long: Double }
let clips = [Clip(name: "a", at: 3.0, long: 2.10), Clip(name: "b", at: 5.9, long: 2.00), Clip(name: "c", at: 7.9, long: 1.15), Clip(name: "d", at: 9.05, long: 1.15),
             Clip(name: "e", at: 10.2, long: 2.00), Clip(name: "f", at: 12.2, long: 3.05), Clip(name: "g", at: 15.25, long: 3.35)]
struct Line { let text: String; let at: Double, till: Double }
let lines = [Line(text: "Open Reddit.", at: 3.15, till: 5.85), Line(text: "Go to the Mac apps subreddit.", at: 6.0, till: 9.0),
             Line(text: "Scroll down a bit.", at: 9.15, till: 12.15), Line(text: "Circle all the subreddit titles.", at: 12.35, till: 19.9)]
/// End of "open reddit" and the moment the app acted, by its own log: 463 ms.
let quiet = 3.80, acted = quiet + 0.463, finale = 20.0
let BEAT = (finale - acted) / 32

func mood(_ t: Double) -> SurfRibbon.Mood { (0.2...1.6).contains(t) ? .voice : .calm }
func level(_ t: Double) -> Double { (0.2...1.4).contains(t) ? 0.24 + 0.10 * sin(t * 6) : 0 }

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

let folder = "build/ad/cuts/"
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

let sheet = CGRect(x: 230, y: 34, width: 1460, height: 1460.0 * 1898 / 3024)

func recording(_ c: CGContext, _ t: Double) {
    let clip = clips.last { t >= $0.at } ?? clips[0], frame = min(Int(clip.long * fps) - 1, max(1, Int((t - clip.at) * fps) + 1))
    c.saveGState(); shadow(c, 24, 70, 0.30); fill(c, sheet, 18, .black); c.restoreGState()
    c.saveGState(); c.addPath(round(sheet, 18)); c.clip()
    // The list of communities, close up, once it is asked for.
    let near = smooth(t, 14.1, 15.5) * (1 - smooth(t, finale - 0.35, finale)), zoom = mix(1, mix(2.05, 1.12, smooth(t, 17.0, 18.5)), near), focus = CGPoint(x: sheet.minX + sheet.width * 0.815, y: sheet.minY + sheet.height * mix(0.50, 0.55, smooth(t, 17.0, 18.5)))
    // The page always covers the window, so the close-up stops at its edges.
    func hold(_ want: Double, _ focus: Double, _ low: Double, _ high: Double) -> Double { min(low + (focus - low) * zoom, max(high - (high - focus) * zoom, want)) }
    let goal = CGPoint(x: hold(mix(focus.x, sheet.midX, near), focus.x, sheet.minX, sheet.maxX), y: hold(mix(focus.y, sheet.midY, near), focus.y, sheet.minY, sheet.maxY))
    c.saveGState(); c.translateBy(x: goal.x, y: goal.y); c.scaleBy(x: zoom, y: zoom); c.translateBy(x: -focus.x, y: -focus.y)
    picture(c, page(String(format: "\(clip.name)-%04d", frame)), sheet); c.restoreGState()
    c.restoreGState()
    c.addPath(round(sheet.insetBy(dx: 0.5, dy: 0.5), 18)); c.setStrokeColor(ink.withAlphaComponent(0.25).cgColor); c.setLineWidth(1); c.strokePath()
}

@MainActor func frame(_ t: Double, _ c: CGContext, _ shape: SurfRibbon.Shape, _ cloud: CGImage, _ sea: CGImage) {
    let sky = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [CGColor(srgbRed: 0.90, green: 0.94, blue: 1, alpha: 1), CGColor(srgbRed: 0.985, green: 0.992, blue: 1, alpha: 1)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: H), options: [.drawsAfterEndLocation])
    let work = smooth(t, 2.7, 3.15) * (1 - smooth(t, finale - 0.1, finale + 0.4))
    let ratio = Double(sea.width) / Double(sea.height), sh = max(H, W / ratio) * 1.04, sw = sh * ratio
    c.saveGState(); c.setAlpha(mix(0.42, 0.22, work)); c.setBlendMode(.multiply); picture(c, sea, CGRect(x: W / 2 - sw / 2, y: H / 2 - sh / 2 + 40, width: sw, height: sh)); c.restoreGState()

    if work > 0 {
        c.saveGState(); c.setAlpha(work); c.translateBy(x: W / 2, y: H / 2 + (1 - work) * 60); let s = mix(0.95, 1, work); c.scaleBy(x: s, y: s); c.translateBy(x: -W / 2, y: -H / 2)
        c.beginTransparencyLayer(auxiliaryInfo: nil); recording(c, t); c.endTransparencyLayer(); c.restoreGState()
        for line in lines where t >= line.at && t < line.till + 0.2 {
            let f = font(58, .bold), words = line.text.split(separator: " ").map(String.init), sizes = words.map { attributed($0, f, ink).size().width }
            var x = W / 2 - (sizes.reduce(0, +) + 15 * Double(words.count - 1)) / 2
            for (i, word) in words.enumerated() {
                let inn = pop(t, line.at + Double(i) * 0.13), out = smooth(t, line.till, line.till + 0.18)
                write(word, x: x, y: 1015 + (1 - inn) * 22, f, ink.withAlphaComponent(inn * (1 - out))); x += sizes[i] + 15
            }
        }
        // The stopwatch: from the last word to the action.
        let on = pop(t, quiet - 0.05, 0.2) * (1 - smooth(t, 5.65, 5.9))
        if on > 0 {
            let done = t >= acted, value = String(format: "%.2f s", min(0.46, max(0, t - quiet))), punch = done ? 1 + 0.16 * (1 - pop(t, acted, 0.45)) : 1
            c.saveGState(); c.translateBy(x: W / 2, y: 792); c.scaleBy(x: punch, y: punch); c.setAlpha(on)
            let r = CGRect(x: -190, y: -72, width: 380, height: 144); shadow(c, 12, 40, 0.35); fill(c, r, 40, done ? blue : .white); c.setShadow(offset: .zero, blur: 0, color: nil)
            let f = NSFont.monospacedDigitSystemFont(ofSize: 86, weight: .bold); write(value, x: 0, y: -2, f, done ? .white : ink, centered: true); c.restoreGState()
        }
        for (i, note) in ["Real recording.", "Waits are cut."].enumerated() {
            write(note, x: 232, y: 1006 + Double(i) * 25, font(19, .medium), ink.withAlphaComponent(0.55 * smooth(t, 6.2, 6.8) * work), tight: 0)
        }
    }

    // Opening and end share the mark.
    let own = 1 - work
    if own > 0 {
        let size = 4.5, y = t < 10 ? 400.0 : 330.0
        c.saveGState(); c.setAlpha(own); c.beginTransparencyLayer(auxiliaryInfo: nil)
        c.translateBy(x: W / 2 - SurfRibbon.canvas.width / 2 * size, y: y - SurfRibbon.canvas.height / 2 * size); c.scaleBy(x: size, y: size)
        paint(c, shape, cloud, scale: 12); c.endTransparencyLayer(); c.restoreGState()
    }
    let first = 1 - smooth(t, 1.45, 1.65), second = pop(t, 1.65) * (1 - smooth(t, 2.7, 2.95))
    if first > 0 { write("Siri had 15 years.", x: W / 2, y: 720, font(124, .bold), ink.withAlphaComponent(first), centered: true) }
    if second > 0 { write("Try this.", x: W / 2, y: 720 + (1 - pop(t, 1.65)) * 40, font(150, .bold), blue.withAlphaComponent(second), centered: true) }
    if t > finale {
        for (i, (text, y, size, color)) in [("Mindsurf", 625.0, 150.0, ink), ("Free. Open source. No hour meter.", 770.0, 62.0, ink), ("github.com/luizsdev/mindsurf", 872.0, 48.0, blue)].enumerated() {
            let inn = pop(t, finale + 0.25 + Double(i) * BEAT, 0.5)
            write(text, x: W / 2, y: y + (1 - inn) * 34, font(size, i == 1 ? .semibold : .bold), color.withAlphaComponent(inn), centered: true)
        }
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
        ribbon.advance(1.0 / fps, mood: mood(t), level: level(t))
        guard n >= range.lowerBound, n % every == 0 else { continue }
        autoreleasepool { frame(t, c, ribbon.shape(), cloud, sea) }
        FileHandle.standardOutput.write(Data(bytesNoCopy: c.data!, count: Int(W * H) * 4, deallocator: .none))
    }
}
