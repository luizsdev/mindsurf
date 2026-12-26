import AppKit
import SwiftUI

/// Lightweight impulse channel so executed actions kick the ribbon spring without coupling brain code to the view.
@MainActor
final class SurfMarkPulse {
    static let shared = SurfMarkPulse()
    private var pending: Double = 0
    private init() {}

    func trigger() {
        pending = 1.0
    }

    func consumeImpulse() -> Double {
        let value = pending
        pending = 0
        return value
    }
}

/// The ring of water from the logo, always turning around the cloud.
/// It trembles a little with the voice. While Mindsurf thinks or works it channels a sleek orbital comet along the ribbon.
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
        /// Smooth blend from single comet (0, `.thinking`) to opposing dual comets (1, `.acting`).
        var dual: CGFloat = 0
    }

    /// The water behind the cloud, or the water in front of it.
    struct Side {
        let body = CGMutablePath()
        /// The lines by distance from the front of the swell, nearest first, so each part has its own weight.
        let lines = (0..<SurfRibbon.shades).map { _ in CGMutablePath() }
        /// The same lines unbroken, for the white edge.
        let edge = CGMutablePath()
        /// Wide, low-alpha luminous bed beneath the bright head of the orbital comet.
        let cometGlow = CGMutablePath()
        /// Tapered luminous comet segments ordered head (0, white-cyan) to tail (cometSegments - 1, fading cobalt).
        let comet = (0..<SurfRibbon.cometSegments).map { _ in CGMutablePath() }
    }

    /// The drawing is made at this size and enlarged by the view.
    static let canvas = CGSize(width: 220, height: 78)
    static let halo = CGRect(x: 46, y: -5, width: 128, height: 92)
    static let shades = 16
    static let cometSegments = 10
    private static let cometSamplesPerSegment = 4
    private static let lanes = 8
    private static let steps = 96
    /// Voice levels, newest first, so what was said runs back along the wake.
    private var heard = [Double](repeating: 0, count: 30)
    private var energy = Spring1D(stiffness: 320, damping: 0.8)
    private var glow = Spring1D(stiffness: 40, damping: 1)
    private var dual = Spring1D(stiffness: 60, damping: 1)
    private var impulse = Spring1D(stiffness: 280, damping: 0.55)
    private var bob = Spring1D(stiffness: 150, damping: 0.6)
    private var tilt = Spring1D(stiffness: 90, damping: 0.78)
    private var clock = 0.0
    private var chop = 0.0
    private var lap = 0.12
    private var cometLap = 0.18
    private var speed = 0.0
    private var cometSpeed = 0.0
    private var debt = 0.0

    init(_ mood: Mood = .calm) { settle(in: mood) }

    /// Jumps to a resting pose, for Reduce Motion and first use.
    mutating func settle(in mood: Mood) {
        glow.value = Self.isWorking(mood) ? (mood == .acting ? 0.92 : 0.82) : 0; glow.velocity = 0
        dual.value = mood == .acting ? 1 : 0; dual.velocity = 0
        impulse.value = 0; impulse.velocity = 0
        tilt.value = 0; tilt.velocity = 0
        speed = Self.pace(mood)
        cometSpeed = Self.cometPace(mood)
        energy.value = mood == .voice ? 0.45 : 0
        heard = heard.map { _ in energy.value }
    }

    /// Feeds an external action impulse (e.g. from `SurfMarkPulse.shared`) into the ribbon's spring.
    mutating func applyImpulse(_ amount: Double) {
        let clamped = min(1.5, max(0, amount))
        guard clamped > 0 else { return }
        impulse.value = min(1.4, max(impulse.value, clamped))
        impulse.velocity = max(impulse.velocity, clamped * 3.2)
    }

    private static func isWorking(_ mood: Mood) -> Bool { mood == .thinking || mood == .acting }

    /// Ribbon turns per second.
    private static func pace(_ mood: Mood) -> Double {
        switch mood { case .calm: 0.24; case .voice: 0.28; case .thinking: 0.48; case .acting: 0.62; case .still: 0 }
    }

    /// Orbital comet turns per second (faster than the ribbon wave for crisp kinetic parallax).
    private static func cometPace(_ mood: Mood) -> Double {
        switch mood { case .calm, .voice: 0.26; case .thinking: 0.88; case .acting: 1.28; case .still: 0 }
    }

    /// Nothing is said and nothing glows, so fewer frames are enough.
    var isQuiet: Bool { energy.value < 0.04 && glow.value < 0.03 && impulse.value < 0.02 }

    mutating func advance(_ elapsed: Double, mood: Mood, level: Double) {
        debt += min(max(0, elapsed), 0.1)
        while debt >= 1 / 120.0 {
            debt -= 1 / 120.0
            tick(1 / 120.0, mood, min(1, max(0, level)))
        }
    }

    private mutating func tick(_ dt: Double, _ mood: Mood, _ level: Double) {
        clock += dt
        energy.step(toward: mood == .calm || mood == .voice ? level : 0, dt)
        for i in stride(from: heard.count - 1, to: 0, by: -1) { heard[i] += (heard[i - 1] - heard[i]) * min(1, dt * 60) }
        heard[0] = max(0, energy.value)
        // While it works the light breathes smoothly; acting surges slightly brighter and faster.
        let glowTarget: Double
        switch mood {
        case .thinking: glowTarget = 0.82 + 0.18 * sin(clock * 2.8)
        case .acting: glowTarget = 0.90 + 0.10 * sin(clock * 4.2) + 0.15 * impulse.value
        default: glowTarget = 0
        }
        glow.step(toward: min(1, glowTarget), dt)
        dual.step(toward: mood == .acting ? 1 : 0, dt)
        impulse.step(toward: 0, dt)
        speed += (Self.pace(mood) - speed) * min(1, dt * 2.8)
        cometSpeed += (Self.cometPace(mood) - cometSpeed) * min(1, dt * 3.4)
        lap += speed * dt
        cometLap += cometSpeed * dt
        chop += dt * (mood == .acting ? 2.4 : (mood == .thinking ? 1.9 : 1.6))
        bob.step(toward: sin(clock * (mood == .acting ? 2.1 : 1.6)), dt)

        let cometAngle = Self.angle(cometLap)
        let targetTilt: Double
        switch mood {
        case .thinking: targetTilt = sin(cometAngle) * 0.036
        case .acting: targetTilt = sin(cometAngle * 2) * 0.026 + impulse.value * 0.045
        default: targetTilt = 0
        }
        tilt.step(toward: targetTilt, dt)
    }

    private static func angle(_ lap: Double) -> Double { (lap.truncatingRemainder(dividingBy: 1) * 2 - 1) * .pi }

    /// Where the swell begins. Angle 0 faces the viewer.
    private var head: Double { Self.angle(lap) }

    /// Leading angle of the orbital comet.
    private var cometHead: Double { Self.angle(cometLap) }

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
        // Subtle dual-harmonic shimmer across the ribbon while thinking or acting.
        let activeShimmer = max(0, min(1, glow.value)) * (0.28 * sin(4 * angle - clock * 7.5 + lane) + 0.18 * sin(7 * angle + clock * 11.0))
        // The voice makes it tremble, like water in a glass on a speaker.
        let tremble = loud * (1.5 * sin(9 * angle - clock * 21 + lane) + 1.1 * sin(14 * angle + clock * 27 + lane * 1.6))
        let lift = crest * 1.2 * (1 + 0.9 * lane) + wake * 0.8 + swell * 0.35 * rest * start + activeShimmer + tremble

        // The strip turns over as it goes, like silk, and never lies perfectly flat.
        let turnOver = 0.76 + 0.24 * cos(2 * angle + clock * 0.8 + 0.6 * sin(chop * 0.4))
        let kick = max(0, impulse.value) * 1.4
        let width = 2.4 + 10 * tail * turnOver + 1.4 * loud + kick
        let radius = 38 + lane * width + lift * 0.35
        let x = sin(angle) * radius, y = cos(angle) * radius * 0.38 - lift, lean = -0.30
        return CGPoint(x: x * cos(lean) - y * sin(lean), y: x * sin(lean) + y * cos(lean))
    }

    /// Every line of the drawing, in points, counted from the top left of the canvas.
    func shape() -> Shape {
        var shape = Shape()
        let light = min(1, max(0, glow.value))
        let dualMix = min(1, max(0, dual.value))
        let kick = max(0, impulse.value)
        let middle = CGPoint(x: Self.canvas.width / 2, y: Self.canvas.height / 2)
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

        // Orbital kinetic comet(s) tightly hugging the 3D back→front ribbon path.
        if light > 0.04 {
            let span = (0.44 - 0.08 * dualMix) * 2 * .pi
            func emitComet(leading: Double) {
                let totalSubSteps = Self.cometSegments * Self.cometSamplesPerSegment
                var previousPoint: CGPoint?
                var previousAngle = leading
                for step in 0...totalSubSteps {
                    let frac = Double(step) / Double(totalSubSteps)
                    let theta = leading - frac * span
                    // Ride gracefully along the center-outer crest of the ribbon.
                    let lane = 0.08 * sin(frac * .pi)
                    let pt = onCanvas(water(theta, lane))
                    if let prev = previousPoint {
                        let mid = (previousAngle + theta) * 0.5
                        let side = cos(mid) >= 0 ? shape.front : shape.back
                        let seg = min(Self.cometSegments - 1, (step - 1) / Self.cometSamplesPerSegment)
                        side.comet[seg].move(to: prev)
                        side.comet[seg].addLine(to: pt)
                        if seg < 4 {
                            side.cometGlow.move(to: prev)
                            side.cometGlow.addLine(to: pt)
                        }
                    }
                    previousPoint = pt
                    previousAngle = theta
                }
            }
            emitComet(leading: cometHead)
            if dualMix > 0.08 {
                emitComet(leading: cometHead + .pi)
            }
        }

        shape.glow = light
        shape.dual = dualMix
        let voiceLift = heard[1] * 2.2
        shape.cloud = CGPoint(x: middle.x, y: middle.y + 1 + bob.value * 0.9 - voiceLift - kick * 2.0)
        shape.cloudScale = 1 + 0.036 * heard[1] + kick * 0.05
        shape.cloudTilt = CGFloat(tilt.value)
        return shape
    }
}

