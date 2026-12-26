import Foundation
import os
import Testing
@testable import JarvisCore

struct LineStreamingClientsTests {
    private func sampleMessages() -> [ConversationMessage] {
        [
            ConversationMessage(role: .user, text: "Open Notes"),
            ConversationMessage(role: .assistant, text: "open_app \"Notes\"\ndone"),
            ConversationMessage(role: .user, text: "Create a note")
        ]
    }

    @Test func plannerFormatConfigRoutesModelsAndSupportsOverride() {
        PlannerFormatConfig.setOverride(nil)
        defer { PlannerFormatConfig.setOverride(nil) }

        #expect(PlannerFormatConfig.useLineStreamingByDefault)
        #expect(PlannerFormatConfig.resolvedFormat(routeLabel: "Anthropic", modelID: "claude-haiku-5-5", tier: .fast) == .canonicalLines)
        #expect(PlannerFormatConfig.resolvedFormat(routeLabel: "OpenAI", modelID: "gpt-6-luna", tier: .vision) == .canonicalLines)
        #expect(PlannerFormatConfig.resolvedFormat(routeLabel: "Gemini", modelID: "gemini-3.5-flash-lite", tier: .fast) == .canonicalLines)
        #expect(PlannerFormatConfig.resolvedFormat(routeLabel: "Cerebras", modelID: "qwen-3.8-27b", tier: .fast) == .canonicalLines)

        #expect(PlannerFormatConfig.resolvedFormat(routeLabel: "Codex", modelID: "gpt-6.1-sol", tier: .vision) == .jsonTool)
        #expect(PlannerFormatConfig.resolvedFormat(routeLabel: "Anthropic", modelID: "claude-sonnet-5-5", tier: .deep) == .jsonTool)
        #expect(PlannerFormatConfig.resolvedFormat(routeLabel: "Cerebras", modelID: "inkling-2-small", tier: .fast) == .jsonTool)

        PlannerFormatConfig.setOverride(.jsonTool)
        #expect(PlannerFormatConfig.resolvedFormat(routeLabel: "Anthropic", modelID: "claude-haiku-5-5", tier: .fast) == .jsonTool)
        PlannerFormatConfig.setOverride(.canonicalLines)
        #expect(PlannerFormatConfig.resolvedFormat(routeLabel: "Codex", modelID: "gpt-6.1-sol", tier: .deep) == .canonicalLines)
    }

    @Test func systemPromptForCanonicalLinesIsLeanAndRespectsHoloMode() {
        let prompt = StreamingLinePlanParser.systemPrompt
        #expect(prompt.count < 2500)
        #expect(prompt.contains("click @e12"))
        #expect(prompt.contains("ignore"))
        #expect(prompt.contains("done"))
        #expect(prompt.contains("USER COMMAND"))
        #expect(HoloTarget.linePlanningRule.contains("click 420 310"))
    }

