import Foundation

/// Live-only semantic constraints. Silence alone cannot distinguish the end
/// of a command from a pause before its object or the body of a message.
enum LiveSpeech {
    private static let edges = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)

    static func confirmedQuietMs(vadMs: Int, samples: Int64) -> Int {
        min(vadMs, Int(max(0, samples) / 16))
    }

    static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: edges) }.filter { !$0.isEmpty }
    }

    static func request(_ text: String) -> String {
        var parts = words(text)[...]
        if let first = parts.first, ["hi", "hey", "hello", "okay", "ok"].contains(first) { parts = parts.dropFirst() }
        if let first = parts.first, ["could", "can", "would"].contains(first), parts.dropFirst().first == "you" {
            parts = parts.dropFirst(2)
        }
        if parts.first == "please" { parts = parts.dropFirst() }
        if parts.last == "please" { parts = parts.dropLast() }
        return parts.joined(separator: " ")
    }

    /// The whole request asks to end Live, including how "end Live" and "close Live" are often misheard.
    static func endsLive(_ text: String) -> Bool {
        guard text.utf8.count <= 80, !hasNegation(text) else { return false }
        var spoken = words(text)[...]
        // "No, you can close the session. Stop." False starts before it and a last "stop" change nothing.
        while spoken.count > 1, spoken.last == "stop" { spoken = spoken.dropLast() }
        if asksToEnd(spoken.joined(separator: " ")) { return true }
        let falseStarts: Set<String> = ["no", "yeah", "yes", "you", "you're", "can", "could", "we", "let's", "go", "i", "think", "and", "well"]
        while spoken.count > 1, let first = spoken.first, falseStarts.contains(first) { spoken = spoken.dropFirst() }
        return asksToEnd(spoken.joined(separator: " "))
    }

    private static func asksToEnd(_ text: String) -> Bool {
        var rest = words(request(text))[...]
        while let first = rest.first, ["just", "now", "so", "then", "alright", "please", "uh", "um"].contains(first) { rest = rest.dropFirst() }
        for tail in [["for", "now"], ["right", "now"], ["for", "me"], ["now"], ["please"]] where rest.suffix(tail.count).elementsEqual(tail) {
            rest = rest.dropLast(tail.count)
        }
        if ["and live", "and life", "end life", "close life"].contains(rest.joined(separator: " ")) { return true }
        if rest.starts(with: ["turn", "live"]) || rest.starts(with: ["switch", "live"]) {
            return rest.last == "off" && ["live", "live mode"].contains(rest.dropFirst().dropLast().joined(separator: " "))
        }
        let verbs = [["turn", "off"], ["switch", "off"], ["shut", "off"], ["get", "out", "of"], ["end"], ["stop"], ["close"], ["quit"], ["exit"], ["leave"],
                     ["finish"]]
        guard let verb = verbs.first(where: { rest.starts(with: $0) }) else { return false }
        rest = rest.dropFirst(verb.count)
        if let article = rest.first, ["the", "this", "my"].contains(article) { rest = rest.dropFirst() }
        return ["live", "live mode", "live session", "session", "live listening"].contains(rest.joined(separator: " "))
    }

    /// The addressee filter, the planner and reply visibility must all agree
    /// about direct questions, even if speech recognition omitted punctuation.
    enum Intent: Equatable {
        case correction, comparison, question, other

        var wantsAnswer: Bool { self == .comparison || self == .question }
    }

    static func intent(_ text: String) -> Intent { intent(words(text)) }

    static func intent(_ tokens: [String]) -> Intent {
        var body = tokens[...]
        while let first = body.first, ["hey", "hi", "ok", "okay", "so", "well", "um", "uh", "actually", "please", "dude", "man"].contains(first) {
            body = body.dropFirst()
        }
        guard let first = body.first, body.count > 1 else { return .other }
        if ["no", "wait", "sorry"].contains(first) { body = body.dropFirst() }
        if body.starts(with: ["i", "mean"]) { body = body.dropFirst(2) }
        guard let lead = body.first else { return .other }
        let line = body.joined(separator: " ") + " "
        if ["i meant ", "what i meant ", "i was asking about ", "i asked you to ",
            "i didn't ask you to ", "i don't want you to ", "that's not what i ",
            "that isn't what i ", "i said to ", "i said not to "].contains(where: line.hasPrefix) {
            return .correction
        }
        if ["i still wanted ", "i wanted you to ", "i still want ", "i wanted to keep "].contains(where: line.hasPrefix),
           body.contains(where: { ["open", "closed", "running", "keep", "leave", "stay", "close", "stop", "use"].contains($0) }) {
            return .correction
        }
        if ["google ", "look it up ", "search for ", "show me the text again ", "let me see the text again "].contains(where: line.hasPrefix) { return .correction }
        if ["why did you ", "why are you ", "why didn't you ", "what did you do ",
            "what did you just ", "what are you doing "].contains(where: line.hasPrefix) { return .question }
        let comparison = ["compare ", "contrast ", "weigh up ", "what's the difference ",
                          "what is the difference ", "which one ", "which of ", "should i go with "]
        if comparison.contains(where: line.hasPrefix) { return .comparison }
        let direct = ["can you ", "could you ", "would you ", "will you ", "help me ",
                      "i was wondering if ", "i was wondering whether ", "i was wondering which ",
                      "i want to know ", "i'd like to know ", "i need to know ", "i just want to know ",
                      "tell me ", "check if ", "check whether ", "find out ", "do you think i should ",
                      "what do you think about this ", "what do you think of this "]
        let inquiry = direct.contains(where: line.hasPrefix)
        if inquiry || ["is", "are", "which", "would", "should", "does", "what", "what's", "how"].contains(lead) {
            if body.contains(where: { ["compare", "versus", "vs", "worth", "cheaper", "better", "afford", "enough"].contains($0) })
                || line.contains(" difference between ") || line.contains(" should i ") || line.contains(" which one ") {
                return .comparison
            }
            if inquiry && !["can", "could", "would", "will", "help"].contains(lead) { return .question }
            if ["how much ", "how many ", "what would ", "how do i ", "should i ",
                "what does ", "which ", "is this ", "is that ", "are these ", "does this "].contains(where: line.hasPrefix) {
                return .question
            }
        }
        return .other
    }

    struct Timing {
        var minimum = 0
        var maximum = Int.max

        func adjusted(_ ms: Int) -> Int { max(minimum, min(ms, maximum)) }
    }

    /// A recognizer boundary can split a polite lead-in from the request. It cannot
    /// authorize an action, reset progress or replace the active timing record.
    static func emptyLeadIn(_ text: String) -> Bool {
        let phrase = words(text).joined(separator: " ")
        return ["can you", "could you", "would you", "can you please", "could you please", "would you please",
                "well my", "um can you", "uh can you", "você pode", "voce pode", "será que você pode"].contains(phrase)
    }

    static func unfinished(_ request: String) -> Bool {
        switch request {
        case "close", "close all", "close all tabs", "close all the tabs", "delete all",
             "press", "go to", "click on", "press command", "press control", "press option":
            return true
        default: break
        }
        if request.hasPrefix("close all"), request.contains("tabs "),
           request.contains(" except") || request.contains(" but") {
            if ["but", "except", "the", "one", "i'm", "currently", "sitting", "looking", "current", "active", "my"].contains(request.split(separator: " ").last),
               !OtherTabs.requested(request) { return true }
        }
        guard let last = request.split(separator: " ").last else { return false }
        switch last {
        case "except", "unless", "versus", "between", "because", "saying", "asking", "with", "then", "and", "but", "the":
            return true
        case "new", "second", "first", "third":
            return request.hasPrefix("click ") || request.hasSuffix(" a new") || request.contains(" click ")
        case "on", "for", "to":
            return request.hasSuffix("click on") || request.hasSuffix("search for") || request.hasSuffix("go to")
        case "click", "open", "type", "press", "make", "find", "search", "send", "close", "select":
            return request.hasSuffix(" and " + last) || request.hasSuffix(" then " + last)
        default: return false
        }
    }

    static func timing(request: String, trailing: Bool, instant: Bool, question: Bool) -> Timing {
        if trailing { return Timing(minimum: VoiceLexicon.active.endpoint.trailingContinuationMs) }
        // Check the last clause before fast paths for a known command or question.
        if !question && unfinished(request) { return Timing(minimum: 1600) }
        if request.hasSuffix("do a cleanup") || request.hasSuffix("do a clean up")
            || request.hasSuffix("cleanup on the") || request.hasSuffix("clean up on the") {
            return Timing(minimum: 1600)
        }
        switch request {
        case "open", "open up", "launch", "switch", "start", "show me", "bring up", "pull up",
             "i want", "i need", "i want you", "i need you", "can you", "could you", "would you",
             "i was wondering", "i was thinking", "i mean", "i meant", "i still wanted",
             "i was wondering if you could", "i was wondering if you can", "i want to know",
             "i need to know", "i just want to know", "i'd like to know", "compare", "what i meant was", "let me think", "let me see",
             "find", "search", "look up", "click", "tell me", "send", "reply", "write", "type", "make":
            return Timing(minimum: 1600)
        case "go to categories", "go to personal info", "go to personal information", "open app store", "open the app store":
            return Timing(minimum: 240, maximum: 380)
        case "next tab", "previous tab", "go to next tab", "go to the next tab",
             "go to the previous tab", "zoom out", "zoom in", "reset zoom",
             "volume up", "volume down", "brightness up", "brightness down":
            // A terse reversible shortcut often has no falling intonation.
            return Timing(minimum: 180, maximum: 300)
        default: break
        }
        if question { return Timing(minimum: 180, maximum: 520) }
        if instant { return Timing(minimum: 200) }
        let tokens = request.split(separator: " ")
        guard let first = tokens.first else { return Timing() }
        if let last = tokens.last, ["because", "until", "unless", "whether", "while", "also", "plus", "actually", "well", "ummm", "porque", "então", "pra", "para", "mas", "com", "que"].contains(last) {
            return Timing(minimum: 1600)
        }
        if let last = tokens.last,
           ["compare", "versus", "vs", "between", "whether", "worth", "specifically"].contains(last)
            || request.hasSuffix("which one is") || request.hasSuffix("which one would")
            || request.hasSuffix("tell me if") || request.hasSuffix("see if")
            || request.hasSuffix("if you could") || request.hasSuffix("i still wanted") {
            return Timing(minimum: 1600)
        }
        if tokens.contains("compare") {
            // A one-sided comparison often grows a second target or criterion.
            // Once we have both, a short breath can still introduce a constraint.
            let paired = tokens.contains { ["with", "to", "and", "vs", "versus", "between", "these", "those", "both"].contains($0) }
            if !paired && tokens.count <= 7 { return Timing(minimum: 850) }
            return Timing(minimum: 380)
        }
        switch first {
        case "send", "message", "text", "email", "reply", "respond", "tell":
            // Recipient or message source, still waiting for content. An explicit
            // "send it" is not a request to compose a message.
            if tokens.count >= 4 && tokens.count <= 7 &&
                !(first == "email" && tokens.contains("to")) &&
                !tokens.contains(where: { ["saying", "that", "say", "with", "about", "asking", "thanks"].contains($0) }) {
                return Timing(minimum: 1200)
            }
            return Timing(minimum: 460)
        case "click", "press":
            return Timing(minimum: tokens.count == 4 ? 760 : 460)
        case "delete", "close", "quit", "remove", "submit", "pay", "post":
            return Timing(minimum: tokens.count <= 3 ? 500 : 460)
        case "search", "find", "look":
            // A dangling constraint needs its value even on a long query.
            if let last = tokens.last,
               ["under", "over", "above", "below", "between", "before", "after",
                "near", "around", "within", "without", "than", "until"].contains(last) {
                return Timing(minimum: 1600)
            }
            // A named search destination and query are already actionable.
            // A short, unconstrained shopping or travel request often grows
            // a price/date after a breath.
            if tokens.count <= 5 && (tokens.contains("to") || tokens.dropFirst().first == "for") {
                return Timing(minimum: 960)
            }
        case "what", "what's", "whats", "which", "why", "how", "where", "when", "who":
            if tokens.count <= 3 { return Timing(minimum: 500) }
        default: break
        }
        return Timing()
    }

    // Only short, reversible, whole controls may bypass a cloud refinement.
    // Return the same canonical value only for requests with the same target.
    static func quickControl(_ text: String) -> String? {
        guard text.utf8.count <= 92, !text.contains(where: \.isNewline),
              !text.contains(where: { "/\\:;".contains($0) }) else { return nil }
        let key = request(command(text))
        if FastNavigation.request(key) != nil { return key }
        switch key {
        case "open google chrome", "open safari", "open claude", "open claude code",
             "open codex", "open chatgpt", "open app store", "open the app store", "open visual studio code",
             "open youtube", "open twitter", "open x", "open x homepage", "open twitter homepage",
             "show desktop", "next tab", "previous tab", "zoom in", "zoom out",
             "go back", "go forward", "show last reply", "repeat that", "end live",
             "end live mode", "stop live mode", "stop listening":
            return key
        default: return nil
        }
    }

    static func controlsAgree(_ first: String, _ second: String) -> Bool {
        guard let target = quickControl(first) else { return false }
        return quickControl(second) == target
    }

    static func negativeQuestionMismatch(_ first: String, _ second: String) -> Bool {
        // Only let an interrogative contraction resolve to a positive
        // cost/capacity question. Never relax a negated command.
        let a = words(first)
        let b = words(second)
        guard let one = a.first, let two = b.first, ["wouldn't", "isn't", "aren't"].contains(one),
              one.dropLast(3) == two, b.count >= 5, let article = b.dropFirst().first,
              ["an", "a", "the", "this", "that"].contains(article),
              !hasNegation(a.dropFirst().joined(separator: " ")),
              b.contains(where: { ["enough", "worth", "cheaper", "better"].contains($0) }) else { return false }
        return true
    }

    /// Keep a negative instruction when either decoder lost the negation.
    /// Do not splice tokens into an utterance or turn a refusal into an action.
    static func hasNegation(_ text: String) -> Bool {
        words(text).contains { $0 == "not" || $0 == "never" || $0 == "não" || $0 == "nunca" || $0 == "dont" || $0.hasSuffix("n't") }
    }

    /// Whole spoken launch and recall requests only. Never rewrite dictated text, file
    /// paths, search terms, references to apps, or a longer sequence of steps.
    /// Exact application names only. Never turn a path, URL or compound phrase into a launch.
    static func portugueseLaunch(_ text: String) -> String? {
        guard text.utf8.count <= 80, !text.contains(where: \.isNewline) else { return nil }
        let phrase = text.lowercased().trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".!?")))
        guard let verb = ["abra ", "abre ", "abrir "].first(where: phrase.hasPrefix) else { return nil }
        var name = phrase.dropFirst(verb.count)
        if name.hasPrefix("o ") || name.hasPrefix("a ") { name = name.dropFirst(2) }
        switch name {
        case "chrome", "google chrome": return "open Google Chrome"
        case "safari": return "open Safari"
        case "finder": return "open Finder"
        case "notas", "notes": return "open Notes"
        case "codex": return "open Codex"
        case "chatgpt", "chat gpt": return "open ChatGPT"
        case "vs code", "visual studio code": return "open Visual Studio Code"
        default: return nil
        }
    }

    static func command(_ text: String) -> String {
        guard text.utf8.count <= 128, !text.contains(where: \.isNewline) else { return text }
        if let launch = portugueseLaunch(text) { return launch }
        if let app = DesktopLaunch.parse(text, speech: true) { return "open \(app.rawValue)" }
        guard !text.contains(where: { "/\\;:".contains($0) }) else { return text }
        var phrase = request(text)
        if phrase.hasSuffix(" for me") { phrase.removeLast(" for me".count) }
        if ["wait let me see the text again sorry", "let me see the text again", "show me the last reply", "repeat your answer"].contains(phrase) {
            return "show last reply"
        }
        if ["show my desk top", "show the desk top", "show desk top"].contains(phrase) { return "show desktop" }
        guard let verb = ["open ", "launch ", "bring up ", "pull up "].first(where: phrase.hasPrefix) else { return text }
        switch phrase.dropFirst(verb.count) {
        case "chrome", "google chrome": return "open Google Chrome"
        case "safari": return "open Safari"
        case "codecs", "codex", "code x": return "open Codex"
        case "chat gpt", "chat g p t": return "open ChatGPT"
        case "v s code", "vs code", "visual studio code": return "open Visual Studio Code"
        default: return text
        }
    }
}

