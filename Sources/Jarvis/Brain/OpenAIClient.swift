import CryptoKit
import Foundation
import os

/// OpenAI Responses API client with SSE streaming tool-call execution,
/// zero-cost TLS pre-warming, stateless `store: false` requests, `detail: "original"` screenshots
/// (with automatic `"high"` fallback), optional Fast Mode (`service_tier: "fast"`), prompt caching
/// (`prompt_cache_key`), model-aware `reasoning.effort`, & telemetry.
public final class OpenAIClient: JarvisLLMClient, @unchecked Sendable {
    public static let shared = OpenAIClient()

    private static let endpointURL = URL(string: "https://api.openai.com/v1/responses")!
    private static let defaultImageDetail = "original"

    private struct ClientConfig: Sendable {
        var useFastMode: Bool = false
    }

    private let session: URLSession = LLMNetworking.makeHardenedSession(requestTimeout: 30, resourceTimeout: 60)
    private let configLock = OSAllocatedUnfairLock(initialState: ClientConfig())

    internal init() {}

    /// When `true`, sends `"service_tier": "fast"` (2× token multiplier) on Responses API requests.
    public var useFastMode: Bool {
        get { configLock.withLock { $0.useFastMode } }
        set { configLock.withLock { $0.useFastMode = newValue } }
    }

    /// Pricing multiplier applied when OpenAI Fast Mode (`service_tier: "fast"`) is active.
    public nonisolated static func fastModeMultiplier(enabled: Bool) -> Double {
        enabled ? 2.0 : 1.0
    }

    public func prewarmConnection() {
        LLMNetworking.prewarmStream(url: Self.endpointURL)
    }

    public func executePlan(_ payload: LLMRequestPayload) async throws -> LLMResponseResult {
        guard !payload.apiKey.isEmpty else { throw LLMClientError.missingAPIKey }

        let clock = ContinuousClock()
        let start = clock.now
        let fastMode = useFastMode
        let hasImage = payload.messages.contains(where: \.hasImage)

        var currentEffort = payload.reasoningEffort.openAIValue(modelID: payload.modelID, tier: payload.tier)
        var currentDetail = Self.defaultImageDetail
        var retriedDetail = false
        var retriedEffort = false
        var finalData: Data?

        while true {
            let (data, status) = try await sendResponsesRequest(
                payload: payload,
                effortOverride: currentEffort,
                imageDetailOverride: currentDetail,
                fastModeOverride: fastMode
            )
            if (200..<300).contains(status) {
                finalData = data
                break
            }
            let errText = LLMNetworking.scrubErrorBody(String(decoding: data, as: UTF8.self), secretKey: payload.apiKey)
            if status == 400 {
                if !retriedDetail && hasImage && currentDetail == Self.defaultImageDetail && Self.isImageDetailError(errText) {
                    retriedDetail = true
                    currentDetail = "high"
                    continue
                }
                if !retriedEffort && (currentEffort == "xhigh" || currentEffort == "none") {
                    retriedEffort = true
                    currentEffort = currentEffort == "xhigh" ? "high" : "low"
                    continue
                }
            }
            throw LLMClientError.httpError(status, errText)
        }

        let parsed = try parseResponsesAPIResponse(finalData ?? Data(), modelID: payload.modelID, fastMode: fastMode, wireFormat: payload.wireFormat)
        let elapsed = start.duration(to: clock.now)
        let ms = Int(Double(elapsed.components.seconds) * 1000.0 + Double(elapsed.components.attoseconds) / 1e15)

        return LLMResponseResult(
            plan: parsed.plan,
            latencyMs: ms,
            modelUsed: payload.modelID,
            usage: parsed.usage
        )
    }

    public func executePlanStreaming(
        _ payload: LLMRequestPayload,
        onActionReady: @escaping @Sendable (ActionStep) -> Void
    ) async throws -> LLMResponseResult {
        try await executePlanStreaming(payload, onActionReady: onActionReady, onSayDelta: { _ in })
    }

    public func executePlanStreaming(
        _ payload: LLMRequestPayload,
        onActionReady: @escaping @Sendable (ActionStep) -> Void,
        onSayDelta: @escaping @Sendable (String) -> Void
    ) async throws -> LLMResponseResult {
        try await executePlanStreaming(payload, onActionReady: onActionReady, onSayDelta: onSayDelta, onIgnoreKnown: { _ in })
    }

