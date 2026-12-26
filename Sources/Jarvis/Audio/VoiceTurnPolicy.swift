import Foundation
import os

// Pure, testable turn-taking decisions for the voice loop: who is being addressed, when an
// utterance has ended, and whether a short reply answers Mindsurf's own question. Nothing in this
// file touches audio, the main actor or the network, so the regression harness can replay
// transcripts through it faster than real time.

// MARK: - Dormant wake: direct address only

/// Result of looking for a wake word in a transcript while Mindsurf is dormant.
public enum DormantWakeDecision: Equatable, Sendable {
    /// No wake word, or only mentions of it ("the Mindsurf team", "I told Mindsurf").
    case none
    /// The speaker addressed Mindsurf. `command` is what followed (empty for a bare wake).
    case direct(command: String)
    /// The wake word ended the transcript with one unexplained word before it ("a mindsurf").
    /// Wake only if no further words arrive within `ambiguousBareWakeDelayMs`.
    case ambiguousBare
}

public extension WakeAndSTTManager {

    /// Decides whether a dormant transcript addresses Mindsurf directly.
    ///
    /// A wake word counts as an address when it opens the utterance (after optional lead-ins such
    /// as "hey" or "okay so"), follows a sentence boundary, or is followed by a command cue
    /// ("Mindsurf open ...", "Mindsurf, can you ..."). A wake word that sits mid-sentence with no
    /// command after it, or right after a determiner, copula or title ("the Mindsurf team",
    /// "this is Mindsurf", "Detective Mindsurf"), is a mention and never wakes.
    nonisolated static func classifyDormantWake(
        in transcript: String,
        wakeWord: String,
        lexicon: VoiceLexicon.Resolved = VoiceLexicon.active
    ) -> DormantWakeDecision {
        let matches = findWakeMatchRanges(in: transcript, wakeWord: wakeWord)
        guard !matches.isEmpty else { return .none }
        let tokens = tokenizeWithRanges(transcript)
        guard !tokens.isEmpty else { return .none }

        let trimChars = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)

        func norm(_ raw: String) -> String {
            raw.lowercased()
                .replacingOccurrences(of: "’", with: "'")
                .filter { ($0 >= "a" && $0 <= "z") || $0 == "'" }
        }
        func hasSentenceBoundary(_ start: String.Index, _ end: String.Index) -> Bool {
            guard start < end else { return false }
            return transcript[start..<end].contains(where: { $0 == "." || $0 == "!" || $0 == "?" || $0 == ";" || $0 == "\n" })
        }

        enum Kind { case direct, ambiguous, mention }

        func classify(_ range: Range<String.Index>) -> Kind {
            guard let startIdx = tokens.firstIndex(where: { $0.range.lowerBound == range.lowerBound }),
                  let endIdx = tokens.lastIndex(where: { $0.range.upperBound == range.upperBound }) else {
                return .mention
            }

            let nextNorm: String? = {
                guard endIdx + 1 < tokens.count,
                      !hasSentenceBoundary(tokens[endIdx].range.upperBound, tokens[endIdx + 1].range.lowerBound) else {
                    return nil
                }
                return norm(tokens[endIdx + 1].text)
            }()
            let next2Norm: String? = {
                guard nextNorm != nil, endIdx + 2 < tokens.count,
                      !hasSentenceBoundary(tokens[endIdx + 1].range.upperBound, tokens[endIdx + 2].range.lowerBound) else {
                    return nil
                }
                return norm(tokens[endIdx + 2].text)
            }()
            let hasFollowingWord = endIdx + 1 < tokens.count
            let commandCue: Bool = {
                guard let next = nextNorm else { return false }
                if lexicon.coreActionVerbs.contains(next) { return true }
                return lexicon.politeModalStarters.contains(next) && next2Norm == "you"
            }()

            // Opens the utterance (only lead-ins such as "hey" or "okay so" before it).
            if startIdx == 0 { return .direct }
            let preceding = tokens[0..<startIdx].map { norm($0.text) }
            if preceding.allSatisfy({ lexicon.leadInWords.contains($0) }) { return .direct }

            // Opens a new sentence.
            if hasSentenceBoundary(tokens[startIdx - 1].range.upperBound, range.lowerBound) { return .direct }

            let prev = preceding[preceding.count - 1]
            let prevIsMentionMarker = lexicon.nonAddressPrecedingWords.contains(prev) || lexicon.titleWords.contains(prev)
            if prevIsMentionMarker {
                // "a mindsurf open youtube": a small recognizer can hear "hey" as "a". Only that one
                // leading slot is forgiven, and only with a command or a bare wake after it.
                guard startIdx == 1, prev == "a" else { return .mention }
                if commandCue { return .direct }
                return hasFollowingWord ? .mention : .ambiguous
            }

            // Some other word precedes the wake word mid-sentence ("see you at five mindsurf ...").
            if commandCue { return .direct }
            if !hasFollowingWord && startIdx == 1 { return .ambiguous }
            return .mention
        }

        func remainder(after range: Range<String.Index>) -> String {
            String(transcript[range.upperBound...]).trimmingCharacters(in: trimChars)
        }

