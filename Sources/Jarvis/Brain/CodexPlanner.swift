import Foundation
import Darwin
import os

/// Freefall's local app-server design, using Mindsurf's plan schema. The child can
/// propose one batch. Only the existing orchestrator may act on that proposal.
enum CodexFailure: LocalizedError {
    case unavailable, signIn, isolation, timeout, protocolError, failed
    var errorDescription: String? {
        switch self {
        case .unavailable: return "Install the Codex CLI and run codex login in Terminal."
        case .signIn: return "Run codex login in Terminal and choose Sign in with ChatGPT."
        case .isolation: return "Codex tools could not be isolated. Update the CLI and check your MCP settings."
        case .timeout: return "Codex timed out. Check your connection and retry."
        case .protocolError: return "Unexpected Codex response. Update the CLI and try again."
        case .failed: return "Codex could not finish the plan. Check your default model and plan limits."
        }
    }
}

private typealias RPC = [String: Any]

enum CodexPolicy {
    static let disabled = [
        "shell_tool", "unified_exec", "apps", "plugins", "browser_use", "browser_use_external",
        "computer_use", "in_app_browser", "image_generation", "view_image", "hooks", "goals",
        "multi_agent", "multi_agent_v2", "memories", "sleep_tool", "tool_suggest",
        "standalone_web_search", "request_permissions_tool", "skill_mcp_dependency_install", "code_mode"
    ]

    static func trusted(_ url: URL) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let uid = (attrs[.ownerAccountID] as? NSNumber)?.uint32Value,
              let gid = (attrs[.groupOwnerAccountID] as? NSNumber)?.uint32Value,
              let mode = (attrs[.posixPermissions] as? NSNumber)?.intValue else { return false }
        return (uid == 0 || uid == getuid()) && mode & 0o002 == 0
            && (mode & 0o020 == 0 || gid == 0 || gid == 80)
    }

    static var executable: URL? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        for path in ["\(home)/.local/bin/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex",
                     "\(home)/.npm-global/bin/codex", "\(home)/.bun/bin/codex"] {
            let candidate = URL(fileURLWithPath: path)
            let resolved = candidate.resolvingSymlinksInPath()
            guard fm.isExecutableFile(atPath: resolved.path),
                  (try? resolved.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                  [candidate.deletingLastPathComponent(), resolved, resolved.deletingLastPathComponent()].allSatisfy(trusted)
            else { continue }
            return candidate
        }
        return nil
    }

    static func environment(for cli: URL) -> [String: String] {
        let paths = [cli.deletingLastPathComponent().path, "/opt/homebrew/bin", "/usr/local/bin",
                     "/usr/bin", "/bin", "/usr/sbin", "/sbin"].filter { trusted(URL(fileURLWithPath: $0)) }
        return ["PATH": paths.joined(separator: ":"), "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
                "LANG": "en_US.UTF-8", "TMPDIR": NSTemporaryDirectory()]
    }

    static func flags(servers: [String]) throws -> [String] {
        var args = disabled.flatMap { ["--disable", $0] } + ["-c", "web_search=\"disabled\"",
            "-c", "model_provider=\"openai\"", "-c", "approval_policy=\"never\"", "-c", "sandbox_mode=\"read-only\""]
        for name in servers {
            guard !name.isEmpty, name.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0)
                || (97...122).contains($0) || $0 == 95 || $0 == 45 }) else { throw CodexFailure.isolation }
            args += ["-c", "mcp_servers.\(name).enabled=false"]
        }
        return args
    }

    static func plan(from arguments: Any?) throws -> ModelPlanResponse {
        guard let body = arguments as? [String: Any], body["ignore"] is Bool, body["done"] is Bool,
              body["need_screenshot"] is Bool,
              // A missing depth hint has the same meaning as in ModelPlanResponse.
              // Never infer actions, completion, ignore, or screenshot consent.
              body["escalate_deep"] == nil || body["escalate_deep"] is Bool,
              let actions = body["actions"] as? [[String: Any]], actions.count <= 24 else {
            throw CodexFailure.protocolError
        }
        let data = try JSONSerialization.data(withJSONObject: body)
        guard data.count < 512_000, let plan = try? JarvisPrompts.decodePlan(from: data) else {
            throw CodexFailure.protocolError
        }
        return plan
    }

    /// Each Codex request starts a fresh thread. Re-sending every image of
    /// earlier tasks adds upload time, and invites clicking stale controls.
    /// Keep the original history intact for a later visual follow-up.
    static func requestHistory(_ messages: [ConversationMessage], goal: String,
                               screenshotLimit: Int) -> [ConversationMessage] {
        guard messages.count > 1 else { return messages }
        let low = goal.lowercased()
        let history = LiveSpeech.intent(low) == .comparison ||
            ["compare", "difference", "previous", "earlier", "last screen", "before", "changed",
             "other tab", "second one", "first one", "used to", "ago", "what happened", "again",
             "go back", "remember", "last time", "screenshot", "history"].contains(where: low.contains)
        let limit = history ? max(1, min(screenshotLimit, 10)) : 1
        var outgoing = messages
        var kept = 0
        var latest: String?
        for index in outgoing.indices.reversed() where outgoing[index].hasImage {
            if kept >= limit {
                outgoing[index].clearImage()
                continue
            }
            if let encoded = outgoing[index].imageBase64 {
                if encoded == latest {
                    outgoing[index].clearImage()
                    continue
                }
                latest = encoded
            }
            kept += 1
        }
        return outgoing
    }

    static func allowedItem(_ kind: String, tool: String?) -> Bool {
        switch kind {
        case "userMessage", "agentMessage", "reasoning", "plan", "contextCompaction": return true
        case "dynamicToolCall": return tool == "execute_batch"
        default: return false
        }
    }
}

