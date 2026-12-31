import Foundation

/// Shared by streamed steps, batches, AXPress, OCR and vision. A model's label is never
/// evidence about what is currently under its proposed point.
enum LivePointerIntent: Equatable, Sendable {
    case workflow
    case refuse
    case named(Set<String>, secondary: Bool, kind: NamedClick.Kind? = nil)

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
        switch TargetIntent.parse(command) {
        case .post, .qualified, .control("registers"): return .workflow
        default: break
        }
        let body = LiveSpeech.request(command)
        if !words.isDisjoint(with: pointerVerbs),
           (body.contains(" no ") && body.hasPrefix("click ")) ||
            !words.isDisjoint(with: ["or","ou","unless","if","instead","except","se","mas","without","before","after"]) {
            return .refuse
        }
        let request = NamedClick.request(command)
        if request?.requiresReview == true { return .refuse }
        if request == nil, !words.isDisjoint(with: ["then","and","depois","então","e"]) { return .workflow }
        if let nav = FastNavigation.request(command), LiveProposal.canMutate(command) {
            return .named(Set(nav.labels.map(NamedClick.exactKey)), secondary: nav.secondary, kind: request?.kind)
        }
        if let alias = LiveProposal.navigationAlias(body), LiveProposal.canMutate(command) {
            return .named(alias,secondary:false)
        }
        guard let request else { return .workflow }
        guard LiveProposal.canMutate(command) else { return .refuse }
        return .named([NamedClick.exactKey(request.name)], secondary: false, kind: request.kind)
    }

    var isSingle: Bool {
        if case .named = self { return true }
        return false
    }

    func allows(op: String, alreadySent: Bool) -> Bool {
        switch self {
        case .workflow: return true
        case .refuse: return false
        case .named(_, let secondary, _):
            guard !alreadySent else { return false }
            if secondary { return op == "right_click" }
            return ["click","ax_press","press","ocr_click"].contains(op)
        }
    }

    /// When the tree gives a unique answer we don't need to ask a text model
    /// for the very same control. All callers must still prove it at dispatch.
    func unique(in controls: [Swooplet.Control]) -> AXNodeSnapshot? {
        guard case .named(let keys, false, let kind) = self, !keys.contains("") else { return nil }
        var match: AXNodeSnapshot?
        for control in controls where keys.contains(NamedClick.exactKey(control.node.title)) {
            let node = control.node
            guard node.isEnabled != false, node.w > 2, node.h > 2, Self.interactive(node.role),
                  kind?.accepts(node.role) != false, match == nil else { return nil }
            match = node
        }
        return match
    }

    static func interactive(_ role: String) -> Bool {
        TargetIntent.eligible(role) || ["textfield","searchfield","textarea","combobox","toolbarbutton","menubutton",
                                      "popupbutton","menubaritem","checkbox","switch","disclosuretriangle"]
            .contains(TargetIntent.role(role))
    }

    /// The person named a control, the place carries another name, and the named one is listed somewhere else.
    func namedElsewhere(title: String, point: CGPoint, nodes: [AXNodeSnapshot]) -> Bool {
        guard case .named(let keys, _, _) = self else { return false }
        // "Inbox 3 unread" is the Inbox. "Don't Save" is not Save.
        let words = LiveSpeech.words(title)
        guard !words.indices.contains(where: { keys.contains(NamedClick.exactKey(words[...$0].joined(separator: " "))) }) else { return false }
        let same = nodes.filter { $0.isEnabled != false && $0.w > 2 && $0.h > 2 && Self.interactive($0.role) && keys.contains(NamedClick.exactKey($0.title)) }
        return !same.isEmpty && !same.contains { CGRect(x: $0.x, y: $0.y, width: $0.w, height: $0.h).contains(point) }
    }

    func agrees(title: String, role: String, pid: pid_t, front: pid_t?, nodes: [AXNodeSnapshot]) -> Bool {
        switch self {
        case .refuse: return false
        case .workflow: return true
        case .named(let keys, _, let kind):
            let label = NamedClick.exactKey(title)
            guard pid > 0, pid == front, Self.interactive(role), kind?.accepts(role) != false,
                  !label.isEmpty, keys.contains(label) else { return false }
            // Caches can be truncated. Reject an observed duplicate or a conflicting alias.
            // A missing cache entry still requires the exact live hit and final AX proof.
            var seen = false
            for node in nodes where node.isEnabled != false && node.w > 2 && node.h > 2 && Self.interactive(node.role) {
                let observed = NamedClick.exactKey(node.title)
                guard keys.contains(observed) else { continue }
                guard !seen, label == observed, TargetIntent.role(role) == TargetIntent.role(node.role) else { return false }
                seen = true
            }
            return true
        }
    }
}