        let classified = matches.map { (range: $0, kind: classify($0)) }
        let directs = classified.filter { $0.kind == .direct }.map(\.range)
        if let lastWithCommand = directs.last(where: { !remainder(after: $0).isEmpty }) {
            return .direct(command: remainder(after: lastWithCommand))
        }
        if let lastDirect = directs.last {
            return .direct(command: remainder(after: lastDirect))
        }
        if let last = classified.last, last.kind == .ambiguous {
            return .ambiguousBare
        }
        return .none
    }

    /// The part of a wake phrase worth biasing the recognizer toward while dormant: the name,
    /// without a leading greeting ("hey mindsurf" biases "mindsurf" only, so "hey" is not over-heard).
    nonisolated static func wakeBiasPhrase(
        for wakeWord: String,
        lexicon: VoiceLexicon.Resolved = VoiceLexicon.active
    ) -> String {
        let words = wakeWord
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        let core = words.drop(while: { lexicon.vocativeGreetings.contains($0) })
        // Nothing to strip (or nothing left): keep the phrase exactly as the user typed it.
        guard !core.isEmpty, core.count < words.count else { return wakeWord }
        return core.joined(separator: " ")
    }
}

// MARK: - Endpointing

/// How long Mindsurf waits in silence before treating an utterance as finished.
public enum VoiceEndpointPolicy {

    public struct Context: Equatable, Sendable {
        public var usingEarlybird: Bool
        public var isSteering: Bool
        public var isLiveDictating: Bool
        public var isPureLiveScroll: Bool
        public var isLiveSession: Bool

        var isLiveCommand: Bool {
            isLiveSession && !isSteering && !isLiveDictating && !isPureLiveScroll
        }

        public init(
            usingEarlybird: Bool,
            isSteering: Bool = false,
            isLiveDictating: Bool = false,
            isPureLiveScroll: Bool = false,
            isLiveSession: Bool = false
        ) {
            self.usingEarlybird = usingEarlybird
            self.isSteering = isSteering
            self.isLiveDictating = isLiveDictating
            self.isPureLiveScroll = isPureLiveScroll
            self.isLiveSession = isLiveSession
        }
    }

    private static let edgeTrim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?,;:"))

    /// True when `partial` is a complete command that is safe to commit early: a listed instant
    /// command, or a navigation lead followed by a known app or site ("open YouTube").
    /// Destructive commands (close, quit, delete) are never on this path.
    public static func isCompleteInstantCommand(
        _ partial: String,
        lexicon: VoiceLexicon.Resolved = VoiceLexicon.active
    ) -> Bool {
        var low = partial.lowercased().trimmingCharacters(in: edgeTrim)
        guard !low.isEmpty, !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(low) else { return false }
        for polite in ["please ", "can you ", "could you "] where low.hasPrefix(polite) {
            low = String(low.dropFirst(polite.count)).trimmingCharacters(in: edgeTrim)
            break
        }
        if low.hasSuffix(" please") {
            low = String(low.dropLast(" please".count)).trimmingCharacters(in: edgeTrim)
        }
        if DesktopLaunch.parse(partial, speech: true) != nil { return true }
        if lexicon.instantCommands.contains(low) { return true }

        for prefix in lexicon.lexicon.endpoint.instantNavigationPrefixes where low.hasPrefix(prefix) {
            var target = String(low.dropFirst(prefix.count)).trimmingCharacters(in: edgeTrim)
            for article in ["the ", "my "] where target.hasPrefix(article) {
                target = String(target.dropFirst(article.count)).trimmingCharacters(in: edgeTrim)
            }
            for suffix in [" app", " website", " site"] where target.hasSuffix(suffix) {
                target = String(target.dropLast(suffix.count)).trimmingCharacters(in: edgeTrim)
            }
            if !target.isEmpty,
               target.split(separator: " ").count <= 2,
               WakeAndSTTManager.resolveSiteOrAppTarget(for: target) != nil {
                return true
            }
        }
        return false
    }