private final class CodexDeadline: Sendable {
    let cancelled = OSAllocatedUnfairLock(initialState: false)
    let deadline: TimeInterval
    init(seconds: TimeInterval = 60) { deadline = ProcessInfo.processInfo.systemUptime + seconds }
    func check() throws {
        if cancelled.withLock({ $0 }) { throw CancellationError() }
        if ProcessInfo.processInfo.systemUptime > deadline { throw CodexFailure.timeout }
    }
}

/// This transport and its JSON objects never leave the planner's serial queue.
private final class CodexTransport {
    let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var buffer = Data()
    private var sequence = 0
    // One empty thread per transport. Only the static system prompt and
    // schema may be prepared. A user turn always consumes its thread.
    private var prepared: String?
    private var retiring: String?
    private let directory: URL
    private let cli: URL
    private let model: String?

    init(model: String?) throws {
        self.model = model
        guard let binary = CodexPolicy.executable else { throw CodexFailure.unavailable }
        cli = binary
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("Mindsurf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
    }

    deinit {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
        try? FileManager.default.removeItem(at: directory)
    }

    private func configure(_ child: Process, _ args: [String], _ pipe: Pipe) {
        child.executableURL = cli
        child.currentDirectoryURL = directory
        child.arguments = args
        child.environment = CodexPolicy.environment(for: cli)
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = pipe
        child.standardError = FileHandle.nullDevice
    }

    private func wait(_ fd: Int32, event: Int32, limit: CodexDeadline) throws {
        var descriptor = pollfd(fd: fd, events: Int16(event), revents: 0)
        while true {
            try limit.check()
            let status = Darwin.poll(&descriptor, 1, 100)
            if status > 0 { return }
            if status < 0 && errno != EINTR { throw CodexFailure.failed }
        }
    }

    private func configuredServers(_ limit: CodexDeadline) throws -> [String] {
        struct Server: Decodable { let name: String }
        let list = Process(), pipe = Pipe()
        configure(list, try CodexPolicy.flags(servers: []) + ["mcp", "list", "--json"], pipe)
        try list.run()
        defer { if list.isRunning { list.terminate() } }
        var data = Data()
        while true {
            try wait(pipe.fileHandleForReading.fileDescriptor, event: POLLIN, limit: limit)
            let next = pipe.fileHandleForReading.availableData
            if next.isEmpty { break }
            data.append(next)
            guard data.count <= 4_194_304 else { throw CodexFailure.isolation }
        }
        while list.isRunning { try limit.check(); Thread.sleep(forTimeInterval: 0.01) }
        guard list.terminationStatus == 0, let records = try? JSONDecoder().decode([Server].self, from: data)
        else { throw CodexFailure.isolation }
        return records.map(\.name)
    }

    func connect(_ limit: CodexDeadline) throws {
        let names = try configuredServers(limit)
        configure(process, try ["app-server", "--stdio"] + CodexPolicy.flags(servers: names), output)
        process.standardInput = input
        try process.run()
        let fd = input.fileHandleForWriting.fileDescriptor
        _ = fcntl(fd, F_SETNOSIGPIPE, 1)
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        _ = try request("initialize", ["clientInfo": ["name": "mindsurf", "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.5"],
                                      "capabilities": ["experimentalApi": true]], limit)
        try send(["method": "initialized"], limit)
        let response = try request("account/read", ["refreshToken": false], limit)
        guard let account = response["account"] as? RPC, account["type"] as? String == "chatgpt" else {
            throw CodexFailure.signIn
        }
        let status = try request("mcpServerStatus/list", ["detail": "toolsAndAuthOnly"], limit)
        guard let servers = status["data"] as? [RPC], status["nextCursor"] as? String == nil else {
            throw CodexFailure.isolation
        }
        for server in servers {
            guard let name = server["name"] as? String, names.contains(name),
                  let tools = server["tools"] as? RPC, tools.isEmpty else { throw CodexFailure.isolation }
        }
    }

    private func send(_ payload: RPC, _ limit: CodexDeadline) throws {
        var data = try JSONSerialization.data(withJSONObject: payload, options: [.withoutEscapingSlashes])
        data.append(10)
        let fd = input.fileHandleForWriting.fileDescriptor
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            var offset = 0
            while offset < raw.count {
                try wait(fd, event: POLLOUT, limit: limit)
                let n = Darwin.write(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                if n < 0 && (errno == EAGAIN || errno == EINTR) { continue }
                guard n > 0 else { throw CodexFailure.failed }
                offset += n
            }
        }
    }

    private func receive(_ limit: CodexDeadline) throws -> RPC {
        while true {
            try limit.check()
            if let end = buffer.firstIndex(of: 10) {
                let line = buffer.prefix(upTo: end)
                buffer.removeSubrange(...end)
                guard let event = try JSONSerialization.jsonObject(with: line) as? RPC else {
                    throw CodexFailure.protocolError
                }
                return event
            }
            try wait(output.fileHandleForReading.fileDescriptor, event: POLLIN, limit: limit)
            let data = output.fileHandleForReading.availableData
            guard !data.isEmpty, buffer.count < 32_000_000 else { throw CodexFailure.failed }
            buffer.append(data)
        }
    }

    private func request(_ method: String, _ params: RPC, _ limit: CodexDeadline) throws -> RPC {
        sequence += 1
        try send(["id": sequence, "method": method, "params": params], limit)
        return try readReply(limit)
    }

    private func readReply(_ limit: CodexDeadline) throws -> RPC {
        while true {
            let message = try receive(limit)
            if message["method"] != nil {
                guard message["id"] == nil else { throw CodexFailure.isolation }
                continue
            }
            guard message["id"] as? Int == sequence, let result = message["result"] as? RPC else {
                throw CodexFailure.protocolError
            }
            return result
        }
    }

    func modelIDs(_ limit: CodexDeadline) throws -> [String] {
        let response = try request("model/list", ["limit": 100], limit)
        guard let models = response["data"] as? [RPC] else { throw CodexFailure.protocolError }
        return models.compactMap { $0["id"] as? String }
    }

    func prepareThread(_ limit: CodexDeadline) throws {
        guard prepared == nil else { return }
        prepared = try startThread(instructions: JarvisPrompts.systemPrompt, limit: limit)
    }

    func takeThread(instructions: String, limit: CodexDeadline) throws -> String {
        if let prepared, instructions == JarvisPrompts.systemPrompt {
            self.prepared = nil
            return prepared
        }
        return try startThread(instructions: instructions, limit: limit)
    }

    // Run on the same serial queue, after delivery but before the next RPC.
    // On any protocol/timeout failure the caller discards this transport.
    func finishCleanup() throws {
        guard let thread = retiring else { return }
        let limit = CodexDeadline(seconds: 2)
        _ = try readReply(limit)
        _ = try request("thread/unsubscribe", ["threadId": thread], limit)
        retiring = nil
    }

    private func startThread(instructions: String, limit: CodexDeadline) throws -> String {
        let tool: RPC = ["name": "execute_batch", "description": "Propose exactly one batch. Always include actions, ignore, done, need_screenshot and escalate_deep, even when false. Never guess between duplicate labels. If a target is absent or ambiguous return no actions and ask a short question.",
                         "inputSchema": JarvisPrompts.executeBatchJSONSchema]
        var params: RPC = ["baseInstructions": instructions, "ephemeral": true, "sandbox": "read-only",
                           "approvalPolicy": "never", "cwd": directory.path, "dynamicTools": [tool],
                           "config": ["web_search": "disabled"], "serviceName": "mindsurf"]
        if let model { params["model"] = model }
        let result = try request("thread/start", params, limit)
        if let model, result["model"] as? String != model { throw CodexFailure.unavailable }
        guard let thread = result["thread"] as? RPC, let id = thread["id"] as? String, !id.isEmpty else {
            throw CodexFailure.protocolError
        }
        return id
    }

    func plan(_ payload: LLMRequestPayload, _ limit: CodexDeadline) throws -> ModelPlanResponse {
        let thread = try takeThread(instructions: payload.systemPrompt, limit: limit)
        var items = [RPC]()
        for message in payload.messages {
            items.append(["type": "text", "text": "\(message.role.rawValue): \(message.text)", "text_elements": []])
            if let image = message.resolvedImageBase64() {
                items.append(["type": "image", "url": "data:image/jpeg;base64," + image])
            }
        }
        let effort = payload.reasoningEffort == .lowest ? "low" : (payload.reasoningEffort == .max ? "xhigh" : payload.reasoningEffort.rawValue)
        let response = try request("turn/start", ["threadId": thread, "input": items, "effort": effort], limit)
        guard let turn = response["turn"] as? RPC, let turnID = turn["id"] as? String else {
            throw CodexFailure.protocolError
        }
        while true {
            let event = try receive(limit)
            guard let method = event["method"] as? String, let params = event["params"] as? RPC else { continue }
            if event["id"] != nil {
                guard method == "item/tool/call", params["threadId"] as? String == thread,
                      params["turnId"] as? String == turnID, params["tool"] as? String == "execute_batch",
                      params["namespace"] as? String == nil else { throw CodexFailure.isolation }
                let result = try CodexPolicy.plan(from: params["arguments"])
                // Send the interrupt before releasing the validated proposal.
                // Never answer the dynamic tool call or infer a second turn.
                // Waiting for teardown acknowledgments must not block the HUD.
                sequence += 1
                do {
                    try send(["id": sequence, "method": "turn/interrupt",
                              "params": ["threadId": thread, "turnId": turnID]], limit)
                    retiring = thread
                } catch {
                    // An accepted proposal is never retried after a broken pipe.
                    if process.isRunning { process.terminate() }
                }
                return result
            }
            guard params["threadId"] as? String == thread else { continue }
            if method == "item/started" {
                guard let item = params["item"] as? RPC, let kind = item["type"] as? String,
                      CodexPolicy.allowedItem(kind, tool: item["tool"] as? String) else {
                    throw CodexFailure.isolation
                }
            }
            if method == "turn/completed" || (method == "error" && params["willRetry"] as? Bool != true) {
                throw CodexFailure.failed
            }
        }
    }
}

final class CodexPlanner: JarvisLLMClient, @unchecked Sendable {
    static let shared = CodexPlanner()
    static let terraID = "gpt-6.1-terra"
    static let terra = CodexPlanner(model:terraID)
    static func forLive(_ live: Bool, useTerra: Bool) -> CodexPlanner {
        live && useTerra ? terra : shared
    }
    var displayID: String { model ?? "Codex" }
    // One isolated transport and warm thread per model. No CLI or profile edits.
    private let model: String?
    init(model: String? = nil) { self.model = model }
    private let queue = DispatchQueue(label: "app.mindsurf.mac.codex", qos: .userInitiated)
    // All access is confined to queue, including cancellation teardown.
    private var transport: CodexTransport?