/// The color of the water: one even blue all the way round, a little lighter while Mindsurf thinks.
enum SurfColor {
    private static func mix(_ a: [CGFloat], _ b: [CGFloat], _ t: CGFloat) -> [CGFloat] { zip(a, b).map { $0 + ($1 - $0) * t } }
    private static func color(_ v: [CGFloat], alpha: CGFloat = 1) -> CGColor { CGColor(srgbRed: v[0], green: v[1], blue: v[2], alpha: alpha) }
    private static let blue: [CGFloat] = [0.027, 0.235, 0.949]
    private static let cobalt: [CGFloat] = [0.05, 0.36, 0.98]
    private static let cyan: [CGFloat] = [0.0, 0.78, 1.0]
    private static let specular: [CGFloat] = [0.88, 0.98, 1.0]

    static func line(glow: CGFloat) -> CGColor { color(mix(blue, [0.0, 0.64, 1.0], 0.32 * glow)) }

    /// A soft light behind the cloud while Mindsurf thinks.
    static let halo: [CGColor] = [0.30, 0.13, 0].map { CGColor(srgbRed: 0.0, green: 0.64, blue: 1.0, alpha: $0) }

    /// Smooth white-cyan specular head fading through electric cyan into deep cobalt along the tail.
    static func cometSegment(index: Int, count: Int, glow: CGFloat, dual: CGFloat) -> CGColor {
        let t = CGFloat(index) / CGFloat(max(1, count - 1))
        let rgb: [CGFloat]
        if t < 0.22 {
            rgb = mix(specular, cyan, t / 0.22)
        } else {
            rgb = mix(cyan, cobalt, (t - 0.22) / 0.78)
        }
        let fade = pow(1 - t, 1.15)
        let alpha = min(1, max(0, fade * (0.95 + 0.12 * dual) * glow))
        return color(rgb, alpha: alpha)
    }