    /// These complete questions sometimes end in a preposition. Keep the
    /// ordinary continuation hold for shorter prefixes and longer clauses.
    private static func completeLiveQuestion(_ partial: String) -> Bool {
        guard partial.utf8.count <= 112 else { return false }
        var text = partial.lowercased().trimmingCharacters(in: edgeTrim)
            .replacingOccurrences(of: "’", with: "'")
        if text.contains("  ") {
            text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        for lead in ["please ", "please, ", "can you ", "could you "] where text.hasPrefix(lead) {
            text.removeFirst(lead.count)
            break
        }
        if text.hasSuffix(" please") {
            text.removeLast(" please".count)
            text = text.trimmingCharacters(in: edgeTrim)
        }
        if text.hasPrefix("what's ") || text.hasPrefix("whats ") {
            text = "what is " + text.drop(while: { $0 != " " }).dropFirst()
        }
        switch text {
        case "what am i looking at", "what are we looking at", "what is going on",
             "what page am i on", "what tab am i on", "what site am i on",
             "what is this about", "what is that about", "what is this for", "what is that for",
             "what is on my screen", "what is on the screen", "what can i click on",
             "what did i click on", "what did i just click on", "what did i just open",
             "which tab did i just open", "what does this do", "what does that do",
             "what does this mean", "what does that mean", "what does this say", "what does that say",
             "tell me what this says", "tell me what that says", "why did that happen",
             "summarize this page", "summarize this screen", "read this page",
             "explain this page", "describe this screen", "describe this window":
            return true
        default:
            guard (text.hasPrefix("what is this ") || text.hasPrefix("what is that ")),
                  text.hasSuffix(" for") else { return false }
            switch text.dropFirst("what is this ".count).dropLast(" for".count) {
            case "button", "icon", "option", "setting", "switch", "tool", "key", "menu",
                 "control", "app", "link", "field", "shortcut", "checkbox", "slider":
                return true
            default: return false
            }
        }
    }

    struct Decision {
        let targetMs: Int
        let wordCount: Int
        let isTrailing: Bool
        let timing: LiveSpeech.Timing
        /// A whole command that runs on this Mac, so there is nothing left to wait for.
        var isKnownCommand = false

        func adjustedTarget(probability: Float) -> Int {
            let adjusted = Int(SmartTurnController.adjustedSilenceMs(
                baseMs: Double(targetMs), probability: probability
            ).rounded())
            return timing.adjusted(isTrailing && probability < 0.72 ? max(targetMs, adjusted) : adjusted)
        }
    }

    static func decision(for partial: String, context: Context,
                         lexicon: VoiceLexicon.Resolved = VoiceLexicon.active) -> Decision {
        let endpoint = lexicon.endpoint
        let engine = context.usingEarlybird ? endpoint.earlybird : endpoint.apple
        let wordCount = partial.split(separator: " ").count
        let request = context.isLiveCommand ? LiveSpeech.request(partial) : ""
        let complete = context.isLiveCommand && completeLiveQuestion(partial)
        let desktop = context.isLiveCommand && (DesktopLaunch.parse(partial, speech: true) != nil ||
            request == "show my desk top" || request == "show the desk top" || request == "show desk top")
        let keepTab = request.contains("tabs ") && OtherTabs.requested(request)
        let isTrailing = !complete && !desktop && !keepTab && WakeAndSTTManager.hasTrailingContinuationWord(partial)
        func result(_ ms: Int, instant: Bool = false) -> Decision {
            let timing = context.isLiveCommand
                ? LiveSpeech.timing(request: request, trailing: isTrailing, instant: instant, question: complete)
                : LiveSpeech.Timing()
            return Decision(targetMs: timing.adjusted(ms), wordCount: wordCount, isTrailing: isTrailing, timing: timing, isKnownCommand: instant)
        }
        if context.isPureLiveScroll { return result(endpoint.pureScrollMs) }
        if context.isSteering {
            if isTrailing { return result(endpoint.steeringTrailingMs) }
            return result(wordCount <= 2 ? endpoint.steeringShortMs : endpoint.steeringMs)
        }
        if context.isLiveDictating { return result(engine.liveDictationMs) }
        if isTrailing { return result(endpoint.trailingContinuationMs) }
        if complete { return result(engine.instantCommandMs) }
        if desktop { return result(engine.instantCommandMs, instant: true) }
        if context.isLiveCommand, wordCount >= 3, let browser = InstantBrowser.action(for: partial) {
            switch browser {
            case .nextTab, .previousTab, .back:
                return result(min(engine.instantCommandMs, context.usingEarlybird ? 210 : 250), instant: true)
            case .find, .newTab:
                return result(engine.instantCommandMs, instant: true)
            case .forward, .reload, .hardReload:
                break
            }
        }
        if isCompleteInstantCommand(partial, lexicon: lexicon) || (context.isLiveCommand && LiveSpeech.command(partial) != partial) {
            if context.isLiveSession {
                switch partial.lowercased().trimmingCharacters(in: edgeTrim) {
                case "next tab", "previous tab", "zoom in", "zoom out", "reset zoom",
                     "volume up", "volume down", "brightness up", "brightness down":
                    return result(min(engine.instantCommandMs, context.usingEarlybird ? 210 : 250), instant: true)
                default: break
                }
            }
            return result(engine.instantCommandMs, instant: true)
        }
        if context.isLiveCommand, EasyRequest.isWhole(partial) { return result(engine.instantCommandMs, instant: true) }
        if context.isLiveCommand && wordCount >= 4 {
            // Bounded, read-only requests. Leave ambiguous references and
            // requests that can send, edit or delete on the longer path.
            let readOnly = ["search ", "find ", "look up ", "summarize ", "explain ", "describe "]
            if readOnly.contains(where: request.hasPrefix) {
                return result(min(engine.fourPlusWordsMs, engine.instantCommandMs + 60))
            }
        }
        if wordCount <= 2 { return result(engine.shortMs) }
        if wordCount == 3 { return result(engine.threeWordsMs) }
        return result(engine.fourPlusWordsMs)
    }

    /// Applied only to live microphone pauses after a second decoder confirms the same
    /// complete request, or to exact reversible shortcuts. No partial can dispatch here.
    static func livePauseCap(_ text: String, refined: String?, probability: Float?) -> Int? {
        guard probability.map({ $0 >= 0.72 }) ?? true, text.utf8.count <= 128,
              !text.contains(where: \.isNewline) else { return nil }
        let request = LiveSpeech.request(text)
        if let refined, LiveSpeech.request(refined) != request { return nil }
        switch request {
        case "next tab", "previous tab", "zoom in", "zoom out", "reset zoom",
             "volume up", "volume down", "brightness up", "brightness down",
             "próxima aba", "proxima aba", "aba anterior": return 180
        default: break
        }
        guard refined != nil else { return nil }
        if let intent = TargetIntent.parse(text), !LiveSpeech.hasNegation(text) {
            switch intent {
            case .control, .qualified: return 210
            case .post: break // wait for a possible title or ordinal correction
            }
        }
        if completeLiveQuestion(text) { return 250 }
        if LiveSpeech.portugueseLaunch(text) != nil { return 220 }
        switch request {
        case "open safari", "open google chrome", "open chrome", "open notes",
             "open codex", "open chatgpt", "open visual studio code", "open app store":
            return 220
        case "find on this page", "go back a page", "go to the next tab", "switch to the previous tab",
             "go to the previous tab", "switch to the next tab", "what time is it":
            return 200
        default: return nil
        }
    }

    /// Offline replay of the stable Live gate. Does not include VAD or recognition time.
    public static func stableLiveTarget(_ text: String, refined: String?, context: Context) -> Int {
        let d = decision(for: text, context: context)
        guard context.isLiveCommand, !d.isTrailing,
              let cap = livePauseCap(text, refined: refined, probability: nil) else { return d.targetMs }
        if cap == 210 && refined != nil { return min(d.targetMs, cap) }
        return max(d.timing.minimum, min(d.targetMs, cap))
    }

    /// Silence (after the last word) that ends the utterance.
    public static func targetSilenceMs(
        for partial: String,
        context: Context,
        lexicon: VoiceLexicon.Resolved = VoiceLexicon.active
    ) -> Int {
        decision(for: partial, context: context, lexicon: lexicon).targetMs
    }

    /// Fallback commit timer for when room noise keeps the VAD open and no silence is reported.
    public static func fallbackSilenceMs(
        for partial: String,
        context: Context? = nil,
        lexicon: VoiceLexicon.Resolved = VoiceLexicon.active
    ) -> Int {
        let endpoint = lexicon.endpoint
        if WakeAndSTTManager.hasTrailingContinuationWord(partial),
           !(context?.isLiveCommand == true && (completeLiveQuestion(partial) || OtherTabs.requested(partial))) {
            return endpoint.fallbackTrailingMs
        }
        let wordCount = partial.split(separator: " ").count
        let base = wordCount <= 3 ? endpoint.fallbackShortMs : endpoint.fallbackCompleteMs
        guard let context, context.isLiveCommand else { return base }
        return max(base, decision(for: partial, context: context, lexicon: lexicon).timing.minimum)
    }
}

// MARK: - Short answers to Mindsurf's own questions

/// While a clarifying question from Mindsurf is on screen, one-word replies ("yes", "no", "okay",
/// "the second one") are answers, not open-mic noise. The window is opened when such a reply is
/// shown and closes when it is dismissed, answered or times out.
public enum ShortAnswerWindow {
    private static let deadline = OSAllocatedUnfairLock<CFAbsoluteTime>(initialState: 0)

