import AppKit

/// "Just click Move to Trash": one click on a control the person named in full.
/// Only an exact, unique label counts. Anything looser goes to the main model, which can see the screen.
enum NamedClick {
    /// Letters and digits only, so "log in" matches "Login" and "Export…" matches "export".
    static func key(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Unlike the loose key used by safety checks, don't equate C with C++, or 1.2 with 12.
    static func exactKey(_ text: String) -> String {
        var label = text.trimmingCharacters(in: .whitespacesAndNewlines)[...]
        if label.hasSuffix("…") { label = label.dropLast() }
        else if label.hasSuffix("...") { label = label.dropLast(3) }
        return label.lowercased().filter { !$0.isWhitespace }
    }

    enum Kind: Sendable {
        case button, link, tab

        func accepts(_ raw: String) -> Bool {
            let role = TargetIntent.role(raw)
            switch self {
            case .button: return ["button", "toolbarbutton", "menubutton", "popupbutton", "radiobutton", "tabbutton"].contains(role)
            case .link: return role == "link"
            case .tab: return ["tab", "tabbutton", "segment"].contains(role) || raw.lowercased().hasSuffix("/axtabbutton")
            }
        }
    }

    struct Request {
        let name: String
        let kind: Kind?
        let requiresReview: Bool
    }

    static func acceptsRole(_ role: String, for command: String) -> Bool {
        guard let request = request(command) else { return true }
        return !request.requiresReview && request.kind?.accepts(role) != false
    }

    static func label(_ command: String) -> String? {
        guard let request = request(command), !request.requiresReview else { return nil }
        return request.name
    }

    private static let kinds: [String: Kind] = [
        "button": .button, "botão": .button, "botao": .button, "link": .link, "tab": .tab, "aba": .tab
    ]
    private static let openings = [
        ["go", "ahead", "and"], ["could", "you"], ["can", "you"], ["would", "you"], ["will", "you"],
        ["i'd", "like", "you", "to"], ["i", "want", "you", "to"], ["por", "favor"]
    ]
    private static let endings = [["for", "me"], ["thank", "you"], ["right", "now"], ["por", "favor"], ["thanks"], ["please"], ["now"]]
    private static let unclear: Set<String> = [
        "this", "that", "these", "those", "it", "here", "there", "something", "anything", "whatever",
        "cursor", "mouse", "pointer", "isso", "aqui", "ali", "nele", "nela", "esse", "essa", "aquilo",
        "or", "ou", "if", "unless", "except", "instead", "before", "after", "whether", "without",
        "then", "and", "but", "se", "mas", "e", "depois", "antes", "nao", "no", "wait", "actually"
    ]
    // Expanded conversational wording must not turn a consequential control into a new shortcut.
    private static let consequential: Set<String> = [
        "send", "post", "submit", "publish", "share", "pay", "buy", "purchase", "order", "checkout", "transfer",
        "delete", "remove", "trash", "bin", "erase", "discard", "wipe", "clear", "overwrite", "reset", "format",
        "approve", "allow", "confirm", "accept", "agree", "grant", "authorize", "install", "uninstall", "subscribe",
        "unsubscribe", "cancel", "merge", "deploy", "redeploy", "push", "revoke", "restart", "shutdown", "shut",
        "withdraw", "close", "replace", "trial", "bid", "rent", "disable", "report", "promote", "grantaccess",
        "paynow", "buynow", "deleteaccount", "placeorder", "mergepullrequest", "movetotrash", "movetobin",
        "quit", "signout", "logout", "out", "block", "deactivate", "terminate", "donate", "reserve", "book", "upgrade",
        "enviar", "envie", "publicar", "compartilhar", "pagar", "comprar", "transferir", "apagar", "excluir",
        "remover", "lixeira", "aceitar", "permitir", "confirmar", "aprovar", "autorizar", "instalar", "sair", "desligar"
    ]

    static func request(_ command: String) -> Request? {
        guard command.utf8.count <= 112, !command.contains(where: \.isNewline), !LiveSpeech.hasNegation(command),
              !LiveSpeech.intent(command).wantsAnswer,
              !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(command) else { return nil }
        // Generic speech tokenization would turn "C#" into "C".
        let edges = CharacterSet(charactersIn: ".,!?“”\"‘’'")
        var words = command.lowercased().replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: edges) }.filter { !$0.isEmpty }[...]
        var expanded = false
        while let first = words.first {
            if ["just", "now", "so", "yes", "yeah", "yep", "okay", "ok", "please", "hey", "hi", "hello", "um", "uh"].contains(first) {
                if first == "um" || first == "uh" { expanded = true }
                words = words.dropFirst()
            } else if let lead = openings.first(where: { words.starts(with: $0) }) {
                if ["will", "i'd", "i", "por"].contains(first) { expanded = true }
                words = words.dropFirst(lead.count)
            } else { break }
        }
        guard let verb = words.first else { return nil }
        words = words.dropFirst()
        if ["clique", "clica", "aperte", "pressione"].contains(verb) {
            expanded = true
            if let first = words.first, ["no", "na", "em"].contains(first) { words = words.dropFirst() }
            if let first = words.first, ["o", "a"].contains(first) { words = words.dropFirst() }
        } else {
            guard ["click", "tap", "press", "hit"].contains(verb) else { return nil }
            if words.first == "on" { words = words.dropFirst() }
            if words.first == "the" { words = words.dropFirst() }
        }
        while let tail = endings.first(where: { words.suffix($0.count).elementsEqual($0) }) {
            if tail != ["please"] && tail != ["now"] { expanded = true }
            words = words.dropLast(tail.count)
        }
        var kind: Kind?
        if let first = words.first, let prefix = kinds[first] {
            expanded = true
            kind = prefix
            words = words.dropFirst()
            if let next = words.first, ["called", "named", "labeled", "labelled", "chamado", "chamada"].contains(next) {
                words = words.dropFirst()
            }
        } else if let last = words.last, kinds[last] != nil || last == "icon" {
            kind = kinds[last]
            if kind == .tab { expanded = true }
            words = words.dropLast()
        } else if words.first == "ícone" || words.first == "icone" {
            words = words.dropFirst()
        }
        guard let first = words.first, words.count <= 6, unclear.isDisjoint(with: words),
              !words.contains(where: { kinds[$0] != nil }),
              !["one", "other", "first", "second", "third", "last", "icon", "the", "on", "called", "named"].contains(first)
        else { return nil }
        let name = words.joined(separator: " ")
        let compact = key(name)
        guard !compact.isEmpty, !name.contains(where: { "/\\:;@".contains($0) }) else { return nil }
        if ["press", "hit", "aperte", "pressione"].contains(verb), InputInjector.keyCode(for: name) != nil { return nil }
        let requiresReview = expanded && (consequential.contains(compact) ||
            name.split(whereSeparator: { !$0.isLetter }).contains(where: { consequential.contains(String($0)) }))
        return Request(name: name, kind: kind, requiresReview: requiresReview)
    }

    static func match(_ name: String, in controls: [Swooplet.Control]) -> AXNodeSnapshot? {
        guard !key(name).isEmpty else { return nil }
        return LivePointerIntent.named([exactKey(name)], secondary: false).unique(in: controls)
    }

    /// Buttons of macOS security alerts. Mindsurf never controls those alerts, so it should say so at once
    /// instead of looking for another way to do the same thing.
    private static let alertButtons: Set<String> = [
        "movetotrash", "movetobin", "ejectdiskimage", "open", "openanyway", "cancel", "done", "ok", "allow", "deny", "showinfinder"
    ]

    static func hasAlertLabel(_ name: String) -> Bool { alertButtons.contains(key(name)) }

    @MainActor static func isSecurityAlertButton(_ name: String) -> Bool {
        guard hasAlertLabel(name),
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return false }
        return windows.contains { window in
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  (bounds["Width"] as? Double ?? 0) > 150, (bounds["Height"] as? Double ?? 0) > 80,
                  let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier?.lowercased() else { return false }
            return bundle == "com.apple.coreservicesuiagent" || bundle == "com.apple.securityagent"
        }
    }
}
