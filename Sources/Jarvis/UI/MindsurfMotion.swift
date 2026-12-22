import SwiftUI

/// One family of springs, so everything in Mindsurf moves with the same weight.
/// Callers pass nil instead when Reduce Motion is on.
enum MindsurfMotion {
    static let liveResize = Animation.easeOut(duration: 0.16)
    static let liveLabel = Animation.easeOut(duration: 0.11)
    static let liveIn = Animation.easeOut(duration: 0.14)
    static let liveOut = Animation.easeOut(duration: 0.10)

    /// Pages, cards and anything that changes size.
    static let settle = Animation.spring(response: 0.42, dampingFraction: 0.86)
    /// Elements arriving on a setup screen.
    static let arrive = Animation.spring(response: 0.58, dampingFraction: 0.84)
    /// Text and color changes.
    static let soft = Animation.smooth(duration: 0.24)
    static let press = Animation.spring(response: 0.24, dampingFraction: 0.62)

    /// A page arriving from one side once the old page has nearly gone. These transitions carry
    /// their own timing, which would ignore a nil animation, so Reduce Motion is handled here.
    static func page(from x: CGFloat, reduced: Bool) -> AnyTransition {
        guard !reduced else { return .identity }
        return .asymmetric(insertion: .offset(x: x).combined(with: .opacity).animation(settle.delay(0.05)),
                           removal: .opacity.animation(.easeOut(duration: 0.09)))
    }

    /// Content opening below its header.
    static func unfold(reduced: Bool) -> AnyTransition {
        guard !reduced else { return .identity }
        return .asymmetric(insertion: .offset(y: -10).combined(with: .opacity),
                           removal: .opacity.animation(.easeOut(duration: 0.12)))
    }
}

// MARK: - Cloud

/// Spring physics for the cloud. Each puff has its own weight, so the voice moves through it
/// like liquid instead of lifting one solid shape.
@MainActor
final class CloudMotion {
    enum Mood: Equatable {
        case still, breathing, voice(CGFloat), working, executing
    }

    struct Pose {
        /// How far each puff has risen: left, middle, right.
        var lifts: [CGFloat] = [0, 0, 0]
        var pops: [CGFloat] = [1, 1, 1]
        /// How much of the orbit is drawn.
        var orbit: CGFloat = 1
        /// Position of the light running along the ribbon.
        var glint: CGFloat?
        var tilt = 0.0
    }

    private(set) var pose = Pose()
    private var lifts = [Spring1D(stiffness: 190), Spring1D(stiffness: 130), Spring1D(stiffness: 240)]
    private var pops = [Spring1D(stiffness: 150), Spring1D(stiffness: 150), Spring1D(stiffness: 150)]
    private var tilt = Spring1D(stiffness: 60, damping: 0.9)
    private var clock = 0.0
    private var glint = 0.5
    private var last: TimeInterval?
    private let entrance: Bool

    init(entrance: Bool = false) {
        self.entrance = entrance
        if entrance { pose = Pose(pops: [0, 0, 0], orbit: 0) } else { for i in 0..<3 { pops[i].value = 1 } }
    }

    func step(to now: TimeInterval, mood: Mood) -> Pose {
        // A long gap means the window was hidden. Carry on from the same pose.
        let elapsed = min(max(0, now - (last ?? now)), 0.05)
        last = now
        let slices = max(1, Int((elapsed * 240).rounded(.up)))
        for _ in 0..<slices { advance(elapsed / Double(slices), mood) }
        pose.lifts = lifts.map { CGFloat($0.value) }
        pose.pops = pops.map { CGFloat(max(0, $0.value)) }
        pose.tilt = tilt.value
        let drawn = entrance ? min(1, max(0, (clock - 0.22) / 1.0)) : 1
        pose.orbit = CGFloat(drawn * drawn * (3 - 2 * drawn))
        pose.glint = glint < 1 && drawn == 1 ? CGFloat(glint) : nil
        return pose
    }