    /// True when a reply reads as a question the user is expected to answer.
    /// Ignores `?` inside `http://` or `https://` URL query strings.
    public static func replyInvitesAnswer(_ reply: String) -> Bool {
        guard reply.contains("?") else { return false }
        let stripped = strippingURLsPreservingTrailingQuestionMark(reply)
        return stripped.contains("?")
    }

    private static func strippingURLsPreservingTrailingQuestionMark(_ text: String) -> String {
        let lower = text.lowercased()
        guard lower.contains("http://") || lower.contains("https://") else { return text }
        var out = ""
        out.reserveCapacity(text.count)
        var cursor = text.startIndex
        while cursor < text.endIndex {
            let remaining = text[cursor...]
            let httpRange = remaining.range(of: "http://", options: .caseInsensitive)
            let httpsRange = remaining.range(of: "https://", options: .caseInsensitive)
            let nextRange: Range<String.Index>?
            switch (httpRange, httpsRange) {
            case let (a?, b?):
                nextRange = a.lowerBound <= b.lowerBound ? a : b
            case let (a?, nil):
                nextRange = a
            case let (nil, b?):
                nextRange = b
            case (nil, nil):
                nextRange = nil
            }
            guard let urlStart = nextRange else {
                out.append(contentsOf: remaining)
                break
            }
            out.append(contentsOf: text[cursor..<urlStart.lowerBound])
            var urlEnd = urlStart.upperBound
            while urlEnd < text.endIndex {
                let ch = text[urlEnd]
                if ch.isWhitespace || ch == ")" || ch == "]" || ch == ">" || ch == "\"" || ch == "'" {
                    break
                }
                urlEnd = text.index(after: urlEnd)
            }
            while urlEnd > urlStart.upperBound {
                let prev = text.index(before: urlEnd)
                if text[prev] == "?" {
                    urlEnd = prev
                } else {
                    break
                }
            }
            cursor = urlEnd
        }
        return out
    }

    public static func open(forSeconds seconds: Double, now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) {
        let clamped = min(60.0, max(1.0, seconds))
        deadline.withLock { $0 = now + clamped }
    }

