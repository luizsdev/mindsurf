import Foundation

/// Short requests that need no planning: closing one app, scrolling on, going back, and the second half of a
/// sentence that a pause cut in two. All pure, so a wrong match can be tested for.
enum FollowUp {
    private static func words(_ text: String) -> [String] { LiveSpeech.words(text) }

    // MARK: - Close an app

    /// Said before the request without changing it.
    private static let closeLeads: [[String]] = [
        ["i'm", "good"], ["im", "good"], ["i", "am", "good"], ["i'm", "done"], ["im", "done"], ["i", "am", "done"], ["we're", "done"],
        ["that's", "it"], ["that's", "all"], ["all", "good"], ["all", "right"], ["go", "ahead", "and"], ["you", "can"], ["can", "you"],
        ["could", "you"], ["would", "you"], ["thanks"], ["thank", "you"], ["alright"], ["okay"], ["ok"], ["hey"], ["so"], ["well"], ["um"], ["uh"],
        ["now"], ["just"], ["please"], ["and"], ["then"]
    ]
    private static let closeTails: [[String]] = [["for", "me"], ["right", "now"], ["now"], ["please"], ["thanks"], ["thank", "you"], ["app"]]

    /// The app named in a request that asks only to close it. Tabs, windows, lists and conditions are not apps.
    static func appToClose(_ text: String) -> String? {
        guard text.utf8.count <= 96, !text.contains(where: \.isNewline), !LiveSpeech.hasNegation(text),
              !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(text) else { return nil }
        var rest = words(text)[...]
        while let lead = closeLeads.first(where: { rest.starts(with: $0) }) { rest = rest.dropFirst(lead.count) }
        if rest.starts(with: ["close", "out", "of"]) { rest = rest.dropFirst(3) }
        else if let verb = rest.first, ["close", "quit", "exit"].contains(verb) { rest = rest.dropFirst() }
        else { return nil }
        while let tail = closeTails.first(where: { rest.count > $0.count && rest.suffix($0.count).elementsEqual($0) }) {
            rest = rest.dropLast(tail.count)
        }
        if let article = rest.first, rest.count > 1, ["the", "my"].contains(article) { rest = rest.dropFirst() }
        let vague: Set<String> = ["it", "this", "that", "these", "those", "everything", "all", "tab", "tabs", "window", "windows", "and",
                                  "or", "except", "but", "then", "if", "when", "after", "before", "other", "others", "page", "menu",
                                  "popup", "dialog", "file", "document", "sidebar", "live"]
        guard (1...3).contains(rest.count), vague.isDisjoint(with: rest) else { return nil }
        return rest.joined(separator: " ")
    }

    // MARK: - Scroll on

    /// Scroll steps for a whole request about scrolling. `last` is the direction of a recent scroll, if any: without
    /// it only phrases that name scrolling count, because "a bit more" alone could mean anything.
    static func scroll(_ text: String, last: LiveScrollDirection?) -> [LiveScrollStep]? {
        guard text.utf8.count <= 120, InstantSpeech.isSingleCommand(text), !LiveSpeech.hasNegation(text) else { return nil }
        var rest = InstantSpeech.words(text)
        let namesScrolling = rest.contains { ["scroll", "scrolling", "role", "rola", "rolar"].contains($0) }
        guard namesScrolling || last != nil else { return nil }
        if rest.contains("scroll") || rest.contains("scrolling") {
            // Keep Portuguese amounts ("um pouco") and don't reinterpret "right now" as a direction.
            guard !rest.suffix(2).elementsEqual(["right", "now"]) else { return nil }
            let filler: Set<String> = ["um", "uh", "alright", "like", "smooth", "smoothly", "slowly", "now", "please"]
            rest.removeAll(where: filler.contains)
            // "keep scrolling like smooth scrolling" names one scroll, not two.
            if let first = rest.firstIndex(where: { $0.hasPrefix("scroll") }) {
                rest = Array(rest[...first]) + rest[(first + 1)...].filter { $0 != "scrolling" }
            }
        }
        while let first = rest.first, ["and", "then"].contains(first) { rest.removeFirst() }
        let line = rest.joined(separator: " ")
        if isBareScroll(line) { return [LiveScrollStep(direction: last ?? .down, magnitude: .normal)] }
        guard let plan = WakeAndSTTManager.parseLiveScroll(from: line, lastDirection: last, inScrollFlow: last != nil),
              plan.isPureScroll, !plan.steps.isEmpty else { return nil }
        return plan.steps
    }

