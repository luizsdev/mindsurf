import Foundation
import Testing
@testable import JarvisCore

extension MindsurfTests {
    @Test func testCodexPolicy() throws {
        let flags = try CodexPolicy.flags(servers: ["test-1"])
        #expect(flags.contains("mcp_servers.test-1.enabled=false"))
        #expect(throws: CodexFailure.self) { try CodexPolicy.flags(servers: ["nested.name"]) }
        #expect(!CodexPolicy.allowedItem("commandExecution", tool: nil))
        #expect(!CodexPolicy.allowedItem("dynamicToolCall", tool: "other"))
        #expect(CodexPolicy.allowedItem("dynamicToolCall", tool: "execute_batch"))
        var response: [String: Any] = ["ignore": false, "actions": [["op": "press", "label": "OK"]],
            "done": true, "need_screenshot": false, "escalate_deep": false]
        let plan = try CodexPolicy.plan(from: response)
        #expect(plan.actions.count == 1)
        response["escalate_deep"] = nil
        let compact = try CodexPolicy.plan(from: response)
        #expect(!compact.escalate_deep && compact.actions.count == 1)
        for key in ["actions", "done", "need_screenshot", "ignore"] {
            var invalid = response
            invalid[key] = nil
            #expect(throws: CodexFailure.self) { try CodexPolicy.plan(from: invalid) }
        }
        response["escalate_deep"] = "false"
        #expect(throws: CodexFailure.self) { try CodexPolicy.plan(from: response) }
        response["escalate_deep"] = false
        response["actions"] = Array(repeating: ["op": "press", "label": "OK"], count: 25)
        #expect(throws: CodexFailure.self) { try CodexPolicy.plan(from: response) }
        #expect(throws: CodexFailure.self) { try CodexPolicy.plan(from: [:]) }
    }

    @Test func testCodexSetup() {
        func needsSetup(consent: Bool, keys: Bool, screen: Bool = true) -> Bool {
            JarvisAppDelegate.needsSetup(providerChoice: .codex, codexEnabled: consent,
                hasAnthropicKey: keys, hasOpenAIKey: keys, hasCustomKey: keys, customBaseURL: "",
                customModelID: "", hasAccessibility: true, hasScreenRecording: screen)
        }
        #expect(needsSetup(consent: false, keys: true))
        #expect(!needsSetup(consent: true, keys: false))
        #expect(needsSetup(consent: true, keys: true, screen: false))
    }

    @Test func codexRequestOnlySendsRelevantImages() {
        let messages = (0..<8).map { n in
            ConversationMessage(role: .user, text: "Observed \(n)", imageBase64: "image\(n)", imageWidth: 1280, imageHeight: 720)
        }
        let normal = CodexPolicy.requestHistory(messages, goal: "Click that icon", screenshotLimit: 3)
        #expect(normal.compactMap(\.imageBase64) == ["image7"])
        #expect(normal.map(\.text) == messages.map(\.text))
        #expect(messages.filter(\.hasImage).count == 8)
        let follow = CodexPolicy.requestHistory(messages + [messages[7]], goal: "Compare those two instances", screenshotLimit: 3)
        #expect(follow.compactMap(\.imageBase64) == ["image5","image6","image7"])
        let same = CodexPolicy.requestHistory(messages + [ConversationMessage(role: .user, text: "[Screen unchanged since previous screenshot]")],
            goal: "Click that icon", screenshotLimit: 3)
        #expect(same.compactMap(\.imageBase64) == ["image7"])
    }

    @Test func acceptUsefulResearchOnce() {
        let question = "How much does this cost per month?"
        #expect(TurnReasoningPolicy.answeredResearch("The base price is $12 per month.", command: question, observed: true, failed: false))
        #expect(!TurnReasoningPolicy.answeredResearch("I'll look that up.", command: question, observed: true, failed: false))
        #expect(!TurnReasoningPolicy.answeredResearch("Checking now.", command: question, observed: true, failed: false))
        #expect(!TurnReasoningPolicy.answeredResearch("It's $12.", command: question, observed: false, failed: false))
        #expect(!TurnReasoningPolicy.answeredResearch("It's $12.", command: question, observed: true, failed: true))
        #expect(!TurnReasoningPolicy.answeredResearch("It's $12.", command: "Open Chrome", observed: true, failed: false))
    }

    // No inference, microphone, screen capture or action dispatch.
    @Test func testCodexHandshake() async throws {
        guard ProcessInfo.processInfo.environment["MINDSURF_CHECK_CODEX"] == "1" else { return }
        try await CodexPlanner.shared.checkThread()
    }
}
