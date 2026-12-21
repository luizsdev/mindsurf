import Foundation

/// Nosedive-style 1-line local fast router (`stepupgaming/nosedive`, MIT).
/// Runs against the local Metal `llama-server` with a fixed KV-cached prefix and zero screenshots.
/// Every action proposal is strictly validated before execution; doubt or vision always escalates to the main model.
public enum LocalRouter {
    public enum WindowTile: String, Equatable, Sendable {
        case left, right, maximize, minimize
    }

    enum Outcome {
        case steps([ActionStep])
        case say(String)
        case window(WindowTile)
        case escalate
    }

    private static let bareAmbiguous: Set<String> = [
        "wait", "stop", "cancel", "no", "yes", "ok", "okay", "uh", "um", "sim", "não", "nao", "para", "espera"
    ]

    private static let correctionCues: [String] = [
        "no, ", "no ", "wait", "actually", "sorry", "i mean",
        "não, ", "nao, ", "espera", "na verdade", "quer dizer", "desculpa"
    ]

    static func accepts(_ command: String) -> Bool {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 200,
              !trimmed.contains(where: \.isNewline),
              !ScreenshotPolicy.commandWantsVision(trimmed),
              !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(trimmed) else {
            return false
        }
        let req = LiveSpeech.request(trimmed)
        if req.isEmpty || bareAmbiguous.contains(req) { return false }
        let words = req.split(separator: " ")
        if words.count > 12 {
            let openers: Set<String> = [
                "open", "close", "quit", "hide", "show", "go", "switch", "click", "press", "tap", "type",
                "search", "find", "scroll", "move", "put", "maximize", "minimize", "turn", "set", "play", "pause",
                "abre", "abrir", "fecha", "fechar", "esconde", "mostra", "vai", "ir", "muda", "clica", "clicar",
                "digita", "pesquisa", "busca", "rola", "coloca", "maximiza", "minimiza", "what", "quanto", "qual"
            ]
            guard let first = words.first.map(String.init), openers.contains(first) else { return false }
        }
        return true
    }

    /// Fixed system prompt + few-shot examples kept identical across turns for `llama-server` KV prefix caching.
    static let systemPrefix = """
    <|im_start|>system
    You route voice commands on macOS. Reply ONLY with 1 to 3 action lines (no explanation, no markdown, no quotes):
    open <app>
    web <domain_or_url>
    search <query>
    click <001..060 or exact visible label>
    type <text>
    key <save|copy|paste|cut|undo|redo|find|new|close|refresh|back|forward|return|escape|tab|space|up|down|left|right|cmd+key>
    scroll <up|down|left|right|top|bottom> [1..20]
    window <left|right|max|min>
    say <short answer <= 18 words>
    look
    none

    Rules:
    - Use "click" ONLY for a control listed under Controls.
    - Use "look" when you need to see the screen, read content, compare items, find an unlisted button, or do a multi-step task.
    - Use "say" only for simple math or sure general facts, in the user's language.
    - After a self-correction ("no", "wait", "actually", "não", "espera", "na verdade"), output only the final choice.
    - Use "none" for background chatter, incomplete thoughts, negated commands, or sending/deleting/buying/paying.

    Examples:
    User: Open Word, no, Excel.
    Excel -> open Excel
    User: I need to do some sums.
    open Calculator
    User: Go to Wikipedia.
    web wikipedia.org
    User: Search flights to Lisbon.
    search flights to Lisbon
    User: Coloca essa janela na esquerda.
    window left
    User: Quanto é 15% de 89?
    say 13,35
    User: Clica no botão verde.
    look
    User: Don't close the tab.
    none
    User: Send Ann the photos.
    none
    User: Click Settings.
    click 004<|im_end|>
    """.replacingOccurrences(of: "Excel -> open Excel", with: "open Excel") + "\n"

