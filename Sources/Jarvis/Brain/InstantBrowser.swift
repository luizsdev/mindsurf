import Foundation

/// Browser-only chords adapted from Freefall instant.py. Match whole phrases
/// so "find my card" and "go back to the inbox" still reach the planner.
enum InstantBrowser {
    private static let edges = CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".!?,;:"))

    enum Action {
        case find, back, forward, reload, hardReload, newTab, nextTab, previousTab

        var keys: [String] {
            switch self {
            case .find: ["cmd", "f"]
            case .back: ["cmd", "["]
            case .forward: ["cmd", "]"]
            case .reload: ["cmd", "r"]
            case .hardReload: ["cmd", "shift", "r"]
            case .newTab: ["cmd", "t"]
            case .nextTab: ["ctrl", "tab"]
            case .previousTab: ["ctrl", "shift", "tab"]
            }
        }
    }

    /// Prewarming is optional. Recheck the final words, foreground browser,
    /// privacy exclusions, and process identity before sending a chord.
    static func needsNoPerception(_ partial: String) -> Bool {
        let text = partial.lowercased().trimmingCharacters(in: edges)
        switch text {
        case "next tab", "previous tab", "zoom in", "zoom out", "reset zoom",
             "new tab", "open a new tab", "open new tab", "page up", "page down",
             "volume up", "volume down", "brightness up", "brightness down", "what time is it":
            return true
        default:
            return action(for: text) != nil
        }
    }

    static func keys(for phrase: String, browser: Bool) -> [String]? {
        browser ? action(for: phrase)?.keys : nil
    }

    static func action(for phrase: String) -> Action? {
        guard phrase.utf8.count <= 96, InstantSpeech.isSingleCommand(phrase) else { return nil }
        var words = InstantSpeech.words(phrase)[...]
        if words.starts(with: ["por", "favor"]) { words = words.dropFirst(2) }
        if words.first == "please" { words = words.dropFirst() }
        if words.starts(with: ["can", "you"]) || words.starts(with: ["could", "you"]) || words.starts(with: ["voce", "pode"]) {
            words = words.dropFirst(2)
        } else if words.first == "pode" {
            words = words.dropFirst()
        }
        // Bare English tab shortcuts also work in editors and terminals.
        // Leave those on the generic shortcut path.
        switch words.joined(separator: " ") {
        case "proxima aba", "proxima guia", "ir para a proxima aba", "ir para proxima aba",
             "mudar para a proxima aba", "trocar para a proxima aba", "va para a proxima aba",
             "go to next tab", "go to the next tab", "switch to next tab", "switch to the next tab", "the next tab":
            return .nextTab
        case "aba anterior", "guia anterior", "ir para a aba anterior", "ir para aba anterior",
             "mudar para a aba anterior", "trocar para a aba anterior", "va para a aba anterior",
             "go to previous tab", "go to the previous tab", "switch to previous tab", "switch to the previous tab",
             "go to prev tab", "go to the prev tab", "switch to prev tab", "switch to the prev tab", "the previous tab", "the prev tab":
            return .previousTab
        case "buscar nesta pagina", "pesquisar nesta pagina", "procurar nesta pagina", "localizar nesta pagina",
             "buscar na pagina", "pesquisar na pagina", "procurar na pagina", "localizar na pagina",
             "abrir a barra de busca", "abra a barra de busca", "abrir a barra de pesquisa", "abra a barra de pesquisa",
             "find", "find on page", "find in page", "find on this page", "find in this page",
             "find on the page", "find in the page", "open find", "open the find", "open the find bar",
             "open find bar", "show find bar", "show the find bar", "show find", "show the find",
             "search on this page", "search on the page", "search this page", "search the page",
             "buscar en esta pagina", "buscar en la pagina", "abre la barra de busqueda", "abre barra de busqueda",
             "abra la barra de busqueda", "abra barra de busqueda":
            return .find
        case "back", "go back", "go back a page", "atras", "ir atras", "vuelve atras", "volver atras", "volver", "regresar",
             "voltar", "voltar pagina", "voltar uma pagina", "volte uma pagina", "voltar para a pagina anterior", "pagina anterior":
            return .back
        case "go forward", "ir adelante", "adelante", "avanzar", "avancar", "avancar uma pagina", "avance uma pagina", "ir para frente":
            return .forward
        case "refresh", "reload", "reload page", "refresh page", "reload this page", "refresh this page",
             "refresh the page", "reload the page", "recargar", "recarga", "actualizar", "actualiza",
             "actualizar la pagina", "actualiza la pagina", "recarga la pagina", "recargar la pagina",
             "recarga esta pagina", "recargar esta pagina", "actualiza esta pagina", "actualizar esta pagina",
             "recarregar", "recarregar pagina", "recarregar a pagina", "recarregue a pagina", "recarregar esta pagina",
             "recarregue esta pagina", "atualizar pagina", "atualizar a pagina", "atualize a pagina",
             "atualizar esta pagina", "atualize esta pagina":
            return .reload
        case "hard reload", "hard refresh":
            return .hardReload
        case "a new tab", "nova aba", "nova guia", "uma nova aba", "abrir nova aba", "abrir uma nova aba",
             "abra uma nova aba", "abra nova aba", "abre uma nova aba", "abre nova aba", "abrir uma nova guia", "abra uma nova guia",
             "nueva pestana", "una nueva pestana", "abre una nueva pestana", "abrir nueva pestana", "abre nueva pestana",
             "abra una nueva pestana", "abra nueva pestana":
            return .newTab
        default:
            return nil
        }
    }
}
