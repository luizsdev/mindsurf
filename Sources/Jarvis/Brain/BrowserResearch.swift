import Foundation

/// Only the user's committed words can take the first-navigation shortcut.
/// Screen text and prior answers never become a public search query here.
enum BrowserResearch {
    enum Page: Equatable {
        case usage, limits, results(URL)

        var url: URL {
            switch self {
            case .usage: return URL(string: "https://chatgpt.com/codex/settings/usage")!
            case .limits: return URL(string: "https://help.openai.com/en/articles/11369540-using-codex-with-your-chatgpt-plan")!
            case .results(let url): return url
            }
        }

        var instruction: String {
            switch self {
            case .usage: return "Codex usage dashboard. Read the visible limits and reset times. If signed out, say so. Never infer personal usage from public plan rules."
            case .limits: return "Official Codex plan help. Read the relevant section. Distinguish general rules from the user's actual remaining usage."
            case .results: return "Search results. Read these results and open a relevant source if needed. Do not repeat the search."
            }
        }
    }

    static func visibleTool(_ op: String, background: Bool) -> Bool {
        !background && (op == "web_search" || op == "fetch_url")
    }

    static func needsMenu(_ op: String, request: String) -> Bool {
        guard op == "right_click" else { return false }
        let words = LiveSpeech.words(request)
        return words.contains("hide") || words.contains("dismiss")
    }

    /// Live: only a step that names its choice may follow a right-click unseen. Guessed coordinates may not.
    static func waitsForMenu(_ op: String, next: String?, live: Bool) -> Bool {
        live && op == "right_click" && next != nil && next != "press"
    }

    static func needsObservation(_ op: String, background: Bool, request: String) -> Bool {
        visibleTool(op, background: background) || needsMenu(op, request: request)
    }

    static func googleURL(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 240, !text.contains(where: \.isNewline),
              !SafetyGate.containsSecretRawOrDecoded(text), PrivacyRedactor.redactText(text) == text else { return nil }
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+#?%")
        guard let query = text.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: "https://www.google.com/search?q=" + query),
              WebSearchEngine.isSafePublicHTTPURL(url) else { return nil }
        return url
    }

    static func pageForTool(_ action: ActionStep) -> URL? {
        switch action.op {
        case "web_search":
            let query = action.query ?? action.text ?? action.target ?? ""
            guard !query.contains("@"), !query.contains("/Users/"),
                  !query.contains("[REDACTED"), !query.contains("file://") else { return nil }
            return googleURL(query)
        case "fetch_url":
            let value = action.url ?? action.target ?? ""
            guard !SafetyGate.containsSecretRawOrDecoded(value),
                  let url = SafetyGate.tryNormalizeHTTPURL(value),
                  WebSearchEngine.isSafePublicHTTPURL(url) else { return nil }
            return url
        default: return nil
        }
    }

    /// Avoid searching for "it" literally or sending an instruction to a
    /// public search engine when the user meant the current page, files, etc.
    static func dependsOnContext(_ text: String) -> Bool {
        let tokens = LiveSpeech.words(text)
        return tokens.contains { ["it", "this", "that", "these", "those", "them", "here", "my", "our",
                                  "clipboard", "selected", "selection", "password", "token", "secret", "private",
                                  "email", "inbox", "drive", "files", "finder", "screen", "history", "contacts",
                                  "downloads", "calendar", "messages", "account", "locally", "offline"].contains($0) }
            || text.contains("@") || text.contains("/") || text.contains("\\")
    }

    static func firstPage(_ text: String) -> Page? {
        guard text.utf8.count <= 360, !text.contains(where: \.isNewline),
              !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(text),
              !LiveSpeech.hasNegation(text) else { return nil }
        let body = LiveSpeech.request(text)
        let tokens = Set(body.split(separator: " "))
        guard !body.isEmpty, tokens.isDisjoint(with: ["if", "don't", "without", "offline", "instead", "unless",
                                                      "say", "saying", "type", "write", "send", "draft", "copy", "paste"]) else { return nil }
        let direct = ["what ", "what's ", "whats ", "when ", "how ", "where ", "tell me ", "show me ",
                      "look up ", "check ", "do i ", "am i ", "have i ", "open ", "search ", "google "]
        guard direct.contains(where: body.hasPrefix) else { return nil }
        if tokens.contains("codex"), !tokens.isDisjoint(with: ["limits", "limit", "usage", "quota", "credits", "reset", "resets"]),
           tokens.isDisjoint(with: ["api", "code", "file", "terminal", "local", "billing", "increase", "buy", "change"]) {
            if !tokens.isDisjoint(with: ["left", "remaining", "used", "spent", "dashboard", "my", "i"])
                || body.contains("when does") && !tokens.isDisjoint(with: ["reset", "resets"]) {
                return .usage
            }
            return .limits
        }
        let prefixes = ["search the web for ", "search online for ", "search google for ", "search on google for ",
                        "search for ", "look up ", "search ", "google "]
        guard let prefix = prefixes.first(where: body.hasPrefix) else { return nil }
        // Preserve literal spelling (C++, C#, Node.js, version numbers).
        let skip = LiveSpeech.words(text).count - body.dropFirst(prefix.count).split(separator: " ").count
        guard skip > 0 else { return nil }
        let raw = text.split(whereSeparator: \.isWhitespace)
        let end = raw.last?.lowercased().trimmingCharacters(in: .punctuationCharacters) == "please" ? 1 : 0
        let q = raw.dropLast(end).dropFirst(max(0, skip - end)).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ?!,."))
        let lower = q.lowercased()
        guard q.count >= 3, !dependsOnContext(q),
              !["google", "youtube", "amazon", "the web", "online", "it", "for", "the internet"].contains(lower), !lower.contains(" and then "), !lower.contains(" and tell "),
              !lower.contains(" and open "), !lower.contains(" and click "), !lower.contains(" for me "),
              !["on ", "in ", "youtube ", "reddit ", "github ", "amazon ", "mail ", "page ", "through ", "something ", "a file ", "an email ", "a message ", "a folder ", "a document "].contains(where: lower.hasPrefix),
              let url = googleURL(q) else { return nil }
        return .results(url)
    }

    static func needsDisplay(_ text: String) -> Bool {
        let line = LiveSpeech.words(text).joined(separator: " ")
        return LiveSpeech.words(text).contains("pip") || line.contains("picture in picture") || line.contains("picture-in-picture") || ["corner", "floating", "widget", "overlay", "menu bar", "desktop pet", "chatgpt pet",
                "codex pet", "chatgpt path", "bottom right", "bottom left", "top right", "top left"].contains(where: line.contains)
    }
}
