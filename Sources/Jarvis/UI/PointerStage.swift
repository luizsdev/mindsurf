import AppKit
import os

/// A panel of ours whose click-through state is always known to the click check.
class OverlayPanel: NSPanel {
    override var ignoresMouseEvents: Bool {
        didSet { ignoresMouseEvents ? PassThroughWindows.add(windowNumber) : PassThroughWindows.remove(windowNumber) }
    }
}

/// Windows of ours that clicks pass straight through. A click check that lands on one looks underneath.
enum PassThroughWindows {
    private static let numbers = OSAllocatedUnfairLock<Set<Int>>(initialState: [])
    static func add(_ number: Int) { if number > 0 { numbers.withLock { _ = $0.insert(number) } } }
    static func remove(_ number: Int) { numbers.withLock { _ = $0.remove(number) } }

    /// True when every window of ours at `point` lets clicks through.
    static func covers(_ point: CGPoint) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        let known = numbers.withLock { $0 }, me = Int(getpid())
        let ours = list.compactMap { info -> Int? in
            guard info[kCGWindowOwnerPID as String] as? Int == me, let raw = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw), bounds.contains(point) else { return nil }
            return info[kCGWindowNumber as String] as? Int
        }
        return ours.allSatisfy(known.contains)
    }

    /// Which of our windows is in the way, for the log.
    static func blocking(_ point: CGPoint) -> String {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return "" }
        let known = numbers.withLock { $0 }, me = Int(getpid())
        return list.compactMap { info -> String? in
            guard info[kCGWindowOwnerPID as String] as? Int == me, let raw = info[kCGWindowBounds as String] as? NSDictionary,
                  let b = CGRect(dictionaryRepresentation: raw), b.contains(point),
                  let number = info[kCGWindowNumber as String] as? Int else { return nil }
            return "\(Int(b.minX)),\(Int(b.minY)) \(Int(b.width))x\(Int(b.height))\(known.contains(number) ? " open" : " solid")"
        }.joined(separator: "; ")
    }
}

/// Mindsurf's pointer and its click marks. Everything is a Core Animation layer: moves are handed to the
/// system once and stay smooth while the app is busy planning.
@MainActor
final class PointerStage {
    static let shared = PointerStage()

    private struct Screen {
        let panel: NSPanel
        let layer: PointerLayer
        let frame: CGRect
    }
    private var screens: [Screen] = []
    private var layout: [NSRect] = []
    private var current: Int?
    private var target: CGPoint?
    private var hideTask: Task<Void, Never>?
    private init() {}

    /// `seconds` is how long the real pointer takes for the same trip. Nil lets the drawn one choose.
    func travel(to point: CGPoint, following: Bool = false, seconds: Double? = nil) {
        guard let index = place(point) else { return }
        if let target, hypot(target.x - point.x, target.y - point.y) <= 2 { return }
        target = point
        screens[index].layer.travel(to: local(point, index), following: following, seconds: seconds)
    }

    func click(at point: CGPoint, rect: CGRect?) {
        travel(to: point)
        guard let index = current else { return }
        let origin = screens[index].frame.origin
        screens[index].layer.click(outline: rect.flatMap { Self.outlines($0) ? $0.offsetBy(dx: -origin.x, dy: -origin.y) : nil })
    }

    func refuse(at point: CGPoint) {
        travel(to: point)
        if let current { screens[current].layer.shake() }
    }