    public func executePlanStreaming(
        _ payload: LLMRequestPayload,
        onActionReady: @escaping @Sendable (ActionStep) -> Void,
        onSayDelta: @escaping @Sendable (String) -> Void,
        onIgnoreKnown: @escaping @Sendable (Bool) -> Void
    ) async throws -> LLMResponseResult {
        guard !payload.apiKey.isEmpty else { throw LLMClientError.missingAPIKey }

        let clock = ContinuousClock()
        let start = clock.now
        let fastMode = useFastMode
        let hasImage = payload.messages.contains(where: \.hasImage)
        var currentEffort = payload.reasoningEffort.openAIValue(modelID: payload.modelID, tier: payload.tier)
        var currentDetail = Self.defaultImageDetail

        var retriedDetail = false
        var retriedEffort = false

        while true {
            do {
                return try await streamResponsesRequest(
                    payload: payload,
                    effortOverride: currentEffort,
                    imageDetailOverride: currentDetail,
                    fastMode: fastMode,
                    start: start,
                    clock: clock,
                    onActionReady: onActionReady,
                    onSayDelta: onSayDelta,
                    onIgnoreKnown: onIgnoreKnown
                )
            } catch LLMClientError.httpError(400, let errText) {
                if !retriedDetail && hasImage && currentDetail == Self.defaultImageDetail && Self.isImageDetailError(errText) {
                    retriedDetail = true
                    currentDetail = "high"
                    continue
                }
                if !retriedEffort && (currentEffort == "xhigh" || currentEffort == "none") {
                    retriedEffort = true
                    currentEffort = currentEffort == "xhigh" ? "high" : "low"
                    continue
                }
                throw LLMClientError.httpError(400, errText)
            }
        }
    }

