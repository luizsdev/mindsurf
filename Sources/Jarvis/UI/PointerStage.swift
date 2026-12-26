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
        if let current { screens[current].layer.shake(at: local(point, current)) }
    }

    /// Brief emerald-cyan verification shimmer when a click or navigation is confirmed.
    func confirm(at point: CGPoint, rect: CGRect? = nil) {
        guard let index = ensureOverlay(at: point) else { return }
        let origin = screens[index].frame.origin
        let outline = rect.flatMap { Self.outlines($0) ? $0.offsetBy(dx: -origin.x, dy: -origin.y) : nil }
        screens[index].layer.confirm(at: local(point, index), outline: outline)
        scheduleOverlayHideIfIdle(for: index)
    }

    /// Three sleek translucent directional chevrons gliding in the scroll direction (~0.36s).
    func scroll(at point: CGPoint, dx: Int, dy: Int) {
        guard dx != 0 || dy != 0, let index = ensureOverlay(at: point) else { return }
        screens[index].layer.scroll(at: local(point, index), dx: dx, dy: dy)
        scheduleOverlayHideIfIdle(for: index)
    }

    /// Floating Porcelain glass keycap badge (e.g. `⌘L`, `↩`, `•••`). Never pass raw typed text.
    func keycap(_ label: String, at point: CGPoint? = nil) {
        let anchor = point ?? InputInjector.shared.currentMouseLocation()
        guard let index = ensureOverlay(at: anchor) else { return }
        let localAnchor = point.map { local($0, index) }
        screens[index].layer.keycap(label, at: localAnchor)
        scheduleOverlayHideIfIdle(for: index)
    }

    /// Subtle luminous aurora pulse sweeping across the top-center under the status area on app/URL launch.
    func launchSweep(label: String? = nil) {
        let mouse = InputInjector.shared.currentMouseLocation()
        guard let index = ensureOverlay(at: mouse) ?? (screens.isEmpty ? nil : 0) else { return }
        screens[index].layer.launchSweep(label: label)
        scheduleOverlayHideIfIdle(for: index)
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

    /// Formats hotkey chords into compact Apple-style keycap labels (e.g. `["command","l"]` → `"⌘L"`).
    nonisolated static func formatKeycap(keys: [String]) -> String {
        var mods = ""
        var main: [String] = []
        for raw in keys {
            switch raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
            case "ctrl", "control": mods += "⌃"
            case "opt", "option", "alt": mods += "⌥"
            case "shift": mods += "⇧"
            case "cmd", "command", "super", "meta": mods += "⌘"
            default: main.append(formatKeycap(key: raw))
            }
        }
        return String((mods + main.joined(separator: " ")).prefix(10))
    }

    /// Formats a single key name into a crisp keycap symbol.
    nonisolated static func formatKeycap(key: String) -> String {
        switch key.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
        case "return", "enter": return "↩"
        case "escape", "esc": return "⎋"
        case "delete", "backspace": return "⌫"
        case "forward_delete", "forwarddelete": return "⌦"
        case "tab": return "⇥"
        case "space": return "␣"
        case "up", "arrowup": return "↑"
        case "down", "arrowdown": return "↓"
        case "left", "arrowleft": return "←"
        case "right", "arrowright": return "→"
        case "home": return "↖"
        case "end": return "↘"
        case "pageup", "page_up": return "⇞"
        case "pagedown", "page_down": return "⇟"
        default:
            let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.count == 1 ? trimmed.uppercased() : String(trimmed.prefix(6)).capitalized
        }
    }

    private func local(_ point: CGPoint, _ index: Int) -> CGPoint {
        CGPoint(x: point.x - screens[index].frame.minX, y: point.y - screens[index].frame.minY)
    }

    /// Ensures the pass-through screen panel exists and is visible WITHOUT displaying the pointer arrow.
    private func ensureOverlay(at point: CGPoint) -> Int? {
        if layout != NSScreen.screens.map(\.frame) { rebuild() }
        guard let index = screens.firstIndex(where: { $0.frame.contains(point) }) ?? (screens.isEmpty ? nil : 0) else { return nil }
        hideTask?.cancel()
        let screen = screens[index]
        screen.panel.sharingType = AppState.shared.stealthOnScreenShare ? .none : .readOnly
        if !screen.panel.isVisible {
            screen.panel.orderFrontRegardless()
        }
        PassThroughWindows.add(screen.panel.windowNumber)
        return index
    }

    private func scheduleOverlayHideIfIdle(for index: Int) {
        guard current != index else { return }
        let panel = screens[index].panel
        hideTask?.cancel()
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(950))
            guard !Task.isCancelled, let self, self.current != index else { return }
            panel.orderOut(nil)
        }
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
    private static let cyan = NSColor(srgbRed: 0.0, green: 0.78, blue: 1, alpha: 1).cgColor
    private static let confirmTint = NSColor(srgbRed: 0.08, green: 0.82, blue: 0.72, alpha: 1).cgColor
    private static let refuseTint = NSColor(srgbRed: 1.0, green: 0.42, blue: 0.30, alpha: 1).cgColor
    private static let porcelainInk = NSColor(srgbRed: 0.05, green: 0.10, blue: 0.23, alpha: 1).cgColor
    private static var glide: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.32, 0, 0.12, 1) }
    private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var arrowPath: CGPath?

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
        arrowPath = shape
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
        let control = CGPoint(x: (from.x + point.x) / 2 + dy / distance * bend,
                              y: (from.y + point.y) / 2 - dx / distance * bend)
        path.addQuadCurve(to: point, control: control)
        let move = CAKeyframeAnimation(keyPath: "position")
        move.path = path
        move.duration = duration
        // The same ease-out the real pointer uses, so both arrive together.
        move.timingFunction = seconds != nil ? CAMediaTimingFunction(controlPoints: 0.215, 0.61, 0.355, 1) : Self.glide
        pointer.add(move, forKey: "move")
        let now = CACurrentMediaTime()
        arrival = now + duration

        // Subtle fading wake ghosts during fast pointer glides (> 120 pt), vanishing on arrival.
        if distance > 120, let shape = arrowPath {
            let count = 4
            for i in 1...count {
                let t = CGFloat(i) / CGFloat(count + 1)
                let inv = 1 - t
                let pos = CGPoint(
                    x: inv * inv * from.x + 2 * inv * t * control.x + t * t * point.x,
                    y: inv * inv * from.y + 2 * inv * t * control.y + t * t * point.y
                )
                let ghost = CAShapeLayer()
                ghost.path = shape
                ghost.position = pos
                ghost.fillColor = Self.tint.copy(alpha: 0.22 + 0.16 * t)
                ghost.strokeColor = nil
                let ghostScale = 0.86 + 0.10 * t
                ghost.setAffineTransform(CGAffineTransform(scaleX: ghostScale, y: ghostScale))
                let delay = duration * Double(t) * 0.55
                let life = max(0.14, duration * 0.45)
                let peak = 0.22 + 0.18 * Double(t)
                mark(ghost, start: now + delay, duration: life, opacity: [0, peak, 0], times: [0, 0.22, 1], extras: [])
            }
        }
    }

    static func duration(_ distance: CGFloat) -> Double { 0.2 + min(0.2, Double(distance) / 4000) }

    /// Crisp double-concentric shockwave ripple + 6-tick micro-burst + animated lock-on frame.
    func click(outline: CGRect?) {
        let now = CACurrentMediaTime(), start = max(now, arrival - 0.06)
        let center = pointer.position
        if !still {
            let press = CAKeyframeAnimation(keyPath: "transform.scale")
            press.values = [1, 0.84, 1.03, 1]
            press.keyTimes = [0, 0.30, 0.72, 1]
            press.timingFunctions = [
                CAMediaTimingFunction(name: .easeOut),
                CAMediaTimingFunction(name: .easeOut),
                CAMediaTimingFunction(name: .easeInEaseOut)
            ]
            press.duration = 0.32
            press.beginTime = start
            arrow.add(press, forKey: "press")

            // Inner bright shockwave ring with tapering line width.
            let inner = CAShapeLayer()
            inner.path = CGPath(ellipseIn: CGRect(x: -26, y: -26, width: 52, height: 52), transform: nil)
            inner.position = center
            inner.fillColor = Self.tint.copy(alpha: 0.22)
            inner.strokeColor = Self.tint
            inner.lineWidth = 4.6
            let innerGrow = CABasicAnimation(keyPath: "transform.scale")
            innerGrow.fromValue = 0.26
            innerGrow.toValue = 1.05
            let innerThin = CABasicAnimation(keyPath: "lineWidth")
            innerThin.fromValue = 4.6
            innerThin.toValue = 0.8
            mark(inner, start: start, duration: 0.46, opacity: [0, 1, 0.85, 0], times: [0, 0.08, 0.48, 1], extras: [innerGrow, innerThin])

            // Delicate outer echo ring.
            let outer = CAShapeLayer()
            outer.path = CGPath(ellipseIn: CGRect(x: -38, y: -38, width: 76, height: 76), transform: nil)
            outer.position = center
            outer.fillColor = nil
            outer.strokeColor = Self.cyan
            outer.lineWidth = 2.2
            let outerGrow = CABasicAnimation(keyPath: "transform.scale")
            outerGrow.fromValue = 0.35
            outerGrow.toValue = 1.06
            let outerThin = CABasicAnimation(keyPath: "lineWidth")
            outerThin.fromValue = 2.2
            outerThin.toValue = 0.4
            mark(outer, start: start + 0.055, duration: 0.56, opacity: [0, 0.62, 0.35, 0], times: [0, 0.14, 0.52, 1], extras: [outerGrow, outerThin])

            // Subtle 6-tick micro-burst.
            let ticks = CGMutablePath()
            for i in 0..<6 {
                let a = Double(i) * (.pi / 3.0) + .pi / 6.0
                let ca = CGFloat(cos(a)), sa = CGFloat(sin(a))
                ticks.move(to: CGPoint(x: ca * 14, y: sa * 14))
                ticks.addLine(to: CGPoint(x: ca * 22, y: sa * 22))
            }
            let burst = CAShapeLayer()
            burst.path = ticks
            burst.position = center
            burst.fillColor = nil
            burst.strokeColor = Self.tint
            burst.lineWidth = 2.0
            burst.lineCap = .round
            let burstGrow = CABasicAnimation(keyPath: "transform.scale")
            burstGrow.fromValue = 0.62
            burstGrow.toValue = 1.28
            let burstThin = CABasicAnimation(keyPath: "lineWidth")
            burstThin.fromValue = 2.2
            burstThin.toValue = 0.5
            mark(burst, start: start, duration: 0.34, opacity: [0, 0.85, 0], times: [0, 0.18, 1], extras: [burstGrow, burstThin])
        }
        if let outline {
            let insetRect = outline.insetBy(dx: -3, dy: -3)
            let radius = min(9, insetRect.height / 3)

            // Soft fill flash.
            let fill = CAShapeLayer()
            fill.path = CGPath(roundedRect: insetRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            fill.fillColor = Self.tint.copy(alpha: 0.11)
            fill.strokeColor = nil
            mark(fill, start: start, duration: 0.45, opacity: [0, 1, 0], times: [0, 0.12, 1], extras: [])

            // Animated target lock-on frame (`strokeEnd` draw-in).
            let frame = CAShapeLayer()
            frame.path = CGPath(roundedRect: insetRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            frame.fillColor = nil
            frame.strokeColor = Self.tint
            frame.lineWidth = 2.8
            frame.lineCap = .round
            if !still {
                let draw = CABasicAnimation(keyPath: "strokeEnd")
                draw.fromValue = 0
                draw.toValue = 1
                draw.duration = 0.24
                draw.timingFunction = CAMediaTimingFunction(name: .easeOut)
                mark(frame, start: start, duration: 0.82, opacity: [0, 0.95, 0.85, 0], times: [0, 0.08, 0.68, 1], extras: [draw])

                // 4 corner accent brackets snapping inward.
                let cornerLen = min(10, min(insetRect.width, insetRect.height) * 0.28)
                let corners = CGMutablePath()
                let ox = insetRect.midX, oy = insetRect.midY
                let l = insetRect.minX - ox, r = insetRect.maxX - ox, t = insetRect.minY - oy, b = insetRect.maxY - oy
                // Top-left
                corners.move(to: CGPoint(x: l, y: t + cornerLen)); corners.addLine(to: CGPoint(x: l, y: t)); corners.addLine(to: CGPoint(x: l + cornerLen, y: t))
                // Top-right
                corners.move(to: CGPoint(x: r - cornerLen, y: t)); corners.addLine(to: CGPoint(x: r, y: t)); corners.addLine(to: CGPoint(x: r, y: t + cornerLen))
                // Bottom-right
                corners.move(to: CGPoint(x: r, y: b - cornerLen)); corners.addLine(to: CGPoint(x: r, y: b)); corners.addLine(to: CGPoint(x: r - cornerLen, y: b))
                // Bottom-left
                corners.move(to: CGPoint(x: l + cornerLen, y: b)); corners.addLine(to: CGPoint(x: l, y: b)); corners.addLine(to: CGPoint(x: l, y: b - cornerLen))
                let brackets = CAShapeLayer()
                brackets.path = corners
                brackets.position = CGPoint(x: ox, y: oy)
                brackets.fillColor = nil
                brackets.strokeColor = Self.cyan
                brackets.lineWidth = 3.2
                brackets.lineCap = .round
                brackets.lineJoin = .round
                let snap = CABasicAnimation(keyPath: "transform.scale")
                snap.fromValue = 1.09
                snap.toValue = 1.0
                snap.duration = 0.20
                mark(brackets, start: start, duration: 0.72, opacity: [0, 1, 0.9, 0], times: [0, 0.1, 0.65, 1], extras: [snap])
            } else {
                mark(frame, start: start, duration: 0.65, opacity: [0, 0.9, 0], times: [0, 0.15, 1], extras: [])
            }
        }
    }

    /// Refused: crisp recoil shake + brief amber-coral edge pulse.
    func shake(at point: CGPoint) {
        let start = max(CACurrentMediaTime(), arrival)
        guard !still else {
            let ring = CAShapeLayer()
            ring.path = CGPath(ellipseIn: CGRect(x: -18, y: -18, width: 36, height: 36), transform: nil)
            ring.position = point
            ring.fillColor = nil
            ring.strokeColor = Self.refuseTint
            ring.lineWidth = 2.5
            mark(ring, start: start, duration: 0.42, opacity: [0, 0.85, 0], times: [0, 0.2, 1], extras: [])
            return
        }
        let shake = CAKeyframeAnimation(keyPath: "transform.translation.x")
        shake.values = [0, -6, 5, -3.5, 2, -0.8, 0]
        shake.duration = 0.34
        shake.beginTime = start
        shake.calculationMode = .cubic
        arrow.add(shake, forKey: "shake")

        let pulse = CAShapeLayer()
        pulse.path = CGPath(ellipseIn: CGRect(x: -24, y: -24, width: 48, height: 48), transform: nil)
        pulse.position = point
        pulse.fillColor = Self.refuseTint.copy(alpha: 0.12)
        pulse.strokeColor = Self.refuseTint
        pulse.lineWidth = 3.0
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.45
        grow.toValue = 1.12
        let thin = CABasicAnimation(keyPath: "lineWidth")
        thin.fromValue = 3.0
        thin.toValue = 0.8
        mark(pulse, start: start, duration: 0.42, opacity: [0, 0.92, 0], times: [0, 0.16, 1], extras: [grow, thin])
    }

    /// Brief crisp emerald-cyan verification shimmer ring/outline when a click or navigation is confirmed.
    func confirm(at point: CGPoint, outline: CGRect?) {
        let start = CACurrentMediaTime()
        let ring = CAShapeLayer()
        ring.path = CGPath(ellipseIn: CGRect(x: -28, y: -28, width: 56, height: 56), transform: nil)
        ring.position = point
        ring.fillColor = Self.confirmTint.copy(alpha: 0.10)
        ring.strokeColor = Self.confirmTint
        ring.lineWidth = 3.0
        if !still {
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 0.48
            grow.toValue = 1.15
            let thin = CABasicAnimation(keyPath: "lineWidth")
            thin.fromValue = 3.2
            thin.toValue = 0.7
            mark(ring, start: start, duration: 0.48, opacity: [0, 0.95, 0.55, 0], times: [0, 0.14, 0.58, 1], extras: [grow, thin])
        } else {
            mark(ring, start: start, duration: 0.45, opacity: [0, 0.85, 0], times: [0, 0.2, 1], extras: [])
        }
        if let outline {
            let insetRect = outline.insetBy(dx: -3, dy: -3)
            let radius = min(9, insetRect.height / 3)
            let frame = CAShapeLayer()
            frame.path = CGPath(roundedRect: insetRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            frame.fillColor = Self.confirmTint.copy(alpha: 0.06)
            frame.strokeColor = Self.confirmTint
            frame.lineWidth = 2.6
            mark(frame, start: start, duration: 0.52, opacity: [0, 0.9, 0], times: [0, 0.18, 1], extras: [])
        }
    }

    /// Three sleek translucent directional chevrons gliding in the scroll direction (~0.36s).
    func scroll(at point: CGPoint, dx: Int, dy: Int) {
        let start = CACurrentMediaTime()
        // In flipped top-left coords: dy < 0 scrolls down (+y), dy > 0 scrolls up (-y), dx < 0 scrolls right (+x), dx > 0 scrolls left (-x).
        let angle: CGFloat
        let dirX: CGFloat
        let dirY: CGFloat
        if dy != 0 {
            if dy < 0 { angle = .pi / 2; dirX = 0; dirY = 1 } else { angle = -.pi / 2; dirX = 0; dirY = -1 }
        } else {
            if dx < 0 { angle = 0; dirX = 1; dirY = 0 } else { angle = .pi; dirX = -1; dirY = 0 }
        }

        let chevron = CGMutablePath()
        chevron.move(to: CGPoint(x: -5, y: -9))
        chevron.addLine(to: CGPoint(x: 4, y: 0))
        chevron.addLine(to: CGPoint(x: -5, y: 9))
        var rot = CGAffineTransform(rotationAngle: angle)
        let rotated = chevron.copy(using: &rot) ?? chevron

        for i in 0..<3 {
            let offset = CGFloat(i - 1) * 11
            let origin = CGPoint(x: point.x + dirX * offset, y: point.y + dirY * offset)
            let layer = CAShapeLayer()
            layer.path = rotated
            layer.position = origin
            layer.fillColor = nil
            layer.strokeColor = Self.tint.copy(alpha: 0.9)
            layer.lineWidth = 3.0
            layer.lineCap = .round
            layer.lineJoin = .round
            layer.shadowColor = NSColor.white.cgColor
            layer.shadowOpacity = 0.85
            layer.shadowRadius = 1.5
            layer.shadowOffset = .zero
            if !still {
                let glideAnim = CABasicAnimation(keyPath: "position")
                glideAnim.fromValue = NSValue(point: origin)
                glideAnim.toValue = NSValue(point: CGPoint(x: origin.x + dirX * 22, y: origin.y + dirY * 22))
                glideAnim.timingFunction = CAMediaTimingFunction(name: .easeOut)
                mark(layer, start: start + Double(i) * 0.04, duration: 0.36, opacity: [0, 0.88, 0.55, 0], times: [0, 0.18, 0.62, 1], extras: [glideAnim])
            } else {
                mark(layer, start: start, duration: 0.34, opacity: [0, 0.72, 0], times: [0, 0.2, 1], extras: [])
            }
        }
    }

    /// Floating Porcelain glass keycap badge springing up and dissolving cleanly in ~0.55s.
    func keycap(_ label: String, at point: CGPoint?) {
        let trimmed = String(label.prefix(12))
        guard !trimmed.isEmpty else { return }
        let start = CACurrentMediaTime()
        let font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let measured = (trimmed as NSString).size(withAttributes: attrs)
        let width = max(36, ceil(measured.width) + 22)
        let height: CGFloat = 32

        let anchor: CGPoint
        if let point {
            let x = min(max(point.x + 28, width * 0.5 + 16), max(width * 0.5 + 16, bounds.width - width * 0.5 - 16))
            let y = min(max(point.y - 26, height * 0.5 + 42), max(height * 0.5 + 42, bounds.height - height * 0.5 - 16))
            anchor = CGPoint(x: x, y: y)
        } else {
            anchor = CGPoint(x: bounds.midX, y: 156)
        }

        let badge = CALayer()
        badge.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        badge.position = anchor
        badge.cornerRadius = 9
        badge.cornerCurve = .continuous
        badge.backgroundColor = NSColor.white.withAlphaComponent(0.95).cgColor
        badge.borderColor = Self.tint.copy(alpha: 0.30)
        badge.borderWidth = 1.0
        badge.shadowColor = Self.porcelainInk
        badge.shadowOpacity = 0.20
        badge.shadowRadius = 8
        badge.shadowOffset = CGSize(width: 0, height: 3)
        badge.contentsScale = scale
        badge.opacity = 0

        let text = CATextLayer()
        text.string = trimmed
        text.font = font
        text.fontSize = font.pointSize
        text.foregroundColor = Self.porcelainInk
        text.alignmentMode = .center
        text.contentsScale = scale
        let textH = ceil(measured.height)
        text.frame = CGRect(x: 0, y: (height - textH) * 0.5, width: width, height: textH)
        badge.addSublayer(text)

        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = [0, 0.14, 0.64, 1]
        let group = CAAnimationGroup()
        group.duration = 0.55
        group.beginTime = start
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        if !still {
            let pop = CAKeyframeAnimation(keyPath: "transform.scale")
            pop.values = [0.84, 1.04, 1.0, 0.98]
            pop.keyTimes = [0, 0.24, 0.48, 1]
            let rise = CABasicAnimation(keyPath: "transform.translation.y")
            rise.fromValue = 10
            rise.toValue = -4
            group.animations = [fade, pop, rise]
        } else {
            group.animations = [fade]
        }
        addTransient(badge, animation: group)
    }

    /// Subtle luminous cyan→cobalt aurora pulse sweeping across the top-center under the status area.
    func launchSweep(label: String?) {
        let start = CACurrentMediaTime()
        let beamW: CGFloat = min(320, max(180, bounds.width * 0.24))
        let y: CGFloat = 112

        let beam = CAGradientLayer()
        beam.bounds = CGRect(x: 0, y: 0, width: beamW, height: 3.5)
        beam.position = CGPoint(x: bounds.midX, y: y)
        beam.cornerRadius = 1.75
        beam.startPoint = CGPoint(x: 0, y: 0.5)
        beam.endPoint = CGPoint(x: 1, y: 0.5)
        beam.colors = [
            Self.cyan.copy(alpha: 0) as Any,
            Self.cyan.copy(alpha: 0.85) as Any,
            NSColor.white.cgColor,
            Self.tint.copy(alpha: 0.95) as Any,
            Self.tint.copy(alpha: 0) as Any
        ]
        beam.locations = [0, 0.25, 0.5, 0.75, 1]
        beam.opacity = 0

        let halo = CAGradientLayer()
        halo.type = .radial
        halo.bounds = CGRect(x: 0, y: 0, width: beamW * 0.85, height: 42)
        halo.position = CGPoint(x: bounds.midX, y: y + 10)
        halo.startPoint = CGPoint(x: 0.5, y: 0)
        halo.endPoint = CGPoint(x: 1.0, y: 1.0)
        halo.colors = [
            Self.cyan.copy(alpha: 0.28) as Any,
            Self.tint.copy(alpha: 0.08) as Any,
            Self.tint.copy(alpha: 0) as Any
        ]
        halo.locations = [0, 0.5, 1]
        halo.opacity = 0

        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 0.75, 0]
        fade.keyTimes = [0, 0.18, 0.52, 1]

        let beamGroup = CAAnimationGroup()
        beamGroup.duration = 0.58
        beamGroup.beginTime = start
        beamGroup.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)

        let haloGroup = CAAnimationGroup()
        haloGroup.duration = 0.62
        haloGroup.beginTime = start
        haloGroup.timingFunction = CAMediaTimingFunction(name: .easeOut)

        if !still {
            let expand = CABasicAnimation(keyPath: "transform.scale.x")
            expand.fromValue = 0.14
            expand.toValue = 1.18
            beamGroup.animations = [fade, expand]
            haloGroup.animations = [fade, expand]
        } else {
            beamGroup.animations = [fade]
            haloGroup.animations = [fade]
        }
        addTransient(halo, animation: haloGroup)
        addTransient(beam, animation: beamGroup)
    }

    private func mark(_ layer: CAShapeLayer, start: CFTimeInterval, duration: Double, opacity: [Double], times: [NSNumber], extras: [CAAnimation]) {
        layer.opacity = 0
        layer.contentsScale = scale
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = opacity
        fade.keyTimes = times
        fade.duration = duration
        for anim in extras { anim.duration = anim.duration > 0 ? anim.duration : duration }
        let group = CAAnimationGroup()
        group.animations = [fade] + extras
        group.duration = duration
        group.beginTime = start
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        addTransient(layer, animation: group)
    }

    private func addTransient(_ layer: CALayer, animation: CAAnimation) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak layer] in layer?.removeFromSuperlayer() }
        marks.addSublayer(layer)
        layer.add(animation, forKey: "mark")
        CATransaction.commit()
    }

    private func quietly(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
