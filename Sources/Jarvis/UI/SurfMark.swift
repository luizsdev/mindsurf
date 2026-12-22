import AppKit
import SwiftUI

/// The ring of water from the logo, always turning around the cloud.
/// It trembles a little with the voice. While Mindsurf thinks or works it glows a little and lets go of a few sparks.
struct SurfRibbon {
    enum Mood: Equatable {
        /// Live is open and nobody is talking.
        case calm
        case voice, thinking, acting
        /// Waiting on something: paused, a problem, a recording.
        case still
    }

    struct Shape {
        var back = Side()
        var front = Side()
        var cloud = CGPoint.zero
        var cloudScale: CGFloat = 1
        var cloudTilt: CGFloat = 0
        /// How light the water is, and how strong the halo is, from 0 to 1.
        var glow: CGFloat = 0
    }

    /// The water behind the cloud, or the water in front of it.
    struct Side {
        let body = CGMutablePath()
        /// The lines by distance from the front of the swell, nearest first, so each part has its own weight.
        let lines = (0..<SurfRibbon.shades).map { _ in CGMutablePath() }
        let sparks = CGMutablePath()
        /// The same lines unbroken, for the white edge.
        let edge = CGMutablePath()
    }

    private struct Spark {
        var at: CGPoint, going: CGVector, age = 0.0
        let life: Double, size: Double, front: Bool
    }

    /// The drawing is made at this size and enlarged by the view.
    static let canvas = CGSize(width: 220, height: 78)
    static let halo = CGRect(x: 46, y: -5, width: 128, height: 92)
    static let shades = 16
    private static let lanes = 8
    private static let steps = 96
    /// Voice levels, newest first, so what was said runs back along the wake.
    private var heard = [Double](repeating: 0, count: 30)
    private var energy = Spring1D(stiffness: 320, damping: 0.8)
    private var glow = Spring1D(stiffness: 40, damping: 1)
    private var bob = Spring1D(stiffness: 150, damping: 0.6)
    private var sparks: [Spark] = []
    private var clock = 0.0
    private var chop = 0.0
    private var lap = 0.12
    private var speed = 0.0
    private var due = 0.0
    private var debt = 0.0
    private var seed: UInt64 = 0x9E3779B97F4A7C15

    init(_ mood: Mood = .calm) { settle(in: mood) }

    /// Jumps to a resting pose, for Reduce Motion and first use.
    mutating func settle(in mood: Mood) {
        glow.value = Self.isWorking(mood) ? 0.8 : 0; glow.velocity = 0
        speed = Self.pace(mood)
        sparks = []
        energy.value = mood == .voice ? 0.45 : 0
        heard = heard.map { _ in energy.value }
    }

    private static func isWorking(_ mood: Mood) -> Bool { mood == .thinking || mood == .acting }

    /// Turns per second.
    private static func pace(_ mood: Mood) -> Double {
        switch mood { case .calm: 0.24; case .voice: 0.28; case .thinking: 0.42; case .acting: 0.5; case .still: 0 }
    }

    /// Nothing is said and nothing glows, so fewer frames are enough.
    var isQuiet: Bool { energy.value < 0.04 && glow.value < 0.03 && sparks.isEmpty }

    mutating func advance(_ elapsed: Double, mood: Mood, level: Double) {
        debt += min(max(0, elapsed), 0.1)
        while debt >= 1 / 120.0 {
            debt -= 1 / 120.0
            tick(1 / 120.0, mood, min(1, max(0, level)))
        }
    }

    private mutating func random() -> Double {
        seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
        return Double(seed % 10_000) / 10_000
    }

