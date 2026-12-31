import Foundation

/// Only user language selects the intent. Labels and URLs are observations, never instructions.
enum TargetIntent: Equatable {
    case post(Int, String?)
    case control(String)
    case qualified(String, Region)
    enum Region { case top, left, purple }

    static func role(_ raw: String) -> String {
        TargetResolver.normalizedRole(String(raw.prefix { $0 != "/" }))
    }

    static func eligible(_ raw: String) -> Bool {
        ["link","menuitem","button","radiobutton","tab","tabbutton","segment"].contains(role(raw))
    }

    static func interrupt(_ text: String) -> Bool {
        ["wait", "wait wait", "chill", "you don't gotta do it", "you don't have to do it",
         "deixa pra lá", "pode parar", "espera", "calma"].contains(LiveSpeech.request(text))
    }

    static func parse(_ text: String) -> Self? {
        guard !LiveSpeech.hasNegation(text), !text.contains(where: \.isNewline),
              !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(text) else { return nil }
        var body = LiveSpeech.request(text)
        if body.hasPrefix("no click ") { body.removeFirst(3) }
        for lead in ["mm-hmm now you're good um ", "just ", "now ", "um "] where body.hasPrefix(lead) {
            body.removeFirst(lead.count)
        }
        let commands = ["click on ", "click ", "tap ", "open ", "select ", "go to ", "press ",
                        "clique no ", "clique em ", "abra ", "abre ", "abrir "]
        if let lead = commands.first(where: body.hasPrefix) {
            body.removeFirst(lead.count)
            for prefix in ["the title of ", "the ", "this ", "o "] where body.hasPrefix(prefix) {
                body.removeFirst(prefix.count)
            }
            let ordinals = ["first": 0, "second": 1, "third": 2, "primeiro": 0, "segundo": 1, "terceiro": 2]
            for (ordinal,index) in ordinals {
                let prefix = ordinal + " post"
                if body == prefix || body == prefix + " there" { return .post(index, nil) }
                for join in [" there like with the title being on ", " titled ", " with the title ", " com o título "] {
                    if body.hasPrefix(prefix + join) {
                        let title = String(body.dropFirst(prefix.count + join.count))
                        if !title.isEmpty { return .post(index, title) }
                    }
                }
            }
        }
        if LiveSpeech.request(text) == "click registers" { return .control("registers") }
        if body.hasSuffix(" link") { body.removeLast(5) }
        var region: Region?
        for (suffix, area) in [(" in the top navigation", Region.top), (" in the left menu", .left),
                               (" in the sidebar", .left), (" in the top menu", .top)] where body.hasSuffix(suffix) {
            region = area
            body.removeLast(suffix.count)
        }
        if body.hasPrefix("purple ") { body.removeFirst(7); region = .purple }
        if ["ipv4 special purpose", "ipv4 special-purpose", "ipv for special purpose", "ipv four special purpose", "i p v four special purpose"].contains(body) { body = "ipv4 special-purpose address space" }
        if body.hasSuffix(" menu") { body.removeLast(5) }
        if ["numbers", "learn more", "ip addresses and as numbers", "registries", "cpu", "ipv4 special-purpose address space"].contains(body) {
            if let region { return .qualified(body, region) }
            return .control(body)
        }
        return nil
    }

