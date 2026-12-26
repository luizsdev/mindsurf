import CoreGraphics
import Foundation
import Testing
@testable import JarvisCore

struct MotionPolishTests {
    private static func cometBounds(_ shape: SurfRibbon.Shape) -> CGRect {
        let paths = shape.front.comet + shape.back.comet
        return paths.filter { !$0.isEmpty }.reduce(CGRect.null) { $0.union($1.boundingBox) }
    }

    private static func cometSegmentCount(_ shape: SurfRibbon.Shape) -> Int {
        (shape.front.comet + shape.back.comet).filter { !$0.isEmpty }.count
    }

    @Test func thinkingAndActingProduceDistinctAdvancingComets() {
        var thinking = SurfRibbon(.thinking)
        for _ in 0..<45 { thinking.advance(1 / 60, mood: .thinking, level: 0) }
        let t0 = thinking.shape()
        let t0Bounds = Self.cometBounds(t0)
        #expect(!t0Bounds.isNull && !t0Bounds.isEmpty)
        #expect(t0.glow > 0.5)
        #expect(t0.dual < 0.15)
        #expect(Self.cometSegmentCount(t0) > 0)

        for _ in 0..<18 { thinking.advance(1 / 60, mood: .thinking, level: 0) }
        let t1 = thinking.shape()
        let t1Bounds = Self.cometBounds(t1)
        #expect(!t1Bounds.isNull && t1Bounds != t0Bounds)

        var acting = SurfRibbon(.acting)
        for _ in 0..<45 { acting.advance(1 / 60, mood: .acting, level: 0) }
        let a0 = acting.shape()
        let a0Bounds = Self.cometBounds(a0)
        #expect(!a0Bounds.isNull && !a0Bounds.isEmpty)
        #expect(a0.glow > 0.7)
        #expect(a0.dual > 0.85)
        #expect(a0.dual != t1.dual)

        // Dual opposing comets span more of the ring simultaneously than the single thinking comet.
        #expect(Self.cometSegmentCount(a0) >= Self.cometSegmentCount(t0))

        for _ in 0..<18 { acting.advance(1 / 60, mood: .acting, level: 0) }
        let a1 = acting.shape()
        #expect(Self.cometBounds(a1) != a0Bounds)
    }

    @Test func surfRibbonRemovesSoapBubbleSparks() {
        let side = SurfRibbon.Side()
        let childNames = Set(Mirror(reflecting: side).children.compactMap(\.label))
        #expect(!childNames.contains("sparks"))
        #expect(childNames.contains("comet"))
        #expect(childNames.contains("cometGlow"))

        var calm = SurfRibbon(.calm)
        calm.advance(1 / 60, mood: .calm, level: 0)
        let calmShape = calm.shape()
        #expect(Self.cometSegmentCount(calmShape) == 0)
        #expect(calm.isQuiet)
    }

    @Test func pointerStageOutlinesBounds() {
        #expect(PointerStage.outlines(CGRect(x: 100, y: 100, width: 10, height: 10)))
        #expect(PointerStage.outlines(CGRect(x: 100, y: 100, width: 900, height: 240)))
        #expect(PointerStage.outlines(CGRect(x: 50, y: 50, width: 320, height: 44)))
        #expect(!PointerStage.outlines(CGRect(x: 0, y: 0, width: 9, height: 40)))
        #expect(!PointerStage.outlines(CGRect(x: 0, y: 0, width: 901, height: 40)))
        #expect(!PointerStage.outlines(CGRect(x: 0, y: 0, width: 200, height: 241)))
        #expect(!PointerStage.outlines(CGRect(x: 0, y: 0, width: 1440, height: 900)))
    }

    @Test func keycapFormattingIsCompact() {
        #expect(PointerStage.formatKeycap(keys: ["command", "l"]) == "⌘L")
        #expect(PointerStage.formatKeycap(keys: ["shift", "cmd", "p"]) == "⇧⌘P")
        #expect(PointerStage.formatKeycap(key: "return") == "↩")
        #expect(PointerStage.formatKeycap(key: "escape") == "⎋")
        #expect(PointerStage.formatKeycap(key: "delete") == "⌫")
        #expect(PointerStage.formatKeycap(key: "tab") == "⇥")
    }

    @Test @MainActor func surfMarkPulseTriggersAndDecays() {
        let pulse = SurfMarkPulse.shared
        _ = pulse.consumeImpulse()
        #expect(pulse.consumeImpulse() == 0)

        pulse.trigger()
        let first = pulse.consumeImpulse()
        #expect(first > 0.5)
        let second = pulse.consumeImpulse()
        #expect(second == 0)

        var ribbon = SurfRibbon(.acting)
        let restScale = ribbon.shape().cloudScale
        ribbon.applyImpulse(first)
        let kickedScale = ribbon.shape().cloudScale
        #expect(kickedScale > restScale)

        for _ in 0..<180 { ribbon.advance(1 / 60, mood: .calm, level: 0) }
        #expect(ribbon.isQuiet)
    }
}
