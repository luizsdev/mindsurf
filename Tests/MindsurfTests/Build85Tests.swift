import CoreGraphics
import Testing
@testable import JarvisCore

@Test func theTextOfALinkAndTheLinkAreOneTarget() {
    let text = CGRect(x: 460, y: 332, width: 90, height: 18)
    func same(_ role: String, _ title: String, _ frame: CGRect) -> Bool {
        TargetIntent.wraps(role: "AXStaticText", title: "r/MacOSBeta", rect: text, toRole: role, toTitle: title, frame: frame)
    }
    let link = text.insetBy(dx: -8, dy: -6)
    #expect(same("AXLink", "r/MacOSBeta", link))
    #expect(same("AXLink", "r/MacOSBeta 42K members", link))
    #expect(same("AXGroup", "", link))
    // Another name, another kind of control, another place, or a panel that opened over the page.
    #expect(!same("AXLink", "r/macapps", link))
    #expect(same("AXButton", "r/MacOSBeta", link))
    #expect(!same("AXCheckBox", "r/MacOSBeta", link))
    #expect(!same("AXLink", "r/MacOSBeta", link.offsetBy(dx: 0, dy: 60)))
    #expect(!same("AXGroup", "", CGRect(x: 200, y: 100, width: 800, height: 600)))
}
