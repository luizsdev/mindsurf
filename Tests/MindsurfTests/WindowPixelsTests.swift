import CoreGraphics
import Testing
@testable import JarvisCore

struct WindowPixelsTests {
    private func window(_ marks: [CGRect] = []) -> WindowPixels {
        var luma = [UInt8](repeating: 20, count: 200 * 300)
        for m in marks { for y in Int(m.minY)..<Int(m.maxY) { for x in Int(m.minX)..<Int(m.maxX) { luma[y * 200 + x] = 220 } } }
        return WindowPixels(frame: CGRect(x: 100, y: 100, width: 200, height: 300), width: 200, height: 300, luma: luma)
    }

    @Test func aDigitFarFromTheButtonCounts() {
        #expect(window().changed(to: window([CGRect(x: 170, y: 40, width: 12, height: 20)]), click: CGPoint(x: 150, y: 350), oldCursor: nil))
        #expect(!window().changed(to: window(), click: CGPoint(x: 150, y: 350), oldCursor: nil))
    }

    @Test func hoverCursorAndCaretDoNotCount() {
        let click = CGPoint(x: 150, y: 350)
        #expect(!window().changed(to: window([CGRect(x: 0, y: 235, width: 200, height: 30)]), click: click, oldCursor: nil))
        #expect(!window([CGRect(x: 50, y: 50, width: 12, height: 18)]).changed(to: window(), click: click, oldCursor: CGPoint(x: 150, y: 150)))
        #expect(!window().changed(to: window([CGRect(x: 90, y: 60, width: 2, height: 18)]), click: click, oldCursor: nil))
    }

    @Test func inlineCounterOnClickedRowCountsWhileFullRowHoverDoesNot() {
        let click = CGPoint(x: 150, y: 350) // local (50, 250)
        // Small 12x18 badge/counter 70 pt away on the same row counts
        #expect(window().changed(to: window([CGRect(x: 120, y: 241, width: 12, height: 18)]), click: click, oldCursor: nil))
        // Highlight directly under click (±36 pt) is skipped
        #expect(!window().changed(to: window([CGRect(x: 34, y: 241, width: 32, height: 18)]), click: click, oldCursor: nil))
        // Full-row 200x30 hover highlight is still rejected
        #expect(!window().changed(to: window([CGRect(x: 0, y: 235, width: 200, height: 30)]), click: click, oldCursor: nil))
    }
}