    private func streamResponsesRequest(
        payload: LLMRequestPayload,
        effortOverride: String,
        imageDetailOverride: String,
        fastMode: Bool,
        start: ContinuousClock.Instant,
        clock: ContinuousClock,
        onActionReady: @escaping @Sendable (ActionStep) -> Void,
        onSayDelta: @escaping @Sendable (String) -> Void,
        onIgnoreKnown: (@Sendable (Bool) -> Void)? = nil
    ) async throws -> LLMResponseResult {
        var body = buildRequestBody(
            messages: payload.messages,
            systemPrompt: payload.systemPrompt,
            modelID: payload.modelID,
            tier: payload.tier,
            reasoningEffort: payload.reasoningEffort,
            effortOverride: effortOverride,
            imageDetailOverride: imageDetailOverride,
            fastModeOverride: fastMode,
            wireFormat: payload.wireFormat
        )
        body["stream"] = true

        var req = URLRequest(url: Self.endpointURL)
        req.httpMethod = "POST"
        req.assumesHTTP3Capable = true
        req.setValue("Bearer \(payload.apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.httpBody = try LLMNetworking.serializeRequestBody(body)

        let (status, chunkStream) = try await LLMNetworking.streamData(for: req)
        guard (200..<300).contains(status) else {
            let errBytes = await LLMNetworking.collectErrorBody(from: chunkStream, maxBytes: 4096)
            let errText = LLMNetworking.scrubErrorBody(String(decoding: errBytes, as: UTF8.self), secretKey: payload.apiKey)
            throw LLMClientError.httpError(status, errText)
        }

        var sseDecoder = SSELineDecoder()
        var accumulator = ResponsesStreamAccumulator()
        accumulator.wireFormat = payload.wireFormat
        accumulator.onIgnoreKnown = onIgnoreKnown

        for try await chunk in chunkStream {
            if Task.isCancelled { throw CancellationError() }
            for data in sseDecoder.feedDataPayloads(chunk) {
                try accumulator.handleEvent(
                    data,
                    modelID: payload.modelID,
                    secretKey: payload.apiKey,
                    fastMode: fastMode,
                    onActionReady: onActionReady,
                    onSayDelta: onSayDelta
                )
            }
        }
        // A cancelled stream just ends. What came so far is not an answer, and says nothing about the server.
        try Task.checkCancellation()
        for data in sseDecoder.finishDataPayloads() {
            try accumulator.handleEvent(
                data,
                modelID: payload.modelID,
                secretKey: payload.apiKey,
                fastMode: fastMode,
                onActionReady: onActionReady,
                onSayDelta: onSayDelta
            )
        }

        let parsed = try accumulator.finalize(using: self, modelID: payload.modelID, fastMode: fastMode)
        let elapsed = start.duration(to: clock.now)
        let ms = Int(Double(elapsed.components.seconds) * 1000.0 + Double(elapsed.components.attoseconds) / 1e15)

        return LLMResponseResult(
            plan: parsed.plan,
            latencyMs: ms,
            modelUsed: payload.modelID,
            usage: parsed.usage
        )
    }

    private func sendResponsesRequest(
        payload: LLMRequestPayload,
        effortOverride: String? = nil,
        imageDetailOverride: String? = nil,
        fastModeOverride: Bool? = nil
    ) async throws -> (data: Data, status: Int) {
        let body = buildRequestBody(
            messages: payload.messages,
            systemPrompt: payload.systemPrompt,
            modelID: payload.modelID,
            tier: payload.tier,
            reasoningEffort: payload.reasoningEffort,
            effortOverride: effortOverride,
            imageDetailOverride: imageDetailOverride,
            fastModeOverride: fastModeOverride,
            wireFormat: payload.wireFormat
        )
        var req = URLRequest(url: Self.endpointURL)
        req.httpMethod = "POST"
        req.assumesHTTP3Capable = true
        req.setValue("Bearer \(payload.apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try LLMNetworking.serializeRequestBody(body)

        let (data, response) = try await session.data(for: req)
        LLMRetryContext.record(response: response)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return (data, status)
    }

    public func buildRequestBody(
        _ payload: LLMRequestPayload,
        effortOverride: String? = nil,
        imageDetailOverride: String? = nil
    ) -> [String: Any] {
        buildRequestBody(
            messages: payload.messages,
            systemPrompt: payload.systemPrompt,
            modelID: payload.modelID,
            tier: payload.tier,
            reasoningEffort: payload.reasoningEffort,
            effortOverride: effortOverride,
            imageDetailOverride: imageDetailOverride,
            wireFormat: payload.wireFormat
        )
    }

    private func buildRequestBody<S: Collection>(
        messages: S,
        systemPrompt: String,
        modelID: String,
        tier: ModelTier,
        reasoningEffort: ReasoningEffortLevel,
        effortOverride: String?,
        imageDetailOverride: String?,
        fastModeOverride: Bool? = nil,
        wireFormat: PlannerWireFormat = .jsonTool
    ) -> [String: Any] where S.Element == ConversationMessage {
        let imageDetail = imageDetailOverride ?? Self.defaultImageDetail
        var inputItems: [[String: Any]] = []
        inputItems.reserveCapacity(messages.count)

        for msg in messages {
            if msg.role == .assistant {
                let assistantText = wireFormat == .canonicalLines
                    ? StreamingLinePlanParser.formatAssistantHistoryForLineMode(msg.text)
                    : msg.text
                inputItems.append([
                    "role": "assistant",
                    "content": [["type": "output_text", "text": assistantText]]
                ])
            } else {
                var content: [[String: Any]] = [
                    ["type": "input_text", "text": msg.text]
                ]
                if let b64 = msg.resolvedImageBase64() {
                    content.append([
                        "type": "input_image",
                        "image_url": "data:image/jpeg;base64,\(b64)",
                        "detail": imageDetail
                    ])
                }
                inputItems.append([
                    "role": "user",
                    "content": content
                ])
            }
        }

        var body: [String: Any] = [
            "model": modelID,
            "instructions": systemPrompt,
            "input": inputItems,
            "max_output_tokens": 2048,
            "prompt_cache_key": wireFormat == .canonicalLines ? "jarvis-desktop-line-v1" : "jarvis-desktop-v4",
            "store": false
        ]
        if wireFormat == .jsonTool {
            body["tools"] = Self.executeBatchTools
            body["tool_choice"] = ["type": "function", "name": "execute_batch"]
            body["parallel_tool_calls"] = false
        }

        let effort = effortOverride ?? reasoningEffort.openAIValue(modelID: modelID, tier: tier)
        body["max_output_tokens"] = Self.maxOutputTokens(forEffort: effort)
        body["reasoning"] = ["effort": effort]

        if fastModeOverride ?? useFastMode {
            body["service_tier"] = "fast"
        }

        return body
    }

    public static func maxOutputTokens(forEffort effort: String) -> Int {
        switch effort.lowercased() {
        case "none", "low":
            return 4096
        case "medium":
            return 8192
        case "high":
            return 16384
        case "xhigh", "max":
            return 32000
        default:
            return 4096
        }
    }

    static func extractStreamError(from event: [String: Any], secretKey: String) -> (type: String, message: String) {
        let respErr = (event["response"] as? [String: Any])?["error"] as? [String: Any]
        let directErr = event["error"] as? [String: Any]
        let errObj = respErr ?? directErr
        let rawCode = (errObj?["code"] as? String) ?? (event["code"] as? String)
        let rawType = (errObj?["type"] as? String)
            ?? ((event["type"] as? String).flatMap { ($0 == "error" || $0 == "response.failed") ? nil : $0 })
        let rawMsg = (errObj?["message"] as? String)
            ?? (event["message"] as? String)
            ?? "OpenAI stream error"
        let cleanedMsg = LLMNetworking.scrubErrorBody(rawMsg, secretKey: secretKey)
        let resolvedType = normalizeStreamErrorType(rawCode: rawCode, rawType: rawType, message: cleanedMsg)
        return (resolvedType, cleanedMsg)
    }

    private static func normalizeStreamErrorType(rawCode: String?, rawType: String?, message: String) -> String {
        let code = (rawCode ?? "").lowercased()
        let type = (rawType ?? "").lowercased()
        let lowMsg = message.lowercased()
        if code == "insufficient_quota" || code.contains("billing") || type == "billing_error"
            || LLMRetryPolicy.bodySaysDoNotRetry(message) {
            return "billing_error"
        }
        if code == "invalid_api_key" || type == "authentication_error" {
            return "authentication_error"
        }
        if code.contains("rate_limit") || type == "rate_limit_error" {
            return "rate_limit_error"
        }
        if code.contains("overload") || type == "overloaded_error" || lowMsg.contains("overloaded") {
            return "overloaded_error"
        }
        if code.contains("timeout") || type == "timeout_error" {
            return "timeout_error"
        }
        if code == "server_error" || type == "server_error" || type == "api_error" {
            return "api_error"
        }
        if !type.isEmpty { return type }
        if !code.isEmpty { return code }
        return "api_error"
    }

    private static var executeBatchTools: [[String: Any]] {
        [
            [
                "type": "function",
                "name": "execute_batch",
                "description": "Execute batched macOS/web actions, draw on screen, and reply concisely when done.",
                "parameters": JarvisPrompts.executeBatchJSONSchema
            ]
        ]
    }

    private static func isImageDetailError(_ errorBody: String) -> Bool {
        let low = errorBody.lowercased()
        return low.contains("detail") || low.contains("original")
    }

    fileprivate static func messageDigest(_ msg: ConversationMessage) -> Int {
        var h = Hasher()
        h.combine(msg.role.rawValue)
        h.combine(msg.text)
        h.combine(msg.hasImage)
        h.combine(msg.imageWidth)
        h.combine(msg.imageHeight)
        if let b64 = msg.imageBase64 {
            h.combine(b64.count)
            h.combine(b64.prefix(32))
            h.combine(b64.suffix(32))
        } else if let jpg = msg.imageJPEG {
            h.combine(jpg.count)
            h.combine(jpg.prefix(16))
        }
        return h.finalize()
    }

    public func parseResponsesAPIOutput(_ data: Data) throws -> ModelPlanResponse {
        try parseResponsesAPIResponse(data, modelID: "gpt-6.1-terra").plan
    }

    public func parseResponsesAPIResponse(_ data: Data, modelID: String) throws -> (plan: ModelPlanResponse, usage: LLMTokenUsage?) {
        try parseResponsesAPIResponse(data, modelID: modelID, fastMode: false)
    }

    fileprivate func parseResponsesAPIResponse(
        _ data: Data,
        modelID: String,
        fastMode: Bool,
        wireFormat: PlannerWireFormat = .jsonTool
    ) throws -> (plan: ModelPlanResponse, usage: LLMTokenUsage?) {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LLMClientError.invalidResponse("Root is not JSON object")
        }

        let usage = Self.parseUsage(from: root, modelID: modelID, fastMode: fastMode)

        if let output = root["output"] as? [[String: Any]] {
            for item in output {
                if (item["type"] as? String) == "function_call",
                   let args = item["arguments"] as? String {
                    return (try JarvisPrompts.decodePlan(from: args), usage)
                }
            }
            var refusalTexts: [String] = []
            for item in output {
                if (item["type"] as? String) == "refusal" {
                    let r = (item["refusal"] as? String) ?? (item["text"] as? String) ?? ""
                    refusalTexts.append(r)
                }
                if let content = item["content"] as? [[String: Any]] {
                    for part in content {
                        if (part["type"] as? String) == "refusal" {
                            let r = (part["refusal"] as? String) ?? (part["text"] as? String) ?? ""
                            refusalTexts.append(r)
                        }
                    }
                }
            }
            if !refusalTexts.isEmpty {
                let combined = refusalTexts
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                throw LLMClientError.refusal(combined)
            }
            for item in output {
                if let content = item["content"] as? [[String: Any]] {
                    for part in content {
                        if let txt = part["text"] as? String, !txt.isEmpty {
                            if wireFormat == .canonicalLines {
                                return (StreamingLinePlanParser.parseComplete(txt), usage)
                            }
                            if let decoded = try? JarvisPrompts.decodePlan(from: txt) {
                                return (decoded, usage)
                            }
                            return (ModelPlanResponse(say: txt, actions: [], done: true), usage)
                        }
                    }
                }
            }
        }

        if let outText = root["output_text"] as? String, !outText.isEmpty {
            if wireFormat == .canonicalLines {
                return (StreamingLinePlanParser.parseComplete(outText), usage)
            }
            if let decoded = try? JarvisPrompts.decodePlan(from: outText) {
                return (decoded, usage)
            }
            return (ModelPlanResponse(say: outText, actions: [], done: true), usage)
        }

        throw LLMClientError.invalidResponse("No function_call or output text in Responses API payload")
    }

    fileprivate static func parseUsage(
        from root: [String: Any],
        modelID: String,
        fastMode: Bool = false
    ) -> LLMTokenUsage? {
        guard let u = root["usage"] as? [String: Any] else { return nil }
        let totalIn = (u["input_tokens"] as? NSNumber)?.intValue ?? 0
        let details = u["input_tokens_details"] as? [String: Any]
        let cachedRead = (details?["cached_tokens"] as? NSNumber)?.intValue ?? 0
        let uncachedIn = max(0, totalIn - cachedRead)
        let output = (u["output_tokens"] as? NSNumber)?.intValue ?? 0
        let baseUSD = JarvisPrompts.estimateCostUSD(
            modelID: modelID,
            uncachedInput: uncachedIn,
            cachedRead: cachedRead,
            output: output
        )
        return LLMTokenUsage(
            inputTokens: uncachedIn,
            cachedReadTokens: cachedRead,
            outputTokens: output,
            estimatedUSD: baseUSD * fastModeMultiplier(enabled: fastMode)
        )
    }
}

/// Shared incremental event accumulator for Responses API streams.
struct ResponsesStreamAccumulator {
    private var scanner = StreamingActionScanner()
    private var sayScanner = StreamingSayScanner()
    private var ignoreScanner = StreamingIgnoreFlagScanner()
    private var lineParser = StreamingLinePlanParser()
    var wireFormat: PlannerWireFormat = .jsonTool
    /// Fired at most once when the plan's top-level `ignore` flag has streamed in.
    var onIgnoreKnown: (@Sendable (Bool) -> Void)?
    private var argBuffer = ""
    private var activeItemID: String?
    private var textBuffer = ""
    private var refusalBuffer = ""
    private var sawRefusal = false
    private var usage: LLMTokenUsage?
    private var completedObj: [String: Any]?

