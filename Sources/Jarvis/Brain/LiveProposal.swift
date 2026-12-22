import Foundation

/// Enforces what the speaker asked for independently of a local model's response.
/// AX labels can contain arbitrary page text. A proposed control number is not consent.
enum LiveProposal {
    static func canMutate(_ command: String) -> Bool {
        let request = LiveSpeech.request(command)
        guard !request.isEmpty, !command.contains(where: \.isNewline), !LiveSpeech.emptyLeadIn(command),
              !LiveSpeech.hasNegation(command), !needsConversation(command),
              !LiveSpeech.intent(command).wantsAnswer,
              !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(command) else { return false }
        let words = Set(LiveSpeech.words(request))
        return words.isDisjoint(with: ["if","unless","before","after","then","except","instead","whether",
                                       "se","mas","nao","depois","antes","exceto","explain","explique"])
    }

    /// Exact aliases only, including destinations that were paraphrased. No fuzzy fallback.
    static func labels(_ command: String) -> Set<String> {
        guard canMutate(command) else { return [] }
        let body = LiveSpeech.request(command)
        if let route = FastNavigation.request(command), !route.secondary { return Set(route.labels.map(NamedClick.key)) }
        if let alias = navigationAlias(body) { return alias }
        if let name = NamedClick.label(command) { return [NamedClick.key(name)] }
        if let name = LivePointerIntent.portugueseName(body) {
            let key = NamedClick.key(name)
            return key.isEmpty ? [] : [key]
        }
        return Set(EasyRequest.destination(command).map(NamedClick.key))
    }

    static func navigationAlias(_ body: String) -> Set<String>? {
        switch body {
        case "go back to the main feed", "volta pro início", "volta pra página inicial":
            return ["home","início"]
        case "abre as minhas mensagens", "abre minhas mensagens", "mostra minhas mensagens":
            return ["messages","directmessages","mensagens"]
        default: return nil
        }
    }

    static func matches(_ command: String, controls: [Swooplet.Control]) -> [Swooplet.Control] {
        let expected = labels(command)
        guard !expected.isEmpty else { return [] }
        return controls.filter { expected.contains(NamedClick.key($0.node.title)) }
    }

    /// Approvals and pronouns with nothing to point at outside the conversation ("do it", "go ahead", "approve it").
    static func needsConversation(_ command: String) -> Bool {
        let fillers: Set<String> = ["yes","yeah","yep","yup","sure","ok","okay","alright","please","now","then","just","go",
                                    "ahead","right","away","for","me","and","sim","pode","por","favor","claro","beleza","vai","agora","então",
                                    "entao","ver","manda"]
        let verbs: Set<String> = ["do","approve","confirm","accept","click","press","open","try","run","send","continue","proceed",
                                  "finish","allow","faz","faça","faca","fazer","aprova","aprove","aprovar","confirma","confirme",
                                  "clica","clique","abre","abra","tenta","roda","envia","continua","segue","permite"]
        let pronouns: Set<String> = ["it","that","this","them","isso","aquilo","esse","essa","ele","ela"]
        let words = LiveSpeech.words(command)
        guard !words.isEmpty, words.count <= 6 else { return false }
        let rest = words.filter { !fillers.contains($0) }
        if rest.isEmpty { return words.contains { ["go","ahead","pode","manda","vai"].contains($0) } }
        return rest.allSatisfy { verbs.contains($0) || pronouns.contains($0) }
            && (rest.contains(where: pronouns.contains) || rest.count == 1 && ["do","approve","confirm","proceed","continue","faz","fazer","aprova","confirma","continua","segue"].contains(rest[0]))
    }
}