    @Test func extendedParserCoversProductionMindsurfOpsAndFallbacks() {
        var parser = StreamingLinePlanParser()
        let script = """
        double_click @e3
        right_click 210 150 "context icon"
        hover @e8
        click 420 310 "upvote arrow of Weekly thread"
        drag 10 20 300 400
        scroll down 320 240
        close_tabs 1, 3,5
        clear_drawings
        web_search "swift 6 concurrency"
        read_text
        find_files "invoice"
        ax_menu "File > Export"
        zoom 500 300
        wait 250
        annotate {"kind":"circle","x":120,"y":220,"label":"here"}
        stroke [[10,20],[30,40]]
        progress "Halfway done"
        need_screenshot
        escalate_deep
        expect "Exported"
        say "Ready"
        done
        """
        parser.feed(script)
        let plan = parser.finish()
        #expect(plan.actions.count == 15)
        #expect(plan.actions[0].op == "double_click" && plan.actions[0].id == 3)
        #expect(plan.actions[1].op == "right_click" && plan.actions[1].x == 210 && plan.actions[1].y == 150 && plan.actions[1].target_text == "context icon")
        #expect(plan.actions[2].op == "hover" && plan.actions[2].id == 8)
        #expect(plan.actions[3].op == "click" && plan.actions[3].x == 420 && plan.actions[3].y == 310 && plan.actions[3].target_text == "upvote arrow of Weekly thread")
        #expect(plan.actions[4].op == "drag" && plan.actions[4].x == 10 && plan.actions[4].y == 20 && plan.actions[4].end_x == 300 && plan.actions[4].end_y == 400)
        #expect(plan.actions[5].op == "scroll" && plan.actions[5].dy == -8 && plan.actions[5].x == 320 && plan.actions[5].y == 240)
        #expect(plan.actions[6].op == "close_tabs" && plan.actions[6].tabs == [1, 3, 5])
        #expect(plan.actions[7].op == "clear_drawings")
        #expect(plan.actions[8].op == "web_search" && plan.actions[8].query == "swift 6 concurrency")
        #expect(plan.actions[9].op == "read_text")
        #expect(plan.actions[10].op == "find_files" && plan.actions[10].query == "invoice")
        #expect(plan.actions[11].op == "ax_menu" && plan.actions[11].target == "File > Export")
        #expect(plan.actions[12].op == "zoom" && plan.actions[12].x == 500 && plan.actions[12].y == 300)
        #expect(plan.actions[13].op == "wait" && plan.actions[13].ms == 250)
        #expect(plan.actions[14].op == "stroke" && plan.actions[14].points == [[10, 20], [30, 40]])
        #expect(plan.annotate?.count == 1)
        #expect(plan.annotate?.first?.kind == "circle")
        #expect(plan.progress == "Halfway done")
        #expect(plan.need_screenshot)
        #expect(plan.escalate_deep)
        #expect(plan.expect == "Exported")
        #expect(plan.say == "Ready")
        #expect(plan.done)

        // JSON fallback
        let jsonFallback = StreamingLinePlanParser.parseComplete(#"{"say":"ok","actions":[{"op":"clear_drawings"}],"done":true}"#)
        #expect(jsonFallback.say == "ok" && jsonFallback.actions.count == 1 && jsonFallback.done)

        // Plain-text fallback
        let textFallback = StreamingLinePlanParser.parseComplete("The current year is 2026.")
        #expect(textFallback.say == "The current year is 2026." && textFallback.actions.isEmpty && textFallback.done)
    }

    @Test func anthropicRequestOmitsToolsInCanonicalLinesAndPreservesCaches() throws {
        let jsonPayload = LLMRequestPayload(
            systemPrompt: JarvisPrompts.systemPrompt(for: .jsonTool),
            messages: sampleMessages(),
            tier: .fast,
            modelID: "claude-haiku-5-5",
            apiKey: "test",
            wireFormat: .jsonTool
        )
        let jsonBody = AnthropicClient.shared.streamingRequestBody(jsonPayload, options: .init())
        #expect(jsonBody["tools"] != nil)
        #expect(jsonBody["tool_choice"] != nil)

        let linePayload = LLMRequestPayload(
            systemPrompt: JarvisPrompts.systemPrompt(for: .canonicalLines),
            messages: sampleMessages(),
            tier: .fast,
            modelID: "claude-haiku-5-5",
            apiKey: "test",
            wireFormat: .canonicalLines
        )
        let lineBody = AnthropicClient.shared.streamingRequestBody(linePayload, options: .init())
        #expect(lineBody["tools"] == nil)
        #expect(lineBody["tool_choice"] == nil)
        let sys = try #require(lineBody["system"] as? [[String: Any]])
        #expect(sys.first?["cache_control"] != nil)

        let raw = Data(#"{"content":[{"type":"text","text":"click @e12\ndone"}],"usage":{"input_tokens":10,"output_tokens":5}}"#.utf8)
        let parsed = try AnthropicClient.shared.parseMessagesAPIResponseDetailed(raw, modelID: "claude-haiku-5-5", wireFormat: .canonicalLines)
        #expect(!parsed.repliedWithoutTool)
        #expect(parsed.plan.actions.count == 1)
        #expect(parsed.plan.actions.first?.id == 12)
        #expect(parsed.plan.done)
    }

    @Test func customOpenAIAndGeminiRequestsOmitToolsInCanonicalLines() throws {
        let geminiPayload = LLMRequestPayload(
            systemPrompt: JarvisPrompts.systemPrompt(for: .canonicalLines),
            messages: sampleMessages(),
            tier: .fast,
            modelID: "gemini-3.5-flash-lite",
            apiKey: "test",
            customBaseURL: Gemini.baseURL,
            reasoningEffort: .lowest,
            wireFormat: .canonicalLines
        )
        let geminiBody = CustomOpenAIClient.shared.buildRequestBody(geminiPayload)
        #expect(geminiBody["tools"] == nil)
        #expect(geminiBody["tool_choice"] == nil)
        #expect(geminiBody["reasoning_effort"] != nil)

        let cerebrasPayload = LLMRequestPayload(
            systemPrompt: JarvisPrompts.systemPrompt(for: .canonicalLines),
            messages: sampleMessages(),
            tier: .fast,
            modelID: "qwen-3.8-27b",
            apiKey: "test",
            customBaseURL: "https://api.cerebras.ai/v1",
            reasoningEffort: .lowest,
            wireFormat: .canonicalLines
        )
        let cerebrasBody = CustomOpenAIClient.shared.buildRequestBody(cerebrasPayload)
        #expect(cerebrasBody["tools"] == nil)
        #expect(cerebrasBody["tool_choice"] == nil)
        #expect(cerebrasBody["reasoning_effort"] as? String == "none")

        let raw = Data(#"{"choices":[{"message":{"content":"open_app \"Notes\"\ndone"}}]}"#.utf8)
        let parsed = try CustomOpenAIClient.shared.parseChatCompletionsResponse(raw, modelID: "qwen-3.8-27b", wireFormat: .canonicalLines)
        #expect(parsed.plan.actions.count == 1)
        #expect(parsed.plan.actions.first?.target == "Notes")
    }

    @Test func openAIRequestAndAccumulatorSupportCanonicalLinesIncrementally() throws {
        let linePayload = LLMRequestPayload(
            systemPrompt: JarvisPrompts.systemPrompt(for: .canonicalLines),
            messages: sampleMessages(),
            tier: .vision,
            modelID: "gpt-6-luna",
            apiKey: "test",
            wireFormat: .canonicalLines
        )
        let body = OpenAIClient.shared.buildRequestBody(linePayload)
        #expect(body["tools"] == nil)
        #expect(body["tool_choice"] == nil)
        #expect(body["parallel_tool_calls"] == nil)
        #expect(body["prompt_cache_key"] as? String == "jarvis-desktop-line-v1")

        let emitted = OSAllocatedUnfairLock(initialState: [ActionStep]())
        let ignoreSeen = OSAllocatedUnfairLock(initialState: [Bool]())
        var acc = ResponsesStreamAccumulator()
        acc.wireFormat = .canonicalLines
        acc.onIgnoreKnown = { flag in ignoreSeen.withLock { $0.append(flag) } }

        let d1 = Data(#"{"type":"response.output_text.delta","delta":"click @e9\n"}"#.utf8)
        try acc.handleEvent(
            d1,
            modelID: "gpt-6-luna",
            secretKey: "test",
            fastMode: false,
            onActionReady: { step in emitted.withLock { $0.append(step) } },
            onSayDelta: { _ in }
        )
        #expect(emitted.withLock { $0.count } == 1)
        #expect(emitted.withLock { $0.first?.id } == 9)
        #expect(ignoreSeen.withLock { $0 } == [false])
        #expect(acc.emittedStreamingOutput)

        let d2 = Data(#"{"type":"response.output_text.delta","delta":"say \"Opened\"\ndone\n"}"#.utf8)
        try acc.handleEvent(
            d2,
            modelID: "gpt-6-luna",
            secretKey: "test",
            fastMode: false,
            onActionReady: { step in emitted.withLock { $0.append(step) } },
            onSayDelta: { _ in }
        )
        let finalized = try acc.finalize(using: OpenAIClient.shared, modelID: "gpt-6-luna", fastMode: false)
        #expect(finalized.plan.actions.count == 1)
        #expect(finalized.plan.say == "Opened")
        #expect(finalized.plan.done)
    }

    @Test func fallbackTargetPreservesCanonicalLinesAndDowngradesInkling() {
        let payload = LLMRequestPayload(
            systemPrompt: JarvisPrompts.systemPrompt(for: .canonicalLines),
            messages: sampleMessages(),
            tier: .fast,
            modelID: "claude-haiku-5-5",
            apiKey: "primary",
            wireFormat: .canonicalLines
        )

        let geminiFallback = LLMFallbackTarget(
            label: "Gemini",
            client: CustomOpenAIClient.shared,
            apiKey: "g",
            customBaseURL: Gemini.baseURL,
            fastModel: "gemini-3.5-flash-lite",
            visionModel: "gemini-3.5-flash-lite",
            deepModel: "gemini-3.5-flash-lite"
        )
        let rewrittenGemini = geminiFallback.rewrite(payload)
        #expect(rewrittenGemini.wireFormat == .canonicalLines)
        #expect(rewrittenGemini.systemPrompt == payload.systemPrompt)

        let inklingFallback = LLMFallbackTarget(
            label: "Cerebras",
            client: CustomOpenAIClient.shared,
            apiKey: "c",
            customBaseURL: "https://api.cerebras.ai/v1",
            fastModel: "inkling-2-small",
            visionModel: "inkling-2-small",
            deepModel: "inkling-2-small"
        )
        let rewrittenInkling = inklingFallback.rewrite(payload)
        #expect(rewrittenInkling.wireFormat == .jsonTool)
        #expect(rewrittenInkling.systemPrompt == JarvisPrompts.systemPrompt(for: .jsonTool))
    }

    @Test func defensiveParserRecoversFromBuild100LogEchoes() {
        let p1 = StreamingLinePlanParser.parseComplete("Ran: click @e1")
        #expect(p1.say == nil && p1.actions.count == 1 && p1.actions[0].op == "click" && p1.actions[0].id == 1)

        let p2 = StreamingLinePlanParser.parseComplete("click (707,413)")
        #expect(p2.say == nil && p2.actions.count == 1 && p2.actions[0].x == 707 && p2.actions[0].y == 413)

        let p3 = StreamingLinePlanParser.parseComplete("Ran: click (270,413)")
        #expect(p3.say == nil && p3.actions.count == 1 && p3.actions[0].x == 270 && p3.actions[0].y == 413)

        let p4 = StreamingLinePlanParser.parseComplete("Ran: scroll down")
        #expect(p4.say == nil && p4.actions.count == 1 && p4.actions[0].op == "scroll" && p4.actions[0].dy == -8)

        let p5 = StreamingLinePlanParser.parseComplete(#"Ran: open_url "https://reddit.com/r/macapps""#)
        #expect(p5.say == nil && p5.actions.count == 1 && p5.actions[0].op == "open_url" && p5.actions[0].url == "https://reddit.com/r/macapps")

        let p6 = StreamingLinePlanParser.parseComplete("open_url https://reddit.com/r/macapps")
        #expect(p6.say == nil && p6.actions.count == 1 && p6.actions[0].op == "open_url" && p6.actions[0].url == "https://reddit.com/r/macapps")

        let p7 = StreamingLinePlanParser.parseComplete(#"Ran: click #12; type_text "hello"; key return"#)
        #expect(p7.say == nil && p7.actions.count == 3)
        #expect(p7.actions[0].op == "click" && p7.actions[0].id == 12)
        #expect(p7.actions[1].op == "type_text" && p7.actions[1].text == "hello")
        #expect(p7.actions[2].op == "key" && p7.actions[2].key == "return")
    }

    @Test func assistantHistoryFormatterCanonicalizesMemosAcrossAllClients() throws {
        let converted = StreamingLinePlanParser.formatAssistantHistoryForLineMode(
            "Ran: click (707,413); click #5; scroll dy=-8; open_url https://x.com\nProgress: Step 1\nReplied: Done"
        )
        #expect(!converted.contains("Ran:"))
        #expect(!converted.contains("(707,413)"))
        #expect(converted.contains("click 707 413"))
        #expect(converted.contains("click @e5"))
        #expect(converted.contains("scroll down"))
        #expect(converted.contains(#"open_url "https://x.com""#))
        #expect(converted.contains(#"progress "Step 1""#))
        #expect(converted.contains(#"say "Done""#))
        #expect(converted.contains("done"))

        let history = [
            ConversationMessage(role: .user, text: "Open post"),
            ConversationMessage(role: .assistant, text: "Ran: click (707,413)"),
            ConversationMessage(role: .user, text: "Next")
        ]

        // Anthropic: canonicalizes history & disables thinking on low effort without toolChoiceAuto
        let anthLine = LLMRequestPayload(
            systemPrompt: JarvisPrompts.systemPrompt(for: .canonicalLines),
            messages: history,
            tier: .fast,
            modelID: "claude-haiku-5-5",
            apiKey: "test",
            reasoningEffort: .lowest,
            wireFormat: .canonicalLines
        )
        AnthropicClient.resetRuntimeFlagsForTesting()
        defer { AnthropicClient.resetRuntimeFlagsForTesting() }
        let anthBody = AnthropicClient.shared.buildRequestBody(anthLine, options: .init())
        let anthMsgs = try #require(anthBody["messages"] as? [[String: Any]])
        let anthContent = try #require(anthMsgs[1]["content"] as? [[String: Any]])
        #expect(anthContent.first?["text"] as? String == "click 707 413")
        #expect((anthBody["thinking"] as? [String: String])?["type"] == "disabled")

        // Stuck recovery (medium effort or toolChoiceAuto) keeps thinking enabled
        let anthMedium = LLMRequestPayload(
            systemPrompt: JarvisPrompts.systemPrompt(for: .canonicalLines),
            messages: history,
            tier: .fast,
            modelID: "claude-haiku-5-5",
            apiKey: "test",
            reasoningEffort: .medium,
            wireFormat: .canonicalLines
        )
        let anthMediumBody = AnthropicClient.shared.buildRequestBody(anthMedium, options: .init())
        #expect(anthMediumBody["thinking"] == nil)

        var anthAuto = anthLine
        anthAuto.toolChoiceAuto = true
        let anthAutoBody = AnthropicClient.shared.buildRequestBody(anthAuto, options: .init())
        #expect(anthAutoBody["thinking"] == nil)

        // Fallback retries without thinking if API rejects it
        var tried: Set<String> = []
        if case .retry(let next) = AnthropicClient.shared.nextFallback(
            after: "thinking parameter is not supported",
            payload: anthLine,
            options: .init(),
            tried: &tried
        ) {
            #expect(!next.disableThinkingInLineMode)
        } else {
            Issue.record("Expected retry without thinking")
        }

        // JSON mode leaves assistant memo untouched
        let anthJSON = LLMRequestPayload(
            systemPrompt: JarvisPrompts.systemPrompt(for: .jsonTool),
            messages: history,
            tier: .fast,
            modelID: "claude-haiku-5-5",
            apiKey: "test",
            wireFormat: .jsonTool
        )
        let anthJSONBody = AnthropicClient.shared.buildRequestBody(anthJSON, options: .init())
        let anthJSONMsgs = try #require(anthJSONBody["messages"] as? [[String: Any]])
        let anthJSONContent = try #require(anthJSONMsgs[1]["content"] as? [[String: Any]])
        #expect(anthJSONContent.first?["text"] as? String == "Ran: click (707,413)")

        // CustomOpenAI canonicalizes assistant history in line mode
        let customLine = LLMRequestPayload(
            systemPrompt: JarvisPrompts.systemPrompt(for: .canonicalLines),
            messages: history,
            tier: .fast,
            modelID: "qwen-3.8-27b",
            apiKey: "test",
            customBaseURL: "https://api.cerebras.ai/v1",
            wireFormat: .canonicalLines
        )
        let customBody = CustomOpenAIClient.shared.buildRequestBody(customLine)
        let customMsgs = try #require(customBody["messages"] as? [[String: Any]])
        #expect(customMsgs[2]["content"] as? String == "click 707 413")

        // OpenAI canonicalizes assistant history in line mode
        let openAILine = LLMRequestPayload(
            systemPrompt: JarvisPrompts.systemPrompt(for: .canonicalLines),
            messages: history,
            tier: .vision,
            modelID: "gpt-6-luna",
            apiKey: "test",
            wireFormat: .canonicalLines
        )
        let openAIBody = OpenAIClient.shared.buildRequestBody(openAILine)
        let openAIInput = try #require(openAIBody["input"] as? [[String: Any]])
        let openAIContent = try #require(openAIInput[1]["content"] as? [[String: Any]])
        #expect(openAIContent.first?["text"] as? String == "click 707 413")
    }

    @Test func build103PromptAndMultiLineAnnotateAndStrokeParsing() {
        let prompt = StreamingLinePlanParser.systemPrompt
        #expect(prompt.count < 2500)
        #expect(prompt.contains("mishearings"))
        #expect(prompt.contains("batch obvious multi-step"))
        #expect(prompt.contains("Freedraw"))

        // Single-line annotate array
        let arrPlan = StreamingLinePlanParser.parseComplete(
            #"annotate [{"kind":"circle","x":10,"y":20,"label":"a"},{"kind":"box","x":30,"y":40,"width":50,"height":20}]"# + "\ndone"
        )
        #expect(arrPlan.annotate?.count == 2)
        #expect(arrPlan.annotate?[0].kind == "circle")
        #expect(arrPlan.annotate?[1].kind == "box" && arrPlan.annotate?[1].width == 50)
        #expect(arrPlan.done)

        // Multi-line streamed annotate array
        var parser = StreamingLinePlanParser()
        parser.feed("annotate [\n")
        parser.feed(#"  {"kind":"circle","x":100,"y":200,"label":"r/macapps"},"# + "\n")
        parser.feed(#"  {"kind":"arrow","x":10,"y":20,"end_x":90,"end_y":190}"# + "\n")
        parser.feed("]\ndone\n")
        let multi = parser.finish()
        #expect(multi.annotate?.count == 2)
        #expect(multi.annotate?[0].label == "r/macapps")
        #expect(multi.annotate?[1].end_x == 90)
        #expect(multi.done)

        // Multi-point stroke & 3D batched stroke
        let s1 = StreamingLinePlanParser.parseComplete("stroke [[10,10],[20,20],[30,15],[40,25],[50,10],[60,30]]")
        #expect(s1.actions.count == 1 && s1.actions[0].op == "stroke" && s1.actions[0].points?.count == 6)

        let s2 = StreamingLinePlanParser.parseComplete("stroke [[[10,10],[20,20]],[[30,30],[40,40]]]")
        #expect(s2.actions.count == 2 && s2.actions.allSatisfy { $0.op == "stroke" })

        // Resume prompt is never misclassified as a question
        #expect(!JarvisOrchestrator.commandAsksForAnswer("Continue the previous task from where it stopped."))
    }

    @Test func sleepListeningGuardBlocksMidTaskSessionKill() {
        #expect(JarvisOrchestrator.shouldHonorSleepListening(turn: 1, taskHasActed: false, hasActions: false, untrustedOrigin: false))
        #expect(!JarvisOrchestrator.shouldHonorSleepListening(turn: 2, taskHasActed: true, hasActions: false, untrustedOrigin: false))
        #expect(!JarvisOrchestrator.shouldHonorSleepListening(turn: 3, taskHasActed: false, hasActions: false, untrustedOrigin: false))
        #expect(!JarvisOrchestrator.shouldHonorSleepListening(turn: 1, taskHasActed: false, hasActions: true, untrustedOrigin: false))
        #expect(!JarvisOrchestrator.shouldHonorSleepListening(turn: 1, taskHasActed: false, hasActions: false, untrustedOrigin: true))
        #expect(StreamingLinePlanParser.systemPrompt.count < 2500)
    }
}