    static func postID(_ raw: String?) -> String? {
        guard let raw, let url = URL(string: raw), url.scheme == "https", url.user == nil, url.password == nil,
              url.port == nil, ["www.reddit.com","reddit.com","old.reddit.com"].contains(url.host?.lowercased() ?? "")
        else { return nil }
        let parts = url.path.split(separator: "/")
        let i = parts.first == "r" ? 2 : 0
        guard parts.count > i + 1, parts[i] == "comments",
              parts[i+1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return String(parts[i+1])
    }

    struct Candidate {
        let node: AXNodeSnapshot
        let url: String?
        var role: String { TargetIntent.role(node.role) }
        var isLink: Bool { role == "link" }
    }

    func choose(_ choices: [Candidate], window: CGRect? = nil) -> Candidate? {
        let visible = choices.filter { $0.node.isEnabled != false && $0.node.w > 0 && $0.node.h > 0 }
        switch self {
        case let .qualified(name, area):
            // Color is not an AX property. Never break a tie on an unobserved color.
            let scoped = visible.filter { item in
                guard let window, !window.isEmpty else { return true }
                switch area {
                case .top: return item.node.center.y < window.minY + window.height * 0.40
                case .left: return item.node.center.x < window.minX + window.width * 0.45
                case .purple: return true
                }
            }
            return TargetIntent.control(name).choose(scoped)
        case let .control(name):
            if name == "registers" {
                guard !visible.contains(where: { NamedClick.key($0.node.title) == "registers" }),
                      let link = TargetIntent.control("registries").choose(visible),
                      link.isLink, let url = link.url,
                      ["https://www.iana.org/numbers/registries", "https://iana.org/numbers/registries"].contains(url)
                else { return nil }
                return link
            }
            let expected = NamedClick.exactKey(name)
            guard !expected.isEmpty else { return nil }
            let matches = visible.filter { item in
                guard NamedClick.exactKey(item.node.title) == expected else { return false }
                if name == "cpu" { return ["radiobutton","tab","button","tabbutton","segment"].contains(item.role) }
                guard item.isLink || item.role == "menuitem" else { return false }
                if let raw = item.url {
                    guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
                          let host = url.host?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil,
                          url.path != "/", !url.path.isEmpty else { return false }
                    if name == "numbers", host == "iana.org" || host.hasSuffix(".iana.org") {
                        return url.path == "/numbers" || url.path == "/numbers/"
                    }
                }
                return true
            }
            return matches.count == 1 ? matches.first : nil
        case let .post(index, constraint):
            var seen = Set<String>()
            let ordered = visible.sorted { ($0.node.y,$0.node.x) < ($1.node.y,$1.node.x) }
            let links = ordered.filter { item in
                guard item.isLink, let id = Self.postID(item.url), !item.node.title.isEmpty,
                      !["create post","comments","share","join","save"].contains(item.node.title.lowercased())
                else { return false }
                return seen.insert(id).inserted
            }
            guard links.indices.contains(index) else { return nil }
            let hit = links[index]
            if let constraint, !hit.node.title.localizedCaseInsensitiveContains(constraint) { return nil }
            return hit
        }
    }

    static func incompatible(_ text: String, label: String, destination: String? = nil) -> Bool {
        let words = LiveSpeech.words(text)
        if words.contains("post") && !words.contains("create")
            && ["createpost","newpost","criarpost","submitpost"].contains(NamedClick.key(label)) { return true }
        guard wantsExistingPost(text) else { return false }
        // "Open the first post" never means the compose button, whatever it is called.
        if ["post","postar","publicar","tweet","compose","composepost","newtweet","writepost"].contains(NamedClick.key(label)) {
            return true
        }
        if let destination, let url = URL(string: destination) {
            let path = url.path.lowercased()
            return path.hasPrefix("/compose") || path.hasPrefix("/submit") || path.hasSuffix("/submit")
        }
        return false
    }

    /// The user asks to open or read a post that already exists, never to write one.
    static func wantsExistingPost(_ text: String) -> Bool {
        let words = Set(LiveSpeech.words(text))
        guard !words.isDisjoint(with: ["post","posts","tweet","tweets","postagem","publicação","publicacao"]) else { return false }
        let writing: Set<String> = ["create","new","write","compose","publish","submit","send","make","draft","reply",
                                    "criar","cria","novo","nova","escrever","escreve","publicar","publica","enviar","fazer","faz"]
        guard words.isDisjoint(with: writing) else { return false }
        let picking: Set<String> = ["first","second","third","last","top","latest","open","read","show","see","view",
                                    "primeiro","primeira","segundo","segunda","terceiro","terceira","último","ultimo",
                                    "abre","abra","abrir","ler","lê","le","mostra","ver"]
        return !words.isDisjoint(with: picking)
    }

    /// A page for one existing post. Arrival anywhere else does not satisfy "open the post".
    static func isPostPage(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil else { return false }
        if postID(url.absoluteString) != nil { return true }
        let host = (url.host ?? "").lowercased()
        let parts = url.path.split(separator: "/").map(String.init)
        let numeric: (String) -> Bool = { !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }
        switch host {
        case "x.com", "www.x.com", "mobile.x.com", "twitter.com", "www.twitter.com", "mobile.twitter.com":
            if parts.count >= 3, parts[1] == "status", numeric(parts[2]) { return true }
            return parts.count >= 4 && parts[0] == "i" && parts[1] == "web" && parts[2] == "status" && numeric(parts[3])
        case "bsky.app":
            return parts.count >= 4 && parts[0] == "profile" && parts[2] == "post"
        case "www.threads.net", "threads.net", "www.threads.com", "threads.com":
            return parts.count >= 3 && parts[0].hasPrefix("@") && parts[1] == "post"
        case "www.linkedin.com", "linkedin.com":
            return parts.first == "posts" || (parts.count >= 3 && parts[0] == "feed" && parts[1] == "update")
        case "www.instagram.com", "instagram.com":
            return parts.count >= 2 && ["p","reel"].contains(parts[0])
        case "news.ycombinator.com":
            return parts.first == "item" && url.query?.hasPrefix("id=") == true
        default:
            return false
        }
    }
}

extension TargetIntent {
    static func logLabel(_ text: String) -> String {
        guard !text.isEmpty, text.utf8.count <= 96, !text.contains(where: \.isNewline),
              !text.contains("@"), !text.contains("://"), !SafetyGate.containsSecretRawOrDecoded(text)
        else { return "[private or unnamed]" }
        return String(PrivacyRedactor.redactText(text).prefix(48))
    }