    private func perform<T: Sendable>(_ body: @escaping @Sendable (CodexTransport, CodexDeadline) throws -> T) async throws -> T {
        let limit = CodexDeadline()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async { [self] in
                    do {
                        try limit.check()
                        if transport?.process.isRunning != true {
                            let fresh = try CodexTransport(model:model)
                            try fresh.connect(limit)
                            transport = fresh
                        }
                        guard let transport else { throw CodexFailure.failed }
                        let result = try body(transport, limit)
                        try limit.check()
                        continuation.resume(returning: result)
                        // Never resume the continuation twice. No other work
                        // can touch this transport until both replies drain.
                        do { try transport.finishCleanup() }
                        catch { self.transport = nil }
                    } catch {
                        transport = nil
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: { limit.cancelled.withLock { $0 = true } }
    }

    func availableModels() async throws -> [String] {
        try await perform { try $0.modelIDs($1) }
    }

    func warm(prepareTurn: Bool = false) async throws {
        try await perform { connection, limit in
            if prepareTurn { try connection.prepareThread(limit) }
        }
    }

    func disconnect() { queue.async { [self] in transport = nil } }

    func checkThread() async throws {
        defer { disconnect() }
        try await perform { connection, limit in
            // Local protocol check only. Do not send turn/start, audio or images.
            let start = ContinuousClock.now
            try connection.prepareThread(limit)
            let ready = ContinuousClock.now
            let first = try connection.takeThread(instructions: JarvisPrompts.systemPrompt, limit: limit)
            let taken = ContinuousClock.now
            let second = try connection.takeThread(instructions: "Check local setup only.", limit: limit)
            guard first != second else { throw CodexFailure.isolation }
            print("Codex thread setup \(start.duration(to: ready)), prepared pickup \(ready.duration(to: taken))")
        }
    }

    func executePlan(_ payload: LLMRequestPayload) async throws -> LLMResponseResult {
        let start = ProcessInfo.processInfo.systemUptime
        let plan = try await perform { try $0.plan(payload, $1) }
        try Task.checkCancellation()
        return LLMResponseResult(plan: plan, latencyMs: Int((ProcessInfo.processInfo.systemUptime - start) * 1000),
                                 modelUsed: displayID)
    }

    func executePlanStreaming(_ payload: LLMRequestPayload,
                              onActionReady: @escaping @Sendable (ActionStep) -> Void,
                              onSayDelta: @escaping @Sendable (String) -> Void,
                              onIgnoreKnown: @escaping @Sendable (Bool) -> Void) async throws -> LLMResponseResult {
        let result = try await executePlan(payload)
        onIgnoreKnown(result.plan.ignore)
        if !result.plan.ignore && !result.plan.sleep_listening {
            for action in result.plan.actions { try Task.checkCancellation(); onActionReady(action) }
        }
        return result
    }
}
