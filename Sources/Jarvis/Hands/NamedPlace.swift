import CoreGraphics
import Foundation

/// Checks a place found by the vision model against the names on screen. It is often one row off in lists.
enum NamedPlace {
    struct Spot: Sendable { let point: CGPoint; let title: String }

    /// How much of the start of `wanted` this control's name covers ("r/swift" for "r/swift in the sidebar").
    /// Zero when the description does not begin with the name, as in "upvote arrow of the post titled X".
    static func fit(_ wanted: String, _ title: String) -> Int {
        let want = words(wanted), have = words(title)
        guard !want.isEmpty, !have.isEmpty else { return 0 }
        // "6" and "OK" are too short to compare by their start: "6 replies" is not the button "6".
        guard have.joined().count >= 3 else { return have.count == 1 && short(wanted) == have[0] ? 1 : 0 }
        if want.starts(with: have) { return have.count }
        // A long title may be cut short in the description, and a link may say more than its name.
        if want.count >= 3, have.starts(with: want) { return want.count }
        if handle(wanted) != nil, handle(wanted) == handle(title) { return 1 }
        return 0
    }

    /// The spot whose name fits best. A tie stays with the first, so callers pass the found place first.
    static func best(_ wanted: String, _ spots: [Spot]) -> Int? {
        var found: (index: Int, fit: Int)?
        for (i, spot) in spots.enumerated() {
            let f = fit(wanted, spot.title)
            if f > (found?.fit ?? 0) { found = (i, f) }
        }
        return found?.index
    }

    /// The one short name described: "6" in "6 button", "the number 6 key in the keypad". Nil for "6 replies".
    private static func short(_ wanted: String) -> String? {
        let nouns: Set<String> = ["button", "key", "number", "digit", "the", "botão", "tecla", "número", "dígito", "o", "a"]
        let joins: Set<String> = ["on", "in", "of", "at", "from", "next", "no", "na", "do", "da", "em"]
        let all = words(wanted)
        guard let i = all.firstIndex(where: { !nouns.contains($0) }), all[i].count <= 2, !joins.contains(all[i]) else { return nil }
        guard i + 1 < all.count else { return all[i] }
        return nouns.contains(all[i + 1]) || joins.contains(all[i + 1]) ? all[i] : nil
    }

    /// Both are names like "r/swift" or "owner/project", or both are numbers, and they differ.
    static func isAnother(_ wanted: String, _ title: String) -> Bool {
        let have = words(title)
        if let number = short(wanted), Int(number) != nil, have.count == 1, Int(have[0]) != nil { return number != have[0] }
        guard let a = handle(wanted), let b = handle(title) else { return false }
        return a != b
    }

    private static func handle(_ text: String) -> String? {
        guard let first = text.lowercased().split(whereSeparator: \.isWhitespace).first else { return nil }
        let name = first.trimmingCharacters(in: quotes)
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { $0.contains(where: \.isLetter) } ? name : nil
    }

    private static let quotes = CharacterSet(charactersIn: "\"'“”‘’`.,:;()…")
    private static func words(_ text: String) -> [String] {
        text.lowercased().split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: quotes) }.filter { !$0.isEmpty }
    }
}
