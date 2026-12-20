import Foundation
import Testing
@testable import JarvisCore

extension MindsurfTests {
    @Test func browserDestinations() throws {
        for op in ["web_search", "fetch_url"] {
            #expect(BrowserResearch.visibleTool(op, background: false))
            #expect(!BrowserResearch.visibleTool(op, background: true))
        }
        #expect(!BrowserResearch.visibleTool("read_text", background: false))
        #expect(BrowserResearch.needsObservation("right_click", background: false, request: "Hide the pet in the corner"))
        #expect(!BrowserResearch.needsObservation("right_click", background: false, request: "Right click this"))
        #expect(BrowserResearch.pageForTool(ActionStep(op: "web_search", query: "person@example.org")) == nil)
        #expect(WakeAndSTTManager.extractSpeculativeTarget(from: "open X homepage") == nil)
        let raw = "C++ & Swift #1 = 90% + 2"
        let url = try #require(BrowserResearch.pageForTool(ActionStep(op: "web_search", query: raw)))
        let parameters = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        #expect(url.host == "www.google.com")
        #expect(parameters?.count == 1)
        #expect(parameters?.first?.value == raw)
        #expect(BrowserResearch.pageForTool(ActionStep(op: "fetch_url", url: "http://127.0.0.1:8042/private")) == nil)
        #expect(BrowserResearch.pageForTool(ActionStep(op: "fetch_url", url: "file:///tmp")) == nil)
        #expect(BrowserResearch.pageForTool(ActionStep(op: "fetch_url", url: "https://example.com/page"))?.path == "/page")
        #expect(BrowserResearch.googleURL("sk-" + String(repeating: "a", count: 45)) == nil)
        #expect(BrowserResearch.googleURL("term\npost data") == nil)
    }

    @Test func fastResearchUsesCommittedPublicWords() throws {
        #expect(BrowserResearch.firstPage("What are the limits for my Codex plan usage?") == .usage)
        #expect(BrowserResearch.firstPage("When does my Codex usage reset?") == .usage)
        #expect(BrowserResearch.firstPage("What are the Codex limits on Plus?") == .limits)
        #expect(BrowserResearch.firstPage("Tell me the Codex usage limits") == .limits)
        let url = try #require(BrowserResearch.firstPage("Okay, can you search the web for C++ vs Swift, please?")?.url)
        #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == "C++ vs Swift")
        for text in ["Google it", "Search my emails for a receipt", "Look up my password",
                     "Don't check my Codex usage", "Type check my Codex usage",
                     "Search YouTube for live jazz", "Search for this", "Google the selected text",
                     "Open Codex", "Find my limit in the terminal", "If I say search for cats"] {
            #expect(BrowserResearch.firstPage(text) == nil, "\(text)")
        }
    }

    @Test func inspectDesktopAndFinishQuestions() {
        let question = "Would this one be worth paying extra for?"
        #expect(ScreenshotPolicy.commandWantsVision("Hide the little pet in the bottom right corner"))
        #expect(!BrowserResearch.needsDisplay("open Safari"))
        #expect(JarvisOrchestrator.commandAsksForAnswer(question))
        #expect(JarvisOrchestrator.shouldDisplayReply("Choose the smaller one.", actionsRan: true, hasDrawings: false, userCommand: question))
        #expect(JarvisOrchestrator.finishedReply(answer: "", request: question, stalled: false, pending: "Checking…", gatheredInfo: true, drew: false) == "I couldn't verify an answer from the results.")
        #expect(JarvisOrchestrator.finishedReply(answer: "", request: "Open Chrome", stalled: false, pending: nil, gatheredInfo: false, drew: false) == nil)
        let context = VoiceEndpointPolicy.Context(usingEarlybird: true, isLiveSession: true)
        for text in ["I was wondering if you could", "Can you compare AWS", "If it's worth", "See which one is"] {
            #expect(VoiceEndpointPolicy.decision(for: text, context: context).adjustedTarget(probability: 0.99) >= 800, "\(text)")
        }
        let ready = VoiceEndpointPolicy.decision(for: "Compare AWS and Google Cloud and tell me which is cheaper", context: context)
        #expect(ready.targetMs <= 500)
    }
}
