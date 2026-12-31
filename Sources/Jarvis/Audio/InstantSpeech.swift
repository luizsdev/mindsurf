import Foundation

/// Only normalize the command copy, never a dictation or search payload.
enum InstantSpeech {
    private static let quotes = CharacterSet(charactersIn: "\"'“”‘’«»`")
    private static let edges = CharacterSet(charactersIn: ".!?,¡¿")

    static func isSingleCommand(_ text: String) -> Bool {
        !text.contains(where: \.isNewline) && text.rangeOfCharacter(from: quotes) == nil
    }

    static func words(_ text: String) -> [String] {
        var words = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace).map {
                // A leading decimal point is part of an amount, not sentence punctuation.
                $0.first == "." ? String($0) : $0.trimmingCharacters(in: edges)
            }
        if words.last == "please" { words.removeLast() }
        if words.suffix(2).elementsEqual(["por", "favor"]) { words.removeLast(2) }
        return words
    }

    static func scrollWords(_ text: String) -> [String] {
        var tokens = words(text)
        for i in tokens.indices {
            switch tokens[i] {
            case "baixo": tokens[i] = "down"
            case "cima": tokens[i] = "up"
            case "esquerda": tokens[i] = "left"
            case "direita": tokens[i] = "right"
            default: break
            }
        }
        return tokens
    }

    static func count(_ word: String) -> Int? {
        switch word {
        case "1", "one", "um", "uma": 1
        case "2", "two", "dois", "duas": 2
        case "3", "three", "tres": 3
        case "4", "four", "quatro": 4
        default: nil
        }
    }

    static func repeatMagnitude(_ words: ArraySlice<String>) -> LiveScrollMagnitude? {
        switch words.joined(separator: " ") {
        case "once more", "one more time", "scroll more", "another", "another one",
             "mais", "outra", "outra vez", "de novo", "mais uma", "mais uma vez", "continue rolando",
             "continua rolando", "continue a rolar", "role mais", "rola mais", "rolar mais":
            return .normal
        case "a wee bit more", "a wee more", "wee bit more", "wee more", "a tiny more", "tiny bit more",
             "mais um pouco", "mais um pouquinho", "um pouco mais", "um pouquinho mais":
            return .small
        case "another page", "another screen", "another full page", "another full screen",
             "one more page", "one more screen", "one more full page", "one more full screen",
             "next page", "next screen", "next full page", "next full screen",
             "outra pagina", "outra tela", "mais uma pagina", "mais uma tela", "proxima pagina", "proxima tela",
             "mais uma pagina inteira", "mais uma tela inteira":
            return .large
        default:
            return nil
        }
    }
}