    private static func sanitize(_ text: String, maxChars: Int) -> String {
        let cleaned = text.replacingOccurrences(of: "<|", with: " ")
            .replacingOccurrences(of: "|>", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        return String(PrivacyRedactor.redactText(cleaned).prefix(maxChars))
    }

    static func prompt(command: String, app: String, controls: [Swooplet.Control]) -> String {
        let safeApp = sanitize(app, maxChars: 60)
        let safeCmd = sanitize(command, maxChars: 200)
        let limited = controls.prefix(20)
        let list = limited.isEmpty
            ? "none"
            : limited.map { String(format: "%03d ", $0.number) + $0.kind + " " + $0.label }.joined(separator: "\n")
        return systemPrefix
            + "<|im_start|>user\nApp: \(safeApp)\nControls:\n\(list)\nUser: \(safeCmd)<|im_end|>\n<|im_start|>assistant\n"
    }

    private static func normalize(_ text: String) -> String {
        let trim = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        return text.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: trim) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Resolves a control number or label (exact -> unique substring -> unique fuzzy Levenshtein <= 2).
    static func matchControl(_ query: String, in controls: [Swooplet.Control]) -> Swooplet.Control? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.count <= 3, trimmed.allSatisfy(\.isNumber), let num = Int(trimmed) {
            guard let hit = controls.first(where: { $0.number == num }),
                  controls.filter({ $0.kind == hit.kind && $0.label == hit.label }).count == 1 else {
                return nil
            }
            return hit
        }

        let target = normalize(trimmed)
        guard !target.isEmpty else { return nil }

        let exact = controls.filter { normalize($0.node.title) == target || normalize($0.label) == target }
        if exact.count == 1 { return exact[0] }
        if exact.count > 1 { return nil }

        if target.count >= 4 {
            let sub = controls.filter {
                let norm = normalize($0.node.title)
                return norm.contains(target) || (norm.count >= 4 && target.contains(norm))
            }
            if sub.count == 1 { return sub[0] }
            if sub.count > 1 { return nil }
        }

        guard target.count >= 5 else { return nil }
        var scored: [(control: Swooplet.Control, dist: Int)] = []
        for control in controls {
            let label = normalize(control.node.title)
            guard label.count >= 5 else { continue }
            let d = levenshtein(target, label)
            if d <= 3 { scored.append((control, d)) }
        }
        guard let best = scored.min(by: { $0.dist < $1.dist }), best.dist <= 2 else { return nil }
        let nearTies = scored.filter { $0.dist <= best.dist + 1 }
        return nearTies.count == 1 ? best.control : nil
    }

    private static func levenshtein(_ a: String, _ b: String) -> Int {
        let lhs = Array(a), rhs = Array(b)
        if lhs.isEmpty { return rhs.count }
        if rhs.isEmpty { return lhs.count }
        if abs(lhs.count - rhs.count) > 3 { return 99 }
        var prev = Array(0...rhs.count)
        var curr = [Int](repeating: 0, count: rhs.count + 1)
        for i in 1...lhs.count {
            curr[0] = i
            for j in 1...rhs.count {
                let cost = lhs[i - 1] == rhs[j - 1] ? 0 : 1
                curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
            }
            swap(&prev, &curr)
        }
        return prev[rhs.count]
    }