    public static func close() {
        deadline.withLock { $0 = 0 }
    }

    public static func isOpen(now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) -> Bool {
        deadline.withLock { $0 > now }
    }

    /// Thread-safe snapshot used as the default for `isTrivialOpenSessionNoise(allowShortAnswers:)`.
    public static var isOpenNow: Bool { isOpen() }

    /// True when every word of `text` is a recognised short answer (at most three words).
    public static func isShortAnswer(
        _ text: String,
        lexicon: VoiceLexicon.Resolved = VoiceLexicon.active
    ) -> Bool {
        let trimChars = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        let words = text.lowercased()
            .trimmingCharacters(in: trimChars)
            .split(whereSeparator: { !$0.isLetter && $0 != "'" })
            .map(String.init)
        guard !words.isEmpty, words.count <= 3 else { return false }
        let politeOrArticle: Set<String> = ["please", "the", "one", "that", "this", "it", "do", "thanks"]
        let hasAnswerWord = words.contains { lexicon.shortAnswerWords.contains($0) }
        return hasAnswerWord && words.allSatisfy { lexicon.shortAnswerWords.contains($0) || politeOrArticle.contains($0) }
    }
}

// MARK: - "Was that meant for me?" (local, no cloud key)

/// Conservative local check for open-mic speech that never used the wake word. It runs on the
/// transcript alone, so side-conversation filtering no longer depends on a cloud helper key.
///
/// The check is deliberately biased toward `.unclear`: only speech with clear conversational
/// shape and no request in it is called side chatter.
public enum OpenMicAddressee {

    public enum Verdict: Equatable, Sendable {
        /// Reads as a command or request to an assistant.
        case addressed
        /// Could be either; treated as addressed for idle commands.
        case unclear
        /// Reads as conversation with someone else.
        case sideChatter
    }

    private static let commandVerbs: Set<String> = [
        "open", "close", "click", "double", "right", "type", "scroll", "go", "search", "find", "show",
        "play", "pause", "resume", "switch", "copy", "paste", "cut", "undo", "redo", "send", "reply",
        "write", "read", "summarize", "summarise", "explain", "translate", "rewrite", "delete", "move",
        "drag", "select", "press", "hit", "tap", "zoom", "mute", "unmute", "save", "download",
        "refresh", "reload", "minimize", "maximize", "quit", "launch", "start", "stop", "take", "turn",
        "set", "add", "remove", "create", "make", "draw", "circle", "highlight", "annotate", "record",
        "remember", "forget", "help", "tile", "snap", "hide", "pull", "bring", "navigate", "visit",
        "check", "look", "tell", "watch", "cancel", "clear", "new", "next", "previous", "volume",
        "brightness", "page", "full", "dark", "light", "voice", "background", "sleep", "wake",
        "enter", "submit", "focus", "fill", "log", "sign", "share", "rename", "duplicate", "print",
        "skip", "rewind", "reopen", "toggle", "increase", "decrease", "lower", "raise", "answer",
        "message", "email", "call", "text", "dictate", "compose", "draft", "book", "schedule", "order",
        "buy", "compare", "collapse", "uncollapse", "unhide", "list", "count", "sort", "filter", "export", "import", "attach", "upload"
    ]

    private static let requestLeads: [String] = [
        "can you", "could you", "would you", "will you", "please", "i want you to", "i need you to",
        "i'd like you to", "i would like you to", "let's", "lets", "help me", "show me", "tell me",
        "take me", "give me", "find me", "get me", "read me"
    ]

    /// Openers that mark conversation with another person when no request follows.
    private static let chatterOpeners: [String] = [
        "i think", "i thought", "i know", "i knew", "i don't", "i dont", "i didn't", "i didnt",
        "i was", "i am", "i'm", "im ", "i've", "i had", "i have", "i guess", "i mean ", "i told",
        "i said", "i just", "i can't", "i cant", "i could", "i would", "i'll", "i feel", "i love",
        "i hate", "i saw", "i heard", "i went", "i got", "i never", "i always", "i really",
        "we ", "we're", "we've", "we'll", "he ", "he's", "she ", "she's", "they ", "they're",
        "it's", "it was", "that's", "that was", "there's", "there was", "there are",
        "you know", "you're", "you were",
        "do you", "did you", "are you", "were you", "have you", "how are you", "how was your",
        "what do you think", "what did you", "what are you", "see you", "love you", "thank you",
        "thanks", "wow", "haha", "lol", "exactly", "honestly",
        "seriously", "anyway", "basically", "literally", "his ", "her ", "their ",
        "so i", "so we", "so he", "so she", "so they", "and i", "and then i", "but i", "because",
        "good morning", "good night", "goodbye", "bye", "hello", "hi "
    ]

    /// Words that mark a mid-task correction ("no, the other one", "wait", "actually use Safari").
    private static let correctionCues: Set<String> = [
        "no", "not", "wait", "actually", "instead", "wrong", "other", "don't", "dont", "cancel",
        "back", "again", "retry", "skip", "also", "first", "second", "third", "last",
        "one", "yes", "correct", "right", "left", "top", "bottom",
        "use", "try", "pick", "choose"
    ]

