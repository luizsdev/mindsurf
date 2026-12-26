import Foundation
import Vision
import os

/// A detached AX/CGEvent worker may outlive its command. Retire the exact permit
/// it captured so resuming, steering or starting another task cannot revive it.
final class LiveInputPermit: Sendable {
    private let valid = OSAllocatedUnfairLock(initialState: true)
    var current: Bool { valid.withLock { $0 } }
    func invalidate() { valid.withLock { $0 = false } }
}

/// Per command, so a new utterance is never penalized for an earlier failed attempt.
struct LiveGuard {
    private let strict: Bool
    private var unresolved: [(pid_t, CGPoint)] = []
    private(set) var pointerIntent: LivePointerIntent?
    private(set) var sentSingle = false
    private(set) var permit: LiveInputPermit?

    mutating func renewPermit() {
        guard strict else { return }
        permit?.invalidate()
        permit = LiveInputPermit()
    }

    init(strict: Bool = false, command: String? = nil) {
        self.strict = strict
        permit = strict ? LiveInputPermit() : nil
        if strict, let command { pointerIntent = LivePointerIntent.resolve(command) }
    }

    mutating func steer(_ command: String) {
        guard strict else { return }
        renewPermit()
        let next = LivePointerIntent.resolve(command)
        // A correction is a request of its own and may click again. Only a clear new one lifts "don't click".
        if pointerIntent != .refuse || next.isSingle {
            pointerIntent = next
            sentSingle = false
        }
    }

    mutating func pointerSent() {
        if pointerIntent?.isSingle == true { sentSingle = true }
    }

    mutating func remember(pid: pid_t, point: CGPoint?) {
        guard strict, let point else { return }
        unresolved.append((pid, point))
    }

    /// Sends with no proof. Other clicks that work don't clear these; only a new message does.
    private var sends: [(pid_t, CGPoint)] = []

    mutating func rememberSend(pid: pid_t, point: CGPoint?) {
        guard strict, let point else { return }
        sends.append((pid, point))
    }

    /// Typing, a key, a scroll or navigation went through.
    mutating func stepWorked(typed: Bool) {
        consecutiveUnverified = 0
        advanced = true
        if typed { sends.removeAll() }
    }

    static func isSend(_ titles: [String?]) -> Bool {
        titles.contains { title in
            guard let title, title.count <= 48 else { return false }
            return !Set(LiveSpeech.words(title)).isDisjoint(with: ["send", "enviar", "envia", "mandar"])
        }
    }

    mutating func blockRepeat(pid: pid_t, point: CGPoint?) -> Bool {
        guard strict, let point, (unresolved + sends).contains(where: {
            $0.0 == pid && hypot($0.1.x - point.x, $0.1.y - point.y) <= 12
        }) else { return false }
        stopped = true
        return true
    }

    /// Three tries in a row with nothing to show for them, whatever the reason, end a job.
    static let limit = 3

    /// The person spoke again, so earlier failures no longer count. An unproven Send is still never repeated.
    mutating func newInstruction() {
        stopped = false
        unresolved.removeAll()
        last = nil
        failures = 0
        idleTurns = 0
        lastSignature = ""
        consecutiveUnverified = 0
    }

    private var last: (pid: pid_t, point: CGPoint?, label: String)?
    private var failures = 0
    private var idleTurns = 0
    private var lastSignature = ""
    private var consecutiveUnverified = 0
    private var sentSinceRound = false
    private var advanced = false
    /// The last finished round did something visible, so older "nothing changed" readings are out of date.
    private(set) var movedLastRound = false

    /// `provable` is false when nothing could ever confirm the click, such as a chat row with no link.
    /// There, a visible change is the best evidence available and counts as progress.
    mutating func result(confirmed: Bool, visibleChange: Bool, provable: Bool = true) {
        sentSinceRound = true
        if confirmed || (visibleChange && (!strict || !provable)) {
            unresolved.removeAll()
            if confirmed && strict && consecutiveUnverified >= Self.limit { stopped = false }
            consecutiveUnverified = 0
            advanced = true
        } else {
            consecutiveUnverified += 1
            if consecutiveUnverified >= Self.limit { stopped = true }
        }
    }
    private(set) var stopped = false

    mutating func stop() {
        stopped = true
        permit?.invalidate()
    }

    mutating func attempt(pid: pid_t, point: CGPoint?, label: String, failed: Bool) {
        guard !stopped else { return }
        if !failed { last = nil; failures = 0; return }
        let name = NamedClick.key(label)
        let samePoint = point.flatMap { p in last?.point.map { hypot(p.x - $0.x,p.y - $0.y) <= 18 } } ?? false
        let equivalent = last?.pid == pid && (samePoint || (!name.isEmpty && last?.label == name))
        failures = equivalent ? failures + 1 : 1
        last = (pid,point,name)
        if failures >= Self.limit { stopped = true }
    }

