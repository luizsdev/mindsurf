import Foundation

/// Shared by streamed steps, batches, AXPress, OCR and vision. A model's label is never
/// evidence about what is currently under its proposed point.
enum LivePointerIntent: Equatable, Sendable {
    case workflow
    case refuse
    case named(Set<String>, secondary: Bool)

    static func resolve(_ command: String) -> Self {
        let words = Set(LiveSpeech.words(command))
        let pointerVerbs: Set<String> = ["click","tap","press","hit","clique","clica","aperte","pressione"]
        if LiveSpeech.emptyLeadIn(command) || TargetIntent.interrupt(command) { return .refuse }
        if !words.isDisjoint(with: pointerVerbs) {
            if LiveSpeech.hasNegation(command) || words.contains("nao") ||
                LiveSpeech.intent(command).wantsAnswer || WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(command) {
                return .refuse
            }
        }
        if !words.isDisjoint(with: ["then","and","depois","então","e"]) { return .workflow }
        if case .post = TargetIntent.parse(command) { return .workflow }
        if case .qualified = TargetIntent.parse(command) { return .workflow }
        if case .control("registers") = TargetIntent.parse(command) { return .workflow }
        let body = LiveSpeech.request(command)
        if let nav = FastNavigation.request(command), LiveProposal.canMutate(command) {
            return .named(Set(nav.labels.map(NamedClick.key)), secondary:nav.secondary)
        }
        if let alias = LiveProposal.navigationAlias(body), LiveProposal.canMutate(command) {
            return .named(alias,secondary:false)
        }
        let explicit = NamedClick.label(command) != nil || portugueseName(body) != nil
        guard explicit else { return .workflow }
        guard LiveProposal.canMutate(command), !(body.hasPrefix("click ") && body.contains(" no ")) else {
            return .refuse
        }
        let keys = LiveProposal.labels(command)
        return keys.isEmpty ? .refuse : .named(keys,secondary:false)
    }

    static func portugueseName(_ body: String) -> String? {
        let starts = ["clica em ", "clique em ", "clica no ", "clique no ", "clica na ", "clique na "]
        guard let lead = starts.first(where: body.hasPrefix) else { return nil }
        var rest = String(body.dropFirst(lead.count))
        for extra in ["botão ", "botao ", "link ", "ícone "] where rest.hasPrefix(extra) {
            rest.removeFirst(extra.count)
            break
        }
        guard !rest.isEmpty, rest.count <= 70, !["isso","aqui","ali","nele","nela"].contains(rest) else { return nil }
        return rest
    }

    var isSingle: Bool {
        if case .named = self { return true }
        return false
    }

    func allows(op: String, alreadySent: Bool) -> Bool {
        switch self {
        case .workflow: return true
        case .refuse: return false
        case .named(_, let secondary):
            guard !alreadySent else { return false }
            if secondary { return op == "right_click" }
            return ["click","ax_press","press","ocr_click"].contains(op)
        }
    }

    /// When the tree gives a unique answer we don't need to ask a text model
    /// for the very same control. All callers must still prove it at dispatch.
    func unique(in controls: [Swooplet.Control]) -> AXNodeSnapshot? {
        guard case .named(let keys,false) = self else { return nil }
        var match: AXNodeSnapshot?
        for control in controls where keys.contains(NamedClick.key(control.node.title)) {
            guard Self.interactive(control.node.role), match == nil else { return nil }
            match = control.node
        }
        return match
    }

    static func interactive(_ role: String) -> Bool {
        TargetIntent.eligible(role) || ["textfield","searchfield","textarea","combobox","toolbarbutton","menubutton",
                                      "popupbutton","menubaritem","checkbox","switch","disclosuretriangle"]
            .contains(TargetIntent.role(role))
    }

    func agrees(title: String, role: String, pid: pid_t, front: pid_t?, nodes: [AXNodeSnapshot]) -> Bool {
        switch self {
        case .refuse: return false
        case .workflow: return true
        case .named(let keys,_):
            let label = NamedClick.key(title)
            guard pid > 0, pid == front, Self.interactive(role), !label.isEmpty, keys.contains(label) else { return false }
            // Caches can be truncated. Reject an observed duplicate or a conflicting alias.
            // A missing cache entry still requires the exact live hit and final AX proof.
            var seen = false
            for node in nodes where node.isEnabled != false && node.w > 2 && node.h > 2 && Self.interactive(node.role) {
                let observed = NamedClick.key(node.title)
                guard keys.contains(observed) else { continue }
                guard !seen, label == observed, TargetIntent.role(role) == TargetIntent.role(node.role) else { return false }
                seen = true
            }
            return true
        }
    }
}
