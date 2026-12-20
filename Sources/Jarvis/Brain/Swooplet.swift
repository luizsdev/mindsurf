import Foundation

/// How much the local Swooplet model may do before the main model is asked.
/// It only proposes. Every proposal runs through the same safety checks and confirmations as any other action.
public enum SwoopletMode: String, CaseIterable, Sendable {
    case off
    /// Only clicks on the destinations `FastNavigation` already trusts, such as Settings or Bookmarks.
    case guarded
    /// Any visible control, plus typing, shortcuts and scrolling.
    case free

    var title: String {
        switch self {
        case .off: "Off"
        case .guarded: "Protected"
        case .free: "Free"
        }
    }

    var detail: String {
        switch self {
        case .off: "Recommended. Built-in shortcuts run first. Your main model handles the rest."
        case .guarded: "Opens familiar places on screen, like Settings or Bookmarks. Everything else goes to your main model."
        case .free: "Can also click any control, type, scroll and use shortcuts. It guesses wrong at times. Confirmations still apply."
        }
    }
}

/// The text format Swooplet was trained on, and the checks between its answer and a real action.
enum Swooplet {
    struct Control: Sendable {
        let number: Int
        let node: AXNodeSnapshot
        let kind: String
        let label: String
    }

    private static let verbs: Set<String> = [
        "activate", "bring", "check", "choose", "clear", "click", "close", "copy", "cut", "deselect", "disable",
        "double", "enable", "enter", "find", "focus", "go", "hide", "hit", "jump", "move", "open", "paste", "pick",
        "press", "pull", "redo", "refresh", "reload", "right", "save", "scroll", "select", "set", "show", "switch",
        "take", "tap", "toggle", "turn", "type", "uncheck", "undo", "zoom"
    ]

    /// Direct, short English commands only. In testing the model clicked "Close Tab" for "Don't close the tab",
    /// so negations, questions, corrections and hypotheticals always go to the main model.
    static func accepts(_ command: String) -> Bool {
        guard command.utf8.count <= 160, !command.contains(where: \.isNewline),
              !LiveSpeech.hasNegation(command), LiveSpeech.intent(command) == .other,
              !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(command) else { return false }
        let words = LiveSpeech.request(command).split(separator: " ").map(String.init)
        guard let first = words.first, verbs.contains(first), words.count <= 18 else { return false }
        if words.count == 1 { return ["undo", "redo", "copy", "paste", "cut", "save", "refresh", "reload"].contains(first) }
        // "Show me how to…" and "find out why…" want an answer, not a click.
        return !words.contains { ["how", "why", "what", "whether", "if", "unless", "until", "when"].contains($0) }
    }

    static func controls(_ nodes: [AXNodeSnapshot], window: CGRect, limit: Int = 60) -> [Control] {
        var result: [Control] = []
        for node in nodes where node.isEnabled != false && node.w > 2 && node.h > 2 && window.contains(node.center) {
            let kind: String
            switch TargetResolver.normalizedRole(node.role) {
            case "button", "toolbarbutton", "link", "radiobutton", "disclosuretriangle", "tabbutton", "tab", "segment": kind = "button"
            case "popupbutton", "menubutton", "menuitem", "menubaritem": kind = "menu"
            case "textfield", "textarea", "searchfield", "combobox": kind = "field"
            case "checkbox", "switch": kind = "checkbox"
            case "slider": kind = "slider"
            default: continue
            }
            var label = clean(node.title)
            guard !label.isEmpty else { continue }
            if kind == "checkbox", let on = isOn(node) { label += on ? " on" : " off" }
            if kind == "slider", let value = node.value { label += " " + clean(value) }
            result.append(Control(number: result.count + 1, node: node, kind: kind, label: label))
            if result.count == limit { break }
        }
        return result
    }

    /// Labels come from web pages, so they must not be able to end a line or imitate the chat format.
    private static func clean(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "<|", with: " ").replacingOccurrences(of: "|>", with: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(PrivacyRedactor.redactText(flat).prefix(60))
    }

    private static func isOn(_ node: AXNodeSnapshot) -> Bool? {
        switch node.value?.lowercased() {
        case "1", "true", "on": return true
        case "0", "false", "off": return false
        default: return nil
        }
    }

    /// Everything before the command. Sent early, so the answer itself needs only the new words.
    static func prefix(_ controls: [Control]) -> String {
        let list = controls.map { String(format: "%03d ", $0.number) + $0.kind + " " + $0.label }.joined(separator: "\n")
        return "<|im_start|>system\nYou control the computer. Answer only with actions.<|im_end|>\n<|im_start|>user\nOn screen:\n"
            + list + "\n\nThe person said:"
    }