    mutating func endRound(signature: String, failed: Bool, observing: Bool,
                           unchanged: Int, elapsed: Double, simple: Bool) -> Bool {
        defer { advanced = false; sentSinceRound = false }
        movedLastRound = advanced
        if advanced {
            idleTurns = 0
            lastSignature = ""
            return stopped
        }
        let repeated = !signature.isEmpty && signature == lastSignature && unchanged > 0
        if sentSinceRound || failed || observing || repeated || unchanged >= 2 { idleTurns += 1 }
        else { idleTurns = 0 }
        if !signature.isEmpty { lastSignature = signature }
        // One refusal or one extra look never ends a job, however short the request was.
        if idleTurns >= Self.limit { stopped = true }
        return stopped
    }

    static func social(_ label: String) -> String? {
        var words = LiveSpeech.words(label)
        // "12 Likes. Like" is the like button. "12 Likes" alone is a link to who liked it.
        if words.count > 2, words[0].contains(where: \.isNumber), ["like","likes","repost","reposts","retweets","curtidas"].contains(words[1]) {
            words.removeFirst(2)
        }
        guard let first = words.first else { return nil }
        switch first {
        case "follow", "seguir": return "follow"
        case "following", "unfollow", "seguindo": return "unfollow"
        case "subscribe", "inscrever-se": return "subscribe"
        case "subscribed", "unsubscribe": return "unsubscribe"
        case "like", "curtir": return "like"
        case "unlike", "descurtir": return "unlike"
        case "repost", "retweet": return "repost"
        case "upvote", "upvoted": return "upvote"
        case "downvote", "downvoted": return "downvote"
        case "voto" where words.starts(with: ["voto","positivo"]): return "upvote"
        case "voto" where words.starts(with: ["voto","negativo"]): return "downvote"
        case "deixar" where words.starts(with: ["deixar","de","seguir"]): return "unfollow"
        default: return nil
        }
    }

    static func disallowed(_ label: String, command: String) -> Bool {
        guard let op = social(label) else { return false }
        guard !LiveSpeech.hasNegation(command), !command.contains(where: \.isNewline),
              !command.contains("?") || LiveSpeech.words(command).starts(with: ["can","you"]) else { return true }
        let request = LiveSpeech.request(command)
        if ["click " + op, "press " + op, "click the " + op + " button"].contains(request) { return false }
        // "Click the like button on the second post", "curte esse post". "Click the follow up email" is not one.
        var asked = LiveSpeech.words(command).drop { ["can", "could", "you", "please", "now"].contains($0) }
        if let verb = asked.first, ["click", "press", "tap", "hit", "clica", "clique", "aperta", "aperte"].contains(verb) {
            asked = asked.dropFirst().drop { ["on", "the", "no", "na", "em", "botão", "de"].contains($0) }
            if asked.first.map({ social($0) == op || $0 == op }) == true,
               asked.dropFirst().first.map({ ["button", "icon", "on", "for", "of", "under", "no", "na", "do", "da", "desse", "nesse"].contains($0) }) ?? true { return false }
        }
        let portuguese = ["curte": "like", "curta": "like", "segue": "follow", "siga": "follow"]
        if let verb = asked.first, portuguese[verb] == op { return false }
        // "Click the upvote button on the second post", "dá um upvote nesse".
        if op == "upvote" || op == "downvote" { return !asksToVote(op, LiveSpeech.words(command)) }
        guard !["following","subscribed","seguindo"].contains(request),
              !request.hasPrefix("following "), !request.hasPrefix("subscribed "),
              !request.hasPrefix("follow up"), !request.hasPrefix("follow the link"),
              !request.hasPrefix("follow this link") else { return true }
        if op == "follow" && ["follow the instructions","follow these steps","follow along","follow my",
                             "follow the steps","follow me to","follow the directions"].contains(where:request.hasPrefix) { return true }
        return social(request) != op
    }

    /// "Upvote this", "dá um voto positivo", "vota pra cima".
    private static func asksToVote(_ op: String, _ words: [String]) -> Bool {
        let stem = op == "upvote" ? "upvot" : "downvot"
        if words.contains(where: { $0.hasPrefix(stem) && $0 != op + "d" && $0 != op + "s" }) { return true }
        let way = op == "upvote" ? ["positivo", "positivamente", "cima", "up"] : ["negativo", "negativamente", "baixo", "down"]
        guard let vote = words.firstIndex(where: { ["voto", "vota", "vote", "votar"].contains($0) }) else { return false }
        return words[(vote + 1)...].prefix(3).contains(where: way.contains)
    }