    private(set) var responseID: String?
    private(set) var emittedStreamingOutput = false
    private(set) var isTerminal = false

    mutating func handleEvent(
        _ data: Data,
        modelID: String,
        secretKey: String,
        fastMode: Bool,
        onActionReady: @escaping @Sendable (ActionStep) -> Void,
        onSayDelta: @escaping @Sendable (String) -> Void
    ) throws {
        guard let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let eventType = event["type"] as? String else {
            return
        }

        switch eventType {
        case "response.created":
            if let respObj = event["response"] as? [String: Any],
               let id = respObj["id"] as? String, !id.isEmpty {
                responseID = id
            }
        case "response.function_call_arguments.delta":
            let itemID = event["item_id"] as? String
            if activeItemID == nil, let itemID { activeItemID = itemID }
            if (activeItemID == nil || itemID == nil || itemID == activeItemID),
               let delta = event["delta"] as? String {
                argBuffer += delta
                if let ignoreFlag = ignoreScanner.feed(delta) {
                    onIgnoreKnown?(ignoreFlag)
                }
                for step in scanner.feed(delta) {
                    emittedStreamingOutput = true
                    onActionReady(step)
                }
                let sayDelta = sayScanner.feed(delta)
                if !sayDelta.isEmpty {
                    emittedStreamingOutput = true
                    onSayDelta(sayDelta)
                }
            }
        case "response.function_call_arguments.done":
            let itemID = event["item_id"] as? String
            if argBuffer.isEmpty, (activeItemID == nil || itemID == nil || itemID == activeItemID),
               let full = event["arguments"] as? String {
                argBuffer = full
            }
        case "response.output_text.delta":
            if let delta = event["delta"] as? String {
                textBuffer += delta
                if wireFormat == .canonicalLines {
                    let events = lineParser.feedCollecting(delta)
                    if let ignoreFlag = events.ignoreKnown {
                        onIgnoreKnown?(ignoreFlag)
                    }
                    for step in events.actions {
                        emittedStreamingOutput = true
                        onActionReady(step)
                    }
                    for sayDelta in events.sayDeltas where !sayDelta.isEmpty {
                        emittedStreamingOutput = true
                        onSayDelta(sayDelta)
                    }
                }
            }
        case "response.refusal.delta":
            sawRefusal = true
            if let delta = event["delta"] as? String {
                refusalBuffer += delta
            }
        case "response.refusal.done":
            sawRefusal = true
            if let full = event["refusal"] as? String, !full.isEmpty {
                refusalBuffer = full
            }
        case "response.content_part.added", "response.content_part.done":
            if let part = event["part"] as? [String: Any],
               (part["type"] as? String) == "refusal" {
                sawRefusal = true
                if let txt = (part["refusal"] as? String) ?? (part["text"] as? String), !txt.isEmpty {
                    refusalBuffer = txt
                }
            }
        case "response.completed":
            isTerminal = true
            if let respObj = event["response"] as? [String: Any] {
                completedObj = respObj
                if let id = respObj["id"] as? String, !id.isEmpty {
                    responseID = id
                }
                usage = OpenAIClient.parseUsage(from: respObj, modelID: modelID, fastMode: fastMode)
            }
        case "response.failed":
            isTerminal = true
            let err = OpenAIClient.extractStreamError(from: event, secretKey: secretKey)
            throw LLMClientError.serverStreamError(type: err.type, message: err.message)
        case "response.incomplete":
            isTerminal = true
            let respObj = event["response"] as? [String: Any]
            let reason = ((respObj?["incomplete_details"] as? [String: Any])?["reason"] as? String) ?? "incomplete"
            throw LLMClientError.invalidResponse("OpenAI response incomplete (\(reason))")
        case "error":
            isTerminal = true
            let err = OpenAIClient.extractStreamError(from: event, secretKey: secretKey)
            throw LLMClientError.serverStreamError(type: err.type, message: err.message)
        default:
            break
        }
    }

