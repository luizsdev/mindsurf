import Foundation
import Testing
@testable import JarvisCore

extension MindsurfTests {
    @Test func namedClickReadsOnlyClearInstructions() {
        for (text, name) in [("Just click Move to Trash.", "move to trash"), ("click move to trash", "move to trash"),
                             ("Okay, click on the Save button", "save"), ("Go ahead and click Continue", "continue"),
                             ("Yeah, just tap Log in please", "log in"), ("press Export", "export")] {
            #expect(NamedClick.label(text) == name, "\(text)")
        }
        for text in ["Don't click send", "Wait, do not click anything", "No, it took you so long to the just click move to trash.",
                     "If I say click save, what happens?", "Why did you click delete?", "click this", "press enter", "hit escape",
                     "open Discord", "click"] {
            #expect(NamedClick.label(text) == nil, "\(text)")
        }
    }

    @Test func namedClickNeedsOneExactLabel() {
        let titles = ["Move to Trash", "Cancel", "Delete", "Delete", "Login", "Save As…"]
        let list = Swooplet.controls(titles.enumerated().map { index, title in
            AXNodeSnapshot(id: index, role: "AXButton", title: title, value: nil, x: 10, y: 10 + index * 20, w: 60, h: 16, isEnabled: true)
        }, window: CGRect(x: 0, y: 0, width: 900, height: 900))
        #expect(NamedClick.match("move to trash", in: list)?.id == 0)
        #expect(NamedClick.match("log in", in: list)?.id == 4)
        #expect(NamedClick.match("save as", in: list)?.id == 5)
        for name in ["delete", "save", "move", "trash"] { #expect(NamedClick.match(name, in: list) == nil, "\(name)") }
    }

    @Test func namedClickKeepsSafetyChecks() {
        let step = ActionStep(op: "click", id: 1, label: "Move to Trash")
        #expect(SafetyGate.evaluateRisk(for: step, frontmostApp: "", frontmostBundleID: "com.apple.CoreServicesUIAgent",
                                        targetElementTitle: "Move to Trash")?.hardBlocked == true)
        #expect(SafetyGate.evaluateRisk(for: step, frontmostApp: "Mail", frontmostBundleID: "com.apple.mail",
                                        targetElementTitle: "Delete permanently") != nil)
    }

    @Test func missingAppNamesTheCandidates() async {
        #expect(SystemToolsEngine.nameFragments("Discord") == ["Discord"])
        #expect(SystemToolsEngine.nameFragments("the Calculator app") == ["the Calculator app", "Calculator"])
        let near = await SystemToolsEngine.shared.openApp("Calculator Zzqx")
        #expect(!near.ok && near.output.contains("Installed apps with a similar name: Calculator"))
        let none = await SystemToolsEngine.shared.openApp("Zzqxv")
        #expect(!none.ok && none.output.contains("No installed app has a similar name"))
    }
}