    /// True once a still cloud has nothing left to move.
    var isAtRest: Bool {
        pose.glint == nil && pose.orbit == 1 && (lifts + [tilt]).allSatisfy { abs($0.value) < 0.002 && abs($0.velocity) < 0.002 }
            && pops.allSatisfy { abs($0.value - 1) < 0.002 && abs($0.velocity) < 0.002 }
    }

    private func advance(_ dt: Double, _ mood: Mood) {
        clock += dt
        for i in 0..<3 {
            let wave = Double(i)
            let breath = 0.16 + 0.16 * sin(clock * 1.35 - wave * 0.9)
            let target: Double
            switch mood {
            case .still: target = 0
            case .breathing: target = breath
            case .voice(let level): target = breath * 0.5 + Double(level) * 1.05
            case .working: target = 0.38 + 0.28 * sin(clock * 3.6 - wave * 0.85)
            case .executing: target = 0.56 + 0.36 * sin(clock * 5.8 - wave * 1.15)
            }
            lifts[i].step(toward: target, dt)
            if entrance, clock > wave * 0.09 { pops[i].step(toward: 1, dt) }
        }
        tilt.step(toward: mood == .working ? -3.5 + 2.5 * sin(clock * 2.2) : 0, dt)
        // `glint` runs 0 to 1 along the ribbon, then waits off it.
        switch mood {
        case .still: glint = max(1, glint)
        case .breathing, .voice: glint = glint >= 5 ? 0 : glint + dt / 1.5
        case .working, .executing: glint = glint >= 1.3 ? 0 : glint + dt / 1.1
        }
    }
}

/// A damped spring advanced by hand, because the target changes on every frame.
struct Spring1D {
    var value = 0.0
    var velocity = 0.0
    let stiffness: Double
    var damping = 0.58

    mutating func step(toward target: Double, _ dt: Double) {
        velocity += ((target - value) * stiffness - velocity * 2 * damping * stiffness.squareRoot()) * dt
        value += velocity * dt
    }
}

/// The logo in motion. Stops drawing while `paused`, and once a still cloud has settled.
struct LivingCloud: View {
    let size: CGFloat
    let mood: CloudMotion.Mood
    var entrance = false
    var paused = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            MindsurfCloud(size: size)
        } else {
            CloudStage(size: size, mood: mood, entrance: entrance, paused: paused)
                .frame(width: size, height: size * 0.84)
                .accessibilityHidden(true)
        }
    }
}

private struct CloudStage: NSViewRepresentable {
    let size: CGFloat
    let mood: CloudMotion.Mood
    let entrance: Bool
    let paused: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale

    func makeNSView(context: Context) -> CloudLayerView { CloudLayerView(entrance: entrance) }

    func updateNSView(_ view: CloudLayerView, context: Context) {
        view.draw(size: size, scheme: scheme, scale: scale)
        view.mood = mood
        view.isPaused = paused
    }
}

/// Each part is drawn once and then only moved, which the graphics hardware does almost for free.
/// Redrawing the gradients in SwiftUI on every frame kept a processor core busy.
final class CloudLayerView: NSView {
    var mood = CloudMotion.Mood.still { didSet { wake() } }
    var isPaused = false { didSet { wake() } }

    private struct Look: Hashable {
        let size: CGFloat
        let dark: Bool
        let scale: CGFloat
    }

    private static var drawings: [Look: [CGImage?]] = [:]
    private let motion: CloudMotion
    private let cloud = CALayer()
    private let parts = MindsurfCloud.Part.allCases.map { _ in CALayer() }
    private let shine = CALayer()
    private let spot = CAGradientLayer()
    private let ringBrush = CAShapeLayer()
    private let ribbonBrush = CAShapeLayer()
    private var glintPath: [CGPoint] = []
    private var homes: [CGPoint] = []
    private var look: Look?
    private var link: CADisplayLink?