    mutating func finalize(
        using client: OpenAIClient,
        modelID: String,
        fastMode: Bool
    ) throws -> (plan: ModelPlanResponse, usage: LLMTokenUsage?) {
        var resolvedUsage = usage
        let plan: ModelPlanResponse
        if wireFormat == .canonicalLines && !sawRefusal && !textBuffer.isEmpty {
            plan = lineParser.finishWithFallback(rawText: textBuffer)
        } else if !argBuffer.isEmpty {
            plan = try JarvisPrompts.decodePlan(from: argBuffer)
        } else if sawRefusal {
            throw LLMClientError.refusal(refusalBuffer.trimmingCharacters(in: .whitespacesAndNewlines))
        } else if let completedObj,
                  let data = try? JSONSerialization.data(withJSONObject: completedObj) {
            do {
                let parsed = try client.parseResponsesAPIResponse(data, modelID: modelID, fastMode: fastMode, wireFormat: wireFormat)
                plan = parsed.plan
                if resolvedUsage == nil { resolvedUsage = parsed.usage }
            } catch let refusalErr as LLMClientError {
                if case .refusal = refusalErr { throw refusalErr }
                if !textBuffer.isEmpty {
                    plan = wireFormat == .canonicalLines
                        ? lineParser.finishWithFallback(rawText: textBuffer)
                        : ((try? JarvisPrompts.decodePlan(from: textBuffer)) ?? ModelPlanResponse(say: textBuffer, actions: [], done: true))
                } else {
                    throw refusalErr
                }
            }
        } else if !textBuffer.isEmpty {
            plan = wireFormat == .canonicalLines
                ? lineParser.finishWithFallback(rawText: textBuffer)
                : ((try? JarvisPrompts.decodePlan(from: textBuffer)) ?? ModelPlanResponse(say: textBuffer, actions: [], done: true))
        } else {
            throw LLMClientError.invalidResponse("Empty OpenAI streaming response")
        }
        return (plan, resolvedUsage)
    }
}