    private mutating func tick(_ dt: Double, _ mood: Mood, _ level: Double) {
        clock += dt
        energy.step(toward: mood == .calm || mood == .voice ? level : 0, dt)
        for i in stride(from: heard.count - 1, to: 0, by: -1) { heard[i] += (heard[i - 1] - heard[i]) * min(1, dt * 60) }
        heard[0] = max(0, energy.value)
        // While it works the light breathes slowly instead of standing still.
        glow.step(toward: Self.isWorking(mood) ? 0.8 + 0.2 * sin(clock * 2.6) : 0, dt)
        speed += (Self.pace(mood) - speed) * min(1, dt * 2.5)
        lap += speed * dt
        chop += dt * 1.6
        bob.step(toward: sin(clock * 1.6), dt)

        for i in sparks.indices {
            sparks[i].age += dt
            sparks[i].at.x += sparks[i].going.dx * dt
            sparks[i].at.y += sparks[i].going.dy * dt
            sparks[i].going.dx *= 1 - 0.9 * dt
            sparks[i].going.dy *= 1 - 0.9 * dt
        }
        sparks.removeAll { $0.age >= $0.life }
        // A few leave from the swell and drift off.
        due += Self.isWorking(mood) ? dt * 8 : 0
        while due >= 1 {
            due -= 1
            let angle = head - (0.1 + 1.1 * random()), from = water(angle, 0.5), length = max(1, hypot(from.x, from.y)), push = 7 + 9 * random()
            sparks.append(Spark(at: from, going: CGVector(dx: from.x / length * push, dy: from.y / length * push - 5 - 5 * random()),
                                life: 0.8 + 0.7 * random(), size: 0.7 + 0.9 * random(), front: cos(angle) >= 0))
        }
    }

    private static func angle(_ lap: Double) -> Double { (lap.truncatingRemainder(dividingBy: 1) * 2 - 1) * .pi }

    /// Where the swell begins. Angle 0 faces the viewer.
    private var head: Double { Self.angle(lap) }

    /// How far behind that an angle is, from 0 to 1 around the ring.
    private func behind(_ angle: Double) -> Double {
        let gap = ((head - angle) / (2 * .pi)).truncatingRemainder(dividingBy: 1)
        return gap < 0 ? gap + 1 : gap
    }

    private static func ease(_ x: Double) -> Double { let t = min(1, max(0, x)); return t * t * (3 - 2 * t) }

    /// A point of the water, measured from the middle of the canvas. `lane` runs from -0.5 inside to 0.5 outside.
    private func water(_ angle: Double, _ lane: Double) -> CGPoint {
        let back = behind(angle), reach = 0.66
        // The swell rises out of the thin end of its own wake, so the ring has no beginning.
        let start = Self.ease(back / 0.22), rest = 1 - Self.ease((back - 0.7) / 0.3)
        let along = back * Double(heard.count - 1), i = min(heard.count - 2, Int(along))
        let loud = (heard[i] + (heard[i + 1] - heard[i]) * (along - Double(i))) * start * (1 - Self.ease((back - 0.8) / 0.2))
        let tail = back < reach ? start * pow(1 - back / reach, 0.8) * 1.15 : 0

        // A low crest, then smaller and smaller waves.
        let crest = start * exp(-pow((back - 0.16) / 0.09, 2))
        let wake = start * rest * exp(-back * 2.6) * sin(back * 2 * .pi * 5.4 - 1.5 + lane * 1.5 + 0.35 * sin(chop * 0.7))
        let swell = sin(3 * angle - chop + lane * 1.2) + 0.45 * sin(5 * angle + chop * 0.8 + lane * 2)
        // The voice makes it tremble, like water in a glass on a speaker.
        let tremble = loud * (1.5 * sin(9 * angle - clock * 21 + lane) + 1.1 * sin(14 * angle + clock * 27 + lane * 1.6))
        let lift = crest * 1.2 * (1 + 0.9 * lane) + wake * 0.8 + swell * 0.35 * rest * start + tremble

        // The strip turns over as it goes, like silk, and never lies perfectly flat.
        let turnOver = 0.76 + 0.24 * cos(2 * angle + clock * 0.8 + 0.6 * sin(chop * 0.4))
        let width = 2.4 + 10 * tail * turnOver + 1.4 * loud
        let radius = 38 + lane * width + lift * 0.35
        let x = sin(angle) * radius, y = cos(angle) * radius * 0.38 - lift, lean = -0.30
        return CGPoint(x: x * cos(lean) - y * sin(lean), y: x * sin(lean) + y * cos(lean))
    }

