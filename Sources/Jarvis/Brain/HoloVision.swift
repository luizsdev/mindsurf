import AppKit
import Combine
import os

/// What Holo is asked to find for a planned step.
enum HoloTarget {
    static let pointerOps: Set<String> = ["click", "double_click", "right_click", "hover"]
    static let maxLength = 160

    static func describe(_ parts: String?...) -> String? {
        for part in parts {
            let flat = (part ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !flat.isEmpty { return String(flat.prefix(maxLength)) }
        }
        return nil
    }

    static func pressed(_ label: String, role: String?, near: String?) -> String {
        var text = label
        if let role = describe(role), !label.lowercased().contains(role.lowercased()) { text += " " + role }
        if let near = describe(near) { text += " next to " + near }
        return String(text.prefix(maxLength))
    }

    /// Added to the planner's instructions while Holo finds the targets.
    static let planningRule = """

    - Finding targets: a separate vision model finds each place on screen from your words, not from your coordinates. For every `click`, `double_click`, `right_click` and `hover` without an element `id`, set `target_text` to a short, specific description of the one thing to hit as it looks on screen: its text or icon, and which one if there are several ("upvote arrow of the post titled Weekly thread"). For every `annotate` item also set `target_text` to the exact visible text, or the same kind of description. Still send x and y as a rough position. One target per item, and never the same description for two different targets.
    - The "Ran:" lines name what you already did. Do not reverse a step that worked (next, then previous) unless the user asked for it.
    - `scroll` without x and y moves the main content of the front window. To move anything else (a sidebar, a list, an open menu), set x and y inside it.
    """

    /// Canonical line-streaming variant of `planningRule` when Holo locates visual targets.
    static let linePlanningRule = """

    - Finding targets: a separate vision model finds each place from your words. For every `click`, `double_click`, `right_click` or `hover` without `@eID`, append a quoted short visual description after `X Y` (e.g. `click 420 310 "upvote arrow of Weekly thread"`). Still include rough `X Y`. One target per line.
    - `scroll down 300 400` scrolls inside a sidebar, list, or open menu at `(300, 400)`.
    """
}

/// Read by the prompt builder off the main thread.
enum HoloMode {
    private static let flag = OSAllocatedUnfairLock(initialState: false)
    static var on: Bool {
        get { flag.withLock { $0 } }
        set { flag.withLock { $0 = newValue } }
    }
}

/// Runs Holo 3.1 0.8B in llama.cpp's server, on this Mac only, and asks it where things are.
@MainActor
final class HoloVision: ObservableObject {
    static let shared = HoloVision()
    enum Phase: Equatable { case off, loading, ready, failed }
    @Published private(set) var phase: Phase = .off { didSet { HoloMode.on = enabled } }
    var enabled: Bool { phase != .off }
    static var bundled: Bool { FileManager.default.isExecutableFile(atPath: server.path) }
    private static var server: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Holo/llama-server") }
    private static var models: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Mindsurf/Holo")
    }