    static func prompt(_ command: String, _ controls: [Control]) -> String {
        prefix(controls) + " " + command.replacingOccurrences(of: "<|", with: " ").replacingOccurrences(of: "|>", with: " ")
            + "<|im_end|>\n<|im_start|>assistant\n<think></think>"
    }

    /// Nil hands the request to the main model. A reply is used whole or not at all.
    static func actions(_ reply: String, command: String, controls: [Control], mode: SwoopletMode) -> [ActionStep]? {
        let lines = reply.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard mode != .off, !lines.isEmpty, lines.count <= (mode == .free ? 3 : 1) else { return nil }
        var steps: [ActionStep] = []
        for line in lines {
            guard let next = step(line, command: command, controls: controls, mode: mode) else { return nil }
            steps += next
        }
        return steps
    }

    private static func step(_ line: String, command: String, controls: [Control], mode: SwoopletMode) -> [ActionStep]? {
        let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        let verb = parts[0], rest = parts[1]

        // A number must name one listed control. Two controls that look the same need someone who can see them.
        func control(_ text: String) -> Control? {
            guard text.count == 3, let number = Int(text), let hit = controls.first(where: { $0.number == number }),
                  controls.filter({ $0.kind == hit.kind && $0.label == hit.label }).count == 1 else { return nil }
            return hit
        }

        if let op = ["click": "click", "double": "double_click", "right": "right_click"][verb] {
            guard let hit = control(rest) else { return nil }
            if mode == .guarded {
                guard verb != "double", ["button", "menu"].contains(hit.kind),
                      FastNavigation.destinations.contains(FastNavigation.label(hit.node.title)) else { return nil }
            }
            return [ActionStep(op: op, id: hit.node.id, label: hit.node.title)]
        }
        guard mode == .free else { return nil }

        switch verb {
        case "type":
            // Only words the person said. Anything composed belongs to the main model.
            let wanted = LiveSpeech.words(rest).joined(separator: " ")
            guard !wanted.isEmpty,
                  (" " + LiveSpeech.words(command).joined(separator: " ") + " ").contains(" " + wanted + " ") else { return nil }
            return [ActionStep(op: "type_text", text: rest)]
        case "key":
            return key(rest, command: command)
        case "scroll":
            let words = rest.split(separator: " ").map(String.init)
            if words == ["top"] { return [ActionStep(op: "hotkey", keys: ["cmd", "up"])] }
            if words == ["bottom"] { return [ActionStep(op: "hotkey", keys: ["cmd", "down"])] }
            guard let way = words.first, words.count <= 2,
                  let amount = words.count == 2 ? Int(words[1]) : 5, (1...30).contains(amount) else { return nil }
            switch way {
            case "down": return [ActionStep(op: "scroll", dy: -amount)]
            case "up": return [ActionStep(op: "scroll", dy: amount)]
            case "right": return [ActionStep(op: "scroll", dx: -amount)]
            case "left": return [ActionStep(op: "scroll", dx: amount)]
            default: return nil
            }
        case "set":
            let words = rest.split(separator: " ", maxSplits: 1).map(String.init)
            guard words.count == 2, let hit = control(words[0]) else { return nil }
            if hit.kind == "checkbox" {
                guard ["on", "off"].contains(words[1]), let now = isOn(hit.node), now != (words[1] == "on") else { return nil }
                return [ActionStep(op: "click", id: hit.node.id, label: hit.node.title)]
            }
            guard hit.kind == "field" || (hit.kind == "slider" && Double(words[1]) != nil) else { return nil }
            return [ActionStep(op: "ax_set_value", id: hit.node.id, text: words[1], label: hit.node.title)]
        default:
            // look, wait, tell, write, next, show, drag, cell and window need more than one blind step.
            return nil
        }
    }