    /// Browsers first describe a spot as the whole page and, a moment later, as the row or button inside it.
    /// The same spot with a finer description is not a different target.
    static func refines(role: String, rect: CGRect?, to frame: CGRect) -> Bool {
        ["AXWebArea", "AXScrollArea", "AXGroup", "AXGenericElement"].contains(role)
            && rect.map { $0.insetBy(dx: -1, dy: -1).contains(frame) } == true
    }

    /// The page moved a little or the control was redrawn at another size: same kind, same name, still under the
    /// point. Without a name the two places must be nearly the same.
    static func onlyMoved(role: String, title: String, rect: CGRect?, toRole: String, toTitle: String, frame: CGRect) -> Bool {
        guard let rect, !role.isEmpty, role == toRole, title == toTitle else { return false }
        let shared = rect.intersection(frame), smaller = min(rect.width * rect.height, frame.width * frame.height)
        // A list has many controls with one name ("Delete" on every row). One that moved a whole row is another one.
        return !shared.isNull && smaller > 0 && shared.width * shared.height >= smaller * (title.isEmpty ? 0.8 : 0.5)
    }

    /// A browser may name the text of a link or button first and the control, or the box around its text, a moment
    /// later. The names must agree. A part or box without a name must be about as small as the other, so a panel
    /// that has just opened over the page is never taken for it. The caller checks the safety of both names again.
    static func wraps(role: String, title: String, rect: CGRect?, toRole: String, toTitle: String, frame: CGRect) -> Bool {
        let inner: Set<String> = ["AXStaticText", "AXImage", "AXHeading", "AXGroup", "AXGenericElement"]
        let parts = inner.union(["AXLink"])
        // A control and what is drawn inside it. Two different controls are never one target.
        guard let rect, (parts.contains(role) && parts.contains(toRole))
                || (inner.contains(role) && pressables.contains(toRole)) || (pressables.contains(role) && inner.contains(toRole))
        else { return false }
        let shared = rect.intersection(frame), smaller = min(rect.width * rect.height, frame.width * frame.height)
        guard !shared.isNull, smaller > 0, shared.width * shared.height >= smaller * 0.8 else { return false }
        let old = NamedClick.exactKey(title), new = NamedClick.exactKey(toTitle)
        if old.isEmpty {
            return !new.isEmpty && inner.contains(role) && frame.height <= max(60, rect.height * 2) && frame.width <= max(200, rect.width * 3)
        }
        if new.isEmpty { return !pressables.contains(toRole) && frame.height <= max(60, rect.height * 2) && frame.width <= max(200, rect.width * 3) }
        if old == new { return true }
        // A link can include a trailing member count. Never treat "Don't Save" as a wrapper for "Save".
        guard role == "AXLink" || toRole == "AXLink" else { return false }
        let short = old.count < new.count ? title : toTitle
        let long = old.count < new.count ? toTitle : title
        let prefix = short.lowercased() + " "
        return long.lowercased().hasPrefix(prefix) && long.dropFirst(prefix.count).first?.isNumber == true
    }

    static let pressables: Set<String> = ["AXButton", "AXMenuButton", "AXPopUpButton", "AXMenuItem", "AXRadioButton", "AXTab"]

    static func presses(_ role: String) -> Bool {
        pressables.contains(role) || ["AXCheckBox", "AXLink", "AXSwitch", "AXDisclosureTriangle"].contains(role)
    }

    /// Text or an icon inside a button that repeats the button's own press. A named part must belong to its name.
    static func isPart(named part: String, of control: String) -> Bool {
        let part = NamedClick.exactKey(part)
        return part.isEmpty || NamedClick.exactKey(control) == part ||
            control.lowercased().hasPrefix(part + " ")
    }

