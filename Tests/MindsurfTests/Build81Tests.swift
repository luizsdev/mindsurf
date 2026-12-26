import CoreGraphics
import Testing
@testable import JarvisCore

@Test func markAroundTextIsNeverMuchWiderThanTheText() {
    let point = CGPoint(x: 1321, y: 475)
    let line = CGRect(x: 1180, y: 467, width: 640, height: 14)
    let cut = MarkFit.bounded(line, text: "r/opensource", at: point)
    #expect(cut.width < 160 && cut.contains(point))
    let right = CGRect(x: 1240, y: 467, width: 150, height: 14)
    #expect(MarkFit.bounded(right, text: "r/opensourcealternative", at: point) == right)
}

@Test func misreadNameStillGivesItsLine() {
    let point = CGPoint(x: 1321, y: 475)
    let lines = [(text: "rlopensourcealternatve", frame: CGRect(x: 1240, y: 467, width: 150, height: 14)),
                 (text: "40k members", frame: CGRect(x: 1240, y: 487, width: 80, height: 12))]
    #expect(MarkFit.line(like: "r/opensourcealternative", at: point, in: lines)?.width == 150)
    #expect(MarkFit.line(like: "thumbnail of the first post", at: point, in: lines) == nil)
}

@Test func titleOverTwoLinesIsMarkedWhole() {
    let lines = [(text: "Looking for a fun open-source", frame: CGRect(x: 300, y: 200, width: 280, height: 20)),
                 (text: "project to contribute to", frame: CGRect(x: 300, y: 224, width: 220, height: 20)),
                 (text: "8 votes", frame: CGRect(x: 300, y: 250, width: 60, height: 14))]
    let title = MarkFit.line(like: "Looking for a fun open-source project to contribute to", at: CGPoint(x: 420, y: 212), in: lines)
    #expect(title == CGRect(x: 300, y: 200, width: 280, height: 44))
}

@Test func unmatchedMarkIsHeldNearItsNeighbours() {
    let near = [CGSize(width: 120, height: 14), CGSize(width: 150, height: 14)]
    #expect(MarkFit.limited(CGSize(width: 700, height: 200), beside: near).width == 195)
    #expect(MarkFit.limited(CGSize(width: 700, height: 200), beside: []).width == 700)
}

@Test func sidebarIsAColumnAndFeedIsNot() {
    let window = CGRect(x: 0, y: 30, width: 1512, height: 940)
    let nav = CGRect(x: 0, y: 90, width: 272, height: 880), feed = CGRect(x: 272, y: 90, width: 900, height: 880)
    let link = CGRect(x: 16, y: 236, width: 240, height: 40)
    #expect(SideColumn.around(CGPoint(x: 94, y: 252), holders: [link, nav, window], window: window) == nav)
    #expect(SideColumn.around(CGPoint(x: 94, y: 252), holders: [link], window: window) != nil)
    #expect(SideColumn.around(CGPoint(x: 754, y: 500), holders: [feed, window], window: window) == nil)
}

@Test func waitingEndsOnlyWhenTheScreenIsQuiet() {
    #expect(!WaitPolicy.isQuiet(elapsedMs: 700, changedAtMs: 0))
    #expect(!WaitPolicy.isQuiet(elapsedMs: 1500, changedAtMs: 1200))
    #expect(WaitPolicy.isQuiet(elapsedMs: 1500, changedAtMs: 400))
}