    private static func key(_ text: String, command: String) -> [ActionStep]? {
        let named: [String: [String]] = [
            "save": ["cmd", "s"], "copy": ["cmd", "c"], "paste": ["cmd", "v"], "cut": ["cmd", "x"],
            "undo": ["cmd", "z"], "redo": ["cmd", "shift", "z"], "find": ["cmd", "f"], "new": ["cmd", "n"],
            "open": ["cmd", "o"], "print": ["cmd", "p"], "close": ["cmd", "w"], "refresh": ["cmd", "r"],
            "reload": ["cmd", "r"], "bold": ["cmd", "b"], "italic": ["cmd", "i"]
        ]
        let words = text.lowercased().split(separator: " ").map(String.init)
        guard let name = words.first, words.count <= 2,
              let count = words.count == 2 ? Int(words[1]) : 1, (1...10).contains(count) else { return nil }
        let one: ActionStep
        if let chord = named[name] {
            guard count == 1 || name == "undo" || name == "redo" else { return nil }
            one = ActionStep(op: "hotkey", keys: chord)
        } else {
            let chord = name.split(separator: "+").map(String.init)
            guard let main = chord.last, InputInjector.keyCode(for: main) != nil,
                  chord.dropLast().allSatisfy({ ["cmd", "shift", "alt", "option", "ctrl"].contains($0) }) else { return nil }
            // The model learned Ctrl shortcuts from other systems. On a Mac they mean something else.
            if chord.contains("ctrl"), !LiveSpeech.words(command).contains(where: { $0 == "control" || $0 == "ctrl" }) { return nil }
            one = chord.count == 1 ? ActionStep(op: "key", key: main) : ActionStep(op: "hotkey", keys: chord)
        }
        return Array(repeating: one, count: count)
    }
}

/// Runs the model with llama.cpp on this Mac. The server listens on 127.0.0.1 with a random key and stays offline.
@MainActor
final class SwoopletEngine: ObservableObject {
    static let shared = SwoopletEngine()

    enum Status: Equatable {
        case off, missing, starting, ready, failed
    }

    enum ModelKind: Equatable {
        case qwenVL4B, qwen4B, swooplet2B

        var isRouterDSL: Bool { self == .qwenVL4B || self == .qwen4B }
        var hasVision: Bool { self == .qwenVL4B }
    }

    @Published private(set) var status = Status.off
    @Published private(set) var activeModelKind: ModelKind = .swooplet2B
    private var lifeline: Pipe?
    private var startup: Task<Void, Never>?
    private var base = URL(string: "http://127.0.0.1")!
    private var secret = ""
    private var primed = ""
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    private static let qwenVL4BFile = "Qwen3-VL-4B-Instruct-Q4_K_M.gguf"
    private static let qwenVL4BMMProjFile = "mmproj-F16.gguf"
    private static let qwen4BFile = "Qwen3-4B-Instruct-2507-Q4_K_M.gguf"
    private static let modelFile = "Swooplet-Omni-2B.Q4_K_M.gguf"
    private static let serverFile = "llama-b13368/llama-server"

    static func resolvedModel(in folder: URL) -> (file: String, kind: ModelKind, mmproj: String?)? {
        let files = FileManager.default
        if files.fileExists(atPath: folder.appendingPathComponent(qwenVL4BFile).path),
           files.fileExists(atPath: folder.appendingPathComponent(qwenVL4BMMProjFile).path) {
            return (qwenVL4BFile, .qwenVL4B, qwenVL4BMMProjFile)
        }
        if files.fileExists(atPath: folder.appendingPathComponent(qwen4BFile).path) {
            return (qwen4BFile, .qwen4B, nil)
        }
        if files.fileExists(atPath: folder.appendingPathComponent(modelFile).path) {
            return (modelFile, .swooplet2B, nil)
        }
        return nil
    }

    static var hasLocalFastModel: Bool { folder() != nil }

    /// The app's own data folder first, then the project's lab folder next to a development build.
    static func folder() -> URL? {
        let files = FileManager.default
        let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Mindsurf/Swooplet")
        let lab = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("swooplet-lab")
        return [support, lab].compactMap { $0 }.first {
            resolvedModel(in: $0) != nil
                && files.isExecutableFile(atPath: $0.appendingPathComponent(serverFile).path)
        }
    }

    func apply(_ mode: SwoopletMode) {
        if mode == .off { stop(); return }
        // Protected and Free share one running model, so changing between them is immediate.
        if status == .starting || status == .ready { return }
        guard let folder = Self.folder() else { status = .missing; return }
        start(in: folder)
    }