    private static func isBareScroll(_ text: String) -> Bool {
        ["scroll", "scrolling", "keep scrolling", "can you keep scrolling", "could you keep scrolling"].contains(text)
    }

    // MARK: - Go back

    /// Apps where Command-[ is the standard Back command. Elsewhere it can mean something else, such as outdent.
    static let backApps: Set<String> = ["com.apple.finder", "com.apple.AppStore", "com.apple.systempreferences", "com.apple.Music"]

    static func isGoBack(_ text: String) -> Bool {
        ["go back", "back", "go back please", "take me back", "go back one", "go back a page", "previous page"]
            .contains(LiveSpeech.request(continuation(text)))
    }

    // MARK: - Split sentences

    private static let unfinished: Set<String> = [
        "scroll", "scroll to", "go", "go to", "go to the", "open", "open the", "open up", "close", "close the", "quit", "click", "click on",
        "click the", "click on the", "switch to", "switch to the", "search", "search for", "look for", "type", "play"
    ]

    /// A command that stops where its object or direction should be.
    static func isUnfinished(_ text: String) -> Bool { unfinished.contains(LiveSpeech.request(text)) }

    static let joinWindow: TimeInterval = 5

    /// The whole sentence, when `next` supplies what `previous` was missing.
    static func join(_ previous: String, _ next: String, after seconds: TimeInterval) -> String? {
        guard (0...joinWindow).contains(seconds), isUnfinished(previous), !LiveSpeech.hasNegation(next) else { return nil }
        let tail = words(next)
        guard let first = tail.first, tail.count <= 8 else { return nil }
        let verb = LiveSpeech.request(previous)
        let fresh: Set<String> = ["scroll", "go", "open", "close", "quit", "click", "switch", "search", "look", "type", "play", "stop",
                                  "cancel", "wait", "no", "never", "what", "why", "how", "who", "when", "where", "can", "could", "okay", "actually"]
        guard !fresh.contains(first) else { return nil }
        if verb == "scroll" {
            guard scroll("scroll " + tail.joined(separator: " "), last: nil) != nil else { return nil }
        }
        return verb + " " + next.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
    }