    private var process: Process?
    /// The server lives as long as this pipe is open, so it also ends when Mindsurf crashes.
    private var lifeline: FileHandle?
    private var generation = UUID()
    private var failedStarts = 0
    private var address: URL?
    private var key = ""
    private var picture: Data?
    private var preparing: Task<Void, Never>?
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        c.connectionProxyDictionary = [:]
        return URLSession(configuration: c)
    }()

    func setEnabled(_ enabled: Bool) {
        stop(.off)
        failedStarts = 0
        if enabled { start() }
    }

    private func start() {
        stop(.loading)
        let token = generation
        let model = Self.models.appendingPathComponent("Holo-3.1-0.8B.Q8_0.gguf"), eyes = Self.models.appendingPathComponent("mmproj-f16.gguf")
        guard Self.bundled, [model, eyes].allSatisfy({ FileManager.default.isReadableFile(atPath: $0.path) }),
              let port = Self.freePort() else { failedStarts += 1; stop(.failed); return }
        key = UUID().uuidString + UUID().uuidString
        address = URL(string: "http://127.0.0.1:\(port)")
        let shell = Process(), pipe = Pipe()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        // `cat` returns when the pipe closes, and then the server ends. The shell ends with the server, so a server
        // that stops by itself is noticed at once. Killing the shell itself would leave the server behind.
        shell.arguments = ["-c", #"exec 3<&0; "$@" </dev/null 3<&- & child=$!; { cat <&3 >/dev/null; kill "$child"; } 2>/dev/null & watch=$!; exec 3<&-; wait "$child"; kill "$watch" 2>/dev/null"#, "mindsurf-holo", Self.server.path,
            "-m", model.path, "--mmproj", eyes.path, "-ngl", "99", "-c", "8192", "-b", "4096", "-ub", "2048",
            "--image-min-tokens", "256", "--image-max-tokens", "4096", "-fa", "on", "-np", "1",
            // Without this a second question about the same picture reads the picture again.
            "--ctx-checkpoints", "8", "--checkpoint-min-step", "0", "--cache-ram", "0",
            "--jinja", "--offline", "--no-webui", "--host", "127.0.0.1", "--port", String(port)]
        shell.environment = ["HOME": NSTemporaryDirectory(), "PATH": "/usr/bin:/bin", "TMPDIR": NSTemporaryDirectory(), "LLAMA_API_KEY": key]
        shell.standardInput = pipe
        shell.standardOutput = FileHandle.nullDevice
        shell.standardError = FileHandle.nullDevice
        do { try shell.run() } catch { failedStarts += 1; stop(.failed); return }
        process = shell
        lifeline = pipe.fileHandleForWriting
        Task {
            let give = ProcessInfo.processInfo.systemUptime + 60
            while generation == token, shell.isRunning, ProcessInfo.processInfo.systemUptime < give {
                if await healthy() {
                    // The first question compiles the GPU code. Better now than on the first click.
                    if let blank = Self.blankPicture, await ask("Home", blank) == nil {
                        // A server that dies on its first picture did not start.
                        guard await healthy() else { break }
                    }
                    if generation == token { failedStarts = 0; phase = .ready; AppState.shared.appendLog("Holo vision ready") }
                    return
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
            if generation == token { failedStarts += 1; AppState.shared.appendLog("Holo vision did not start"); stop(.failed) }
        }
    }

    /// Lets the model read a picture before anyone asks about it, while the planner is still thinking.
    func prepare(_ jpeg: Data) {
        guard phase == .ready, picture != jpeg else { return }
        picture = jpeg
        preparing?.cancel()
        preparing = Task { _ = await ask("Home", jpeg, tokens: 1) }
    }

    /// The model's raw answer, or nil when it is unavailable or the caller was cancelled.
    func point(label: String, jpeg: Data) async -> String? {
        // It stopped earlier: this request starts it again instead of failing until someone opens Settings.
        // Twice in a row without starting, it is left alone until Settings or the next launch.
        if phase == .failed, failedStarts < 2 { start() }
        while phase == .loading {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return nil }
        }
        guard phase == .ready, !Task.isCancelled else { return nil }
        if picture != jpeg { preparing?.cancel(); picture = jpeg }
        let token = generation
        if let reply = await ask(label, jpeg) { return reply }
        if !Task.isCancelled, generation == token {
            let alive = await healthy()
            if !alive, generation == token { stop(.failed) }
        }
        return nil
    }

    private func healthy() async -> Bool {
        guard let address else { return false }
        var request = URLRequest(url: address.appendingPathComponent("health"))
        request.timeoutInterval = 2
        guard let (_, response) = try? await session.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    private func ask(_ label: String, _ jpeg: Data, tokens: Int = 40) async -> String? {
        guard let address else { return nil }
        var request = URLRequest(url: address.appendingPathComponent("v1/chat/completions"))
        request.httpMethod = "POST"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = await Task.detached(priority: .userInitiated) { HoloRequest.body(label: label, jpeg: jpeg, tokens: tokens) }.value
        guard let (data, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return HoloRequest.reply(data)
    }

    private func stop(_ final: Phase) {
        generation = UUID()
        preparing?.cancel()
        preparing = nil
        picture = nil
        try? lifeline?.close()
        lifeline = nil
        process = nil
        address = nil
        phase = final
    }

    private static func freePort() -> UInt16? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        return withUnsafeMutablePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) == 0 && getsockname(fd, $0, &size) == 0 }
        } ? UInt16(bigEndian: a.sin_port) : nil
    }

    private static var blankPicture: Data? {
        NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 640, bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false,
                         isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?
            .representation(using: .jpeg, properties: [:])
    }
}

/// Holo's documented localization prompt. The picture comes first, so its reading is reused for every target.
enum HoloRequest {
    private static let schema = #"{"properties": {"x": {"description": "X coordinate as integer in [0, 1000]", "maximum": 1000, "minimum": 0, "title": "X", "type": "integer"}, "y": {"description": "Y coordinate as integer in [0, 1000]", "maximum": 1000, "minimum": 0, "title": "Y", "type": "integer"}}, "required": ["x", "y"], "title": "VisualLocalizerOutput", "type": "object"}"#

    static func body(label: String, jpeg: Data, tokens: Int) -> Data? {
        guard let shape = try? JSONSerialization.jsonObject(with: Data(schema.utf8)) else { return nil }
        let question = "Localize an element on the GUI image according to the provided target and output a click position.\n"
            + " * You must output a valid JSON following the format: \(schema)\n Your target is:\n\(label)"
        return try? JSONSerialization.data(withJSONObject: [
            "temperature": 0, "max_tokens": tokens, "cache_prompt": true, "chat_template_kwargs": ["enable_thinking": false],
            "response_format": ["type": "json_schema", "json_schema": ["name": "o", "schema": shape]],
            "messages": [
                ["role": "user", "content": [["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + jpeg.base64EncodedString()]]]],
                ["role": "user", "content": [["type": "text", "text": question]]]
            ]
        ] as [String: Any])
    }

    static func reply(_ data: Data) -> String? {
        struct Answer: Decodable { struct Choice: Decodable { struct Message: Decodable { let content: String }; let message: Message }; let choices: [Choice] }
        return (try? JSONDecoder().decode(Answer.self, from: data))?.choices.first?.message.content
    }
}
