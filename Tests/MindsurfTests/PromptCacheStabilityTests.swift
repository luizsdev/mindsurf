import Foundation
import Testing
@testable import JarvisCore

struct PromptCacheStabilityTests {
    @Test func liveRoutineRecoveryDoesNotFlipAutoToolChoice() {
        #expect(!JarvisOrchestrator.shouldFlipAutoToolChoice(
            providerLabel: "Anthropic",
            isLiveMode: true,
            activeRecovery: true,
            autoEffortBump: true,
            tier: .vision,
            effectiveEffort: .low
        ))
        #expect(!JarvisOrchestrator.shouldFlipAutoToolChoice(
            providerLabel: "Anthropic",
            isLiveMode: true,
            activeRecovery: true,
            autoEffortBump: true,
            tier: .vision,
            effectiveEffort: .medium
        ))
        // Deep tier and high/max effort still unlock adaptive thinking
        #expect(JarvisOrchestrator.shouldFlipAutoToolChoice(
            providerLabel: "Anthropic",
            isLiveMode: true,
            activeRecovery: false,
            autoEffortBump: false,
            tier: .deep,
            effectiveEffort: .medium
        ))
        #expect(JarvisOrchestrator.shouldFlipAutoToolChoice(
            providerLabel: "Anthropic",
            isLiveMode: true,
            activeRecovery: true,
            autoEffortBump: true,
            tier: .vision,
            effectiveEffort: .high
        ))
        // Non-Live keeps existing recovery auto-boost behavior
        #expect(JarvisOrchestrator.shouldFlipAutoToolChoice(
            providerLabel: "Anthropic",
            isLiveMode: false,
            activeRecovery: true,
            autoEffortBump: true,
            tier: .vision,
            effectiveEffort: .low
        ))
    }

    @Test func anthropicToolChoiceAndSettledCacheBreakpointRemainStable() throws {
        let messages = (0..<3).flatMap { n in
            [ConversationMessage(role: .user, text: "turn \(n)", imageBase64: "img\(n)"),
             ConversationMessage(role: .assistant, text: "done \(n)")]
        } + [ConversationMessage(role: .user, text: "turn 3", imageBase64: "img3")]
        let payload = LLMRequestPayload(
            systemPrompt: JarvisPrompts.systemPrompt,
            messages: messages,
            tier: .vision,
            modelID: "claude-haiku-5-5",
            apiKey: "test",
            customBaseURL: nil,
            reasoningEffort: .low
        )
        let body = AnthropicClient.shared.buildRequestBody(payload)
        let tc = try #require(body["tool_choice"] as? [String: Any])
        #expect(tc["type"] as? String == "tool")
        let sent = try #require(body["messages"] as? [[String: Any]])
        let markedCount = sent.filter { msg in
            (msg["content"] as? [[String: Any]])?.last?["cache_control"] != nil
        }.count
        #expect(markedCount == 2)
    }
}
