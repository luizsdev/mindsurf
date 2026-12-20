import AppKit
import Foundation
import Testing
@testable import JarvisCore

@Suite struct FollowUpTests {
    @Test func closingOneAppIsRecognized() {
        for (text, app) in [("I'm good, you can close App Store.", "app store"), ("quit Chrome", "chrome"), ("close App Store", "app store"),
                            ("Okay, can you close the Chrome app for me please?", "chrome"), ("and then quit Safari now", "safari"),
                            ("Alright, close out of Visual Studio Code", "visual studio code")] {
            #expect(FollowUp.appToClose(text) == app, "\(text)")
        }
        for text in ["don't close App Store", "close this tab", "close the window", "close it", "close everything", "close Chrome and Safari",
                     "why did you close Chrome", "if I say close Chrome", "close", "close all apps except Notes", "I'm good", "open Chrome",
                     "quit Live", "close the file"] {
            #expect(FollowUp.appToClose(text) == nil, "\(text)")
        }
    }

    @Test func scrollFollowUps() {
        let down = LiveScrollStep(direction: .down, magnitude: .normal)
        #expect(FollowUp.scroll("Keep scrolling.", last: nil) == [down])
        #expect(FollowUp.scroll("Scroll.", last: nil) == [down])
        #expect(FollowUp.scroll("Keep scrolling", last: .up)?.first?.direction == .up)
        #expect(FollowUp.scroll("Alright, um, can you keep scrolling like smooth scrolling now, please?", last: nil) == [down])
        #expect(FollowUp.scroll("a bit more", last: .down) == [LiveScrollStep(direction: .down, magnitude: .small)])
        #expect(FollowUp.scroll("and scroll up", last: .down)?.first?.direction == .up)
        // Without a recent scroll, "more" could mean anything.
        for text in ["a bit more", "more", "again", "up"] { #expect(FollowUp.scroll(text, last: nil) == nil, "\(text)") }
        for text in ["stop scrolling", "don't scroll", "scroll down and click the second video", "why did you scroll", "tell me more about this",
                     "open Safari", "scroll to the pricing section"] {
            #expect(FollowUp.scroll(text, last: .down) == nil, "\(text)")
        }
    }

    @Test func aPauseInsideASentenceIsJoined() {
        #expect(FollowUp.join("Scroll.", "Down.", after: 2) == "scroll Down")
        #expect(FollowUp.join("Okay, open", "App Store.", after: 1) == "open App Store")
        #expect(FollowUp.join("Scroll.", "Down.", after: 9) == nil)
        #expect(FollowUp.join("Scroll.", "what time is it", after: 1) == nil)
        #expect(FollowUp.join("Scroll.", "that looks great", after: 1) == nil)
        #expect(FollowUp.join("open Safari", "down", after: 1) == nil)
        #expect(FollowUp.join("close", "don't close it", after: 1) == nil)
        #expect(FollowUp.join("open", "stop", after: 1) == nil)
    }

    @Test func searchingHereIsNotAWebSearch() {
        for (text, query) in [("Search productivity", "productivity"), ("and search for productivity.", "productivity"),
                              ("Okay, can you search for Final Cut Pro please?", "Final Cut Pro"), ("search for dogs in hats", "dogs in hats"),
                              ("look up salt and pepper", "salt and pepper")] {
            #expect(FollowUp.searchQuery(text) == query, "\(text)")
        }
        for text in ["search Google for cats", "search the web for cats", "search for cats on YouTube", "search for shoes and buy the first one",
                     "search for a timer then open it", "don't search for cats", "search my email", "search", "search this page", "open search",
                     "search for cats on google", "search online for flights"] {
            #expect(FollowUp.searchQuery(text) == nil, "\(text)")
        }
        #expect(FollowUp.searchApps.contains("com.apple.AppStore"))
        #expect(FollowUp.opensSearch("Go to search."))
        #expect(!FollowUp.opensSearch("open Notes"))
    }

    @Test func onlySearchFieldsAreTypedInto() {
        func named(_ role: String, _ subrole: String = "", _ labels: [String] = [], any: Bool = false) -> Bool {
            AccessibilityEngine.namesSearchField(role: role, subrole: subrole, labels: labels, anyTextField: any)
        }
        #expect(named("AXTextField", "AXSearchField"))
        #expect(named("AXComboBox", "", ["Search"]))
        #expect(named("AXTextField", "", [], any: true))
        #expect(!named("AXTextField", "", ["Address and search bar"]))
        #expect(!named("AXTextField", "", ["Message"]))
        #expect(!named("AXTextField", "AXSecureTextField", ["Search"], any: true))
    }

    @Test func aLeftoverThinkingStateDoesNotMakeLiveDeaf() {
        #expect(WakeAndSTTManager.canStartUtterance(phase: .sleeping, taskRunning: false))
        #expect(WakeAndSTTManager.canStartUtterance(phase: .thinking, taskRunning: false))
        #expect(!WakeAndSTTManager.canStartUtterance(phase: .thinking, taskRunning: true))
        #expect(!WakeAndSTTManager.canStartUtterance(phase: .confirming, taskRunning: false))
    }

    @Test func yepAnswersAnOpenQuestionOnly() {
        #expect(!WakeAndSTTManager.isTrivialOpenSessionNoise("Yep.", allowShortAnswers: true))
        #expect(WakeAndSTTManager.isTrivialOpenSessionNoise("Yep.", allowShortAnswers: false))
    }

    @Test func goingBack() {
        for text in ["go back", "Okay, go back.", "and go back", "take me back"] { #expect(FollowUp.isGoBack(text), "\(text)") }
        for text in ["go back to the first result", "don't go back", "go back 10 seconds", "back up my files"] { #expect(!FollowUp.isGoBack(text), "\(text)") }
        #expect(!FollowUp.backApps.contains("com.apple.dt.Xcode"))
    }

    @Test func onlySmallRequestsAreReplaced() {
        for text in ["Scroll.", "scroll down", "go back", "quit Chrome"] { #expect(FollowUp.isSmall(text), "\(text)") }
        for text in ["write an email to Ana", "filter by most rated", "book a table for two"] { #expect(!FollowUp.isSmall(text), "\(text)") }
    }

    @Test func protectedAppsAreNotQuit() async {
        for name in ["Finder", "Mindsurf"] {
            #expect(await SystemToolsEngine.shared.quitApp(name).ok == false, "\(name)")
        }
        #expect(await SystemToolsEngine.shared.quitApp("No Such App 4821").ok == false)
        #expect(SystemToolsEngine.runningApp("finder")?.bundleIdentifier == "com.apple.finder")
    }

    @Test func theLogNamesWhatAnswered() throws {
        let recorder = StageTimingRecorder()
        recorder.beginTurn(source: "live", wordCount: 2)
        recorder.mark(.dispatch)
        recorder.noteHandler("this Mac")
        recorder.noteHandler("claude-haiku-5-5")
        let turn = try #require(recorder.finishTurn())
        #expect(StageTimingRecorder.summaryLine(turn).hasSuffix("handled by claude-haiku-5-5"))
        // Records written by earlier builds still load.
        let old = "{\"id\":1,\"endedSpeakingAt\":0,\"source\":\"live\",\"wordCount\":2}"
        #expect(try JSONDecoder().decode(VoiceTurnTiming.self, from: Data(old.utf8)).handledBy == nil)
    }
}