    private static func hasSelfCorrection(_ command: String) -> Bool {
        let low = command.lowercased().replacingOccurrences(of: "’", with: "'")
        for cue in correctionCues {
            if let range = low.range(of: cue), !low[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)).isEmpty {
                return true
            }
        }
        return false
    }

    private static func stripThink(_ text: String) -> String {
        guard let start = text.range(of: "<think>"),
              let end = text.range(of: "</think>", range: start.upperBound..<text.endIndex) else {
            return text
        }
        var copy = text
        copy.removeSubrange(start.lowerBound..<end.upperBound)
        return copy
    }

    static func parse(_ reply: String, command: String, controls: [Swooplet.Control]) -> Outcome {
        let cleaned = stripThink(reply)
        let lines = cleaned
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard (1...3).contains(lines.count) else { return .escalate }

        if lines.contains(where: { ["look", "none"].contains($0.lowercased()) }) {
            return .escalate
        }

        if LiveSpeech.hasNegation(command) && !hasSelfCorrection(command) {
            return .escalate
        }

        if lines.count == 1 {
            let line = lines[0]
            let low = line.lowercased()
            if low.hasPrefix("say ") {
                let answer = String(line.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !answer.isEmpty, answer.count <= 220 else { return .escalate }
                return .say(answer)
            }
            switch low {
            case "window left": return .window(.left)
            case "window right": return .window(.right)
            case "window max", "window maximize": return .window(.maximize)
            case "window min", "window minimize": return .window(.minimize)
            default: break
            }
        }

        var steps: [ActionStep] = []
        for line in lines {
            guard let parsed = parseStep(line, command: command, controls: controls) else {
                return .escalate
            }
            steps.append(parsed)
        }
        return steps.isEmpty ? .escalate : .steps(steps)
    }

    private static func parseStep(_ line: String, command: String, controls: [Swooplet.Control]) -> ActionStep? {
        let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        let verb = parts[0].lowercased()
        let rest = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rest.isEmpty else { return nil }

        switch verb {
        case "open":
            guard rest.count <= 64 else { return nil }
            return ActionStep(op: "open_app", target: rest)
        case "web":
            let address = rest.contains("://") ? rest : "https://" + rest
            guard let url = URL(string: address),
                  let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  let host = url.host, host.contains("."), url.user == nil else {
                return nil
            }
            return ActionStep(op: "open_url", url: url.absoluteString)
        case "search":
            guard rest.count <= 120,
                  let encoded = rest.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                  !encoded.isEmpty else {
                return nil
            }
            return ActionStep(op: "open_url", url: "https://www.google.com/search?q=\(encoded)")
        case "click":
            guard let hit = matchControl(rest, in: controls) else { return nil }
            return ActionStep(op: "click", id: hit.node.id, label: hit.node.title)
        case "type":
            let wanted = LiveSpeech.words(rest)
            let cmdWords = Set(LiveSpeech.words(command))
            guard !wanted.isEmpty, wanted.allSatisfy({ cmdWords.contains($0) }) else { return nil }
            return ActionStep(op: "type_text", text: rest)
        case "key":
            return parseKey(rest, command: command)
        case "scroll":
            let tokens = rest.lowercased().split(separator: " ").map(String.init)
            guard let dir = tokens.first, tokens.count <= 2 else { return nil }
            if dir == "top" { return ActionStep(op: "hotkey", keys: ["cmd", "up"]) }
            if dir == "bottom" { return ActionStep(op: "hotkey", keys: ["cmd", "down"]) }
            let amount = tokens.count == 2 ? Int(tokens[1]) : 6
            guard let amount, (1...20).contains(amount) else { return nil }
            switch dir {
            case "down": return ActionStep(op: "scroll", dy: -amount)
            case "up": return ActionStep(op: "scroll", dy: amount)
            case "right": return ActionStep(op: "scroll", dx: -amount)
            case "left": return ActionStep(op: "scroll", dx: amount)
            default: return nil
            }
        default:
            return nil
        }
    }

    private static func parseKey(_ spec: String, command: String) -> ActionStep? {
        let named: [String: [String]] = [
            "save": ["cmd", "s"], "copy": ["cmd", "c"], "paste": ["cmd", "v"], "cut": ["cmd", "x"],
            "undo": ["cmd", "z"], "redo": ["cmd", "shift", "z"], "find": ["cmd", "f"], "new": ["cmd", "n"],
            "close": ["cmd", "w"], "refresh": ["cmd", "r"], "reload": ["cmd", "r"],
            "back": ["cmd", "["], "forward": ["cmd", "]"], "bold": ["cmd", "b"], "italic": ["cmd", "i"]
        ]
        let lower = spec.lowercased().trimmingCharacters(in: .whitespaces)
        if let chord = named[lower] {
            return ActionStep(op: "hotkey", keys: chord)
        }
        let cmdTokens = Set(LiveSpeech.words(command))
        let plainAllowed: Set<String> = [
            "return", "enter", "escape", "tab", "space", "up", "down", "left", "right", "delete", "backspace"
        ]
        if plainAllowed.contains(lower) {
            if lower == "return" || lower == "enter" {
                let askedEnter = !cmdTokens.isDisjoint(with: ["enter", "return"])
                guard askedEnter else { return nil }
            }
            return ActionStep(op: "key", key: lower)
        }
        let chord = lower.split(separator: "+").map(String.init)
        guard chord.count >= 2, let main = chord.last, InputInjector.keyCode(for: main) != nil,
              chord.dropLast().allSatisfy({ ["cmd", "shift", "alt", "option", "ctrl"].contains($0) }) else {
            return nil
        }
        if chord.contains("ctrl"), cmdTokens.isDisjoint(with: ["control", "ctrl"]) { return nil }
        if (main == "return" || main == "enter"), cmdTokens.isDisjoint(with: ["enter", "return"]) { return nil }
        return ActionStep(op: "hotkey", keys: chord)
    }

    // MARK: - Local Vision (Nosedive `LOOK` DSL for Qwen3-VL-4B)

    enum VisionOutcome {
        /// Coordinates in normalized `0...1000` space relative to the attached screenshot.
        case click(CGPoint)
        /// Bounding box in normalized `0...1000` space plus a short label.
        case circle(rect: CGRect, label: String)
        case say(String)
        case escalate
    }

    static let visionSystemPrompt = """
    You help with what is on the user's screen. Coordinates are 0 to 1000 (x across, y down).
    Reply with ONLY ONE line (no explanation, no markdown, no quotes):
    click <x> <y>
    circle <left> <top> <right> <bottom> <short label>
    say <short answer <= 20 words in the user's language>
    escalate

    Rules:
    - Use "click" ONLY when asked to click, press, tap or open a visible target. Never click for a question.
    - Use "circle" when asked to circle, box, highlight, point to or show where something is.
    - Use "say" when asked to read, describe or answer a simple question about what is visible.
    - Use "escalate" if unsure, if the target is not clearly visible, if multiple steps are needed, or for sending/deleting/buying/paying.
    """

    private static let riskyVisionWords: Set<String> = [
        "send", "delete", "remove", "buy", "purchase", "pay", "transfer", "checkout", "submit", "post",
        "enviar", "apagar", "deletar", "excluir", "comprar", "pagar", "transferir", "postar"
    ]

    static func acceptsVision(_ command: String) -> Bool {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 180,
              !trimmed.contains(where: \.isNewline),
              !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(trimmed) else {
            return false
        }
        let tokens = Set(LiveSpeech.words(trimmed))
        return tokens.isDisjoint(with: riskyVisionWords)
    }

    static func parseVision(_ reply: String, command: String) -> VisionOutcome {
        let cleaned = stripThink(reply)
        let lines = cleaned
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let line = lines.first, lines.count == 1 else { return .escalate }

        let low = line.lowercased()
        if ["escalate", "none", "look"].contains(low) { return .escalate }
        if LiveSpeech.hasNegation(command) && !hasSelfCorrection(command) { return .escalate }

        let parts = line.split(separator: " ", maxSplits: 5).map(String.init)
        guard let verb = parts.first?.lowercased() else { return .escalate }

        switch verb {
        case "click":
            let isQuestion = LiveSpeech.intent(command).wantsAnswer
                || command.contains("?")
                || ["what", "what's", "whats", "which", "who", "where", "when", "why", "how",
                    "o", "qual", "quais", "onde", "quando", "porque", "como"]
                    .contains(LiveSpeech.words(command).first ?? "")
            guard parts.count == 3,
                  !isQuestion,
                  let x = Double(parts[1]), let y = Double(parts[2]),
                  x.isFinite, y.isFinite, (0...1000).contains(x), (0...1000).contains(y) else {
                return .escalate
            }
            return .click(CGPoint(x: x, y: y))

        case "circle":
            guard parts.count >= 5,
                  let x1 = Double(parts[1]), let y1 = Double(parts[2]),
                  let x2 = Double(parts[3]), let y2 = Double(parts[4]),
                  x1.isFinite, y1.isFinite, x2.isFinite, y2.isFinite,
                  (0...1000).contains(x1), (0...1000).contains(y1),
                  (0...1000).contains(x2), (0...1000).contains(y2),
                  x2 > x1, y2 > y1 else {
                return .escalate
            }
            let label = parts.count >= 6 ? String(PrivacyRedactor.redactText(parts[5]).prefix(40)) : ""
            return .circle(rect: CGRect(x: x1, y: y1, width: x2 - x1, height: y2 - y1), label: label)

        case "say":
            let text = String(line.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.count <= 220 else { return .escalate }
            return .say(text)

        default:
            return .escalate
        }
    }
}