    func start(in folder: URL) {
        stop()
        guard let resolved = Self.resolvedModel(in: folder) else { status = .missing; return }
        guard let port = Self.freePort() else { status = .failed; return }
        activeModelKind = resolved.kind
        secret = UUID().uuidString + UUID().uuidString
        base = URL(string: "http://127.0.0.1:\(port)")!
        let process = Process()
        let pipe = Pipe()
        // The shell ends the server when the pipe closes, which also happens if Mindsurf crashes.
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        var serverArgs = ["-c", "\"$0\" \"$@\" </dev/null & s=$!; cat >/dev/null; kill $s",
                          folder.appendingPathComponent(Self.serverFile).path,
                          "--host", "127.0.0.1", "--port", String(port), "--offline", "--no-webui",
                          "-m", resolved.file, "-c", "4096", "-np", "1", "-ngl", "99",
                          "-b", "1024", "-ub", "1024", "--cache-ram", "0"]
        if let mmproj = resolved.mmproj {
            serverArgs += ["--mmproj", mmproj, "--image-max-tokens", "768"]
        }
        process.arguments = serverArgs
        process.currentDirectoryURL = folder
        process.environment = ["PATH": "/usr/bin:/bin", "HOME": NSTemporaryDirectory(), "LLAMA_API_KEY": secret]
        process.standardInput = pipe
        // Its log would contain commands and screen labels.
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { status = .failed; return }
        lifeline = pipe
        status = .starting
        startup = Task { [weak self] in
            let deadline = Date().addingTimeInterval(60)
            while !Task.isCancelled, Date() < deadline {
                if let self, await self.isHealthy() {
                    let warmPrompt = resolved.kind.isRouterDSL ? LocalRouter.systemPrefix : Swooplet.prefix([])
                    _ = await self.complete(warmPrompt, tokens: 0, timeout: 15)
                    if !Task.isCancelled { self.status = .ready }
                    return
                }
                try? await Task.sleep(for: .milliseconds(150))
            }
            if let self, !Task.isCancelled {
                self.stop()
                self.status = .failed
            }
        }
    }

    func stop() {
        startup?.cancel()
        startup = nil
        try? lifeline?.fileHandleForWriting.close()
        lifeline = nil
        primed = ""
        status = .off
    }

    /// Reads the visible controls ahead of the command. No action follows from it.
    func prime(_ controls: [Swooplet.Control]) {
        guard activeModelKind == .swooplet2B else { return }
        let prefix = Swooplet.prefix(controls)
        guard status == .ready, !controls.isEmpty, prefix != primed else { return }
        primed = prefix
        Task { _ = await complete(prefix, tokens: 0, timeout: 3) }
    }

    func proposeLocalRouter(command: String, app: String, controls: [Swooplet.Control]) async -> String? {
        guard status == .ready, activeModelKind.isRouterDSL else { return nil }
        let reply = await complete(
            LocalRouter.prompt(command: command, app: app, controls: controls),
            tokens: 48,
            timeout: 2.0,
            stop: ["<|im_end|>"]
        )
        if reply == nil, !Task.isCancelled {
            let alive = await isHealthy()
            if !alive, status == .ready { status = .failed }
        }
        return reply
    }

    /// Single-shot local vision lookup against `/v1/chat/completions` on Qwen3-VL-4B (`mmproj`).
    func proposeLocalVision(command: String, jpegData: Data) async -> String? {
        guard status == .ready, activeModelKind.hasVision, !jpegData.isEmpty else { return nil }
        let b64 = jpegData.base64EncodedString()
        let payload: [String: Any] = [
            "messages": [
                ["role": "system", "content": LocalRouter.visionSystemPrompt],
                ["role": "user", "content": [
                    ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(b64)"]],
                    ["type": "text", "text": command]
                ]]
            ],
            "temperature": 0.0,
            "max_tokens": 64
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        var request = URLRequest(url: base.appendingPathComponent("v1/chat/completions"), timeoutInterval: 4.5)
        request.httpMethod = "POST"
        request.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            return nil
        }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func propose(_ command: String, controls: [Swooplet.Control]) async -> String? {
        guard status == .ready else { return nil }
        // Past this, asking the main model is the better use of the wait.
        let reply = await complete(Swooplet.prompt(command, controls), tokens: 64, timeout: 1.5)
        if reply == nil, !Task.isCancelled {
            let alive = await isHealthy()
            if !alive, status == .ready { status = .failed }
        }
        return reply
    }

    private func isHealthy() async -> Bool {
        var request = URLRequest(url: base.appendingPathComponent("health"), timeoutInterval: 1)
        request.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization")
        guard let (_, response) = try? await session.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    private func complete(_ prompt: String, tokens: Int, timeout: TimeInterval, stop: [String] = []) async -> String? {
        struct Body: Encodable {
            let prompt: String
            let n_predict: Int
            var temperature = 0.0
            var cache_prompt = true
            let stop: [String]?
        }
        struct Reply: Decodable { let content: String }
        var request = URLRequest(url: base.appendingPathComponent("completion"), timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(Body(prompt: prompt, n_predict: tokens, stop: stop.isEmpty ? nil : stop))
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return (try? JSONDecoder().decode(Reply.self, from: data))?.content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func freePort() -> UInt16? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, size) == 0 && getsockname(fd, $0, &size) == 0
            }
        }
        return bound ? UInt16(bigEndian: address.sin_port) : nil
    }
}
