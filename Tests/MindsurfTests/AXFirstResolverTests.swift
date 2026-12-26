import CoreGraphics
import Testing
@testable import JarvisCore

struct AXFirstResolverTests {
    private func node(_ id: Int, _ role: String, _ title: String, _ x: Int, _ y: Int) -> AXNodeSnapshot {
        AXNodeSnapshot(id: id, role: role, title: title, value: nil, x: x, y: y, w: 80, h: 28)
    }

    @Test func returnsUniqueExactMatch() {
        let nodes = [
            node(1, "AXLink", "Home", 40, 40),
            node(2, "AXLink", "r/IPTV_ZONENEW", 40, 80),
            node(3, "AXLink", "r/MacOSBeta", 40, 120),
            node(4, "AXLink", "r/Swift", 40, 160)
        ]
        #expect(AXFirstResolver.uniqueMatch(wanted: "r/MacOSBeta", in: nodes)?.id == 3)
    }

    @Test func refusesAmbiguousDuplicatesWithoutHint() {
        let nodes = [
            node(10, "AXButton", "Show more", 100, 100),
            node(11, "AXButton", "Show more", 100, 300)
        ]
        #expect(AXFirstResolver.uniqueMatch(wanted: "Show more", in: nodes) == nil)
    }

    @Test func breaksDuplicateTieOnlyWithClearPlannerHint() {
        let nodes = [
            node(10, "AXButton", "Show more", 100, 100),
            node(11, "AXButton", "Show more", 100, 300)
        ]
        // Center of node 11 is (140, 314)
        #expect(AXFirstResolver.uniqueMatch(wanted: "Show more", in: nodes, hint: CGPoint(x: 135, y: 310))?.id == 11)
        // Ambiguous midpoint hint still refuses
        #expect(AXFirstResolver.uniqueMatch(wanted: "Show more", in: nodes, hint: CGPoint(x: 140, y: 214)) == nil)
    }

    @Test func matchesSingleDigitExactly() {
        let digits = (0...9).map { d in node(d, "AXButton", "\(d)", d * 50, 200) }
        #expect(AXFirstResolver.uniqueMatch(wanted: "6", in: digits)?.id == 6)
        #expect(AXFirstResolver.uniqueMatch(wanted: "9", in: digits)?.id == 9)
    }

    @Test func returnsNilForMissingTarget() {
        let nodes = [node(1, "AXButton", "Save", 20, 20), node(2, "AXButton", "Cancel", 120, 20)]
        #expect(AXFirstResolver.uniqueMatch(wanted: "Export", in: nodes) == nil)
    }
}