    static func correction(_ text: String, previous: String, age: Double) -> String? {
        guard age >= 0, age <= 30, !LiveSpeech.hasNegation(text),
              !text.contains(where: \.isNewline) else { return nil }
        let words = LiveSpeech.words(text)
        guard words.count == 3, words.suffix(2) == ["i","said"],
              words[0].allSatisfy(\.isLetter), words[0].count >= 3,
              !SafetyGate.containsSecretRawOrDecoded(previous),
              previous.count <= 160 else { return nil }
        // Preserve conversational context as a question, never repeat an earlier action.
        let prior = LiveSpeech.words(previous)
        guard prior.first == "anything" || prior.starts(with: ["and","you","think"]) ||
              ["what","which","where","why","how"].contains(prior.first ?? "") else { return nil }
        return "Regarding my previous question “\(previous)”, I meant “\(words[0])”. What do you see? Answer only."
    }
}

enum FaceCircles {
    static func requested(_ text: String) -> Bool {
        let words = LiveSpeech.words(text).drop(while: { ["oh","shit","um","uh","ok","okay"].contains($0) })
        let body = LiveSpeech.request(words.joined(separator: " "))
        guard !LiveSpeech.hasNegation(text), !text.contains(where: \.isNewline) else { return false }
        let every = Set(LiveSpeech.words(text)), loose: Set<String> = ["can","could","you","please","just","draw","put","make","mark","circle","circles",
            "a","the","red","around","on","all","of","every","human","people's","person's","face","faces","screen","my","this","right","now","there","here",
            "uh","um","oh","ok","okay","hey","for","me","desenha","desenhe","faz","um","círculo","círculos","circulo","circulos","vermelho","vermelhos",
            "em","volta","nos","dos","das","os","todos","rostos","na","tela","aqui","agora"]
        if every.isSubset(of: loose), !every.isDisjoint(with: ["faces", "rostos"]) || every.isSuperset(of: ["every", "face"]),
           !every.isDisjoint(with: ["circle", "circles", "círculo", "círculos", "circulo", "circulos"]) { return true }
        let prefixes = ["circle ", "draw a circle around ", "draw a red circle around ", "draw red circles around ", "circule "]
        let objects = ["faces", "all faces", "the faces", "all the faces", "todos os rostos"]
        return prefixes.contains { prefix in objects.contains { object in
            ["", " on screen", " on the screen", " on the screen right now", " na tela"].contains { suffix in
                body == prefix + object + suffix
            }
        } }
    }

    static func rect(_ box: CGRect, in bounds: CGRect) -> CGRect {
        CGRect(x: bounds.minX + box.minX * bounds.width, y: bounds.minY + (1 - box.maxY) * bounds.height,
               width: box.width * bounds.width, height: box.height * bounds.height).intersection(bounds)
    }

    static func detect(_ frame: CapturedFrame) -> [CGRect]? {
        let request = VNDetectFaceRectanglesRequest()
        do { try VNImageRequestHandler(data: frame.jpegData, options: [:]).perform([request]) }
        catch { return nil }
        return (request.results ?? []).compactMap { face in
            let r = rect(face.boundingBox, in: frame.logicalBounds)
            guard face.confidence >= 0.7, !r.isEmpty, r.width > 8, r.height > 8 else { return nil }
            return r
        }
    }
}

/// One last read before "no progress": the steps may have worked without proof.
enum NoProgressRecheck {
    static func reply(start: String, now: String, wantsPost: Bool) -> String? {
        guard start != now, let url = URL(string: now), ["https", "http"].contains(url.scheme ?? ""),
              url.user == nil, url.password == nil, var host = url.host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        if wantsPost && TargetIntent.isPostPage(url) {
            return "I stopped retrying, but a post is open now. Tell me if it's the one you meant."
        }
        return "I stopped retrying because I couldn't confirm the result, but the page changed to \(host). Tell me if that's what you wanted."
    }
}

/// How the user judged the previous action, for logs only. Never changes what runs.
enum LiveFeedback: String {
    case rejected, accepted

    static func classify(_ text: String) -> LiveFeedback? {
        guard !text.contains(where: \.isNewline), text.utf8.count <= 120 else { return nil }
        let words = LiveSpeech.words(text)
        let line = " " + words.joined(separator: " ") + " "
        let rejecting = [" that's not ", " that is not ", " that isn't ", " not that ", " wrong ", " you missed ",
                         " não é isso ", " não é esse ", " não é essa ", " errado ", " errou "]
        if rejecting.contains(where: line.contains) || LiveSpeech.intent(words) == .correction { return .rejected }
        let body = words.filter { !["uh","um","yeah","yep","yes","ok","okay","sim","é"].contains($0) }.joined(separator: " ")
        let accepting = ["good", "perfect", "great", "nice", "correct", "exactly", "that's it", "that's right", "that's the one",
                         "it worked", "worked", "isso", "perfeito", "boa", "certo", "isso aí", "deu certo"]
        if words.count <= 5, accepting.contains(body) { return .accepted }
        return nil
    }
}
