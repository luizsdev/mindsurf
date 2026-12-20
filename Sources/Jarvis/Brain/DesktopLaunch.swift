import Foundation

/// A complete request for Claude Desktop. Never infer this from screen text, a
/// partial utterance, a file path, or a substring of a longer task.
enum DesktopLaunch: String, Sendable {
    case claude = "Claude"
    case code = "Claude Code"

    static let bundleID = "com.anthropic.claudefordesktop"
    var destination: URL? {
        switch self {
        case .claude: nil
        case .code: URL(string: "claude://code/new")
        }
    }

    // Only speech may use the observed homophones. Keep typed commands,
    // dictation and saved shortcut steps literal.
    private static let request = try! NSRegularExpression(
        pattern: #"^(?:(?:hi|hey|hello|okay|ok)[ ,.!]+)?(?:(?:can|could|would) you )?(?:please )?(?:open(?: up)?|launch|start|bring up|pull up|switch to) (claude(?: desktop| ?code)?|the claude(?: desktop| code)?|cloud code|clawed code|file code|(?:claw|clog|clock|cloud|clawed) desk ?top)(?: app)?(?:,? please)?[.!?]*$"#,
        options: [.caseInsensitive]
    )

    static func parse(_ input: String, speech: Bool = false) -> Self? {
        guard input.utf8.count <= 128, !input.contains(where: \.isNewline) else { return nil }
        let text = input.trimmingCharacters(in: .whitespaces)
        guard let match = request.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        let name = text[range].lowercased()
        switch name {
        case "cloud code", "clawed code", "file code": return speech ? .code : nil
        case let variant where variant.hasSuffix("top") && !variant.contains("claude"):
            return speech ? .claude : nil
        default: return name.hasSuffix("code") ? .code : .claude
        }
    }

    static func voiceCommand(_ text: String) -> String {
        guard let app = parse(text, speech: true) else { return text }
        return "open \(app.rawValue)"
    }
}
