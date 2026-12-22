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
        guard phrase.utf8.count <= 96, !phrase.contains(where: \.isNewline) else { return nil }
        let text = phrase.lowercased().trimmingCharacters(in: edges)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        switch text {
        case "próxima aba", "proxima aba", "ir para a próxima aba", "go to next tab", "go to the next tab", "switch to next tab", "switch to the next tab",
             "the next tab":
            return .nextTab
        case "aba anterior", "ir para a aba anterior", "go to previous tab", "go to the previous tab", "switch to previous tab",
             "switch to the previous tab", "go to prev tab", "go to the prev tab",
             "switch to prev tab", "switch to the prev tab", "the previous tab", "the prev tab":
            return .previousTab
        case "buscar nesta página", "pesquisar nesta página", "buscar nesta pagina", "find", "find on page", "find in page", "find on this page", "find in this page",
             "find on the page", "find in the page", "open find", "open the find bar",
             "open find bar", "show find bar", "show the find bar", "show find",
             "search on this page", "search on the page", "search this page", "search the page",
             "buscar en esta página", "buscar en esta pagina", "buscar en la página", "buscar en la pagina",
             "abre la barra de búsqueda", "abre la barra de busqueda", "abre barra de búsqueda",
             "abra la barra de búsqueda", "abra la barra de busqueda":
            return .find
        case "go back", "go back a page", "atrás", "atras", "ir atrás", "ir atras",
             "vuelve atrás", "vuelve atras", "volver atrás", "volver atras", "regresar":
            return .back
        case "go forward", "ir adelante", "avanzar":
            return .forward
        case "refresh", "reload", "reload page", "refresh page", "reload this page", "refresh this page",
             "refresh the page", "reload the page", "recargar", "recarga", "actualizar la página",
             "actualiza la página", "recarga la página", "recargar la página", "recarga esta página",
             "actualiza esta página", "recarga la pagina", "actualiza la pagina":
            return .reload
        case "hard reload", "hard refresh":
            return .hardReload
        case "nova aba", "abrir nova aba", "abra uma nova aba", "nueva pestaña", "abre una nueva pestaña", "abrir nueva pestaña", "abre nueva pestaña",
             "abra una nueva pestaña", "abre una nueva pestana", "nueva pestana":
            return .newTab
        default:
            return nil
        }
    }
}
