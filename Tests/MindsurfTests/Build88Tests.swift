import CoreGraphics
import Testing
@testable import JarvisCore

private let word = CGRect(x: 500, y: 300, width: 50, height: 18)

@Test func aButtonAndItsTextAreOneTarget() {
    let button = word.insetBy(dx: -20, dy: -8)
    func same(_ role: String, _ title: String, _ rect: CGRect, _ toRole: String, _ toTitle: String, _ frame: CGRect) -> Bool {
        TargetIntent.wraps(role: role, title: title, rect: rect, toRole: toRole, toTitle: toTitle, frame: frame)
    }
    #expect(same("AXButton", "Cancel", button, "AXStaticText", "Cancel", word))
    #expect(same("AXStaticText", "Cancel", word, "AXButton", "Cancel", button))
    #expect(same("AXImage", "", word, "AXButton", "Next photo", button))
    #expect(!same("AXButton", "Cancel", button, "AXStaticText", "Delete", word))
    #expect(!same("AXButton", "Cancel", button, "AXMenuItem", "Cancel", button))
    #expect(!same("AXImage", "", word, "AXButton", "Close", CGRect(x: 100, y: 100, width: 900, height: 600)))
    #expect(!same("AXStaticText", "Cancel", word, "AXButton", "", button))
    #expect(TargetIntent.isPart(named: "", of: "Send") && TargetIntent.isPart(named: "Send", of: "Send now"))
    #expect(!TargetIntent.isPart(named: "Delete", of: "Send"))
}

@Test func theSameNameOnAnotherRowIsAnotherControl() {
    func moved(_ dy: CGFloat) -> Bool {
        TargetIntent.onlyMoved(role: "AXButton", title: "Delete", rect: word, toRole: "AXButton", toTitle: "Delete", frame: word.offsetBy(dx: 0, dy: dy))
    }
    #expect(moved(8))
    #expect(!moved(40))
}

@Test func theNamedControlWinsOverAnotherNearHolosPlace() {
    let save = AXNodeSnapshot(id: 1, role: "AXButton", title: "Save", value: "", x: 700, y: 300, w: 60, h: 24)
    let intent = LivePointerIntent.named([NamedClick.key("Save")], secondary: false)
    #expect(intent.namedElsewhere(title: "Discard", point: CGPoint(x: 500, y: 310), nodes: [save]))
    #expect(intent.namedElsewhere(title: "Don't Save", point: CGPoint(x: 500, y: 310), nodes: [save]))
    #expect(!intent.namedElsewhere(title: "Save all 3 files", point: CGPoint(x: 500, y: 310), nodes: [save]))
    #expect(!intent.namedElsewhere(title: "", point: CGPoint(x: 720, y: 310), nodes: [save]))
    #expect(!intent.namedElsewhere(title: "Store", point: CGPoint(x: 500, y: 310), nodes: []))
}

@Test func votesCanBeAskedForInPortuguese() {
    #expect(!LiveGuard.disallowed("Upvote", command: "Dá um voto positivo nesse post"))
    #expect(!LiveGuard.disallowed("Downvote", command: "Vota pra baixo"))
    #expect(!LiveGuard.disallowed("Upvote", command: "Dá um upvote nesse"))
    #expect(LiveGuard.disallowed("Downvote", command: "Dá um voto positivo nesse post"))
    #expect(LiveGuard.disallowed("Upvote", command: "Abre o post mais votado"))
    #expect(LiveGuard.disallowed("Upvote", command: "Open the most upvoted post"))
    #expect(LiveGuard.disallowed("Upvote", command: "Open the post with the most upvotes"))
}

@Test func aCountBeforeTheLikeButtonDoesNotHideIt() {
    #expect(LiveGuard.disallowed("12 Likes. Like", command: "Open the first post"))
    #expect(!LiveGuard.disallowed("12 Likes", command: "Show who liked this"))
}

@Test func onlyRemarksAboutMindsurfSteerIt() {
    #expect(OpenMicAddressee.allowsLiveSteering("You missed.", secondsSinceOwnCommand: 60))
    #expect(OpenMicAddressee.allowsLiveSteering("You should click Reply.", secondsSinceOwnCommand: 60))
    #expect(OpenMicAddressee.allowsLiveSteering("You went too far.", secondsSinceOwnCommand: 60))
    #expect(!OpenMicAddressee.allowsLiveSteering("You need some coffee.", secondsSinceOwnCommand: 60))
    #expect(!OpenMicAddressee.allowsLiveSteering("You want some coffee?", secondsSinceOwnCommand: 60))
}

@Test func cancelItStopsTheJob() {
    #expect(TargetIntent.cancelsJob("Cancel it.") && TargetIntent.cancelsJob("Cancela"))
    #expect(!TargetIntent.cancelsJob("Click cancel") && !TargetIntent.cancelsJob("Cancel my subscription"))
}

private func risk(_ op: String, title: String, what: String? = nil, keys: [String]? = nil, app: String = "Google Chrome",
                  outbound: SafetyOutboundContext = SafetyOutboundContext(), tainted: Bool = false) -> SafetyRisk? {
    SafetyGate.evaluateRisk(for: ActionStep(op: op, x: 10, y: 10, keys: keys, target_text: what), frontmostApp: app, frontmostBundleID: "com.google.Chrome",
                            targetElementTitle: title, webTainted: tainted, outbound: outbound)
}

@Test func anUnnamedDangerousIconAsksFirst() {
    #expect(risk("click", title: "", what: "delete icon") != nil)
    #expect(risk("click", title: "", what: "blue send icon to the right of the message box") != nil)
    #expect(risk("click", title: "Upvote", what: "delete icon") == nil)
    #expect(risk("click", title: "", what: "upvote arrow of the post titled How to delete your old files") == nil)
}

@Test func messagesInABrowserAskFirst() {
    let chat = SafetyOutboundContext(recentTypedText: "hi", windowTitle: "Home / X", pageURL: "https://x.com/messages/1")
    let page = SafetyOutboundContext(recentTypedText: "hi", windowTitle: "Home / X", pageURL: "https://x.com/home")
    #expect(risk("hotkey", title: "", keys: ["return"], outbound: chat) != nil)
    #expect(risk("hotkey", title: "", keys: ["return"], outbound: page) == nil)
    var off = chat
    off.confirmSends = false
    #expect(risk("hotkey", title: "", keys: ["return"], outbound: off, tainted: true) != nil)
    #expect(risk("hotkey", title: "", keys: ["return"], outbound: off) == nil)
}
