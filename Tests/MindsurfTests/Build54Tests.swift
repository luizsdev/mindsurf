import Foundation
import Testing
@testable import JarvisCore

@Suite(.serialized)
struct Build54Tests {
    private func payload(base: String? = nil) -> LLMRequestPayload {
        LLMRequestPayload(systemPrompt: "s", messages: [ConversationMessage(role: .user, text: "open notes")],
                          tier: .fast, modelID: "claude-haiku-5-5", apiKey: "test", customBaseURL: base, reasoningEffort: .low)
    }

    private func eager(_ body: [String: Any]) -> Bool? {
        (body["tools"] as? [[String: Any]])?.first?["eager_input_streaming"] as? Bool
    }

    @Test func toolInputStreamsEarlyOnlyFromAnthropicDirectly() throws {
        AnthropicClient.resetRuntimeFlagsForTesting()
        defer { AnthropicClient.resetRuntimeFlagsForTesting() }
        let client = AnthropicClient.shared
        let body = client.streamingRequestBody(payload(), options: .init())
        #expect(eager(body) == true)
        #expect(body["stream"] as? Bool == true)
        #expect(eager(client.buildRequestBody(payload())) == nil)
        #expect(eager(client.streamingRequestBody(payload(base: "https://openrouter.ai/api/v1"), options: .init())) == nil)
        // Provider caches need identical bytes, with `ignore` still first in the schema.
        let bytes = try LLMNetworking.serializeRequestBody(body)
        #expect(try bytes == LLMNetworking.serializeRequestBody(client.streamingRequestBody(payload(), options: .init())))
        #expect(String(decoding: bytes, as: UTF8.self).contains(JarvisPrompts.executeBatchSchemaOrderedJSON))
    }

    @Test func aRejectedFlagIsDroppedOnceAndRemembered() {
        AnthropicClient.resetRuntimeFlagsForTesting()
        defer { AnthropicClient.resetRuntimeFlagsForTesting() }
        let client = AnthropicClient.shared
        var tried: Set<String> = []
        let error = "tools.0.custom.eager_input_streaming: Extra inputs are not permitted"
        guard case .retry(let next) = client.nextFallback(after: error, payload: payload(), options: .init(), tried: &tried) else {
            Issue.record("expected a retry")
            return
        }
        #expect(!next.eagerToolInput && !next.forceAutoToolChoice && next.perMessageEffort)
        #expect(eager(client.streamingRequestBody(payload(), options: next)) == nil)
        #expect(eager(client.streamingRequestBody(payload(), options: .init())) == nil)
        if case .retry = client.nextFallback(after: error, payload: payload(), options: next, tried: &tried) {
            Issue.record("the same rejection must not loop")
        }
    }

    @Test func anyFragmentSplitReleasesOnlyWholeActionsAfterIgnore() {
        let json = #"{"ignore":false,"actions":[{"op":"type_text","text":"a \"}],{ b"},{"op":"key","key":"return"}],"done":true}"#
        let firstEnd = json.range(of: #"b"}"#)!.upperBound
        for size in 1...json.count {
            var actions = StreamingActionScanner(), ignore = StreamingIgnoreFlagScanner()
            var seen: [String] = [], ignoreKnown = false, consumed = json.startIndex
            while consumed < json.endIndex {
                let next = json.index(consumed, offsetBy: size, limitedBy: json.endIndex) ?? json.endIndex
                let part = String(json[consumed..<next])
                consumed = next
                if ignore.feed(part) == false { ignoreKnown = true }
                let ready = actions.feed(part)
                #expect(ready.isEmpty || ignoreKnown)
                seen += ready.map(\.op)
                #expect(seen.isEmpty == (consumed < firstEnd))
            }
            #expect(seen == ["type_text", "key"])
        }
    }

    @Test func aCutOffActionNeverRuns() {
        var scanner = StreamingActionScanner()
        #expect(scanner.feed(#"{"ignore":false,"actions":[{"op":"open_app","target":"Notes"},{"op":"type_text","text":"dele"#).map(\.op) == ["open_app"])
        #expect(throws: (any Error).self) {
            try JarvisPrompts.decodePlan(from: #"{"ignore":false,"actions":[{"op":"open_app","target":"Notes"},{"op":"type_text","text":"dele"#)
        }
    }

    @Test func requestNumbersStayWithTheTurnThatSentThem() throws {
        let metrics = StageTimingRecorder()
        metrics.beginTurn(source: "live", wordCount: 2)
        metrics.mark(.dispatch)
        let first = metrics.activeTurnID
        var call = ModelCallTiming()
        call.headersMs = 700
        call.cachedTokens = 9000
        metrics.record(call, draft: true, turnID: first)
        let turn = try #require(metrics.finishTurn())
        #expect(turn.calls?.count == 1 && turn.calls?.first?.draft == true && turn.calls?.first?.cachedTokens == 9000)
        #expect(try JSONDecoder().decode(VoiceTurnTiming.self, from: JSONEncoder().encode(turn)) == turn)
        metrics.beginTurn(source: "live", wordCount: 2)
        metrics.mark(.dispatch)
        metrics.record(call, draft: false, turnID: first)
        #expect(metrics.finishTurn()?.calls == nil)
    }
}