    static func cometGlow(glow: CGFloat, dual: CGFloat) -> CGColor {
        color(cyan, alpha: min(1, max(0, (0.34 + 0.10 * dual) * glow)))
    }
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
        let edge = CAShapeLayer(), body = CAShapeLayer(), cometGlow = CAShapeLayer()
        let lines = (0..<SurfRibbon.shades).map { _ in CAShapeLayer() }
        let comet = (0..<SurfRibbon.cometSegments).map { _ in CAShapeLayer() }
        var all: [CAShapeLayer] { [edge, body] + lines.reversed() + [cometGlow] + comet.reversed() }

        init() {
            let paper = NSColor.white.cgColor
            // The white edge keeps the blue readable over dark windows. Its flat ends leave no gap where front meets back.
            edge.fillColor = nil; edge.strokeColor = paper; edge.lineWidth = 4; edge.lineJoin = .round; edge.lineCap = .butt
            body.fillColor = paper
            for line in lines {
                line.fillColor = nil; line.lineWidth = 1; line.lineJoin = .round; line.lineCap = .round
            }
            cometGlow.fillColor = nil; cometGlow.lineWidth = 6.2; cometGlow.lineJoin = .round; cometGlow.lineCap = .round
            for (i, seg) in comet.enumerated() {
                let t = CGFloat(i) / CGFloat(max(1, comet.count - 1))
                seg.fillColor = nil
                seg.lineWidth = 3.0 - 2.1 * t
                seg.lineJoin = .round
                seg.lineCap = .round
            }
        }

        func draw(_ side: SurfRibbon.Side, glow: CGFloat, dual: CGFloat) {
            edge.path = side.edge; body.path = side.body
            let lineColor = SurfColor.line(glow: glow)
            for (shade, line) in lines.enumerated() {
                line.path = side.lines[shade]
                line.strokeColor = lineColor
            }
            cometGlow.path = side.cometGlow
            cometGlow.strokeColor = SurfColor.cometGlow(glow: glow, dual: dual)
            for (i, seg) in comet.enumerated() {
                seg.path = side.comet[i]
                seg.strokeColor = SurfColor.cometSegment(index: i, count: comet.count, glow: glow, dual: dual)
            }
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
        let pulse = SurfMarkPulse.shared.consumeImpulse()
        if pulse > 0 { ribbon.applyImpulse(pulse) }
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
        back.draw(shape.back, glow: shape.glow, dual: shape.dual)
        front.draw(shape.front, glow: shape.glow, dual: shape.dual)
        halo.opacity = Float(shape.glow)
        cloud.position = shape.cloud
        cloud.setAffineTransform(CGAffineTransform(rotationAngle: shape.cloudTilt).scaledBy(x: shape.cloudScale, y: shape.cloudScale))
        CATransaction.commit()
    }
}