    private static func words(_ text: String) -> [String] {
        text.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" })
            .map(String.init)
    }

    public static func assess(
        _ raw: String,
        lexicon: VoiceLexicon.Resolved = VoiceLexicon.active
    ) -> Verdict {
        let tokens = words(raw)
        guard !tokens.isEmpty else { return .unclear }
        let joined = tokens.joined(separator: " ")
        let padded = joined + " "

        if VoiceEndpointPolicy.isCompleteInstantCommand(raw, lexicon: lexicon) { return .addressed }
        if WakeAndSTTManager.shouldSkipCloudRefine(for: raw) { return .addressed }

        // Skip conversational lead-ins before judging the first real word ("okay so open mail").
        var idx = 0
        while idx < tokens.count - 1, lexicon.leadInWords.contains(tokens[idx]) {
            idx += 1
        }
        let rest = tokens[idx...].joined(separator: " ") + " "
        let first = tokens[idx]

        if requestLeads.contains(where: { rest.hasPrefix($0 + " ") }) { return .addressed }
        // "Expand the replies" is a command. "We want to expand the team" is not, so it stays out of the list.
        if commandVerbs.contains(first) || first == "expand" { return .addressed }
        if LiveSpeech.intent(tokens) != .other { return .addressed }
        // Correction lead-ins right before a command ("actually no, click on that video", "wait open that").
        let correctionLeadIns: Set<String> = ["actually", "no", "nope", "nah", "wait", "sorry", "instead"]
        var corrIdx = idx
        while corrIdx < tokens.count - 1, correctionLeadIns.contains(tokens[corrIdx]) || lexicon.leadInWords.contains(tokens[corrIdx]) {
            corrIdx += 1
        }
        if corrIdx > idx {
            let afterCorr = tokens[corrIdx...].joined(separator: " ") + " "
            if commandVerbs.contains(tokens[corrIdx])
                || ["use", "try", "pick", "choose"].contains(tokens[corrIdx])
                || requestLeads.contains(where: { afterCorr.hasPrefix($0 + " ") })
                || afterCorr.hasPrefix("i meant ")
                || afterCorr.hasPrefix("i mean ") {
                return .addressed
            }
        }
        if rest.hasPrefix("i meant ") { return .addressed }
        // A request buried mid-sentence ("yeah so can you open that") still counts.
        if requestLeads.contains(where: { padded.contains(" " + $0 + " ") }) { return .addressed }

        // Questions about what is on screen read as addressed to the assistant.
        let questionStarters: Set<String> = ["what", "what's", "whats", "where", "where's", "which", "who", "who's", "how", "why", "when"]
        let deictic: Set<String> = ["this", "that", "these", "those", "here", "screen", "page", "window", "tab", "it"]
        if questionStarters.contains(first) {
            if tokens.contains(where: { deictic.contains($0) }) && !chatterOpeners.contains(where: { rest.hasPrefix($0) }) {
                return .addressed
            }
        }

        // Natural follow-up questions to the assistant ("do you know what game this is?", "did you click it?", "are you listening?").
        let assistantQuestionLeads = ["do you know ", "do you see ", "do you recognize ", "do you recognise ", "what do you think of "]
        if assistantQuestionLeads.contains(where: { rest.hasPrefix($0) }) {
            let hasCue = tokens.contains(where: { deictic.contains($0) || questionStarters.contains($0) })
            if hasCue { return .addressed }
        }
        let assistantStatusChecks = ["what are you doing", "are you listening", "are you still there", "are you done", "have you finished"]
        if assistantStatusChecks.contains(where: { rest.hasPrefix($0) }) {
            return .addressed
        }
        if rest.hasPrefix("did you "), tokens.dropFirst(idx + 2).first.map({ commandVerbs.contains($0) }) == true {
            return .addressed
        }
        if rest.hasPrefix("that's ") || rest.hasPrefix("thats ") || rest.hasPrefix("it's ") || rest.hasPrefix("its ") {
            let feedbackCues: Set<String> = ["wrong", "right", "not", "working", "loading", "broken", "left", "top", "bottom", "button", "link", "tab", "one", "here", "there"]
            if tokens.count <= 8 && tokens.contains(where: { feedbackCues.contains($0) }) {
                return .addressed
            }
        }

        if chatterOpeners.contains(where: { rest.hasPrefix($0) || padded.hasPrefix($0) }) {
            // "I want to open Safari" and "we need to close this tab" still carry a command.
            let wantsAction = tokens.enumerated().contains { offset, word in
                guard offset >= 1, commandVerbs.contains(word) else { return false }
                let prev = tokens[offset - 1]
                return prev == "to" || prev == "and" || prev == "please" || prev == "just"
            }
            let intentVerbs: Set<String> = ["want", "need", "wanna", "gotta", "should", "let's", "lets"]
            if wantsAction && tokens.contains(where: { intentVerbs.contains($0) }) {
                return .unclear
            }
            return .sideChatter
        }
        return .unclear
    }