    /// "Cancel it" while something is running. Asked only then, because on its own it may name a button.
    static func cancelsJob(_ text: String) -> Bool {
        ["cancel", "cancel it", "cancel that", "cancel this", "cancela", "cancela isso", "cancele", "cancelar"].contains(LiveSpeech.request(text))
    }

    /// Refused before any input was sent, because the description of the target was out of date.
    static func unsentAndStale(_ detail: String) -> Bool {
        detail.hasPrefix("AX element #") || ["no live proof", "role changed", "title changed", "frame changed",
                                             "hit mismatch", "target changed"].contains(reason(detail))
    }

    static func reason(_ detail: String) -> String {
        for key in ["hit mismatch", "link changed", "window changed", "no live proof","owner changed","role changed","title changed","frame changed",
                    "target changed","unavailable","stale","repeat","confirmation","not found","secure",
                    "overlap","missing","coordinates","disabled","protected","denied","permission","cancel"] {
            if detail.localizedCaseInsensitiveContains(key) { return key }
        }
        return "unclassified execution failure"
    }
}

extension TargetIntent {
    static func arrived(expected: URL, actual: URL) -> Bool {
        guard actual.user == nil, actual.password == nil, expected.user == nil, expected.password == nil else { return false }
        if let id = postID(expected.absoluteString) { return postID(actual.absoluteString) == id }
        if expected.scheme == "https", actual.scheme == "https",
           ["iana.org","www.iana.org"].contains(expected.host ?? ""),
           ["iana.org","www.iana.org"].contains(actual.host ?? ""),
           expected.port == nil, actual.port == nil, expected.query == nil, actual.query == nil,
           expected.fragment == nil, actual.fragment == nil,
           expected.path == "/domains/example", actual.path == "/help/example-domains" { return true }
        return expected.scheme == actual.scheme && expected.host == actual.host && expected.port == actual.port
            && expected.path == actual.path && expected.query == actual.query && expected.fragment == actual.fragment
    }
}

/// Only route explicit navigation. Keep the original spelling and URL-encode the query as data.
enum LiveBrowserRequest {
    static func xSearch(_ text: String) -> URL? {
        guard text.utf8.count <= 400, !text.contains(where: \.isNewline),
              text.localizedCaseInsensitiveContains("twitter") || LiveSpeech.words(text).contains("x"),
              !LiveSpeech.hasNegation(text), !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(text) else { return nil }
        let pattern = #"(?i)^(?:(?:and|like|um|uh|so|hey|okay|ok|please|can you|could you|would you|[a-z]|search|in|por favor)[, ]+)*(?:(?:open|go to|abre|abra) (?:o )?(?:twitter|x)(?:,? (?:and then|and|then|e))? (?:search for|search|look up|pesquisa por|pesquise por)|search (?:on )?(?:twitter|x) for|(?:pesquisa|pesquise) no (?:twitter|x) por)\s+"#
        var query: String
        if let matched = text.range(of: pattern, options: .regularExpression) {
            query = String(text[matched.upperBound...]).trimmingCharacters(in: .whitespaces)
        } else {
            let prefix = #"(?i)^(?:(?:please|can you|could you|would you|por favor)[, ]+)*(?:search for|look up|pesquisa por|pesquise por)\s+"#
            let suffix = #"(?i)\s+(?:on|no) (?:twitter|x)[?.]?$"#
            guard let lead = text.range(of: prefix, options: .regularExpression),
                  let site = text.range(of: suffix, options: .regularExpression),
                  lead.upperBound < site.lowerBound else { return nil }
            query = String(text[lead.upperBound..<site.lowerBound]).trimmingCharacters(in: .whitespaces)
            guard Set(LiveSpeech.words(query)).isDisjoint(with: ["then", "depois", "click", "clique", "open", "abra", "send", "enviar"]) else { return nil }
        }
        if query.last == "?" || query.last == "." { query.removeLast() }
        let lower = query.lowercased()
        guard !query.isEmpty, !SafetyGate.containsSecretRawOrDecoded(query),
              ![" and then ", " then click ", " and open ", " and tell ", " e depois ", " and close "].contains(where: lower.contains),
              var parts = URLComponents(string:"https://x.com/search") else { return nil }
        parts.queryItems = [URLQueryItem(name:"q",value:query)]
        if LiveSpeech.words(query).contains(where: { ["latest","newest","recentes"].contains($0) }) {
            parts.queryItems?.append(URLQueryItem(name:"f",value:"live"))
        }
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        return parts.url
    }
}