    /// The two halves of a sentence cut by a pause. Judged by timing alone: the words are for the model to read.
    static func resumed(_ previous: String, _ next: String, after seconds: TimeInterval) -> String? {
        let tail = words(next)
        guard !tail.isEmpty, tail.count <= 14, words(previous).count + tail.count <= 60, seconds >= 0,
              seconds - 0.35 * Double(tail.count) <= 2.5, !startsNewJob(next) else { return nil }
        return previous.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,…")))
            + " " + next.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Drops the "and" or "then" that ties a second sentence to the one before it.
    static func continuation(_ text: String) -> String {
        var rest = Substring(text.trimmingCharacters(in: .whitespaces))
        for lead in ["and then ", "and ", "then "] where rest.lowercased().hasPrefix(lead) {
            rest = rest.dropFirst(lead.count)
            break
        }
        return String(rest)
    }

    /// Apps whose main use is searching their own catalog, so "search for X" means search here.
    static let searchApps: Set<String> = ["com.apple.AppStore", "com.apple.Music", "com.apple.TV", "com.apple.podcasts", "com.apple.iBooksX",
                                          "com.apple.Maps", "com.spotify.client"]

    static func opensSearch(_ text: String) -> Bool {
        ["go to search", "go to the search", "open search", "open the search", "click search", "click on search", "go to search bar",
         "go to the search bar", "click the search bar", "click on the search bar", "go to search field"].contains(LiveSpeech.request(text))
    }

    /// The words to look up, when the whole request is a search that names no place to do it.
    static func searchQuery(_ text: String) -> String? {
        guard text.utf8.count <= 160, !text.contains(where: \.isNewline), !LiveSpeech.hasNegation(text),
              !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(text) else { return nil }
        let edges = CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".!?,;:"))
        var rest = text.trimmingCharacters(in: edges)
        let openers = ["and ", "then ", "okay, ", "okay ", "ok ", "now ", "alright, ", "alright ", "um, ", "um ", "uh, ", "uh ", "just ", "please ",
                       "can you ", "could you "]
        while let opener = openers.first(where: rest.lowercased().hasPrefix) {
            rest = rest.dropFirst(opener.count).trimmingCharacters(in: edges)
        }
        guard let verb = ["search up ", "search for ", "look for ", "look up ", "search "].first(where: rest.lowercased().hasPrefix) else { return nil }
        rest = rest.dropFirst(verb.count).trimmingCharacters(in: edges)
        if rest.lowercased().hasSuffix(" please") { rest = rest.dropLast(7).trimmingCharacters(in: edges) }
        let tokens = words(rest)
        // A place to search, something on screen, or a second step needs more than typing.
        let elsewhere: Set<String> = ["google", "youtube", "amazon", "reddit", "github", "online", "web", "internet", "bar", "field",
                                      "it", "this", "that", "these", "those", "my", "for", "on", "in", "through"]
        guard let first = tokens.first(where: { $0 != "the" }), !elsewhere.contains(first), tokens.count <= 12,
              !tokens.contains("then") else { return nil }
        let steps: Set<String> = ["open", "click", "buy", "install", "download", "get", "play", "tell", "show", "pick", "choose", "select", "send"]
        for (word, next) in zip(tokens, tokens.dropFirst()) where word == "and" && steps.contains(next) { return nil }
        if let at = tokens.lastIndex(where: { $0 == "on" || $0 == "in" }), at + 1 < tokens.count {
            let place = tokens[(at + 1)...].filter { $0 != "the" && $0 != "a" }.joined(separator: " ")
            if ["google", "web", "browser", "internet", "new tab", "chrome", "safari", "app store", "here"].contains(place)
                || WakeAndSTTManager.resolveSiteOrAppTarget(for: place) != nil { return nil }
        }
        return rest
    }

    /// A whole new request that opens an app or site by name. Said during a job, it waits for its turn.
    /// "Use Safari instead" and "go to videos" are about the job, so they stay notes.
    static func startsNewJob(_ text: String, isApp: (String) -> Bool = SystemToolsEngine.isInstalled) -> Bool {
        guard text.utf8.count <= 200, !LiveSpeech.hasNegation(text), !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(text) else { return false }
        var rest = words(text)[...]
        let notes: Set<String> = ["instead", "actually", "no", "meant", "mean", "rather"]
        guard !["and", "then", "also"].contains(rest.first ?? ""), notes.isDisjoint(with: rest) else { return false }
        while let lead = closeLeads.first(where: { rest.starts(with: $0) }) { rest = rest.dropFirst(lead.count) }
        guard let verb = [["open", "up"], ["open"], ["launch"], ["go", "to"], ["switch", "to"]].first(where: { rest.starts(with: $0) }) else { return false }
        rest = rest.dropFirst(verb.count)
        if let article = rest.first, ["the", "my"].contains(article) { rest = rest.dropFirst() }
        return (1...3).contains { count in
            guard rest.count >= count else { return false }
            let after = rest.dropFirst(count).first
            guard after == nil || ["and", "then", "app", "to", "for", "in"].contains(after!) else { return false }
            let name = rest.prefix(count).joined(separator: " ")
            return WakeAndSTTManager.resolveSiteOrAppTarget(for: name) != nil || isApp(name)
        }
    }

    /// A few words of approval with nothing to do or answer.
    static func isReaction(_ text: String) -> Bool {
        let said = words(text)
        guard (1...4).contains(said.count) else { return false }
        let good: Set<String> = ["nice", "cool", "great", "perfect", "awesome", "sweet", "wow", "amazing", "good", "beautiful", "excellent", "legal", "boa", "massa"]
        let filler: Set<String> = ["oh", "that's", "this", "is", "very", "so", "really", "pretty", "one", "job", "work", "man", "dude", "bro", "okay", "ok"]
        return said.contains(where: good.contains) && said.allSatisfy { good.contains($0) || filler.contains($0) }
    }

    /// A clear new request that ends a running job instead of being passed to it as a note: closing an app, or a search that names
    /// where to look. "Open the second one" and "scroll down" may well be about the job, so they stay notes.
    static func replacesJob(_ text: String) -> Bool { appToClose(text) != nil || EasyRequest.search(text) != nil }

    /// Requests that are over as soon as they ran, so a new one may replace them instead of steering them.
    static func isSmall(_ text: String) -> Bool {
        isUnfinished(text) || scroll(text, last: nil) != nil || appToClose(text) != nil || isGoBack(text)
    }
}