    /// True when a live open-mic partial clearly reads as addressed to Mindsurf so the status pill
    /// can expand from the small mic icon into the glowing Listening orb right away, without
    /// falsely flashing on side conversation or video audio.
    public static func shouldShowListeningOrb(
        _ raw: String,
        shortAnswerWindowOpen: Bool = ShortAnswerWindow.isOpenNow,
        lexicon: VoiceLexicon.Resolved = VoiceLexicon.active
    ) -> Bool {
        guard !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(raw) else { return false }
        if shortAnswerWindowOpen && ShortAnswerWindow.isShortAnswer(raw, lexicon: lexicon) { return true }
        if VoiceEndpointPolicy.isCompleteInstantCommand(raw, lexicon: lexicon) { return true }
        let tokens = words(raw)
        guard tokens.count >= 2 else { return false }

        var idx = 0
        while idx < tokens.count - 1, lexicon.leadInWords.contains(tokens[idx]) {
            idx += 1
        }
        let first = tokens[idx]
        let next = idx + 1 < tokens.count ? tokens[idx + 1] : nil
        // Guard single-word conversational openers that share a token with compound UI commands
        // ("right, so today..." vs "right click that") so video/chat speech never flashes the orb.
        if (first == "right" || first == "double") && next != "click" { return false }
        if first == "full" && next != "screen" { return false }
        if (first == "dark" || first == "light") && next != "mode" { return false }
        if first == "page" && next != "up" && next != "down" { return false }
        if first == "new" || first == "next" || first == "previous" {
            let uiTargets: Set<String> = ["tab", "window", "track", "page", "chat", "note", "email", "message", "song", "video"]
            guard let next, uiTargets.contains(next) else { return false }
        }
        return assess(raw, lexicon: lexicon) == .addressed
    }

    /// Mid-task steering derails a running job, so it needs more than "not obviously chatter":
    /// either the utterance reads as a command, or it is a short correction.
    public static func allowsSteering(
        _ raw: String,
        lexicon: VoiceLexicon.Resolved = VoiceLexicon.active
    ) -> Bool {
        switch assess(raw, lexicon: lexicon) {
        case .addressed:
            return true
        case .sideChatter:
            return false
        case .unclear:
            let tokens = words(raw)
            if tokens.count <= 8 && tokens.contains(where: { correctionCues.contains($0) }) {
                return true
            }
            // Longer steering corrections that include a title/target ("about actually click on that ... video").
            let correctionLeadIns: Set<String> = ["actually", "no", "nope", "nah", "wait", "sorry", "instead"]
            let actionStarters: Set<String> = commandVerbs.union(["use", "try", "pick", "choose"])
            let scanLimit = min(4, tokens.count)
            for i in 0..<scanLimit where correctionLeadIns.contains(tokens[i]) {
                let lookEnd = min(tokens.count, i + 4)
                for j in (i + 1)..<lookEnd {
                    if actionStarters.contains(tokens[j]) { return true }
                }
            }
            return false
        }
    }

    /// Live corrections often come as several short sentences ("No, in that session. Don't send it. Go back.").
    /// One that reads as a command, or forbids one, is enough, unless the whole thing is plainly side conversation.
    static func allowsLiveSteering(
        _ raw: String,
        secondsSinceOwnCommand: Double?,
        lexicon: VoiceLexicon.Resolved = VoiceLexicon.active
    ) -> Bool {
        if allowsSteering(raw, secondsSinceOwnCommand: secondsSinceOwnCommand, lexicon: lexicon) { return true }
        // "Like, hide his answer."
        let fillers = lexicon.leadInWords.union(["like", "just", "listen", "bro", "man", "dude"])
        // Only verbs that hardly start anything else: "just call me" and "man look at the time" are side talk.
        let screenVerbs: Set<String> = ["open", "close", "click", "scroll", "hide", "expand", "collapse", "uncollapse", "unhide", "select", "undo", "press", "tap"]
        let said = words(raw).drop(while: fillers.contains)
        if said.count >= 2, said.count <= 10, let verb = said.first, screenVerbs.contains(verb),
           !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(raw) { return true }
        guard assess(raw, lexicon: lexicon) != .sideChatter,
              !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(raw) else { return false }
        // "You missed." is about what Mindsurf just did.
        let all = words(raw)
        // "You want some coffee?" is not.
        let aside: Set<String> = ["want", "need", "know", "are", "have", "can", "could", "should", "would", "will", "like", "think", "see", "guys"]
        if (2...4).contains(all.count), all[0] == "you", !raw.contains("?"),
           !aside.contains(all[1]) || all.dropFirst(2).contains(where: commandVerbs.contains) { return true }
        return raw.split(whereSeparator: { ".,;:!?\n".contains($0) }).contains { part in
            let clause = words(String(part))
            guard clause.count >= 2 else { return false }
            if ["don't", "dont", "never"].contains(clause[0]), commandVerbs.contains(clause[1]) { return true }
            return assess(String(part), lexicon: lexicon) == .addressed
        }
    }

