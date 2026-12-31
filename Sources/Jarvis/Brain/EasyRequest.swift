import Foundation

/// Everyday wordings of things the Mac can do without a model. Everything here is an exact match on the whole request:
/// a wording that is not listed is left as it was and goes to the main model. All pure, so wrong matches can be tested.
enum EasyRequest {
    // MARK: - Same request, other words

    /// Only commands may lose a polite ending. "Type thanks" and "search for now" mean their last word.
    private static let commandVerbs: Set<String> = [
        "open", "close", "quit", "exit", "go", "switch", "scroll", "pause", "play", "resume", "stop", "skip", "next", "previous", "refresh",
        "reload", "mute", "unmute", "turn", "zoom", "minimize", "maximize", "hide", "take", "copy", "paste", "cut", "undo", "redo", "save",
        "volume", "launch", "new", "reopen", "select", "make", "raise", "lower", "increase", "decrease", "set", "enter", "press", "what",
        "focus", "bold", "italic", "italicize", "underline",
        "abrir", "abre", "fechar", "fecha", "voltar", "recarregar", "aumentar", "diminuir", "desfazer", "refazer",
        "nova", "próxima", "proxima", "aba", "barra", "procurar", "buscar", "reabrir", "ir",
        "negrito", "itálico", "italico", "sublinhado"
    ]
    private static let tails = [" for me", " right now", " real quick", " please", " thanks", " thank you", " now"]

    private static let rewrites: [String: String] = {
        let groups: [(String, [String])] = [
            ("volume up", ["turn the volume up", "turn up the volume", "turn volume up", "turn up volume", "raise the volume", "raise volume",
                           "increase the volume", "make it louder", "turn the sound up", "turn up the sound", "turn it up"]),
            ("volume down", ["turn the volume down", "turn down the volume", "turn volume down", "turn down volume", "lower the volume",
                             "lower volume", "decrease the volume", "make it quieter", "turn the sound down", "turn down the sound",
                             "turn it down"]),
            ("mute audio", ["mute the sound", "mute the volume", "mute the audio", "mute my mac", "mute the mac"]),
            ("unmute audio", ["unmute the sound", "unmute the volume", "unmute the audio", "unmute my mac", "unmute the mac"]),
            ("brightness up", ["turn the brightness up", "turn up the brightness", "increase the brightness", "raise the brightness",
                               "make the screen brighter"]),
            ("brightness down", ["turn the brightness down", "turn down the brightness", "decrease the brightness", "lower the brightness",
                                 "make the screen dimmer", "dim the screen"]),
            ("pause video", ["pause this video", "pause that video", "stop the video", "stop this video"]),
            ("play video", ["play this video", "resume the video", "resume this video", "unpause the video"]),
            ("pause music", ["pause the music", "pause the song", "pause this song", "stop the music", "stop the song"]),
            ("play music", ["play the music", "resume the music", "resume the song"]),
            ("next song", ["skip this song", "skip the song", "skip this track", "play the next song", "go to the next song",
                           "play the next track", "go to the next track"]),
            ("previous song", ["play the previous song", "go to the previous song", "go back to the previous song", "play the last song"]),
            ("minimize window", ["minimize the window", "minimize this", "minimize it", "minimize this app", "minimize the app"]),
            ("maximize window", ["maximize the window", "maximize this", "maximize it"]),
            ("hide app", ["hide the app", "hide the window"]),
            ("full screen", ["make this full screen", "make the video full screen", "make this video full screen",
                             "make the window full screen", "make this window full screen", "go to full screen", "go fullscreen",
                             "make it fullscreen"]),
            ("exit full screen", ["exit fullscreen", "close full screen", "go out of full screen"]),
            ("switch to the next tab", ["go to the tab on the right", "switch to the tab on the right", "go one tab over"]),
            ("switch to the previous tab", ["go to the tab on the left", "switch to the tab on the left"]),
            ("reopen tab", ["reopen that tab", "reopen the last tab", "reopen the closed tab", "reopen the last closed tab",
                            "reopen the tab i just closed", "open the tab i just closed", "open the last tab i closed"]),
            ("new tab", ["open me a new tab", "make a new tab", "open up a new tab"]),
            ("copy that", ["copy this", "copy it"]), ("paste that", ["paste it", "paste it here", "paste here"]),
            ("undo that", ["undo it", "undo this"]), ("redo that", ["redo it", "redo this"]),
            ("save file", ["save it", "save this", "save the file", "save this file", "save the document", "save this document"]),
            ("select all", ["select everything", "select it all", "select all of it"]),
            ("zoom in", ["zoom in a bit", "zoom in a little", "zoom in a little bit", "zoom in more"]),
            ("zoom out", ["zoom out a bit", "zoom out a little", "zoom out a little bit", "zoom out more"]),
            ("scroll to top", ["scroll to the top", "go to the top", "go to the top of the page", "scroll to the top of the page",
                               "go back to the top", "scroll back to the top"]),
            ("scroll to bottom", ["scroll to the bottom", "go to the bottom", "go to the bottom of the page", "scroll to the bottom of the page"]),
            ("page down", ["scroll down a page", "scroll down one page", "scroll down a full page", "go down a page",
                           "scroll a page down"]),
            ("page up", ["scroll up a page", "scroll up one page", "scroll up a full page", "go up a page",
                         "scroll a page up"]),
            ("refresh page", ["refresh it", "refresh this", "reload it", "reload this"]),
            ("go back", ["go back to the previous page", "go back to the last page", "go back one page", "go to the previous page"]),
            ("dark mode on", ["turn on dark mode", "turn dark mode on", "go to dark mode"]),
            ("dark mode off", ["turn off dark mode", "turn dark mode off", "turn on light mode", "turn light mode on", "go to light mode"]),
            ("address bar", ["go to address bar", "go to the address bar", "focus address bar", "barra de endereço", "barra de endereco",
                             "ir para barra de endereço", "ir para barra de endereco"]),
            ("find on page", ["procurar na página", "procurar na pagina", "buscar na página", "buscar na pagina"]),
            ("bold text", ["bold", "make it bold", "bold that", "bold this", "negrito"]),
            ("italic text", ["italic", "italicize", "italicize that", "make it italic", "itálico", "italico"]),
            ("underline text", ["underline", "underline that", "underline this", "sublinhado"]),
            ("new tab", ["nova aba"]),
            ("switch to the next tab", ["próxima aba", "proxima aba"]),
            ("switch to the previous tab", ["aba anterior"]),
            ("reopen tab", ["reabrir aba"]),
            ("refresh page", ["recarregar página", "recarregar pagina"]),
            ("go back", ["voltar", "voltar página", "voltar pagina"]),
            ("volume up", ["aumentar volume"]),
            ("volume down", ["diminuir volume"]),
            ("zoom in", ["aumentar zoom"]),
            ("zoom out", ["diminuir zoom"]),
            ("undo that", ["desfazer"]),
            ("redo that", ["refazer"])
        ]
        var result: [String: String] = [:]
        for (known, others) in groups { for other in others { result[other] = known } }
        return result
    }()