    /// Every line of the drawing, in points, counted from the top left of the canvas.
    func shape() -> Shape {
        var shape = Shape()
        let light = min(1, max(0, glow.value)), middle = CGPoint(x: Self.canvas.width / 2, y: Self.canvas.height / 2)
        func onCanvas(_ p: CGPoint) -> CGPoint { CGPoint(x: middle.x + p.x, y: middle.y + 2 + p.y) }

        // Points run back from the swell, so its start never falls between two of them.
        let angles = (0...Self.steps).map { head - Double($0) / Double(Self.steps) * 2 * .pi * 0.9999 }
        let near = angles.map { cos($0) >= 0 }
        let rows = (0..<Self.lanes).map { row in
            angles.map { onCanvas(water($0, 0.5 - Double(row) / Double(Self.lanes - 1))) }
        }
        var start = 0, runStart = 0
        while start < Self.steps {
            let shade = start * Self.shades / Self.steps, side = near[start] ? shape.front : shape.back
            var end = start + 1
            while end < Self.steps, near[end] == near[start], end * Self.shades / Self.steps == shade { end += 1 }
            for row in rows { side.lines[shade].addLines(between: Array(row[start...end])) }
            // Paper between the lines, so nothing shows through the water.
            for (a, b) in zip(rows, rows.dropFirst()) {
                side.body.addLines(between: a[start...end] + b[start...end].reversed())
                side.body.closeSubpath()
            }
            // The white edge is one piece for each side, whatever the shades do.
            if end == Self.steps || near[end] != near[start] {
                for row in rows { side.edge.addLines(between: Array(row[runStart...end])) }
                runStart = end
            }
            start = end
        }

        for spark in sparks {
            // Each one swells, then fades by shrinking.
            let age = spark.age / spark.life, r = spark.size * sin(.pi * min(1, age * 0.85 + 0.15)), at = onCanvas(spark.at)
            (spark.front ? shape.front : shape.back).sparks.addEllipse(in: CGRect(x: at.x - r, y: at.y - r, width: r * 2, height: r * 2))
        }

        shape.glow = light
        shape.cloud = CGPoint(x: middle.x, y: middle.y + 1 + bob.value * 0.9)
        shape.cloudScale = 1 + 0.025 * heard[1]
        return shape
    }
}

/// The color of the water: one even blue all the way round, a little lighter while Mindsurf thinks.
enum SurfColor {
    private static func mix(_ a: [CGFloat], _ b: [CGFloat], _ t: CGFloat) -> [CGFloat] { zip(a, b).map { $0 + ($1 - $0) * t } }
    private static func color(_ v: [CGFloat]) -> CGColor { CGColor(srgbRed: v[0], green: v[1], blue: v[2], alpha: 1) }
    private static let blue: [CGFloat] = [0.027, 0.235, 0.949], light: [CGFloat] = [0.0, 0.64, 1.0]

    static func line(glow: CGFloat) -> CGColor { color(mix(blue, light, 0.32 * glow)) }

    /// A soft light behind the cloud while Mindsurf thinks.
    static let halo: [CGColor] = [0.30, 0.13, 0].map { CGColor(srgbRed: light[0], green: light[1], blue: light[2], alpha: $0) }

    /// The ring's blue, lighter while it glows.
    static func spark(_ glow: CGFloat) -> CGColor { color(mix(blue, light, glow)) }
}

/// What Mindsurf shows on screen: the cloud and its ring, with no box around them.
struct SurfMark: View {
    static let zoom: CGFloat = 1.2
    static let stage = CGSize(width: SurfRibbon.canvas.width * zoom, height: SurfRibbon.canvas.height * zoom)
    static let cloudSize: CGFloat = 64
    let mood: SurfRibbon.Mood
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SurfStage(mood: mood, still: reduceMotion).frame(width: Self.stage.width, height: Self.stage.height)
    }

    @MainActor static func cloudImage(scale: CGFloat) -> CGImage? {
        // Drawn four times larger, because small clouds use a coarse stand-in for the engraving.
        let renderer = ImageRenderer(content: MindsurfCloud(size: cloudSize * 4, parts: [.base, .left, .middle, .right])
            .shadow(color: Porcelain.ink.opacity(0.28), radius: 10, y: 6).padding(24))
        renderer.scale = scale / 4
        return renderer.cgImage
    }
}

private struct SurfStage: NSViewRepresentable {
    let mood: SurfRibbon.Mood
    let still: Bool
    @Environment(\.displayScale) private var scale

    func makeNSView(context: Context) -> SurfView { SurfView(mood: mood) }
    func updateNSView(_ view: SurfView, context: Context) { view.show(mood, still: still, scale: scale) }
}

