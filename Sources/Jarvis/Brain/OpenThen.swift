import Foundation

/// "Open System Settings and click Appearance", done without a model: open the place, wait until it is really there, then one step.
/// Parsing is pure and the desktop is passed in, so tests can check both the wording and what actually happened.
enum OpenThen {
    enum Step: Equatable, Sendable {
        /// Names to look for, best first. Only one exact match counts.
        case click([String])
        case searchBox
        /// A new note, tab or email, with the shortcut that app uses for it.
        case new([String])
    }

    struct Plan: Equatable, Sendable {
        var place: SpeculativeTarget
        var step: Step
        var kind: NamedClick.Kind? = nil
    }

    private static let newItems: [String: (names: Set<String>, keys: [String])] = [
        "notes": (["note"], ["cmd", "n"]), "mail": (["email", "mail", "message"], ["cmd", "n"]), "reminders": (["reminder"], ["cmd", "n"]),
        "messages": (["message", "conversation"], ["cmd", "n"]), "textedit": (["document", "file"], ["cmd", "n"]),
        "safari": (["tab"], ["cmd", "t"]), "google chrome": (["tab"], ["cmd", "t"]), "brave browser": (["tab"], ["cmd", "t"])
    ]

    static func parse(_ text: String, isApp: (String) -> Bool = SystemToolsEngine.isInstalled) -> Plan? {
        guard text.utf8.count <= 120, !text.contains(where: \.isNewline), !LiveSpeech.hasNegation(text),
              !LiveSpeech.intent(text).wantsAnswer, !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(text) else { return nil }
        var words = LiveSpeech.request(text).split(separator: " ").map(String.init)[...]
        while let first = words.first, ["uh", "um", "so", "now", "just", "and", "then", "please", "good", "great", "nice", "perfect", "thanks", "cool"].contains(first) { words = words.dropFirst() }
        let leads = [["open", "up"], ["open"], ["launch"], ["go", "to"], ["switch", "to"], ["pull", "up"]]
        guard let lead = leads.first(where: { words.starts(with: $0) }) else { return nil }
        words = words.dropFirst(lead.count)
        guard let cut = words.firstIndex(where: { $0 == "and" || $0 == "then" }) else { return nil }
        var name = words[..<cut]
        var rest = words[(cut + 1)...]
        if rest.first == "then" { rest = rest.dropFirst() }
        // One step only. Anything longer needs a plan.
        guard !rest.contains("and"), !rest.contains("then") else { return nil }
        if let first = name.first, name.count > 1, ["the", "my"].contains(first) { name = name.dropFirst() }
        if let last = name.last, name.count > 1, ["app", "website", "site"].contains(last) { name = name.dropLast() }
        guard (1...3).contains(name.count), !rest.isEmpty else { return nil }
        var called = name.joined(separator: " ")
        var tail = rest.joined(separator: " ")
        // "Notes" and "note" are often heard as "nodes" and "node".
        if ["nodes", "node"].contains(called), rest.last == "node" || rest.last == "note", !isApp(called) {
            called = "notes"
            tail = (rest.dropLast() + ["note"]).joined(separator: " ")
        }
        let request = NamedClick.request(tail)
        guard request?.requiresReview != true,
              let place = WakeAndSTTManager.resolveSiteOrAppTarget(for: called) ?? (isApp(called) ? .app(called) : nil),
              let step = step(tail, in: place, request: request) else { return nil }
        return Plan(place: place, step: step, kind: request?.kind)
    }

    private static func step(_ tail: String, in place: SpeculativeTarget, request: NamedClick.Request?) -> Step? {
        for verb in ["make ", "create ", "start ", "open ", "add ", "write "] where tail.hasPrefix(verb) {
            var item = tail.dropFirst(verb.count)
            for article in ["a ", "me a "] where item.hasPrefix(article) { item = item.dropFirst(article.count) }
            guard item.hasPrefix("new "), case .app(let app) = place, let known = newItems[app.lowercased()],
                  known.names.contains(String(item.dropFirst(4))) else { break }
            return .new(known.keys)
        }
        if let request, request.kind != nil { return .click([request.name]) }
        let names = request.map { [$0.name] } ?? EasyRequest.destination(tail)
        guard let first = names.first else { return nil }
        if ["search", "search box", "search bar", "search field"].contains(first) { return .searchBox }
        return .click(names)
    }

