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

    // No inference, microphone, screen capture or action dispatch.
    @Test func testCodexHandshake() async throws {
        guard ProcessInfo.processInfo.environment["MINDSURF_CHECK_CODEX"] == "1" else { return }
        try await CodexPlanner.shared.checkThread()
    }
}