/// Core Animation draws the shapes, so SwiftUI is not laid out again on every frame.
final class SurfView: NSView {
    private var ribbon: SurfRibbon
    private var mood: SurfRibbon.Mood
    private var still = false
    private var scale: CGFloat = 0
    private var link: CADisplayLink?
    private var last: TimeInterval?
    private let art = CALayer()
    private let cloud = CALayer()
    private let back = Side(), front = Side()
    private let halo = CAGradientLayer()

    private struct Side {
        let edge = CAShapeLayer(), body = CAShapeLayer(), sparks = CAShapeLayer()
        let lines = (0..<SurfRibbon.shades).map { _ in CAShapeLayer() }
        var all: [CAShapeLayer] { [edge, body] + lines.reversed() + [sparks] }

        init() {
            let paper = NSColor.white.cgColor
            // The white edge keeps the blue readable over dark windows. Its flat ends leave no gap where front meets back.
            edge.fillColor = nil; edge.strokeColor = paper; edge.lineWidth = 4; edge.lineJoin = .round; edge.lineCap = .butt
            body.fillColor = paper
            for line in lines {
                line.fillColor = nil; line.lineWidth = 1; line.lineJoin = .round; line.lineCap = .round
            }
            sparks.strokeColor = paper; sparks.lineWidth = 0.5
        }

        func draw(_ side: SurfRibbon.Side, glow: CGFloat) {
            edge.path = side.edge; body.path = side.body; sparks.path = side.sparks
            for (shade, line) in lines.enumerated() {
                line.path = side.lines[shade]
                line.strokeColor = SurfColor.line(glow: glow)
            }
            sparks.fillColor = SurfColor.spark(0.5 + 0.5 * glow)
        }
    }

    override var isFlipped: Bool { true }

    init(mood: SurfRibbon.Mood) {
        self.mood = mood
        ribbon = SurfRibbon(mood)
        super.init(frame: CGRect(origin: .zero, size: SurfMark.stage))
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.addSublayer(art)
        art.anchorPoint = .zero
        art.setAffineTransform(CGAffineTransform(scaleX: SurfMark.zoom, y: SurfMark.zoom))
        halo.type = .radial
        halo.colors = SurfColor.halo
        halo.locations = [0, 0.55, 1]
        halo.startPoint = CGPoint(x: 0.5, y: 0.5)
        halo.endPoint = CGPoint(x: 1, y: 1)
        halo.frame = SurfRibbon.halo
        halo.opacity = 0
        for part in [halo] + back.all + [cloud] + front.all { art.addSublayer(part) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { return }
        // The system also stops this link while the window is hidden or covered.
        let link = displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
        link.isPaused = still
    }

    func show(_ mood: SurfRibbon.Mood, still: Bool, scale: CGFloat) {
        if scale != self.scale {
            self.scale = scale
            let pixels = max(2, scale) * SurfMark.zoom
            let image = SurfMark.cloudImage(scale: pixels)
            cloud.contents = image
            cloud.contentsScale = pixels
            if let image { cloud.bounds = CGRect(x: 0, y: 0, width: CGFloat(image.width) / pixels, height: CGFloat(image.height) / pixels) }
            for part in back.all + front.all { part.contentsScale = pixels }
        }
        self.mood = mood
        self.still = still
        link?.isPaused = still
        if still { ribbon.settle(in: mood) }
        draw()
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.targetTimestamp
        ribbon.advance(now - (last ?? now), mood: mood, level: Double(VoiceMeterState.shared.level) * 2.4)
        last = now
        // Live can stay open for hours, so an unused mark draws half as often.
        let rate: Float = ribbon.isQuiet && (mood == .calm || mood == .still) ? 30 : 60
        if link.preferredFrameRateRange.preferred != rate {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: rate, preferred: rate)
        }
        draw()
    }

    private func draw() {
        let shape = ribbon.shape()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        back.draw(shape.back, glow: shape.glow)
        front.draw(shape.front, glow: shape.glow)
        halo.opacity = Float(shape.glow)
        cloud.position = shape.cloud
        cloud.setAffineTransform(CGAffineTransform(rotationAngle: shape.cloudTilt).scaledBy(x: shape.cloudScale, y: shape.cloudScale))
        CATransaction.commit()
    }
}
