import Foundation
import Testing
@testable import JarvisCore

struct ExactControlRequestTests {
    private func control(_ id: Int, _ title: String, _ role: String = "AXButton", enabled: Bool = true) -> Swooplet.Control {
        let node = AXNodeSnapshot(id: id, role: role, title: title, value: nil, x: 10, y: id * 30, w: 120, h: 24, isEnabled: enabled)
        return .init(number: id, node: node, kind: "button", label: title)
    }

    @Test func conversationalNamesRetainTheRequestedRoleAtDispatch() {
        let button = control(1, "Export…", "AXToolbarButton")
        let link = control(2, "Export", "AXLink")
        for text in ["Could you please click on the button labeled “Export” for me, thanks?",
                     "Go ahead and tap the Export button, please", "Por favor, clique no botão chamado Export"] {
            let intent = LivePointerIntent.resolve(text)
            #expect(NamedClick.label(text) == "export", "\(text)")
            #expect(intent.unique(in: [button])?.id == 1, "\(text)")
            #expect(intent.unique(in: [link]) == nil)
            #expect(intent.unique(in: [button, link]) == nil)
            #expect(!intent.agrees(title: "Export", role: "AXLink", pid: 4, front: 4, nodes: []))
            #expect(!NamedClick.acceptsRole("AXLink", for: text))
        }
        #expect(LivePointerIntent.resolve("Click the link named Export").unique(in: [link])?.id == 2)
        #expect(NamedClick.acceptsRole("AXRadioButton/AXTabButton", for: "Tap the Export tab"))
        #expect(NamedClick.acceptsRole("AXLink", for: "Tap Export"))
    }

    @Test func noNewPermissionFromPolitenessOrAmbiguity() {
        for text in ["Tap the button called Deploy now", "Click the button labeled Delete account",
                     "Click Merge pull request for me", "Por favor clique no botão Enviar", "click this one",
                     "click the button under the cursor", "tap here", "press enter", "click Settings then Send",
                     "click Save or Cancel", "clique em Salvar ou Cancelar", "click Save if ready", "click Save, no, Send"] {
            #expect(NamedClick.label(text) == nil, "\(text)")
            #expect(LivePointerIntent.resolve(text).unique(in: [control(1, "Send"), control(2, "Save")]) == nil)
        }
        #expect(LivePointerIntent.resolve("click the button called Deploy") == .refuse)
        #expect(OpenThen.parse("Open Notes and click the button called Delete", isApp: { $0 == "notes" }) == nil)
        #expect(LivePointerIntent.resolve("click Save or Cancel") == .refuse)
        #expect(LivePointerIntent.resolve("clique em Salvar ou Cancelar") == .refuse)
    }

    @Test func exactMeansNoSymbolLossOrUnsafeDescendants() {
        let controls = [control(1, "C++"), control(2, "C#"), control(3, "12"), control(4, "Save", enabled: false)]
        #expect(NamedClick.match("C", in: controls) == nil)
        #expect(NamedClick.match("1.2", in: controls) == nil)
        #expect(NamedClick.match("Save", in: controls) == nil)
        #expect(LivePointerIntent.resolve("click C#").unique(in: controls)?.id == 2)
        #expect(LiveProposal.matches("click C++", controls: controls).map(\.number) == [1])
        #expect(!TargetIntent.isPart(named: "Save", of: "Don't Save"))
        let link = control(5, "Export", "AXLink").node
        for url in ["javascript:alert(1)", "https://someone@example.org/export", "relative/path"] {
            #expect(TargetIntent.control("export").choose([.init(node: link, url: url)]) == nil)
        }
        let frame = CGRect(x: 5, y: 5, width: 80, height: 30)
        #expect(!TargetIntent.wraps(role: "AXStaticText", title: "Save", rect: frame, toRole: "AXButton", toTitle: "Save All", frame: frame))
    }

    @Test func openingAnAppDoesNotForgetTheControlKind() throws {
        let plan = try #require(OpenThen.parse("Open Notes and click the button called Search", isApp: { $0 == "notes" }))
        #expect(OpenThen.target(for: plan, in: [control(1, "Search", "AXSearchField")]) == nil)
        #expect(OpenThen.target(for: plan, in: [control(2, "Search")])?.id == 2)
        let alternatives = OpenThen.Plan(place: .app("Notes"), step: .click(["work tab", "work"]))
        #expect(OpenThen.target(for: alternatives, in: [control(1, "Work Tab"), control(2, "Work")]) == nil)
    }
}