    func hide() {
        target = nil
        guard let index = current else { return }
        current = nil
        screens[index].layer.fade(to: 0, over: 0.35)
        let panel = screens[index].panel
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
        }
    }

    /// Whole pages and tiny fragments say nothing about what was clicked.
    nonisolated static func outlines(_ rect: CGRect) -> Bool {
        (10...900).contains(rect.width) && (10...240).contains(rect.height)
    }

    private func local(_ point: CGPoint, _ index: Int) -> CGPoint {
        CGPoint(x: point.x - screens[index].frame.minX, y: point.y - screens[index].frame.minY)
    }

    private func place(_ point: CGPoint) -> Int? {
        if layout != NSScreen.screens.map(\.frame) { rebuild() }
        guard let index = screens.firstIndex(where: { $0.frame.contains(point) }) else { return nil }
        guard index != current else { return index }
        hide()
        hideTask?.cancel()
        for (i, screen) in screens.enumerated() where i != index { screen.panel.orderOut(nil) }
        current = index
        let screen = screens[index]
        screen.panel.sharingType = AppState.shared.stealthOnScreenShare ? .none : .readOnly
        screen.panel.orderFrontRegardless()
        PassThroughWindows.add(screen.panel.windowNumber)
        // Appear where the real pointer is, then travel.
        let mouse = InputInjector.shared.currentMouseLocation()
        screen.layer.appear(at: local(screen.frame.contains(mouse) ? mouse : point, index))
        return index
    }

    private func rebuild() {
        for screen in screens {
            PassThroughWindows.remove(screen.panel.windowNumber)
            screen.panel.orderOut(nil)
        }
        current = nil
        target = nil
        layout = NSScreen.screens.map(\.frame)
        let top = layout.first?.height ?? 0
        screens = NSScreen.screens.map { screen in
            let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            // Above open menus, which is where many clicks land.
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.isReleasedWhenClosed = false
            panel.setAccessibilityElement(false)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let layer = PointerLayer(scale: screen.backingScaleFactor)
            let view = SilentView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.layer = layer
            view.wantsLayer = true
            panel.contentView = view
            return Screen(panel: panel, layer: layer, frame: CGRect(x: screen.frame.minX, y: top - screen.frame.maxY,
                                                                    width: screen.frame.width, height: screen.frame.height))
        }
    }

    private final class SilentView: NSView {
        override func isAccessibilityElement() -> Bool { false }
        override func accessibilityChildren() -> [Any]? { [] }
        override func accessibilityHitTest(_ point: NSPoint) -> Any? { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

final class PointerLayer: CALayer {
    private let pointer = CALayer()
    private let arrow = CAShapeLayer()
    private let marks = CALayer()
    private let stage = CALayer()
    private var scale: CGFloat = 2
    private var arrival: CFTimeInterval = 0
    private static let tint = NSColor(srgbRed: 0.09, green: 0.49, blue: 1, alpha: 1).cgColor
    private static var glide: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.32, 0, 0.12, 1) }
    private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(scale: CGFloat) {
        super.init()
        // AppKit owns this flag on a view's own layer and resets it, which drew everything upside down.
        // A child layer keeps it.
        stage.isGeometryFlipped = true
        self.scale = scale
        // Solid shapes with hard edges: a glow turns into a smear as soon as it moves.
        // The tip sits exactly on the layer's origin.
        let path = CGMutablePath()
        path.addLines(between: [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 25), CGPoint(x: 6.6, y: 19.2), CGPoint(x: 11, y: 29),
                                CGPoint(x: 15, y: 27.2), CGPoint(x: 10.7, y: 17.6), CGPoint(x: 19, y: 17.6)])
        path.closeSubpath()
        var bigger = CGAffineTransform(scaleX: 1.4, y: 1.4)
        let shape = path.copy(using: &bigger) ?? path
        arrow.path = shape
        arrow.fillColor = Self.tint
        arrow.strokeColor = .white
        arrow.lineWidth = 3.5
        arrow.lineJoin = .round
        arrow.shadowColor = .black
        arrow.shadowOpacity = 0.55
        arrow.shadowRadius = 1.5
        arrow.shadowOffset = CGSize(width: 0, height: 2)
        arrow.shadowPath = shape
        pointer.opacity = 0
        pointer.addSublayer(arrow)
        stage.addSublayer(marks)
        stage.addSublayer(pointer)
        addSublayer(stage)
        arrow.contentsScale = scale
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }

    override func layoutSublayers() {
        super.layoutSublayers()
        quietly { stage.frame = bounds }
    }

    func appear(at point: CGPoint) {
        quietly {
            pointer.removeAllAnimations()
            pointer.position = point
        }
        fade(to: 1, over: 0.2)
    }

    func fade(to value: Float, over seconds: Double) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = pointer.presentation()?.opacity ?? pointer.opacity
        fade.duration = seconds
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        quietly { pointer.opacity = value }
        pointer.add(fade, forKey: "fade")
    }

    /// One continuous, slightly curved move from wherever the pointer is now.
    func travel(to point: CGPoint, following: Bool, seconds: Double? = nil) {
        let from = pointer.animation(forKey: "move") == nil ? pointer.position : (pointer.presentation()?.position ?? pointer.position)
        quietly { pointer.position = point }
        let dx = point.x - from.x, dy = point.y - from.y, distance = hypot(dx, dy)
        guard !still, !following, distance > 1 else {
            pointer.removeAnimation(forKey: "move")
            arrival = CACurrentMediaTime()
            return
        }
        let duration = seconds ?? Self.duration(distance)
        let path = CGMutablePath()
        path.move(to: from)
        let bend = seconds != nil ? 0 : min(28, distance * 0.07)
        path.addQuadCurve(to: point, control: CGPoint(x: (from.x + point.x) / 2 + dy / distance * bend,
                                                      y: (from.y + point.y) / 2 - dx / distance * bend))
        let move = CAKeyframeAnimation(keyPath: "position")
        move.path = path
        move.duration = duration
        // The same ease-out the real pointer uses, so both arrive together.
        move.timingFunction = seconds != nil ? CAMediaTimingFunction(controlPoints: 0.215, 0.61, 0.355, 1) : Self.glide
        pointer.add(move, forKey: "move")
        arrival = CACurrentMediaTime() + duration
    }

    static func duration(_ distance: CGFloat) -> Double { 0.2 + min(0.2, Double(distance) / 4000) }

    /// A soft press and one ring, timed to the pointer's arrival.
    func click(outline: CGRect?) {
        let now = CACurrentMediaTime(), start = max(now, arrival - 0.06)
        if !still {
            let press = CAKeyframeAnimation(keyPath: "transform.scale")
            press.values = [1, 0.86, 1]
            press.keyTimes = [0, 0.35, 1]
            press.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
            press.duration = 0.32
            press.beginTime = start
            arrow.add(press, forKey: "press")

            let ring = CAShapeLayer()
            ring.path = CGPath(ellipseIn: CGRect(x: -30, y: -30, width: 60, height: 60), transform: nil)
            ring.position = pointer.position
            ring.fillColor = Self.tint.copy(alpha: 0.25)
            ring.strokeColor = Self.tint
            ring.lineWidth = 5
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 0.3
            grow.toValue = 1
            mark(ring, start: start, duration: 0.6, opacity: [0, 1, 1, 0], times: [0, 0.08, 0.6, 1], extra: grow)
        }
        if let outline {
            let frame = CAShapeLayer()
            frame.path = CGPath(roundedRect: outline.insetBy(dx: -3, dy: -3), cornerWidth: min(9, outline.height / 3), cornerHeight: min(9, outline.height / 3), transform: nil)
            frame.fillColor = Self.tint.copy(alpha: 0.07)
            frame.strokeColor = Self.tint
            frame.lineWidth = 3.5
            mark(frame, start: start, duration: 0.85, opacity: [0, 1, 1, 0], times: [0, 0.08, 0.7, 1], extra: nil)
        }
    }

    /// Refused: a small shake of the head, no colour and no flash.
    func shake() {
        guard !still else { return }
        let shake = CAKeyframeAnimation(keyPath: "transform.translation.x")
        shake.values = [0, -4, 3, -2, 0]
        shake.duration = 0.34
        shake.beginTime = max(CACurrentMediaTime(), arrival)
        shake.calculationMode = .cubic
        arrow.add(shake, forKey: "shake")
    }

    private func mark(_ layer: CAShapeLayer, start: CFTimeInterval, duration: Double, opacity: [Double], times: [NSNumber], extra: CAAnimation?) {
        layer.opacity = 0
        layer.contentsScale = scale
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = opacity
        fade.keyTimes = times
        fade.duration = duration
        extra?.duration = duration
        let group = CAAnimationGroup()
        group.animations = [fade] + (extra.map { [$0] } ?? [])
        group.duration = duration
        group.beginTime = start
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak layer] in layer?.removeFromSuperlayer() }
        marks.addSublayer(layer)
        layer.add(group, forKey: "mark")
        CATransaction.commit()
    }

    private func quietly(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