    /// Steering check that also knows how long ago the user's own command was handed off.
    ///
    /// A pause mid-sentence ends the utterance, and the rest ("... saying I am late") arrives as
    /// its own utterance a moment later. It does not read as a command, but it is the same person
    /// finishing the same sentence, so within the grace window anything that is not plainly side
    /// conversation is accepted.
    public static func allowsSteering(
        _ raw: String,
        secondsSinceOwnCommand: Double?,
        lexicon: VoiceLexicon.Resolved = VoiceLexicon.active
    ) -> Bool {
        if let elapsed = secondsSinceOwnCommand,
           elapsed >= 0,
           elapsed * 1000.0 <= Double(lexicon.endpoint.steeringContinuationGraceMs),
           assess(raw, lexicon: lexicon) != .sideChatter {
            return true
        }
        return allowsSteering(raw, lexicon: lexicon)
    }
}

// MARK: - Transcript to intent (golden vectors)

/// The voice loop's first decision about a transcript, as one pure function. It mirrors the
/// priority order in `WakeAndSTTManager.handleTranscript` and exists so the shared golden vectors
/// in `Resources/Shared/voice-golden-vectors.json` can be run by both the macOS and Windows test
/// suites against the same expectations.
public enum VoiceIntentClassifier {

    public enum Context: String, Codable, Sendable {
        /// Wake word required.
        case dormant
        /// Open session, nothing running.
        case awake
        /// Open session, one of Mindsurf's questions is on screen.
        case awaitingAnswer
        /// A task is running.
        case working
        /// A confirmation card is up.
        case confirming
    }

    public enum Intent: String, Codable, Sendable {
        case none
        /// Wake word followed by a command.
        case wake
        /// Wake word alone.
        case wakeBare
        /// Ambiguous bare wake that only counts if no more words arrive.
        case wakePending
        case stop
        case sleep
        case confirm
        case deny
        /// Open-session command handed to the agent.
        case command
        /// Mid-task steering note.
        case steer
        /// Filler dropped locally.
        case noise
        /// Conversation with someone else, dropped locally.
        case sideChatter
    }

    public struct Result: Equatable, Sendable {
        public let intent: Intent
        /// The command text for `.wake`, `.command` and `.steer`.
        public let command: String

        public init(intent: Intent, command: String = "") {
            self.intent = intent
            self.command = command
        }
    }

    public static func classify(
        _ transcript: String,
        context: Context,
        wakeWord: String,
        lexicon: VoiceLexicon.Resolved = VoiceLexicon.active
    ) -> Result {
        let trimChars = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let low = text.lowercased()
        guard !text.trimmingCharacters(in: trimChars).isEmpty else { return Result(intent: .none) }
        let hypothetical = WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(text)

        switch context {
        case .confirming:
            if WakeAndSTTManager.matchesAnyPhrase(in: low, phrases: lexicon.denyWords) { return Result(intent: .deny) }
            if WakeAndSTTManager.matchesAnyPhrase(in: low, phrases: lexicon.confirmWords) { return Result(intent: .confirm) }
            return Result(intent: .none)

        case .dormant:
            guard !hypothetical else { return Result(intent: .none) }
            switch WakeAndSTTManager.classifyDormantWake(in: text, wakeWord: wakeWord, lexicon: lexicon) {
            case .none:
                return Result(intent: .none)
            case .ambiguousBare:
                return Result(intent: .wakePending)
            case .direct(let command):
                if command.isEmpty { return Result(intent: .wakeBare) }
                if WakeAndSTTManager.isDirectSleepCommand(command, wakeWord: wakeWord) { return Result(intent: .sleep) }
                return Result(intent: .wake, command: command)
            }

        case .awake, .awaitingAnswer, .working:
            if !hypothetical, WakeAndSTTManager.matchesUnambiguousSleepPhrase(in: low) {
                return Result(intent: .sleep)
            }
            if context == .working, WakeAndSTTManager.isExplicitStopIntent(text, wakeWord: wakeWord) {
                return Result(intent: .stop)
            }
            var body = text
            var addressedByName = false
            if !hypothetical,
               let afterWake = WakeAndSTTManager.extractAfterWakeWord(in: text, wakeWord: wakeWord, requireDirectAddress: true) {
                addressedByName = true
                body = afterWake
                if afterWake.isEmpty { return Result(intent: .wakeBare) }
            }
            if WakeAndSTTManager.isDirectSleepCommand(body, wakeWord: wakeWord) { return Result(intent: .sleep) }
            if context == .working {
                if WakeAndSTTManager.isExplicitStopIntent(body, wakeWord: wakeWord) { return Result(intent: .stop) }
                if addressedByName { return Result(intent: .steer, command: body) }
                if WakeAndSTTManager.isTrivialOpenSessionNoise(body, wakeWord: wakeWord, allowShortAnswers: false) {
                    return Result(intent: .noise)
                }
                return OpenMicAddressee.allowsSteering(body, lexicon: lexicon)
                    ? Result(intent: .steer, command: body)
                    : Result(intent: .sideChatter)
            }
            if addressedByName { return Result(intent: .wake, command: body) }
            let answering = (context == .awaitingAnswer)
            if WakeAndSTTManager.isTrivialOpenSessionNoise(body, wakeWord: wakeWord, allowShortAnswers: answering) {
                return Result(intent: .noise)
            }
            if answering && ShortAnswerWindow.isShortAnswer(body, lexicon: lexicon) {
                return Result(intent: .command, command: body)
            }
            if OpenMicAddressee.assess(body, lexicon: lexicon) == .sideChatter {
                return Result(intent: .sideChatter)
            }
            return Result(intent: .command, command: body)
        }
    }
}
