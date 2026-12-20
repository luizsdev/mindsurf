import Foundation
import Testing
@testable import JarvisCore

private func control(_ id: Int, _ kind: String, _ title: String) -> Swooplet.Control {
    .init(number: id, node: AXNodeSnapshot(id: id, role: "AXButton", title: title, value: nil, x: 0, y: 0, w: 40, h: 20), kind: kind, label: title)
}

/// A pretend Mac with its own clock that records what really reached it.
@MainActor private final class PretendDesk {
    var time = 0.0
    var frontAfter = 0.3
    /// What is on screen from a given moment after opening.
    var screens: [(from: Double, title: String, controls: [Swooplet.Control])] = []
    var opened: Double?
    var clicked: [Int] = [], pressed: [[String]] = []
    var takesKeyboard = true, stopAt: Double?
    var isCurrent: Bool { !(stopAt.map { time >= $0 } ?? false) }

    func run(_ plan: OpenThen.Plan) async -> AppSearch.Outcome {
        await OpenThen.run(plan, on: .init(
            open: { self.time += 0.1; self.opened = self.time; return nil },
            isInFront: { self.opened.map { self.time >= $0 + self.frontAfter } ?? false },
            read: {
                self.time += 0.03
                let since = self.time - (self.opened ?? 0)
                return self.screens.last { since >= $0.from }.map { .init(title: $0.title, controls: $0.controls) }
            },
            click: { self.time += 0.05; self.clicked.append($0.id); return true },
            press: { self.time += 0.05; self.pressed.append($0); return true },
            focusSearch: { false },
            isTyping: { self.takesKeyboard },
            isCurrent: { self.isCurrent },
            now: { self.time }, sleep: { self.time += $0 }))
    }
}

@MainActor @Suite struct OpenThenTests {
    private let youTube = SpeculativeTarget.url("https://youtube.com", label: "YouTube")
    private func parse(_ text: String) -> OpenThen.Plan? {
        OpenThen.parse(text, isApp: ["system settings", "app store", "notes", "textedit"].contains)
    }

    @Test func theThreeTestCommandsNeedNoModel() {
        // As they were heard on 20 December.
        for text in ["Open System Settings and click Appearance", "Open system settings and click appearance."] {
            #expect(parse(text) == .init(place: .app("system settings"), step: .click(["appearance"])), "\(text)")
        }
        #expect(parse("Go to YouTube and click the search box") == .init(place: youTube, step: .searchBox))
        for text in ["Good. Open notes and make a new note", "Great, now open Notes and make a new note.", "Open notes and make a new note.", "Open Notes and create a new note"] {
            #expect(parse(text) == .init(place: .app("Notes"), step: .new(["cmd", "n"])), "\(text)")
        }
        #expect(parse("Open nodes and make a new node.")?.step == .new(["cmd", "n"]))
        #expect(parse("can you open the App Store and then go to Updates")?.step == .click(["updates"]))
    }

    @Test func anythingElseGoesToTheModel() {
        for text in ["Good. Don't open Notes and make a new note", "Good idea to open Notes and make a new note",
                     "open Notes", "open System Settings and turn on dark mode", "open Notes and write a poem", "open Notes and make a new folder",
                     "open System Settings and click Appearance and choose Dark", "don't open Notes and click New", "open Gizmo and click Start",
                     "go to YouTube and play something nice", "open System Settings and click it", "how do I open Notes and make a new note",
                     "open Mail and go to send", "use Safari and click Reload"] {
            #expect(parse(text) == nil, "\(text)")
        }
    }

    /// Runs on any Mac: lower case names from speech must find real apps.
    @Test func spokenNamesFindInstalledApps() {
        #expect(SystemToolsEngine.isInstalled("system settings") && SystemToolsEngine.isInstalled("app store"))
        #expect(!SystemToolsEngine.isInstalled("no such app at all"))
    }

    @Test func theRightControlIsReallyClicked() async {
        let mac = PretendDesk()
        mac.screens = [(0, "System Settings", [control(1, "button", "General")]),
                       (0.6, "System Settings", [control(1, "button", "General"), control(2, "button", "Appearance")])]
        #expect(await mac.run(.init(place: .app("system settings"), step: .click(["appearance"]))) == .searched)
        #expect(mac.clicked == [2] && mac.time < 1.1)
    }

    @Test func theOldPageIsNeverClicked() async {
        let mac = PretendDesk()
        mac.screens = [(0, "GitHub", [control(7, "field", "Search")]),
                       (1.2, "YouTube", [control(8, "field", "Address and search bar"), control(9, "field", "Search"), control(10, "button", "Search")])]
        #expect(await mac.run(.init(place: youTube, step: .searchBox)) == .searched)
        #expect(mac.clicked == [9])
    }

    @Test func newItemsAreMadeOnce() async {
        let mac = PretendDesk()
        mac.screens = [(0, "", []), (0.8, "Notes", [control(1, "button", "New Note")])]
        #expect(await mac.run(.init(place: .app("Notes"), step: .new(["cmd", "n"]))) == .searched)
        #expect(mac.pressed == [["cmd", "n"]] && mac.clicked.isEmpty)
    }

    @Test func doubtGoesToTheModelWithoutAClick() async {
        let twice = [control(1, "button", "Appearance"), control(2, "button", "Appearance")]
        for (screens, frontAfter) in [([(0.0, "System Settings", twice)], 0.3), ([(0.0, "System Settings", [])], 0.3), ([(0.0, "System Settings", twice)], 60)] {
            let mac = PretendDesk()
            mac.screens = screens.map { (from: $0.0, title: $0.1, controls: $0.2) }
            mac.frontAfter = frontAfter
            guard case .failed = await mac.run(.init(place: .app("system settings"), step: .click(["appearance"]))) else {
                Issue.record("expected a handover"); continue
            }
            #expect(mac.clicked.isEmpty && mac.time < 5)
        }
        let mac = PretendDesk()
        mac.screens = [(0, "YouTube", [control(9, "field", "Search")])]
        mac.takesKeyboard = false
        #expect(await mac.run(.init(place: youTube, step: .searchBox)) == .failed("the search field did not take the keyboard"))
    }

    @Test func stoppingPreventsTheClick() async {
        for moment in stride(from: 0.0, through: 0.42, by: 0.03) {
            let mac = PretendDesk()
            mac.screens = [(0, "System Settings", [control(2, "button", "Appearance")])]
            mac.stopAt = moment
            let outcome = await mac.run(.init(place: .app("system settings"), step: .click(["appearance"])))
            #expect(outcome == .stopped && mac.clicked.isEmpty, "\(moment)")
        }
    }
}
