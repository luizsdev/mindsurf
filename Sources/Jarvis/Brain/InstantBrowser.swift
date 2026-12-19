import Foundation

/// Exact, browser-scoped commands adapted from Freefall instant.py. Ambiguous
/// extensions (e.g. “go back to my inbox”) stay with the planner.

enum InstantBrowser {
    /// Allow only fully specified local actions to bypass speculative desktop reads.
    /// An unmatched final command still goes through the ordinary perception path.
    static func needsNoPerception(_ partial: String) -> Bool {
        let text = partial.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        switch text {
        case "next tab", "previous tab", "zoom in", "zoom out", "reset zoom",
             "new tab", "open a new tab", "page up", "page down", "what time is it":
            return true
        default:
            return keys(for: text, browser: true) != nil
        }
    }

    static func keys(for phrase: String, browser: Bool) -> [String]? {
        guard browser else { return nil }
        let text = phrase.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        switch text {
        case "find", "find on page", "find in page", "find on this page", "find in this page",
             "open find", "open the find bar", "show the find bar", "search on this page",
             "buscar en esta página", "buscar en esta pagina", "abre la barra de búsqueda":
            return ["cmd", "f"]
        case "go back", "go back a page", "atrás", "atras", "ir atrás", "vuelve atrás", "regresar":
            return ["cmd", "["]
        case "go forward", "ir adelante", "avanzar":
            return ["cmd", "]"]
        case "refresh", "reload", "reload page", "refresh page", "reload this page", "refresh this page",
             "refresh the page", "reload the page", "recargar", "recarga", "actualizar la página", "recarga la página":
            return ["cmd", "r"]
        case "hard reload", "hard refresh":
            return ["cmd", "shift", "r"]
        case "nueva pestaña", "abre una nueva pestaña", "abrir nueva pestaña":
            return ["cmd", "t"]
        default: return nil
        }
    }
}