    init(entrance: Bool) {
        motion = CloudMotion(entrance: entrance)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.addSublayer(cloud)
        (parts + [shine]).forEach(cloud.addSublayer)
        spot.type = .radial
        spot.colors = [NSColor.white.cgColor, NSColor.white.withAlphaComponent(0).cgColor]
        spot.startPoint = CGPoint(x: 0.5, y: 0.5)
        spot.endPoint = CGPoint(x: 1, y: 1)
        for brush in [ringBrush, ribbonBrush] {
            brush.fillColor = nil
            brush.strokeColor = .white
            brush.strokeEnd = 0
        }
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
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
        wake()
    }

    private func wake() {
        link?.isPaused = isPaused || (mood == .still && motion.isAtRest)
    }

    func draw(size: CGFloat, scheme: ColorScheme, scale: CGFloat) {
        let next = Look(size: size, dark: scheme == .dark, scale: scale)
        guard next != look else { return }
        look = next
        let logo = MindsurfCloud(size: size)
        let height = size * 0.84
        // Room around the mark, because the ribbon reaches slightly past it.
        let margin = ceil(size * 0.06)
        let canvas = CGSize(width: size + 2 * margin, height: height + 2 * margin)
        if Self.drawings[next] == nil {
            if Self.drawings.count > 12 { Self.drawings.removeAll() }
            Self.drawings[next] = MindsurfCloud.Part.allCases.map { part in
                let renderer = ImageRenderer(content: MindsurfCloud(size: size, parts: [part])
                    .padding(margin).environment(\.colorScheme, scheme))
                renderer.scale = scale
                return renderer.cgImage
            }
        }
        // Layers count upward from the bottom, the artwork downward from the top.
        func place(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x + margin, y: canvas.height - point.y - margin) }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cloud.bounds = CGRect(origin: .zero, size: canvas)
        cloud.position = CGPoint(x: size / 2, y: height / 2)
        // Each part grows from its own center.
        let centers = [(511, 546), (511, 666), (352, 576), (499, 490), (665, 557), (511, 546)].map { place(logo.pt($0.0, $0.1)) }
        homes = centers
        for (index, layer) in parts.enumerated() {
            layer.contents = Self.drawings[next]?[index]
            layer.contentsScale = scale
            layer.bounds = cloud.bounds
            layer.anchorPoint = CGPoint(x: centers[index].x / canvas.width, y: centers[index].y / canvas.height)
            layer.position = centers[index]
        }
        shine.frame = cloud.bounds
        shine.isHidden = true
        var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: margin, ty: canvas.height - margin)
        ringBrush.path = logo.backPath.cgPath.copy(using: &flip)
        ribbonBrush.path = logo.frontPath.cgPath.copy(using: &flip)
        for brush in [ringBrush, ribbonBrush] {
            brush.frame = cloud.bounds
            brush.lineWidth = size * 0.15
        }
        glintPath = (0...48).map { step in
            place(logo.frontPath.trimmedPath(from: 0, to: max(0.001, CGFloat(step) / 48)).currentPoint ?? .zero)
        }
        // The light shows only where the ribbon is.
        let cutout = CALayer()
        cutout.frame = cloud.bounds
        cutout.contents = Self.drawings[next]?[5]
        shine.mask = cutout
        spot.bounds = CGRect(x: 0, y: 0, width: size * 0.42, height: size * 0.42)
        if spot.superlayer !== shine { shine.addSublayer(spot) }
        apply(motion.pose)
        CATransaction.commit()
    }

    @objc private func tick(_ link: CADisplayLink) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        apply(motion.step(to: link.targetTimestamp, mood: mood))
        CATransaction.commit()
        if mood == .still && motion.isAtRest { link.isPaused = true }
    }

    private func apply(_ pose: CloudMotion.Pose) {
        guard let size = look?.size, homes.count == parts.count else { return }
        cloud.setAffineTransform(CGAffineTransform(rotationAngle: -pose.tilt * .pi / 180))
        for (index, reach) in [CGFloat(26), 46, 24].enumerated() {
            let layer = parts[index + 2], home = homes[index + 2], pop = pose.pops[index]
            layer.position = CGPoint(x: home.x, y: home.y + pose.lifts[index] * reach / 760 * size)
            layer.setAffineTransform(CGAffineTransform(scaleX: max(0.001, pop), y: max(0.001, pop)))
            layer.opacity = Float(min(1, pop * 2))
        }
        let base = max(0.001, min(1, pose.pops[1]))
        parts[1].setAffineTransform(CGAffineTransform(scaleX: base, y: base))

        // The brushes are removed once the orbit is complete, so they cost nothing afterwards.
        ringBrush.strokeEnd = min(1, pose.orbit / 0.45)
        ribbonBrush.strokeEnd = max(0, (pose.orbit - 0.45) / 0.55)
        let drawing = pose.orbit < 1
        if drawing != (parts[0].mask != nil) {
            parts[0].mask = drawing ? ringBrush : nil
            parts[5].mask = drawing ? ribbonBrush : nil
        }

        shine.isHidden = pose.glint == nil || size < 30
        if let glint = pose.glint {
            let along = glint * 48, index = min(47, Int(along)), part = along - CGFloat(index)
            let a = glintPath[index], b = glintPath[index + 1]
            spot.position = CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part)
            shine.opacity = Float(sin(CGFloat.pi * glint))
        }
    }
}

