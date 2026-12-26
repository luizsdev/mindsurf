import CoreGraphics
import Testing
@testable import JarvisCore

@Test func onlyTheTwoNewestScreenshotsAreSent() throws {
    let messages = (0..<4).flatMap { n in
        [ConversationMessage(role: .user, text: "turn \(n)", imageBase64: "shot\(n)"), ConversationMessage(role: .assistant, text: "Ran: \(n)")]
    }.dropLast()
    let payload = LLMRequestPayload(systemPrompt: "s", messages: Array(messages), tier: .vision, modelID: "claude-haiku-5-5",
                                    apiKey: "test", customBaseURL: nil, reasoningEffort: .low)
    let sent = try #require(AnthropicClient.shared.buildRequestBody(payload)["messages"] as? [[String: Any]])
        .filter { $0["role"] as? String != "system" }.compactMap { $0["content"] as? [[String: Any]] }
    #expect(sent.count == 7)
    #expect(sent.map { $0.contains { $0["type"] as? String == "image" } } == [false, false, false, false, true, false, true])
    #expect(sent.map { $0.last?["cache_control"] != nil } == [false, false, false, true, false, false, true])
    #expect(sent[0].first?["text"] as? String == "turn 0")
}

@Test func liveKeepsCorrectionsSaidInSeveralSentences() {
    for said in ["No, in that session that was opened already. Don't send it. Go back.",
                 "Here, sorry, I said cloud is on T3 code. Go to T3 code.",
                 "In that page, click in search reddit.", "Skyfall, click Gmail."] {
        #expect(OpenMicAddressee.allowsLiveSteering(said, secondsSinceOwnCommand: 30), "\(said)")
    }
    for aside in ["She's scrolling now.", "Okay, that's good.", "I think the pizza is here", "Yeah, the weather looks nice today, she said so."] {
        #expect(!OpenMicAddressee.allowsLiveSteering(aside, secondsSinceOwnCommand: 30), "\(aside)")
    }
}

@Test func aControlThatOnlyMovedIsStillTheTarget() {
    let old = CGRect(x: 300, y: 490, width: 400, height: 24), moved = old.offsetBy(dx: 0, dy: 9)
    func same(_ title: String, _ now: String, _ frame: CGRect, role: String = "AXLink") -> Bool {
        TargetIntent.onlyMoved(role: "AXLink", title: title, rect: old, toRole: role, toTitle: now, frame: frame)
    }
    #expect(same("I built an open source", "I built an open source", moved))
    #expect(!same("Archive", "Delete", moved))
    #expect(!same("Archive", "Archive", moved, role: "AXButton"))
    #expect(!same("", "", moved.offsetBy(dx: 0, dy: 20)))
    #expect(same("", "", old.offsetBy(dx: 0, dy: 2)))
}

@Test func cerebrasDoesNotReasonOnLowest() {
    func body(_ base: String) -> [String: Any] {
        CustomOpenAIClient.shared.buildRequestBody(LLMRequestPayload(
            systemPrompt: "s", messages: [ConversationMessage(role: .user, text: "hi")], tier: .vision, modelID: "qwen-3.8-27b",
            apiKey: "test", customBaseURL: base, reasoningEffort: .lowest))
    }
    let cerebras = body("https://api.cerebras.ai/v1"), other = body("https://example.com/v1")
    #expect(cerebras["reasoning_effort"] as? String == "none" && cerebras["chat_template_kwargs"] == nil)
    #expect(other["reasoning_effort"] == nil && other["chat_template_kwargs"] != nil)
}