    /// The request in the words the local fast path knows, or unchanged.
    static func simplify(_ text: String) -> String {
        guard text.utf8.count <= 112, InstantSpeech.isSingleCommand(text), !LiveSpeech.hasNegation(text) else { return text }
        let edges = CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".!?,;:"))
        guard let verb = lead(text), commandVerbs.contains(verb) else { return text }
        var rest = text.trimmingCharacters(in: edges)
        while let tail = tails.first(where: { rest.lowercased().hasSuffix($0) }), rest.utf8.count > tail.utf8.count {
            rest = rest.dropLast(tail.count).trimmingCharacters(in: edges)
        }
        var known = LiveSpeech.request(rest)
        if let found = rewrites[known] { return found }
        // "Turn the volume down a little" asks for one normal step.
        for amount in [" a little bit", " a little", " a bit", " some more", " more"] where known.hasSuffix(amount) {
            known.removeLast(amount.count)
            if let found = rewrites[known], found.hasPrefix("volume") || found.hasPrefix("brightness") { return found }
        }
        return rest
    }

    private static let steps: Set<String> = [
        "volume up", "volume down", "mute audio", "unmute audio", "brightness up", "brightness down", "pause video", "play video", "pause music",
        "play music", "next song", "previous song", "minimize window", "maximize window", "full screen", "exit full screen",
        "switch to the next tab", "switch to the previous tab", "reopen tab", "new tab", "zoom in", "zoom out", "refresh page", "dark mode on",
        "dark mode off", "page down", "page up"
    ]

    /// A known wording that nobody goes on from, so Live can act on a short pause. "Copy this" and "go to the top" can continue
    /// ("into my notes", "story"), so they keep the normal wait.
    static func isWhole(_ text: String) -> Bool {
        let request = LiveSpeech.request(text)
        if ["go to search", "open search", "open app store", "open the app store"].contains(request) { return true }
        guard let last = request.split(separator: " ").last, !["this", "it", "more"].contains(last) else { return false }
        let known = simplify(text)
        return rewrites[request] == known ? steps.contains(known) : known != text && steps.contains(known)
    }

    private static func lead(_ text: String) -> String? {
        LiveSpeech.request(text).split(separator: " ").map(String.init).first { !["uh", "um", "so", "well", "just", "now"].contains($0) }
    }

    /// "Set the volume to 30" as 0 to 100.
    static func volume(_ text: String) -> Int? {
        guard !LiveSpeech.hasNegation(text) else { return nil }
        var words = LiveSpeech.request(text).split(separator: " ").map(String.init)
        if let last = words.last, last == "percent" { words.removeLast() }
        guard let amount = words.popLast() else { return nil }
        let leads = ["set the volume to", "set volume to", "turn the volume to", "turn the volume up to", "turn the volume down to",
                     "turn volume to", "put the volume at", "put the volume to", "volume", "volume to", "volume at", "change the volume to"]
        guard leads.contains(words.joined(separator: " ")) else { return nil }
        let spoken = ["zero": 0, "ten": 10, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80,
                      "ninety": 90, "half": 50, "max": 100, "maximum": 100, "full": 100]
        guard let value = spoken[amount] ?? Int(amount.filter { $0 != "%" }), (0...100).contains(value) else { return nil }
        return value
    }

    /// "Tab 3", "go to the second tab", "ir para aba 2", "última aba" -> 1...9 (Cmd+1..9).
    static func browserTabNumber(_ text: String) -> Int? {
        guard text.utf8.count <= 64, InstantSpeech.isSingleCommand(text), !LiveSpeech.hasNegation(text),
              !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(text) else { return nil }
        var body = LiveSpeech.request(text)
        for prefix in ["go to ", "switch to ", "open ", "ir para ", "vai para ", "vá para ", "va para ", "muda para ",
                       "mudar para ", "trocar para ", "abre "] where body.hasPrefix(prefix) {
            body.removeFirst(prefix.count)
            break
        }
        for article in ["the ", "a "] where body.hasPrefix(article) {
            body.removeFirst(article.count)
            break
        }
        switch body {
        case "first tab", "primeira aba": return 1
        case "second tab", "segunda aba": return 2
        case "third tab", "terceira aba": return 3
        case "fourth tab", "quarta aba": return 4
        case "fifth tab", "quinta aba": return 5
        case "last tab", "última aba", "ultima aba": return 9
        default: break
        }
        let parts = body.split(separator: " ")
        guard parts.count == 2, ["tab", "aba"].contains(parts[0]),
              let num = Int(parts[1]), (1...9).contains(num) else { return nil }
        return num
    }

    /// Fixed allowlist of standard macOS folders for instant local opening (OpenSky `app/commands.js`).
    static func safeFolder(_ text: String) -> URL? {
        guard text.utf8.count <= 64, !text.contains(where: \.isNewline), !LiveSpeech.hasNegation(text),
              !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(text) else { return nil }
        var body = LiveSpeech.request(text)
        for verb in ["open ", "show ", "abrir ", "abre "] where body.hasPrefix(verb) {
            body.removeFirst(verb.count)
            if body.hasPrefix("the ") { body.removeFirst(4) }
            else if body.hasPrefix("my ") { body.removeFirst(3) }
            let home = FileManager.default.homeDirectoryForCurrentUser
            switch body {
            case "downloads": return home.appendingPathComponent("Downloads")
            case "desktop", "mesa": return home.appendingPathComponent("Desktop")
            case "documents", "documentos": return home.appendingPathComponent("Documents")
            case "applications", "aplicativos": return URL(fileURLWithPath: "/Applications")
            default: return nil
            }
        }
        return nil
    }

    // MARK: - Search somewhere

    enum Place: Equatable {
        /// A site with a search address: "search youtube for" and friends.
        case site(String)
        /// An app whose main use is searching. See `FollowUp.searchApps`.
        case app(String)
    }

    private static let places: [String: Place] = [
        "youtube": .site("youtube"), "google": .site("google"), "github": .site("github"), "reddit": .site("reddit"), "amazon": .site("amazon"),
        "app store": .app("App Store"), "apple music": .app("Music"), "spotify": .app("Spotify"), "podcasts": .app("Podcasts"),
        "apple podcasts": .app("Podcasts"), "apple maps": .app("Maps")
    ]

    /// "Open App Store and search for timers", "search for timers on YouTube", "search the App Store for timers".
    static func search(_ text: String) -> (place: Place, query: String)? {
        guard text.utf8.count <= 160, !text.contains(where: \.isNewline), !LiveSpeech.hasNegation(text),
              !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(text) else { return nil }
        let edges = CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".!?,;:"))
        var rest = text.trimmingCharacters(in: edges)
        let openers = ["okay, ", "okay ", "ok ", "alright, ", "alright ", "um, ", "um ", "uh, ", "uh ", "so ", "now ", "just ", "please ",
                       "can you ", "could you ", "and ", "then "]
        while let opener = openers.first(where: rest.lowercased().hasPrefix) { rest = rest.dropFirst(opener.count).trimmingCharacters(in: edges) }
        if rest.lowercased().hasSuffix(" please") { rest = rest.dropLast(7).trimmingCharacters(in: edges) }

        func place(_ name: String) -> Place? {
            var name = name.lowercased().trimmingCharacters(in: edges)
            if name.hasPrefix("the ") { name.removeFirst(4) }
            if name.hasSuffix(" app") { name.removeLast(4) }
            return places[name]
        }
        // Every query must also pass the rules for a plain search, so a second step or "my email" is not typed as words.
        func checked(_ found: Place?, _ query: String) -> (place: Place, query: String)? {
            guard let found, let query = FollowUp.searchQuery("search for " + query) else { return nil }
            return (found, query)
        }

        if let verb = ["open up ", "open ", "go to ", "launch ", "switch to ", "pull up "].first(where: rest.lowercased().hasPrefix) {
            let body = String(rest.dropFirst(verb.count))
            for joint in [", and then ", " and then ", ", and ", " and ", ", then ", " then ", ", "] {
                guard let cut = body.range(of: joint, options: .caseInsensitive) else { continue }
                let tail = String(body[cut.upperBound...])
                guard let found = place(String(body[..<cut.lowerBound])),
                      let verb = ["search up ", "search for ", "look for ", "look up ", "search "].first(where: tail.lowercased().hasPrefix)
                else { return nil }
                return checked(found, String(tail.dropFirst(verb.count)))
            }
            return nil
        }
        guard let verb = ["search up ", "search for ", "look for ", "look up ", "search "].first(where: rest.lowercased().hasPrefix) else { return nil }
        let body = String(rest.dropFirst(verb.count))
        if verb == "search ", let cut = body.range(of: " for ", options: .caseInsensitive), let found = place(String(body[..<cut.lowerBound])) {
            return checked(found, String(body[cut.upperBound...]))
        }
        for joint in [" on ", " in "] {
            guard let cut = body.range(of: joint, options: [.caseInsensitive, .backwards]),
                  let found = place(String(body[cut.upperBound...])) else { continue }
            return checked(found, String(body[..<cut.lowerBound]))
        }
        return nil
    }

    // MARK: - Go to something on screen

    /// Names to look for, best first, when the whole request asks to go to one named tab, link or button.
    /// "Click X" is an instruction to press. "Go to X" is looser, so anything that sends, buys, removes or signs out is left out.
    static func destination(_ text: String) -> [String] {
        guard text.utf8.count <= 80, !text.contains(where: \.isNewline), !LiveSpeech.hasNegation(text),
              !LiveSpeech.intent(text).wantsAnswer, !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(text) else { return [] }
        var words = LiveSpeech.request(simplify(text)).split(separator: " ").map(String.init)[...]
        while let first = words.first, ["uh", "um", "so", "now", "just", "and", "then"].contains(first) { words = words.dropFirst() }
        let leads = [["go", "back", "to"], ["go", "over", "to"], ["go", "to"], ["go", "into"], ["take", "me", "to"], ["switch", "to"], ["show", "me"],
                     ["open", "up"], ["open"], ["show"], ["select"], ["choose"], ["pick"]]
        guard let lead = leads.first(where: { words.starts(with: $0) }) else { return [] }
        words = words.dropFirst(lead.count)
        if let first = words.first, ["the", "my"].contains(first) { words = words.dropFirst() }
        guard (1...5).contains(words.count) else { return [] }
        let unclear: Set<String> = ["it", "this", "that", "these", "those", "here", "there", "one", "ones", "first", "second", "third", "fourth",
                                    "fifth", "last", "next", "previous", "other", "another", "new", "all", "everything", "something", "how", "what",
                                    "why", "where", "when", "which", "if"]
        let risky: Set<String> = ["send", "submit", "post", "publish", "share", "buy", "purchase", "pay", "order", "checkout", "subscribe",
                                  "unsubscribe", "delete", "remove", "erase", "trash", "discard", "reset", "clear", "cancel", "confirm", "accept",
                                  "agree", "allow", "approve", "install", "update", "transfer", "deactivate", "disable", "out", "logout", "signout",
                                  "block", "report", "leave", "close", "quit"]
        guard unclear.isDisjoint(with: words), risky.isDisjoint(with: words) else { return [] }
        var names = [words.joined(separator: " ")]
        if words.count > 1, let last = words.last, ["tab", "section", "page", "button", "link", "menu", "screen"].contains(last) {
            names.append(words.dropLast().joined(separator: " "))
        }
        return names.filter { !NamedClick.key($0).isEmpty }
    }

    /// One exact, unique tab, link or button. A name that matches two controls is not a match.
    static func match(_ names: [String], in controls: [Swooplet.Control]) -> AXNodeSnapshot? {
        let targets = controls.filter { $0.kind == "button" || $0.kind == "menu" }
        for name in names where targets.contains(where: { NamedClick.key($0.node.title) == NamedClick.key(name) }) {
            return NamedClick.match(name, in: targets)
        }
        return nil
    }
}