// MARK: - Controls

/// The selected option's background. Its leading edge moves ahead of its trailing edge, so it
/// stretches like a drop on the way. Options must have equal widths.
struct SlidingHighlight<Face: View>: View {
    let index: Int
    let count: Int
    let spacing: CGFloat
    let face: Face
    @State private var left: CGFloat
    @State private var right: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(index: Int, count: Int, spacing: CGFloat = 2, @ViewBuilder face: () -> Face) {
        self.index = index
        self.count = count
        self.spacing = spacing
        self.face = face()
        _left = State(initialValue: CGFloat(index))
        _right = State(initialValue: CGFloat(index))
    }

    var body: some View {
        GeometryReader { geo in
            let width = max(0, (geo.size.width - spacing * CGFloat(count - 1)) / CGFloat(max(1, count)))
            face
                .frame(width: max(0, width + (right - left) * (width + spacing)))
                .offset(x: left * (width + spacing))
        }
        .onChange(of: index) { old, new in
            let ahead = Animation.spring(response: 0.28, dampingFraction: 0.84)
            let behind = Animation.spring(response: 0.42, dampingFraction: 0.84)
            withAnimation(reduceMotion ? nil : (new > old ? behind : ahead)) { left = CGFloat(new) }
            withAnimation(reduceMotion ? nil : (new > old ? ahead : behind)) { right = CGFloat(new) }
        }
    }
}

/// Text that blurs from one phrase into the next.
struct MorphText: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ text: String) { self.text = text }

    var body: some View {
        ZStack {
            Text(text)
                .id(text)
                .transition(AnyTransition(.blurReplace))
        }
        .animation(reduceMotion ? nil : MindsurfMotion.settle, value: text)
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.pressable(configuration.isPressed)
    }
}

extension View {
    func pressable(_ pressed: Bool) -> some View { modifier(Pressable(pressed: pressed)) }

    /// Floats into place when a screen appears. Higher numbers arrive later.
    func arrives(_ order: Int) -> some View { modifier(Arrival(order: order)) }
}

private struct Pressable: ViewModifier {
    let pressed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(pressed && !reduceMotion ? 0.955 : 1)
            .opacity(pressed ? 0.82 : 1)
            .animation(reduceMotion ? nil : MindsurfMotion.press, value: pressed)
    }
}

private struct Arrival: ViewModifier {
    let order: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let here = shown || reduceMotion
        content
            .opacity(here ? 1 : 0)
            .offset(y: here ? 0 : 14)
            .onAppear {
                withAnimation(MindsurfMotion.arrive.delay(0.05 * Double(order))) { shown = true }
            }
    }
}