    /// The one search field of a page. The browser's own address bar also says "search", so it never counts.
    static func searchField(in controls: [Swooplet.Control]) -> AXNodeSnapshot? {
        let hits = controls.filter { control in
            let words = LiveSpeech.words(control.node.title)
            return control.kind == "field" && words.contains("search") && !words.contains("address") && !words.contains("url")
        }
        return hits.count == 1 ? hits[0].node : nil
    }

    static func target(for plan: Plan, in controls: [Swooplet.Control]) -> AXNodeSnapshot? {
        switch plan.step {
        case .click(let names):
            return LivePointerIntent.named(Set(names.map(NamedClick.exactKey)), secondary: false, kind: plan.kind).unique(in: controls)
        case .searchBox: return searchField(in: controls)
        case .new: return nil
        }
    }

    /// The old page can still be in front for a moment after a site was asked for. Its title tells.
    static func shows(_ place: SpeculativeTarget, title: String) -> Bool {
        guard case .url(_, let label) = place else { return true }
        let name = label.contains(".") ? String(label.split(separator: ".").first ?? "") : label
        return !name.isEmpty && title.range(of: name, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    // MARK: - Doing it

    struct Screen: Sendable {
        var title: String
        var controls: [Swooplet.Control]
    }

    @MainActor struct Desktop {
        /// Nil when the place was opened, else why not.
        var open: () async -> String?
        var isInFront: () -> Bool
        var read: () async -> Screen?
        var click: (AXNodeSnapshot) async -> Bool
        var press: ([String]) async -> Bool
        /// Puts the keyboard in an app's own search field.
        var focusSearch: () async -> Bool
        var isTyping: () async -> Bool
        /// False once the request was stopped or replaced.
        var isCurrent: () -> Bool
        var now: () -> Double = { CFAbsoluteTimeGetCurrent() }
        var sleep: (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    }

    @MainActor static func run(_ plan: Plan, on desktop: Desktop, wait: Double = 4) async -> AppSearch.Outcome {
        if let problem = await desktop.open() { return desktop.isCurrent() ? .failed(problem) : .stopped }
        let isSite = if case .url = plan.place { true } else { false }
        let deadline = desktop.now() + wait
        var problem = "it did not come to the front"
        while true {
            guard desktop.isCurrent() else { return .stopped }
            if desktop.isInFront(), let screen = await desktop.read() {
                guard desktop.isCurrent() else { return .stopped }
                if !shows(plan.place, title: screen.title) {
                    problem = "the page did not load in time"
                } else if desktop.isInFront() {
                    switch plan.step {
                    case .new(let keys):
                        problem = "its window did not appear"
                        if !screen.controls.isEmpty {
                            return await desktop.press(keys) ? .searched : desktop.isCurrent() ? .failed("the shortcut did not work") : .stopped
                        }
                    case .searchBox, .click:
                        problem = plan.step == .searchBox ? "no single search field was found" : "there is no single control with that name"
                        if let node = target(for: plan, in: screen.controls) {
                            guard await desktop.click(node) else { return desktop.isCurrent() ? .failed("the click did not work") : .stopped }
                            guard plan.step == .searchBox else { return .searched }
                            for _ in 0..<6 {
                                guard desktop.isCurrent() else { return .stopped }
                                if await desktop.isTyping() { return .searched }
                                await desktop.sleep(0.08)
                            }
                            return .failed("the search field did not take the keyboard")
                        }
                        if plan.step == .searchBox, !isSite, await desktop.focusSearch() { return desktop.isCurrent() ? .searched : .stopped }
                    }
                }
            }
            guard desktop.now() < deadline else { return desktop.isCurrent() ? .failed(problem) : .stopped }
            await desktop.sleep(0.08)
        }
    }
}
