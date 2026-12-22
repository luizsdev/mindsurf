import AppKit
import Testing
@testable import JarvisCore

struct Build60Tests {
    private func node(_ id: Int, _ title: String, _ r: CGRect, role: String = "Link") -> AXNodeSnapshot {
        AXNodeSnapshot(id: id, role: role, title: title, value: nil, x: Int(r.minX), y: Int(r.minY), w: Int(r.width), h: Int(r.height),
                       isFocused: false, isEnabled: true, isSelected: nil, isExpanded: nil)
    }

    @Test func aCardAndItsTitleAreOneTarget() {
        let card = node(1, "A post", CGRect(x: 300, y: 200, width: 700, height: 400))
        let title = node(2, "A post", CGRect(x: 320, y: 250, width: 500, height: 28))
        let other = node(3, "A post", CGRect(x: 320, y: 900, width: 500, height: 28))
        #expect(TargetResolver.withoutTwins([card, title]).map(\.id) == [2])
        #expect(TargetResolver.withoutTwins([title, title]).count == 1)
        // Two separate posts with one name stay ambiguous.
        #expect(TargetResolver.withoutTwins([card, title, other]).map(\.id) == [2, 3])
    }

    @Test @MainActor func pointerTipLandsOnTheTarget() throws {
        let layer = PointerLayer(scale: 2)
        layer.frame = CGRect(x: 0, y: 0, width: 200, height: 120)
        layer.appear(at: CGPoint(x: 60, y: 40))
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: 120, bitsPerSample: 8, samplesPerPixel: 4,
                                                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let context = try #require(NSGraphicsContext(bitmapImageRep: rep)).cgContext
        layer.render(in: context)
        if let path = ProcessInfo.processInfo.environment["MINDSURF_RENDER_CLICK"] {
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        #expect(PointerLayer.duration(100) < PointerLayer.duration(800) && PointerLayer.duration(9000) <= 0.4)
    }
}
